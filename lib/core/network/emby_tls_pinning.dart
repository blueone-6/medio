import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import '../../services/settings_service.dart';
import '../api/api_exception.dart';

/// Formats raw DER-encoded X.509 certificate bytes into standard colon-separated
/// uppercase SHA-256 fingerprint (matching `openssl x509 -fingerprint -sha256`).
String formatCertSha256Fingerprint(List<int> derBytes) {
  final digest = sha256.convert(derBytes);
  final hex = digest.toString().toUpperCase();
  final buf = StringBuffer();
  for (var i = 0; i < hex.length; i += 2) {
    if (i > 0) buf.write(':');
    buf.write(hex.substring(i, i + 2));
  }
  return buf.toString();
}

/// Normalizes a user- or storage-provided SHA-256 fingerprint for comparison.
String normalizeCertSha256Fingerprint(String? raw) {
  if (raw == null) return '';
  return raw.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
}

bool certFingerprintsMatch(String? a, String? b) {
  final na = normalizeCertSha256Fingerprint(a);
  final nb = normalizeCertSha256Fingerprint(b);
  return na.length == 64 && na == nb;
}

/// Thrown when connecting to an HTTPS Emby server presenting a self-signed or
/// untrusted certificate that has not yet been pinned (or whose fingerprint
/// changed compared to the previously pinned certificate).
class EmbyUntrustedCertException implements NonRetryableException {
  const EmbyUntrustedCertException({
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.mismatch,
    this.pinnedFingerprint,
  });

  final String host;
  final int port;
  final String fingerprint;

  /// True when a DIFFERENT fingerprint was previously pinned for this client.
  final bool mismatch;
  final String? pinnedFingerprint;

  @override
  String toString() => mismatch
      ? '服务器安全证书已变更，请核对指纹后重新确认'
      : '检测到自签证书，请核对指纹后确认信任';
}

/// Process-wide [HttpOverrides] that allows self-signed HTTPS certificates
/// **exclusively** when BOTH conditions hold:
///   1. The target [host] matches one of the user's configured Emby hosts
///      (`embyServerUrl`, `embyServerUrlLan`, or `embyServerUrlWan`).
///   2. The peer certificate's SHA-256 DER digest strictly matches the pinned
///      fingerprint saved in [SettingsService.embyTlsCertSha256].
///
/// All other third-party internet hosts continue to enforce strict system CA
/// certificate validation.
class EmbyPinnedTlsHttpOverrides extends HttpOverrides {
  EmbyPinnedTlsHttpOverrides(this._settings);

  final SettingsService _settings;

  static void install(SettingsService settings) {
    if (kIsWeb) return;
    HttpOverrides.global = EmbyPinnedTlsHttpOverrides(settings);
  }

  static Set<String> configuredHostsFor(SettingsService settings) {
    final hosts = <String>{};
    for (final raw in <String?>[
      settings.embyServerUrl,
      settings.embyServerUrlLan,
      settings.embyServerUrlWan,
    ]) {
      final h = _extractHost(raw);
      if (h != null) hosts.add(h);
    }
    return hosts;
  }

  static String? _extractHost(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final withScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed)
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.tryParse(withScheme);
    final host = uri?.host.trim().toLowerCase() ?? '';
    return host.isEmpty ? null : host;
  }

  @visibleForTesting
  static bool verifyPinnedCertificate({
    required List<int> derBytes,
    required String host,
    required SettingsService settings,
  }) {
    final expectedHex =
        normalizeCertSha256Fingerprint(settings.embyTlsCertSha256);
    if (expectedHex.length != 64) return false;
    final cleanHost = host.trim().toLowerCase();
    if (cleanHost.isEmpty) return false;
    if (!configuredHostsFor(settings).contains(cleanHost)) return false;
    final actualHex = sha256.convert(derBytes).toString().toUpperCase();
    return actualHex == expectedHex;
  }

  /// Connects via TLS solely to inspect the leaf certificate's SHA-256
  /// fingerprint. `badCertificateCallback` unconditionally returns `false`, so
  /// no HTTP request or credentials are ever transmitted during inspection.
  ///
  /// Returns `null` if no peer certificate was presented (e.g. plain HTTP port
  /// or unreachable host).
  static Future<String?> inspectUntrustedCertificate(
    Uri uri, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (kIsWeb || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      return null;
    }
    List<int>? capturedDer;
    HttpClient? client;
    try {
      // Use empty trusted roots and override badCertificateCallback directly so
      // we always observe the peer certificate and abort before sending data.
      client = HttpClient(context: SecurityContext(withTrustedRoots: false))
        ..connectionTimeout = timeout;
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) {
        capturedDer ??= cert.der;
        return false;
      };
      final req = await client.getUrl(uri).timeout(timeout);
      await req.close().timeout(timeout);
    } catch (_) {
      // Expected: handshake aborts because badCertificateCallback returns false.
    } finally {
      client?.close(force: true);
    }
    if (capturedDer == null || capturedDer!.isEmpty) return null;
    return formatCertSha256Fingerprint(capturedDer!);
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback =
        (X509Certificate cert, String host, int port) {
      return verifyPinnedCertificate(
        derBytes: cert.der,
        host: host,
        settings: _settings,
      );
    };
    return client;
  }
}
