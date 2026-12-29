import 'dart:async';

import 'package:dio/dio.dart';

import '../../services/settings_service.dart';
import '../../utils/emby_server_url.dart';
import '../api/api_client.dart';
import '../logging/app_log.dart';

/// 探测选中的网络线路类型。
enum EndpointRouteKind { lan, wan, unchanged }

extension EndpointRouteKindX on EndpointRouteKind {
  String get label => switch (this) {
        EndpointRouteKind.lan => '局域网直连',
        EndpointRouteKind.wan => '公网地址',
        EndpointRouteKind.unchanged => '保持当前',
      };
}

class EndpointProbeResult {
  const EndpointProbeResult({
    required this.activeUrl,
    required this.kind,
    required this.switched,
    this.latency,
  });

  final String activeUrl;
  final EndpointRouteKind kind;
  final bool switched;
  final Duration? latency;
}

class ServerSwitchSummary {
  const ServerSwitchSummary({this.emby});

  final EndpointProbeResult? emby;

  bool get anySwitched => emby?.switched ?? false;
}

typedef EndpointProbeFn = Future<bool> Function(String url, Duration timeout);

/// 多网络（LAN / 公网）无感切换探测引擎。
///
/// 策略：同时配置了局域网与公网地址时，先以较短超时探测局域网直连，命中则优先走内网；
/// 不可达时快速回退公网地址；若两者均不可达（离线态），保持原地址不清空状态。
abstract final class ServerEndpointSwitcher {
  static const Duration defaultLanTimeout = Duration(milliseconds: 1200);
  static const Duration defaultWanTimeout = Duration(milliseconds: 3500);

  /// 纯探测决策函数（便于单测注入 mock probe）。
  static Future<EndpointProbeResult?> selectEndpoint({
    required String? lanUrl,
    required String? wanUrl,
    required String? currentUrl,
    required EndpointProbeFn probe,
    Duration lanTimeout = defaultLanTimeout,
    Duration wanTimeout = defaultWanTimeout,
  }) async {
    final lan = _cleanUrl(lanUrl);
    final wan = _cleanUrl(wanUrl);
    final cur = _cleanUrl(currentUrl);

    if (lan == null && wan == null) return null;

    if (lan != null && wan == null) {
      return EndpointProbeResult(
        activeUrl: lan,
        kind: EndpointRouteKind.lan,
        switched: cur != lan,
      );
    }
    if (lan == null && wan != null) {
      return EndpointProbeResult(
        activeUrl: wan,
        kind: EndpointRouteKind.wan,
        switched: cur != wan,
      );
    }

    if (lan == wan) {
      return EndpointProbeResult(
        activeUrl: lan!,
        kind: EndpointRouteKind.lan,
        switched: cur != lan,
      );
    }

    final swLan = Stopwatch()..start();
    final lanOk = await _safeProbe(probe, lan!, lanTimeout);
    swLan.stop();
    if (lanOk) {
      return EndpointProbeResult(
        activeUrl: lan,
        kind: EndpointRouteKind.lan,
        switched: cur != lan,
        latency: swLan.elapsed,
      );
    }

    final swWan = Stopwatch()..start();
    final wanOk = await _safeProbe(probe, wan!, wanTimeout);
    swWan.stop();
    if (wanOk) {
      return EndpointProbeResult(
        activeUrl: wan,
        kind: EndpointRouteKind.wan,
        switched: cur != wan,
        latency: swWan.elapsed,
      );
    }

    // 两条链路均离线：维持现状避免误切换
    if (cur != null) {
      return EndpointProbeResult(
        activeUrl: cur,
        kind: EndpointRouteKind.unchanged,
        switched: false,
      );
    }
    return null;
  }

  /// 对 Emby 执行双地址探测，并将命中的活动地址写回 [SettingsService]。
  static Future<ServerSwitchSummary> probeAndApply(
    SettingsService settings, {
    EndpointProbeFn? embyProbe,
  }) async {
    if (!settings.hasDualEmbyEndpoints) {
      return const ServerSwitchSummary();
    }

    final dio = createDio();
    try {
      final embyRes = await selectEndpoint(
        lanUrl: _normalizeEmbyCandidate(settings.embyServerUrlLan),
        wanUrl: _normalizeEmbyCandidate(settings.embyServerUrlWan),
        currentUrl: settings.embyServerUrl,
        probe: embyProbe ?? (u, t) => _probeEmby(dio, u, t),
      );
      if (embyRes != null && embyRes.switched) {
        await settings.setEmbyServerUrl(embyRes.activeUrl);
        AppLog.instance.i(
          'NetSwitch',
          'Emby 切换至 ${embyRes.kind.label}: ${embyRes.activeUrl}',
        );
      }
      return ServerSwitchSummary(emby: embyRes);
    } finally {
      dio.close(force: true);
    }
  }

  static Future<bool> _safeProbe(
    EndpointProbeFn probe,
    String url,
    Duration timeout,
  ) async {
    try {
      return await probe(url, timeout).timeout(
        timeout + const Duration(milliseconds: 250),
        onTimeout: () => false,
      );
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _probeEmby(
    Dio dio,
    String serverUrl,
    Duration timeout,
  ) async {
    final root = embyApiRootForServerUrl(serverUrl);
    if (root.isEmpty) return false;
    try {
      final res = await dio.get<dynamic>(
        '$root/System/Ping',
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      return (res.statusCode ?? 500) < 500;
    } catch (_) {
      return false;
    }
  }

  static String? _normalizeEmbyCandidate(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final candidates = embyServerUrlCandidates(trimmed);
    if (candidates.isEmpty) return trimmed;
    if (candidates.length > 1 && _looksLikeLanHost(trimmed)) {
      return candidates.firstWhere(
        (c) => c.startsWith('http://'),
        orElse: () => candidates.first,
      );
    }
    return candidates.first;
  }

  static bool _looksLikeLanHost(String raw) {
    final lower = raw.toLowerCase();
    return lower.startsWith('192.168.') ||
        lower.startsWith('10.') ||
        lower.startsWith('127.') ||
        lower.startsWith('localhost') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(lower) ||
        lower.contains('.local');
  }

  static String? _cleanUrl(String? raw) {
    final t = raw?.trim() ?? '';
    if (t.isEmpty) return null;
    return t.replaceAll(RegExp(r'/+$'), '');
  }
}
