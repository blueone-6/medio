import 'dart:io';

import 'package:dio/dio.dart';

import '../../config/app_config.dart';
import '../logging/app_log.dart';
import '../logging/perf.dart';
import 'api_exception.dart';

/// Logs every Dio request through [AppLog] (so it lands in the rotated log
/// file even in release builds) and records a [PerfSpan] for each call —
/// duration ends up in the diagnostics ring buffer.
///
/// `Authorization` / `X-Emby-Token` / `X-Emby-Authorization` are redacted.
class LoggingInterceptor extends Interceptor {
  static const _spanKey = '__perf_span';
  static const _redactedLower = {
    'authorization',
    'x-emby-token',
    'x-emby-authorization',
    'x-device-trust',
    'cookie',
    'x-api-key',
  };

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final span = PerfTracer.start(
      'http.${options.method.toLowerCase()}',
      context: {
        'host': options.uri.host,
        'path': options.uri.path,
      },
    );
    options.extra[_spanKey] = span;

    final headers = <String, dynamic>{};
    options.headers.forEach((key, value) {
      headers[key] = _redactedLower.contains(key.toLowerCase()) ? '***' : value;
    });
    AppLog.instance.d(
      'HTTP',
      '→ ${options.method} ${AppLog.redactUrl(options.uri.toString())}',
      'headers=$headers'
      '${(options.method != 'GET' && options.method != 'DELETE' && options.data != null) ? ' body=${AppLog.redactBody(options.data)}' : ''}',
    );
    handler.next(options);
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    final span = response.requestOptions.extra[_spanKey];
    if (span is PerfSpan) {
      span.end(extraContext: {'status': response.statusCode});
    }
    AppLog.instance.i(
      'HTTP',
      '← ${response.requestOptions.method} ${AppLog.redactUrl(response.requestOptions.uri.toString())} '
      '→ ${response.statusCode}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final span = err.requestOptions.extra[_spanKey];
    if (span is PerfSpan) {
      span.endError(err, err.stackTrace);
    }
    final req = err.requestOptions;
    AppLog.instance.w(
      'HTTP',
      '✗ ${req.method} ${AppLog.redactUrl(req.uri.toString())} '
      '→ ${err.response?.statusCode ?? 'N/A'} ${AppLog.redactText(err.message ?? '')}',
      err.response?.data == null
          ? null
          : AppLog.redactBody(err.response!.data, maxLen: 400),
    );
    handler.next(err);
  }
}

/// Retries idempotent GET and transient network failures (incl. POST PlaybackInfo).
class RetryInterceptor extends Interceptor {
  RetryInterceptor(this._dio, {this.maxRetries = AppConfig.maxNetworkRetries});

  final Dio _dio;
  final int maxRetries;

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final req = err.requestOptions;
    if (!_canRetry(req, err)) {
      handler.next(err);
      return;
    }
    final attempt = (req.extra['retry_attempt'] as int?) ?? 0;
    if (attempt >= maxRetries) {
      handler.next(err);
      return;
    }
    req.extra['retry_attempt'] = attempt + 1;
    final delayMs = 400 * (1 << attempt);
    AppLog.instance.w(
      'HTTP',
      'retry ${req.method} ${AppLog.redactUrl(req.uri.toString())} attempt=${attempt + 1}/$maxRetries '
      'after ${delayMs}ms (${err.message ?? err.type})',
    );
    await Future<void>.delayed(Duration(milliseconds: delayMs));
    try {
      final response = await _dio.fetch(req);
      handler.resolve(response);
    } catch (e) {
      handler.next(e is DioException ? e : err);
    }
  }

  bool _canRetry(RequestOptions req, DioException err) {
    if (_shouldNotRetry(err)) return false;
    if (req.method == 'GET') return true;
    if (req.method == 'POST' || req.method == 'PUT') {
      // Avoid duplicating server-side mutations on receiveTimeout unless the
      // caller explicitly marks the request idempotent (e.g. PlaybackInfo).
      if (err.type == DioExceptionType.receiveTimeout &&
          req.extra['idempotent'] != true) {
        return false;
      }
      return _isTransientNetworkError(err);
    }
    return false;
  }

  bool _isTransientNetworkError(DioException err) => isTransientNetworkError(err);

  bool _shouldNotRetry(DioException err) {
    final code = err.response?.statusCode;
    if (code != null && code >= 400 && code < 500 && code != 408) return true;
    return err.type == DioExceptionType.cancel;
  }
}

/// Short-circuits repeated requests carrying an `X-Emby-Token` that the server
/// just rejected with HTTP 401, preventing concurrent/re-mounted UI widgets
/// from hammering the server with invalid credentials while re-auth is pending.
class Auth401CircuitBreakerInterceptor extends Interceptor {
  Auth401CircuitBreakerInterceptor({
    this.cooldown = const Duration(seconds: 15),
    this.onUnauthorized,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration cooldown;
  final void Function()? onUnauthorized;
  final DateTime Function() _clock;

  String? _rejectedToken;
  DateTime? _rejectedAt;

  /// Clears any active 401 cooldown (e.g. after a fresh login succeeds).
  void reset() {
    _rejectedToken = null;
    _rejectedAt = null;
  }

  bool _isAuthEndpoint(RequestOptions options) {
    final path = options.uri.path.toLowerCase();
    return path.contains('/users/authenticate');
  }

  String? _extractToken(RequestOptions options) {
    for (final entry in options.headers.entries) {
      if (entry.key.toLowerCase() == 'x-emby-token') {
        final v = entry.value?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (_isAuthEndpoint(options)) {
      handler.next(options);
      return;
    }
    final token = _extractToken(options);
    if (token == null) {
      handler.next(options);
      return;
    }
    final rejected = _rejectedToken;
    final rejectedAt = _rejectedAt;
    if (rejected != null && rejectedAt != null) {
      if (token != rejected) {
        // Credentials changed (re-logged in or refreshed) — lift cooldown.
        reset();
      } else if (_clock().difference(rejectedAt) < cooldown) {
        AppLog.instance.w(
          'HTTP',
          'circuit-open 401 skip ${options.method} ${AppLog.redactUrl(options.uri.toString())}',
        );
        final synthetic = Response<Map<String, dynamic>>(
          requestOptions: options,
          statusCode: 401,
          data: const {'Message': '登录已失效，请重新登录'},
        );
        handler.reject(
          DioException.badResponse(
            statusCode: 401,
            requestOptions: options,
            response: synthetic,
          ),
        );
        return;
      } else {
        reset();
      }
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final req = err.requestOptions;
    if (err.response?.statusCode == 401 && !_isAuthEndpoint(req)) {
      final token = _extractToken(req);
      if (token != null) {
        final now = _clock();
        final alreadyTripped = _rejectedToken == token &&
            _rejectedAt != null &&
            now.difference(_rejectedAt!) < cooldown;
        _rejectedToken = token;
        _rejectedAt = now;
        if (!alreadyTripped) {
          onUnauthorized?.call();
        }
      }
    }
    handler.next(err);
  }
}

/// 连接层失败（超时、握手、无法连接等），可尝试切换协议重连。
bool isTransientNetworkError(DioException err) {
  switch (err.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.connectionError:
      return true;
    case DioExceptionType.unknown:
      break;
    default:
      return false;
  }
  final cause = err.error;
  if (cause is HandshakeException || cause is SocketException) return true;
  final msg = '${err.message ?? ''} ${cause ?? ''}'.toLowerCase();
  return msg.contains('handshake') ||
      msg.contains('connection terminated') ||
      msg.contains('connection reset') ||
      msg.contains('broken pipe');
}

Never throwApiException(DioException e) {
  final status = e.response?.statusCode;
  final data = e.response?.data;
  String message = e.message ?? 'Network error';
  if (e.error is HandshakeException ||
      message.toLowerCase().contains('handshake')) {
    message = '与服务器的安全连接失败，请检查网络后重试';
  } else if (e.type == DioExceptionType.connectionTimeout ||
      e.type == DioExceptionType.receiveTimeout ||
      e.type == DioExceptionType.sendTimeout) {
    message = '连接超时，请检查网络后重试';
  } else if (e.type == DioExceptionType.connectionError) {
    message = '无法连接服务器，请检查网络与地址';
  }
  if (data is Map && data['Message'] is String) {
    message = data['Message'] as String;
  } else if (data is String && data.isNotEmpty) {
    message = data;
  }
  throw ApiException(message, statusCode: status, cause: e);
}
