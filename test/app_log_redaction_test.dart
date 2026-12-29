import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/logging/app_log.dart';

void main() {
  group('AppLog redaction', () {
    test('redacts sensitive query parameters case-insensitively', () {
      final redacted = AppLog.redactUrl(
        'https://media.example.com/api/v1/stream?token=secret123&Api_Key=emby456&id=42',
      );
      expect(redacted, isNot(contains('secret123')));
      expect(redacted, isNot(contains('emby456')));
      final uri = Uri.parse(redacted);
      expect(uri.queryParameters['token'], '***');
      expect(uri.queryParameters['Api_Key'], '***');
      expect(uri.queryParameters['id'], '42');
    });

    test('redacts nested body maps, lists, and otp_password', () {
      final out = AppLog.redactBody({
        'username': 'alice',
        'otp_password': '123456',
        'nested': {
          'ApiKey': 'secret-key',
          'items': [
            {'Token': 'tok-1', 'title': 'Dune'},
          ],
        },
      });
      expect(out, isNot(contains('123456')));
      expect(out, isNot(contains('secret-key')));
      expect(out, isNot(contains('tok-1')));
      expect(out, contains('alice'));
      expect(out, contains('Dune'));
    });

    test('redactText sanitizes embedded URLs inside free-form messages', () {
      final out = AppLog.redactText(
        'Failed loading https://emby.example.com/emby/Items/1?api_key=mysecret&foo=1 (500)',
      );
      expect(out, isNot(contains('mysecret')));
      expect(out, contains('foo=1'));
      expect(out, contains('(500)'));
    });

    test('redactText sanitizes Bearer tokens, JWTs, headers, and cloud cookies', () {
      const fakeJwt =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyLTEyMyJ9.signaturePart123456';
      final out = AppLog.redactText(
        'Authorization: Bearer $fakeJwt | X-Device-Trust: dev_secret_999 | '
        'X-API-Key=tok_abc | UID=12345_A1_999; CID=abcdef1234567890; __pus=quark_sec',
      );
      expect(out, isNot(contains('signaturePart123456')));
      expect(out, isNot(contains('dev_secret_999')));
      expect(out, isNot(contains('tok_abc')));
      expect(out, isNot(contains('12345_A1_999')));
      expect(out, isNot(contains('abcdef1234567890')));
      expect(out, isNot(contains('quark_sec')));
    });

    test('redactForExport masks public IPv4 while keeping private and RFC5737 IPs', () {
      final out = AppLog.redactForExport(
        'WAN=https://198.18.0.5:8096 LAN=https://192.168.1.10:8096 '
        'PUB=https://8.8.4.4:8096 DOC=https://203.0.113.10:8096 LOOP=127.0.0.1',
      );
      expect(out, contains('192.168.1.10'));
      expect(out, contains('203.0.113.10'));
      expect(out, contains('127.0.0.1'));
      expect(out, isNot(contains('8.8.4.4')));
      expect(out, contains('<PUBLIC_IP>'));
    });
  });
}
