import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/api/provider_retry.dart';
import 'package:media_client/core/network/emby_tls_pinning.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:media_client/utils/user_facing_error.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('EmbyPinnedTlsHttpOverrides', () {
    late SettingsService settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();
      settings = SettingsService(storage);
    });

    test('accepts self-signed cert only for configured Emby host with matching SHA-256', () async {
      final der = <int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
      final fp = formatCertSha256Fingerprint(der);

      await settings.setEmbyServerUrl('https://203.0.113.10:8095');
      await settings.setEmbyServerUrlLan('https://192.168.1.10:8095');
      await settings.setEmbyTlsCertSha256(fp);

      expect(
        EmbyPinnedTlsHttpOverrides.verifyPinnedCertificate(
          derBytes: der,
          host: '203.0.113.10',
          settings: settings,
        ),
        isTrue,
      );
      expect(
        EmbyPinnedTlsHttpOverrides.verifyPinnedCertificate(
          derBytes: der,
          host: '192.168.1.10',
          settings: settings,
        ),
        isTrue,
      );

      // Unconfigured third-party host MUST be rejected even with the same cert.
      expect(
        EmbyPinnedTlsHttpOverrides.verifyPinnedCertificate(
          derBytes: der,
          host: 'evil.example.com',
          settings: settings,
        ),
        isFalse,
      );

      // Different cert on configured host MUST be rejected.
      expect(
        EmbyPinnedTlsHttpOverrides.verifyPinnedCertificate(
          derBytes: <int>[9, 9, 9, 9],
          host: '203.0.113.10',
          settings: settings,
        ),
        isFalse,
      );
    });

    test('rejects when no fingerprint is pinned or fingerprint is malformed', () async {
      final der = <int>[10, 20, 30];
      await settings.setEmbyServerUrl('https://203.0.113.10:8095');

      expect(
        EmbyPinnedTlsHttpOverrides.verifyPinnedCertificate(
          derBytes: der,
          host: '203.0.113.10',
          settings: settings,
        ),
        isFalse,
      );

      await settings.setEmbyTlsCertSha256('NOT-A-VALID-SHA256');
      expect(
        EmbyPinnedTlsHttpOverrides.verifyPinnedCertificate(
          derBytes: der,
          host: '203.0.113.10',
          settings: settings,
        ),
        isFalse,
      );
    });

    test('fingerprint formatting and normalization handle colons and case', () {
      final der = <int>[0xAB, 0xCD, 0xEF];
      final formatted = formatCertSha256Fingerprint(der);
      expect(formatted.split(':'), hasLength(32));
      expect(
        certFingerprintsMatch(
          formatted,
          formatted.replaceAll(':', '').toLowerCase(),
        ),
        isTrue,
      );
      expect(certFingerprintsMatch(formatted, 'short'), isFalse);
    });

    test('EmbyUntrustedCertException is non-retryable and maps to friendly copy', () {
      const firstTime = EmbyUntrustedCertException(
        host: '203.0.113.10',
        port: 8095,
        fingerprint: 'AA:BB:CC',
        mismatch: false,
      );
      expect(appProviderRetry(0, firstTime), isNull);

      final info = userFacingErrorInfo(firstTime);
      expect(info.kind, UserFacingErrorKind.network);
      expect(info.message, contains('自签证书'));
      expect(info.hint, contains('指纹'));

      const mismatch = EmbyUntrustedCertException(
        host: '203.0.113.10',
        port: 8095,
        fingerprint: 'DD:EE:FF',
        mismatch: true,
        pinnedFingerprint: 'AA:BB:CC',
      );
      expect(userFacingMessage(mismatch), contains('证书已变更'));
    });
  });
}
