import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/utils/base_url_input.dart';

void main() {
  group('normalizeBaseUrlInput', () {
    test('defaults to https for public hosts and http for LAN hosts when scheme is missing', () {
      expect(
        normalizeBaseUrlInput('203.0.113.10:3000'),
        'https://203.0.113.10:3000',
      );
      expect(
        normalizeBaseUrlInput('192.168.1.10:3000/mp'),
        'http://192.168.1.10:3000/mp',
      );
    });

    test('strips SPA fragments copied from the browser', () {
      expect(
        normalizeBaseUrlInput('http://203.0.113.10:3000/#/user'),
        'http://203.0.113.10:3000',
      );
      expect(
        normalizeBaseUrlInput('203.0.113.10:3000/#/user'),
        'https://203.0.113.10:3000',
      );
    });

    test('keeps an explicit https scheme and trailing-slash-free path', () {
      expect(
        normalizeBaseUrlInput('https://mp.example.com/'),
        'https://mp.example.com',
      );
      expect(
        normalizeBaseUrlInput('https://mp.example.com/mp/'),
        'https://mp.example.com/mp',
      );
    });

    test('supports protocol-relative and IPv6 input', () {
      expect(
        normalizeBaseUrlInput('//mp.example.com:3000'),
        'https://mp.example.com:3000',
      );
      expect(
        normalizeBaseUrlInput('[::1]:3000'),
        'http://[::1]:3000',
      );
    });

    test('trims whitespace and returns empty for empty input', () {
      expect(normalizeBaseUrlInput('   '), '');
      expect(
        normalizeBaseUrlInput('  http://mp.test:3000  '),
        'http://mp.test:3000',
      );
    });
  });

  test('baseUrlInputHasScheme detects existing schemes', () {
    expect(baseUrlInputHasScheme('http://x'), isTrue);
    expect(baseUrlInputHasScheme('HTTPS://x'), isTrue);
    expect(baseUrlInputHasScheme('x:3000'), isFalse);
  });
}
