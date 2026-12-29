import 'package:dio/dio.dart';

import '../config/app_config.dart';
import '../integrations/mp_facade.dart';

Dio? _redirectDio;

Dio get _dio {
  _redirectDio ??= Dio(
    BaseOptions(
      connectTimeout: AppConfig.connectTimeout,
      receiveTimeout: AppConfig.receiveTimeout,
    ),
  );
  return _redirectDio!;
}

/// Default max hops for Emby `/stream` redirect chains (server-side redirect
/// plugins may insert one or two intermediate hops before the final CDN URL).
const playbackRedirectMaxHops = 5;

/// Resolves a single HTTP redirect (307/302/…) without following further hops.
///
/// Uses GET (not HEAD) because go-emby2openlist / Emby stream endpoints often
/// only emit 307 on GET.
Future<String> resolveHttpRedirectUrl(
  String url, {
  Map<String, String>? requestHeaders,
}) async {
  return resolvePlaybackRedirectChain(
    url,
    requestHeaders: requestHeaders,
    maxHops: 1,
  );
}

/// Follows Emby `/stream` redirect hops without downloading media.
///
/// Applies [remapUrl] before each hop so docker-internal targets can be
/// rewritten to user-configured public URLs. Stops early when the integration
/// recognises a terminal external-CDN URL or no further redirect is returned.
Future<String> resolvePlaybackRedirectChain(
  String url, {
  Map<String, String>? requestHeaders,
  String Function(String url)? remapUrl,
  int maxHops = playbackRedirectMaxHops,
}) async {
  final dio = _dio;
  // NOTE: headers are passed per-request via Options below — the Dio instance
  // is a process-wide singleton shared across concurrent resolutions, so
  // mutating `dio.options.headers` here would let one call overwrite another's
  // credentials (X-Emby-Token / CDN headers).

  var current = url;
  var activeHeaders = requestHeaders == null
      ? null
      : Map<String, String>.from(requestHeaders);
  for (var hop = 0; hop < maxHops; hop++) {
    if (remapUrl != null) {
      current = remapUrl(current);
    }
    if (MpFacade.instance.isExternalCdnUrl(current)) return current;

    final next = await _fetchRedirectLocation(dio, current,
        requestHeaders: activeHeaders);
    if (next == null || next == current) return current;
    if (activeHeaders != null && !_isSameOrigin(current, next)) {
      activeHeaders = _stripSensitiveHeaders(activeHeaders);
    }
    current = next;
    if (MpFacade.instance.isExternalCdnUrl(current)) return current;
  }

  return remapUrl != null ? remapUrl(current) : current;
}

bool _isSameOrigin(String a, String b) {
  final ua = Uri.tryParse(a);
  final ub = Uri.tryParse(b);
  if (ua == null || ub == null) return false;
  return ua.scheme.toLowerCase() == ub.scheme.toLowerCase() &&
      ua.host.toLowerCase() == ub.host.toLowerCase() &&
      ua.port == ub.port;
}

Map<String, String> _stripSensitiveHeaders(Map<String, String> headers) {
  const sensitive = {
    'authorization',
    'x-emby-token',
    'x-emby-authorization',
    'x-mediabrowser-token',
    'x-api-key',
    'cookie',
  };
  final out = <String, String>{};
  for (final entry in headers.entries) {
    if (!sensitive.contains(entry.key.toLowerCase())) {
      out[entry.key] = entry.value;
    }
  }
  return out;
}

Future<String?> _fetchRedirectLocation(
  Dio dio,
  String url, {
  Map<String, String>? requestHeaders,
}) async {
  String? locationFrom(Response<dynamic> response) =>
      response.headers.value('location') ?? response.headers.value('Location');

  bool isRedirect(int? code) =>
      code == 301 || code == 302 || code == 303 || code == 307 || code == 308;

  String? pickLocation(Response<dynamic> response) {
    if (!isRedirect(response.statusCode)) return null;
    final loc = locationFrom(response);
    if (loc == null || loc.isEmpty) return null;
    return _absolutize(url, loc);
  }

  String? pickLocationFromError(DioException e) {
    final res = e.response;
    if (res == null) return null;
    return pickLocation(res);
  }

  try {
    final res = await dio.get<ResponseBody>(
      url,
      options: Options(
        followRedirects: false,
        validateStatus: (_) => true,
        responseType: ResponseType.stream,
        headers: requestHeaders,
      ),
    );
    final loc = pickLocation(res);
    // Close the response body without following the redirect to CDN.
    final sub = res.data?.stream.listen(
      (_) {},
      onError: (_) {},
      cancelOnError: true,
    );
    await sub?.cancel();
    if (loc != null) return loc;
  } on DioException catch (e) {
    final loc = pickLocationFromError(e);
    if (loc != null) return loc;
  }

  return null;
}

String? _absolutize(String base, String location) {
  if (location.startsWith('http://') || location.startsWith('https://')) {
    return location;
  }
  try {
    return Uri.parse(base).resolve(location).toString();
  } on FormatException {
    return null;
  }
}
