// Live playback *latency* probe against a real Emby/go-emby2openlist server.
//
// Measures the part of "tap -> first frame" that happens before the player is
// even involved: PlaybackInfo, item metadata, the strm 307 chain, and the CDN's
// first-byte / block timing. Prints a table that can be pasted into the
// playback-performance notes; skipped unless the same env vars as
// `live_emby_playback_test.dart` are set:
//
//   $env:EMBY_LIVE_SERVER='https://media.example.top'
//   $env:EMBY_LIVE_API_KEY='...'          # or EMBY_LIVE_USER/PASS
//   $env:EMBY_LIVE_USER_ID='...'
//   $env:EMBY_LIVE_ITEM='190'             # optional: pin an item
//   flutter test test/live_emby_latency_test.dart
//
// Read-only: it never reports playback progress, so it does not touch resume
// state.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _chromeUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
const _p115Referer = 'https://115.com/';

String? _server;
String? _apiKey;
String? _token;
String? _userId;
late HttpClient _client;
late HttpClient _cdnClient;

bool _skip() => Platform.environment['EMBY_LIVE_SERVER'] == null;

Uri _u(String path) => Uri.parse('$_server$path');

Map<String, String> _authHeaders({String? contentType}) => {
      if (_token != null) 'X-Emby-Token': _token!,
      if (_token == null && _apiKey != null) 'X-Emby-Token': _apiKey!,
      if (contentType != null) 'Content-Type': contentType,
    };

/// One HTTP round trip with timing.
class _Probe {
  _Probe(this.label, this.status, this.ttfbMs, this.totalMs, this.bytes);
  final String label;
  final int status;
  final int ttfbMs;
  final int totalMs;
  final int bytes;

  @override
  String toString() =>
      '${label.padRight(38)} status=$status ttfb=${ttfbMs}ms '
      'total=${totalMs}ms bytes=$bytes';
}

Future<_Probe> _get(String label, String url,
    {Map<String, String>? headers, int? maxBytes}) async {
  final sw = Stopwatch()..start();
  final req = await _cdnClient.getUrl(Uri.parse(url));
  req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  headers?.forEach(req.headers.set);
  final res = await req.close();
  final ttfb = sw.elapsedMilliseconds;
  var bytes = 0;
  await for (final chunk in res) {
    bytes += chunk.length;
    if (maxBytes != null && bytes >= maxBytes) break;
  }
  sw.stop();
  return _Probe(label, res.statusCode, ttfb, sw.elapsedMilliseconds, bytes);
}

Future<Map<String, dynamic>> _postJson(
    String path, Map<String, dynamic> body) async {
  final req = await _client.postUrl(_u(path));
  _authHeaders(contentType: 'application/json').forEach(req.headers.set);
  req.headers.set(
    'X-Emby-Authorization',
    'MediaBrowser Client="medio-latency-probe", Device="CI", '
        'DeviceId="latency-probe-0001", Version="1.0.0"',
  );
  req.write(jsonEncode(body));
  final res = await req.close();
  final text = await res.transform(utf8.decoder).join();
  if (res.statusCode != 200) {
    throw StateError('POST $path -> ${res.statusCode}: $text');
  }
  return jsonDecode(text) as Map<String, dynamic>;
}

Map<String, dynamic> _firstSource(Map<String, dynamic> playbackInfo) {
  final sources = playbackInfo['MediaSources'] as List<dynamic>? ?? const [];
  if (sources.isEmpty) throw StateError('PlaybackInfo has no MediaSources');
  return sources.first as Map<String, dynamic>;
}

void main() {
  if (_skip()) {
    test('live latency probe (skipped: EMBY_LIVE_SERVER not set)', () {});
    return;
  }

  setUpAll(() async {
    _server = Platform.environment['EMBY_LIVE_SERVER'];
    _apiKey = Platform.environment['EMBY_LIVE_API_KEY'];
    final user = Platform.environment['EMBY_LIVE_USER'];
    final pass = Platform.environment['EMBY_LIVE_PASS'];
    _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _cdnClient = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 15);

    _userId = Platform.environment['EMBY_LIVE_USER_ID'];
    if (_apiKey != null) {
      _token = _apiKey;
      return;
    }
    if (user == null || pass == null) {
      throw StateError(
          'set EMBY_LIVE_API_KEY (plus EMBY_LIVE_USER_ID) or EMBY_LIVE_USER/PASS');
    }
    final req = await _client.postUrl(_u('/emby/Users/AuthenticateByName'));
    req.headers.set('Content-Type', 'application/json');
    req.headers.set(
      'X-Emby-Authorization',
      'MediaBrowser Client="medio-latency-probe", Device="CI", '
          'DeviceId="latency-probe-0001", Version="1.0.0"',
    );
    req.write(jsonEncode({'Username': user, 'Pw': pass}));
    final res = await req.close();
    final body =
        jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    _token = body['AccessToken'] as String?;
    _userId ??= (body['User'] as Map<String, dynamic>?)?['Id'] as String?;
  });

  tearDownAll(() {
    _client.close(force: true);
    _cdnClient.close(force: true);
  });

  test('startup latency breakdown', () async {
    // -- Which item --
    var itemId = Platform.environment['EMBY_LIVE_ITEM'];
    if (itemId == null) {
      final req = await _client.getUrl(_u(
        '/emby/Users/$_userId/Items?Recursive=true&Limit=50'
        '&IncludeItemTypes=Movie,Episode&Fields=MediaSources,Path',
      ));
      _authHeaders().forEach(req.headers.set);
      final res = await req.close();
      final json = jsonDecode(await res.transform(utf8.decoder).join())
          as Map<String, dynamic>;
      final items = (json['Items'] as List<dynamic>? ?? const []);
      final withSource = items.cast<Map<String, dynamic>>().firstWhere(
          (i) => (i['MediaSources'] as List<dynamic>?)?.isNotEmpty ?? false,
          orElse: () => throw StateError('no playable item found'));
      itemId = withSource['Id'] as String;
    }

    final lines = <_Probe>[];
    final swTotal = Stopwatch()..start();

    // -- PlaybackInfo (cold: triggers server-side strm probing) --
    final piSw = Stopwatch()..start();
    final pi1 = await _postJson(
      '/emby/Items/$itemId/PlaybackInfo?UserId=$_userId',
      {'UserId': _userId, 'StartTimeTicks': 0},
    );
    piSw.stop();
    lines.add(_Probe('PlaybackInfo #1 (cold)', 200, piSw.elapsedMilliseconds,
        piSw.elapsedMilliseconds, 0));

    final source = _firstSource(pi1);
    final path = source['Path'] as String? ?? '';
    final size = (source['Size'] as num?)?.toInt() ?? 0;
    final strm = !path.startsWith('http') ||
        path.contains('redirect_url') ||
        source['IsRemote'] == true;

    // -- Item metadata (same query the player issues in parallel) --
    final metaSw = Stopwatch()..start();
    final metaReq = await _client.getUrl(_u(
      '/emby/Users/$_userId/Items/$itemId'
      '?Fields=RunTimeTicks,SeriesId,SeasonId,MediaSources,MediaStreams,UserData',
    ));
    _authHeaders().forEach(metaReq.headers.set);
    final metaRes = await metaReq.close();
    await metaRes.drain<void>();
    metaSw.stop();
    lines.add(_Probe('item metadata', metaRes.statusCode,
        metaSw.elapsedMilliseconds, metaSw.elapsedMilliseconds, 0));

    // -- PlaybackInfo (warm: same server-side cache) --
    final pi2Sw = Stopwatch()..start();
    await _postJson(
      '/emby/Items/$itemId/PlaybackInfo?UserId=$_userId',
      {'UserId': _userId, 'StartTimeTicks': 0},
    );
    pi2Sw.stop();
    lines.add(_Probe('PlaybackInfo #2 (warm)', 200, pi2Sw.elapsedMilliseconds,
        pi2Sw.elapsedMilliseconds, 0));

    // -- strm 307 chain (the player resolves this before opening) --
    String? cdnUrl;
    if (strm) {
      var url = '$_server/emby/Videos/$itemId/stream?static=true'
          '${_apiKey != null ? '&api_key=$_apiKey' : ''}';
      for (var hop = 1; hop <= 4; hop++) {
        final hopSw = Stopwatch()..start();
        final req = await _client.getUrl(Uri.parse(url));
        req.followRedirects = false;
        _authHeaders().forEach(req.headers.set);
        req.headers.set('User-Agent', _chromeUa);
        req.headers.set('Range', 'bytes=0-0');
        final res = await req.close();
        hopSw.stop();
        lines.add(_Probe('strm redirect hop $hop', res.statusCode,
            hopSw.elapsedMilliseconds, hopSw.elapsedMilliseconds, 0));
        await res.drain<void>();
        final location = res.headers.value(HttpHeaders.locationHeader);
        if (location == null) break;
        url = Uri.parse(url).resolve(location).toString();
        cdnUrl = url;
      }
    }

    // -- CDN first byte + 4 MiB block (the transport's fetch granularity) --
    if (cdnUrl != null && cdnUrl.contains('115cdn')) {
      final cdnHeaders = {
        'User-Agent': _chromeUa,
        'Referer': _p115Referer,
        'Origin': _p115Referer,
      };
      lines.add(await _get('CDN 4 MiB @0', cdnUrl,
          headers: {...cdnHeaders, 'Range': 'bytes=0-4194303'}));
      final mid = (size ~/ 2) - ((size ~/ 2) % 4194304);
      lines.add(await _get('CDN 4 MiB @50%', cdnUrl,
          headers: {...cdnHeaders, 'Range': 'bytes=$mid-${mid + 4194303}'}));
    }

    swTotal.stop();

    // -- Report --
    final buf = StringBuffer()
      ..writeln('===== live playback latency probe =====')
      ..writeln('server=$_server item=$itemId strm=$strm '
          'size=${(size / 1048576).toStringAsFixed(1)}MiB '
          'bitrate=${source['Bitrate']}')
      ..writeln('path=${path.length > 200 ? path.substring(0, 200) : path}');
    for (final l in lines) {
      buf.writeln('  $l');
    }
    buf.writeln(
        '  sum of sequential Emby round trips = ${swTotal.elapsedMilliseconds}ms '
        '(the player can overlap only PlaybackInfo + item metadata)');
    // ignore: avoid_print
    print(buf.toString());
  }, timeout: const Timeout(Duration(minutes: 3)));
}
