/// Result of exchanging MoviePilot username/password for an access token.
///
/// Kept in the shared layer so both the facade and the full-build service can
/// use it without pulling MoviePilot implementation code into community builds.
class MpLoginResult {
  const MpLoginResult({
    this.token,
    this.userName,
    this.error,
    this.requiresOtp = false,
  });

  /// JWT access token; `null` when login failed.
  final String? token;

  /// Server-reported user name (falls back to the entered name).
  final String? userName;

  /// User-facing failure copy; `null` on success.
  final String? error;

  /// True when MoviePilot reports that a second factor is required.
  final bool requiresOtp;

  bool get ok => token != null && token!.isNotEmpty;
}
