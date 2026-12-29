/// Exposes an HTTP status code so cross-cutting policies (such as global
/// Riverpod retry guards) can classify 4xx failures without depending on
/// feature-specific exception subclasses.
abstract interface class HttpStatusException implements Exception {
  String get message;
  int? get statusCode;
}

/// Marker interface for exceptions that must NEVER be automatically retried
/// (e.g. untrusted TLS certificates, cancelled flows).
abstract interface class NonRetryableException implements Exception {}

/// Thrown when an API call fails after normalization.
class ApiException implements HttpStatusException {
  ApiException(this.message, {this.statusCode, this.cause});

  @override
  final String message;
  @override
  final int? statusCode;
  final Object? cause;

  @override
  String toString() =>
      'ApiException($statusCode): $message${cause != null ? ' ($cause)' : ''}';
}
