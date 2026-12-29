import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/netdisk_recovery.dart';

void main() {
  group('isExpiryStatus', () {
    test('401/403/410 are expiry', () {
      expect(isExpiryStatus(401), isTrue);
      expect(isExpiryStatus(403), isTrue);
      expect(isExpiryStatus(410), isTrue);
    });

    test('others are not', () {
      for (final code in [200, 206, 404, 500, null]) {
        expect(isExpiryStatus(code), isFalse);
      }
    });
  });

  group('shouldReResolve', () {
    test('expiry status with a clean slate re-resolves', () {
      expect(
        shouldReResolve(
          statusCode: 403,
          hasSentBytes: false,
          refreshAttempts: 0,
        ),
        isTrue,
      );
    });

    test('connection failure with a clean slate re-resolves', () {
      expect(
        shouldReResolve(
          connectionFailed: true,
          hasSentBytes: false,
          refreshAttempts: 0,
        ),
        isTrue,
      );
    });

    test('never re-resolves after bytes were sent (no spliced bodies)', () {
      expect(
        shouldReResolve(
          statusCode: 403,
          hasSentBytes: true,
          refreshAttempts: 0,
        ),
        isFalse,
      );
    });

    test('stops after maxRefreshAttempts', () {
      expect(
        shouldReResolve(
          statusCode: 403,
          hasSentBytes: false,
          refreshAttempts: 2,
        ),
        isFalse,
      );
      expect(
        shouldReResolve(
          statusCode: 403,
          hasSentBytes: false,
          refreshAttempts: 1,
        ),
        isTrue,
      );
    });

    test('non-expiry status does not re-resolve', () {
      expect(
        shouldReResolve(
          statusCode: 404,
          hasSentBytes: false,
          refreshAttempts: 0,
        ),
        isFalse,
      );
    });
  });

  group('reResolveDelay', () {
    test('escalates then caps', () {
      expect(reResolveDelay(1), const Duration(milliseconds: 300));
      expect(reResolveDelay(2), const Duration(seconds: 1));
      expect(reResolveDelay(9), const Duration(seconds: 1));
      expect(reResolveDelay(0), const Duration(milliseconds: 300));
    });
  });

  group('isCdnRateLimit', () {
    test('115 "pmt" 403 is a rate limit, not an expiry', () {
      expect(
        isCdnRateLimit(
          statusCode: 403,
          body: '{"message":"115 pmt 4-2","request_id":"x","status":403}',
        ),
        isTrue,
      );
      expect(
        isCdnRateLimit(statusCode: 403, body: '115 PMT 8-2'),
        isTrue,
      );
    });

    test('other 403 bodies take the expiry path', () {
      expect(
        isCdnRateLimit(statusCode: 403, body: '{"message":"expired"}'),
        isFalse,
      );
      expect(isCdnRateLimit(statusCode: 403, body: ''), isFalse);
    });

    test('non-403 is never a rate limit', () {
      expect(isCdnRateLimit(statusCode: 429, body: '115 pmt 1-1'), isFalse);
      expect(isCdnRateLimit(statusCode: null, body: '115 pmt 1-1'), isFalse);
    });
  });

  group('rateLimitRetryDelay', () {
    test('escalates then caps', () {
      expect(rateLimitRetryDelay(1), const Duration(milliseconds: 250));
      expect(rateLimitRetryDelay(2), const Duration(milliseconds: 600));
      expect(rateLimitRetryDelay(3), const Duration(milliseconds: 1200));
      expect(rateLimitRetryDelay(9), const Duration(milliseconds: 1200));
      expect(rateLimitRetryDelay(0), const Duration(milliseconds: 250));
    });
  });
}
