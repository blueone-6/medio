import 'package:dio/dio.dart';

import 'api_exception.dart';

/// Maximum automatic retries performed at the Riverpod provider layer for
/// transient failures (Dio's [RetryInterceptor] already handles low-level GET
/// retries, so keeping this small prevents request amplification).
const int maxProviderRetries = 2;

/// Returns `true` when [error] represents a deterministic / client / auth
/// failure that must NEVER be retried automatically (e.g. HTTP 401/403/404/429,
/// unconfigured server, cancelled request, untrusted certificate).
bool isNonRetryableProviderError(Object error) {
  if (error is Error) return true;
  if (error is NonRetryableException) return true;

  if (error is HttpStatusException) {
    final code = error.statusCode;
    if (code != null && code >= 400 && code < 500 && code != 408) {
      return true;
    }
    if (error is ApiException) {
      if (_isConfigurationOrAuthMessage(error.message)) return true;
      final cause = error.cause;
      if (cause != null && !identical(cause, error)) {
        return isNonRetryableProviderError(cause);
      }
    }
    return false;
  }

  if (error is DioException) {
    if (error.type == DioExceptionType.cancel ||
        error.type == DioExceptionType.badCertificate) {
      return true;
    }
    final code = error.response?.statusCode;
    if (code != null && code >= 400 && code < 500 && code != 408) {
      return true;
    }
    return false;
  }

  return false;
}

/// Global Riverpod 3.x `ProviderScope(retry: ...)` policy.
///
/// Riverpod 3's default retry handler retries *every* `Exception` up to 10
/// times with exponential backoff (starting at 200ms). When an Emby / Family
/// Hub token expires, concurrent home providers would otherwise blast 12+
/// 401 requests in seconds and trip server-side fail2ban.
Duration? appProviderRetry(int retryCount, Object error) {
  if (isNonRetryableProviderError(error)) return null;
  if (retryCount >= maxProviderRetries) return null;
  return retryCount == 0
      ? const Duration(milliseconds: 500)
      : const Duration(milliseconds: 1500);
}

bool _isConfigurationOrAuthMessage(String message) {
  final lower = message.trim().toLowerCase();
  return lower == 'not logged in' ||
      lower.contains('not configured') ||
      lower.contains('未配置') ||
      lower.contains('未登录');
}
