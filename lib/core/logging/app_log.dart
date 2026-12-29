import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../config/app_config.dart';
import 'log_session.dart';
import 'perf.dart';

/// File + console logging with 7-day retention.
///
/// Public API ([d] / [i] / [w] / [e] / [init] / [installGlobalHandlers] /
/// [runZonedLogged]) is intentionally **unchanged** — every existing call
/// site keeps working.
///
/// Output line shape:
/// ```
/// 2026-05-27T01:12:33.456 [INFO] sess=a3f9 Player | open itemId=123 url=...
/// ```
/// When a [trace] is bound via [bindTrace] or via [perfEvent], the prefix
/// also includes `trace=<id>` and PERF lines append `dur=Xms stages=[...]`.
class AppLog {
  AppLog._();

  static final AppLog instance = AppLog._();

  static const _retentionDays = 7;
  static const retentionDays = _retentionDays;
  static const _filePrefix = 'media_client_';
  static const _shareMaxBytes = 8 * 1024 * 1024;
  static const _shareTruncateDays = 3;

  Directory? _logDir;
  IOSink? _sink;
  String? _activeDate;
  bool _initialized = false;

  /// Current trace id bound by [bindTrace]. Stored per-zone via [Zone].
  static const _traceZoneKey = #AppLog.traceId;

  /// Logs directory once [init] has run, otherwise `null`.
  String? get logDirectoryPath => _logDir?.path;

  /// Read-only snapshot for diagnostics screen ("session=… ver=… platform=…").
  String get sessionBanner => LogSession.instance.banner();

  /// Query parameter keys whose values are redacted from all logs to prevent
  /// access tokens from being written to the rotated log files.
  static const sensitiveQueryParams = {
    'api_key',
    'apikey',
    'X-Emby-Token',
    'access_token',
    'token',
    'k',
    'sign',
    'sig',
    'signature',
    'ossaccesskeyid',
    'auth_key',
    'x-oss-security-token',
    'expires',
  };

  static final Set<String> _sensitiveQueryParamsLower =
      sensitiveQueryParams.map((k) => k.toLowerCase()).toSet();

  /// Request body fields whose values are redacted from all logs (e.g. the
  /// `Pw` field of the Emby login payload or cloud cookies).
  static const sensitiveBodyFields = {
    'Pw',
    'Password',
    'password',
    'CurrentPw',
    'NewPw',
    'current_password',
    'new_password',
    'emby_password',
    'bind_emby_password',
    'otp_password',
    'otp',
    'pin',
    'cookie',
    'cookies',
    'token',
    'access_token',
    'refresh_token',
    'device_trust_token',
    'api_key',
    'apikey',
    'app_secret',
    'secret',
    'authorization',
  };

  static final Set<String> _sensitiveBodyFieldsLower =
      sensitiveBodyFields.map((k) => k.toLowerCase()).toSet();

  static final RegExp _sensitiveQueryTextPattern = RegExp(
    r'([?&])(api_key|apikey|x-emby-token|access_token|token|k|sign|sig|signature|ossaccesskeyid|auth_key|x-oss-security-token|expires)=([^&\s)\],}]+)',
    caseSensitive: false,
  );

  static final RegExp _bearerTokenPattern = RegExp(
    r'(Bearer\s+)[A-Za-z0-9._~+/=-]{8,}',
    caseSensitive: false,
  );

  static final RegExp _jwtPattern = RegExp(
    r'\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
  );

  static final RegExp _sensitiveHeaderTextPattern = RegExp(
    r'((?:x-device-trust|x-emby-token|x-api-key|authorization)\s*[:=]\s*)(?:"[^"]*"|[^\s,}\]]+)',
    caseSensitive: false,
  );

  static final RegExp _cloudCookiePattern = RegExp(
    r'''(\b(?:UID|CID|SEID|KID|__pus|__puus)=)([^;\s"'\],}]+)''',
  );

  static final RegExp _ipv4Pattern = RegExp(
    r'\b(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b',
  );

  /// Returns [url] with any sensitive query parameter values replaced by
  /// `***`. Falls back to regex redaction if URI parsing fails.
  static String redactUrl(String url) {
    if (!url.contains('=')) return url;
    try {
      final uri = Uri.parse(url);
      if (uri.queryParameters.isEmpty) return url;
      var changed = false;
      final redacted = <String, List<String>>{};
      for (final key in uri.queryParametersAll.keys) {
        final values = uri.queryParametersAll[key]!;
        if (_sensitiveQueryParamsLower.contains(key.toLowerCase())) {
          redacted[key] = const ['***'];
          changed = true;
        } else {
          redacted[key] = values;
        }
      }
      if (!changed) return url;
      return uri.replace(queryParameters: redacted).toString();
    } catch (_) {
      return redactText(url);
    }
  }

  /// Redacts sensitive query parameter tokens, Bearer/JWT tokens, sensitive
  /// headers, and cloud cookies embedded inside arbitrary log or exception
  /// strings (e.g. `DioException.toString()`).
  static String redactText(String text) {
    if (text.isEmpty) return text;
    var out = text;
    if (out.contains('=')) {
      out = out.replaceAllMapped(
        _sensitiveQueryTextPattern,
        (m) => '${m.group(1)}${m.group(2)}=***',
      );
      out = out.replaceAllMapped(
        _cloudCookiePattern,
        (m) => '${m.group(1)}***',
      );
    }
    if (out.contains(':') || out.contains('=')) {
      out = out.replaceAllMapped(
        _sensitiveHeaderTextPattern,
        (m) => '${m.group(1)}***',
      );
    }
    if (out.contains('Bearer') || out.contains('bearer')) {
      out = out.replaceAllMapped(
        _bearerTokenPattern,
        (m) => '${m.group(1)}***',
      );
    }
    if (out.contains('eyJ')) {
      out = out.replaceAll(_jwtPattern, '***JWT***');
    }
    return out;
  }

  static bool _isPublicIpv4(int a, int b, int c, int d) {
    if (a > 255 || b > 255 || c > 255 || d > 255) return false;
    if (a == 0 || a == 10 || a == 127) return false;
    if (a == 100 && b >= 64 && b <= 127) return false; // CGNAT / Tailscale
    if (a == 169 && b == 254) return false; // Link-local
    if (a == 172 && b >= 16 && b <= 31) return false; // RFC1918
    if (a == 192 && b == 168) return false; // RFC1918
    if (a == 192 && b == 0 && c == 2) return false; // TEST-NET-1
    if (a == 198 && b == 51 && c == 100) return false; // TEST-NET-2
    if (a == 203 && b == 0 && c == 113) return false; // TEST-NET-3
    if (a >= 224) return false; // Multicast / reserved
    return true;
  }

  /// Sanitizes diagnostic bundles before external sharing: runs [redactText]
  /// and replaces public IPv4 server addresses with `<PUBLIC_IP>`.
  static String redactForExport(String text) {
    final redacted = redactText(text);
    return redacted.replaceAllMapped(_ipv4Pattern, (m) {
      final a = int.tryParse(m.group(1)!) ?? 999;
      final b = int.tryParse(m.group(2)!) ?? 999;
      final c = int.tryParse(m.group(3)!) ?? 999;
      final d = int.tryParse(m.group(4)!) ?? 999;
      return _isPublicIpv4(a, b, c, d) ? '<PUBLIC_IP>' : m.group(0)!;
    });
  }

  static dynamic _redactValue(dynamic value, {int depth = 0}) {
    if (depth > 6 || value == null) return value;
    if (value is Map) {
      final copy = <dynamic, dynamic>{};
      value.forEach((k, v) {
        final keyStr = k.toString();
        if (_sensitiveBodyFieldsLower.contains(keyStr.toLowerCase())) {
          copy[k] = '***';
        } else {
          copy[k] = _redactValue(v, depth: depth + 1);
        }
      });
      return copy;
    }
    if (value is List) {
      return value.map((e) => _redactValue(e, depth: depth + 1)).toList();
    }
    if (value is String) {
      return redactText(value);
    }
    return value;
  }

  /// Returns a truncated string representation of [body] with sensitive
  /// fields (e.g. `Pw`, `otp_password`, `token`) masked as `***`.
  static String redactBody(dynamic body, {int maxLen = 800}) {
    final s = redactText(_redactValue(body).toString());
    if (s.length <= maxLen) return s;
    return '${s.substring(0, maxLen)}… (${s.length} chars)';
  }

  /// Lists on-disk log files under [logDirectoryPath], oldest first.
  Future<List<File>> listLogFiles() async {
    if (kIsWeb) return [];
    final dir = _logDir;
    if (dir == null || !await dir.exists()) return [];

    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.startsWith(_filePrefix) &&
          !name.startsWith('media_client_crash_') &&
          name.endsWith('.log')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  /// Merges [perfReport] and log files into a single temp `.txt` for sharing.
  ///
  /// [maxDays]: `null` = all retained files (up to 7 days); `1` = today only.
  /// Flushes the active log sink first. When [maxDays] is null and the bundle
  /// exceeds [_shareMaxBytes], only the most recent [_shareTruncateDays] files
  /// are included.
  Future<File> buildShareBundle({
    required String perfReport,
    int? maxDays,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('Log export is not available on web');
    }

    await _writeChain;

    final allFiles = await listLogFiles();
    final generatedAt = DateTime.now();
    final logRangeLabel = maxDays == 1
        ? 'last_1_day'
        : 'all (up to $_retentionDays days retention)';
    final logFiles = maxDays == null
        ? allFiles
        : _filterLogFilesByMaxDays(allFiles, maxDays, generatedAt);

    final header = StringBuffer()
      ..writeln('===== Media Client diagnostic export =====')
      ..writeln('NOTE: 可能含有播放 URL，请勿公开分享。')
      ..writeln('generated_at = ${generatedAt.toIso8601String()}')
      ..writeln('log_range = $logRangeLabel')
      ..writeln()
      ..writeln(perfReport)
      ..writeln()
      ..writeln('===== Log files =====')
      ..writeln();

    Future<int> estimateBytes(List<File> files) async {
      var total = header.length;
      for (final f in files) {
        total += await f.length() + 80;
      }
      return total;
    }

    var selectedFiles = logFiles;
    var truncated = false;
    if (maxDays == null &&
        selectedFiles.isNotEmpty &&
        await estimateBytes(selectedFiles) > _shareMaxBytes &&
        selectedFiles.length > _shareTruncateDays) {
      selectedFiles = selectedFiles.sublist(selectedFiles.length - _shareTruncateDays);
      truncated = true;
    }

    final body = StringBuffer();
    if (truncated) {
      body.writeln(
        '(Log section truncated to last $_shareTruncateDays days due to size limit)',
      );
      body.writeln();
    }
    if (selectedFiles.isEmpty) {
      body.writeln('(no log files on disk for selected range)');
    } else {
      for (final f in selectedFiles) {
        body.writeln('----- ${f.uri.pathSegments.last} -----');
        final content = await f.readAsString();
        body.write(content);
        if (content.isNotEmpty && !content.endsWith('\n')) body.writeln();
        body.writeln();
      }
    }

    final tempDir = await getTemporaryDirectory();
    final stamp = _shareTimestamp(generatedAt);
    final out = File(
      '${tempDir.path}${Platform.pathSeparator}media_client_diag_$stamp.txt',
    );
    await out.writeAsString(redactForExport('$header$body'));
    return out;
  }

  static List<File> _filterLogFilesByMaxDays(
    List<File> files,
    int maxDays,
    DateTime now,
  ) {
    if (maxDays <= 0) return files;
    final today = DateTime(now.year, now.month, now.day);
    final cutoff = today.subtract(Duration(days: maxDays - 1));
    return files.where((f) {
      final parsed = _parseLogFileDate(f);
      if (parsed == null) return false;
      final day = DateTime(parsed.year, parsed.month, parsed.day);
      return !day.isBefore(cutoff);
    }).toList();
  }

  static DateTime? _parseLogFileDate(File file) {
    final name = file.uri.pathSegments.last;
    if (!name.startsWith(_filePrefix) || !name.endsWith('.log')) return null;
    final datePart = name.substring(_filePrefix.length, name.length - 4);
    return DateTime.tryParse(datePart);
  }

  static String _shareTimestamp(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}${two(dt.month)}${two(dt.day)}_${two(dt.hour)}'
        '${two(dt.minute)}${two(dt.second)}';
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    if (kIsWeb) return;

    try {
      final support = await getApplicationSupportDirectory();
      _logDir = Directory('${support.path}${Platform.pathSeparator}${AppConfig.logDirectoryName}');
      await _logDir!.create(recursive: true);
      await _purgeExpired();
      await _rotateIfNeeded();
      // Banner first — guarantees every log file starts with diagnostics.
      _writeRaw(
        '===== APP START ${DateTime.now().toIso8601String()} '
        '${LogSession.instance.banner()} =====',
      );
      i('AppLog', 'Logging initialized at ${_logDir!.path}');
    } catch (e, st) {
      _logDir = null;
      debugPrint('AppLog init failed, continuing with console-only logging: $e\n$st');
    }
  }

  /// Clears ALL log files from disk and resets the write sink.
  ///
  /// Useful for diagnostic workflows: clear → reproduce → export, so the
  /// exported bundle only contains entries from the latest repro session
  /// (no stale entries from earlier attempts to wade through).
  Future<void> clearAll() async {
    if (kIsWeb) return;
    final dir = _logDir;
    if (dir == null) return;
    final op = _writeChain.then((_) async {
      try {
        // Flush + close current sink so the OS releases the file handle
        // before we delete the underlying file.
        await _sink?.flush();
        await _sink?.close();
      } catch (_) {}
      _sink = null;
      _activeDate = null;
      try {
        await for (final entity in dir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      } catch (_) {}
      // Re-open sink for the current day so subsequent writes succeed.
      await _rotateIfNeeded();
    });
    _writeChain = op;
    await op;
    _writeRaw(
      '===== LOGS CLEARED ${DateTime.now().toIso8601String()} =====',
    );
    i('AppLog', 'All log files cleared by user request');
  }

  void d(String tag, String message, [Object? detail]) =>
      _write('DEBUG', tag, message, detail);

  void i(String tag, String message, [Object? detail]) =>
      _write('INFO', tag, message, detail);

  void w(String tag, String message, [Object? detail]) =>
      _write('WARN', tag, message, detail);

  void e(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final buf = StringBuffer(redactText(message));
    if (error != null) buf.write(' | error=${redactText(error.toString())}');
    if (stackTrace != null) buf.write('\n$stackTrace');
    _write('ERROR', tag, buf.toString(), null);
  }

  /// Emit a PERF line for a completed [PerfRecord]. Called by [PerfTracer].
  void perfEvent(PerfRecord r) {
    final ctx = PerfFormat.contextInline(r.context);
    final stages = PerfFormat.stagesInline(r.stages);
    final status = r.success ? 'ok' : 'err';
    final extras = [
      'dur=${r.durationMs}ms',
      'status=$status',
      if (stages.isNotEmpty) stages,
      if (ctx.isNotEmpty) ctx,
      if (r.errorMessage != null) 'err=${_escape(r.errorMessage!)}',
    ].join(' ');
    _writeWithTrace(
      level: 'PERF',
      tag: 'Perf',
      message: r.name,
      detail: extras,
      traceId: r.traceId,
    );
  }

  /// Runs [body] with [traceId] bound, so every log inside the call appends
  /// `trace=<id>` automatically. Used by API interceptor and player bootstrap.
  static Future<T> bindTrace<T>(String traceId, Future<T> Function() body) {
    return runZoned(body, zoneValues: {_traceZoneKey: traceId});
  }

  /// Current trace id (set via [bindTrace]), or `null` if none.
  static String? get currentTraceId => Zone.current[_traceZoneKey] as String?;

  /// Installs Flutter / platform / zone error handlers. Call once from [main].
  static void installGlobalHandlers() {
    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      instance.e(
        'FlutterError',
        details.exceptionAsString(),
        error: details.exception,
        stackTrace: details.stack,
      );
      prevFlutter?.call(details);
    };

    final prevPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      instance.e(
        'PlatformDispatcher',
        error.toString(),
        error: error,
        stackTrace: stack,
      );
      return prevPlatform?.call(error, stack) ?? false;
    };
  }

  /// Runs [body] in a guarded zone. All Flutter binding init and [runApp] must
  /// happen inside this zone (same zone as [WidgetsFlutterBinding.ensureInitialized]).
  static Future<void> runZonedLogged(Future<void> Function() body) async {
    await runZonedGuarded(
      body,
      (error, stack) {
        instance.e(
          'Zone',
          'Uncaught async error',
          error: error,
          stackTrace: stack,
        );
      },
    );
  }

  Future<void> _purgeExpired() async {
    final dir = _logDir;
    if (dir == null || !await dir.exists()) return;

    final cutoff = DateTime.now().subtract(const Duration(days: _retentionDays));
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.startsWith(_filePrefix) || !name.endsWith('.log')) continue;
      final datePart = name.substring(_filePrefix.length, name.length - 4);
      final parsed = DateTime.tryParse(datePart);
      if (parsed != null && parsed.isBefore(cutoff)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _rotateIfNeeded() async {
    final dir = _logDir;
    if (dir == null) return;

    final today = _dateKey(DateTime.now());
    if (_activeDate == today && _sink != null) return;

    await _sink?.flush();
    await _sink?.close();
    _sink = null;

    final file = File('${dir.path}${Platform.pathSeparator}$_filePrefix$today.log');
    _sink = file.openWrite(mode: FileMode.append);
    _activeDate = today;
  }

  void _write(String level, String tag, String message, Object? detail) {
    _writeWithTrace(
      level: level,
      tag: tag,
      message: message,
      detail: detail?.toString(),
      traceId: currentTraceId,
    );
  }

  void _writeWithTrace({
    required String level,
    required String tag,
    required String message,
    String? detail,
    String? traceId,
  }) {
    final sess = LogSession.instance.sessionId;
    final tracePart = traceId == null ? '' : ' trace=$traceId';
    final safeMessage = redactText(message);
    final safeDetail = detail == null ? null : redactText(detail);
    final body = safeDetail == null || safeDetail.isEmpty
        ? '$tag | $safeMessage'
        : '$tag | $safeMessage | $safeDetail';
    final line = '[$level] sess=$sess$tracePart $body';
    _writeRaw(line);
  }

  /// Serialises file writes.
  ///
  /// `_writeRaw` used to spawn an independent async task per line; under a
  /// burst (the relay logs a throughput line every 32 MB, hundreds per second
  /// on a cached file) those interleaved on one [IOSink] and lines were lost —
  /// which is how a `PlaybackPrewarm | hit` line could vanish and make the
  /// prewarm look broken.
  Future<void> _writeChain = Future<void>.value();

  void _writeRaw(String line) {
    final stamped = '${DateTime.now().toIso8601String()} $line';
    if (kDebugMode) debugPrint(stamped);

    if (kIsWeb || _logDir == null) return;

    _writeChain = _writeChain.then((_) async {
      try {
        await _rotateIfNeeded();
        _sink?.writeln(stamped);
        await _sink?.flush();
      } catch (_) {}
    });
  }

  static String _escape(String s) {
    // Keep PERF lines greppable: collapse newlines and pipes inside error text.
    return s.replaceAll('\n', ' ').replaceAll('|', '/');
  }

  static String _dateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
