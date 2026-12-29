import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/api/api_client.dart';
import 'package:media_client/core/api/api_exception.dart';
import 'package:media_client/core/api/api_interceptor.dart';
import 'package:media_client/core/api/provider_retry.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requestCount++;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('appProviderRetry', () {
    test('never retries HTTP 400/401/403/404/429 ApiException', () {
      for (final status in [400, 401, 403, 404, 429]) {
        expect(
          appProviderRetry(0, ApiException('err', statusCode: status)),
          isNull,
          reason: 'ApiException($status) must not be retried',
        );
      }
    });

    test('never retries not-configured, not-logged-in, or Error', () {
      expect(appProviderRetry(0, ApiException('Not logged in')), isNull);
      expect(
        appProviderRetry(0, ApiException('Emby server URL not configured')),
        isNull,
      );
      expect(appProviderRetry(0, StateError('bug')), isNull);
      expect(
        appProviderRetry(
          0,
          DioException.requestCancelled(
            requestOptions: RequestOptions(path: '/test'),
            reason: 'cancelled',
          ),
        ),
        isNull,
      );
    });

    test('retries transient 5xx / timeout / 408 at most maxProviderRetries times', () {
      final serverErr = ApiException('Bad Gateway', statusCode: 502);
      expect(appProviderRetry(0, serverErr), const Duration(milliseconds: 500));
      expect(appProviderRetry(1, serverErr), const Duration(milliseconds: 1500));
      expect(appProviderRetry(2, serverErr), isNull);

      final timeoutErr = ApiException('Request Timeout', statusCode: 408);
      expect(appProviderRetry(0, timeoutErr), isNotNull);
    });

    test('ProviderContainer with appProviderRetry does not re-run provider on 401', () async {
      var calls = 0;
      final provider = FutureProvider<String>((ref) async {
        calls++;
        throw ApiException('Unauthorized', statusCode: 401);
      });

      final container = ProviderContainer(retry: appProviderRetry);
      addTearDown(container.dispose);

      // Keep provider listened so Riverpod would schedule retries if enabled.
      final sub = container.listen(provider, (_, __) {});
      addTearDown(sub.close);

      await expectLater(container.read(provider.future), throwsA(isA<ApiException>()));
      // Wait past Riverpod 3's default 200ms + 400ms backoff windows.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(calls, 1);
    });
  });

  group('Auth401CircuitBreakerInterceptor', () {
    test('short-circuits repeated requests with same rejected token and resets on new token or cooldown expiry', () async {
      var now = DateTime(2026, 12, 23, 23, 0, 0);
      var unauthorizedCallbacks = 0;

      final breaker = Auth401CircuitBreakerInterceptor(
        cooldown: const Duration(seconds: 15),
        onUnauthorized: () => unauthorizedCallbacks++,
        clock: () => now,
      );
      final dio = createDio(
        baseUrl: 'https://203.0.113.10:8095/emby',
        extraInterceptors: [breaker],
      );
      final adapter = _MockAdapter((options) async {
        final token = options.headers['X-Emby-Token'] as String?;
        if (token == 'stale-token') {
          return ResponseBody.fromString('Unauthorized', 401);
        }
        return ResponseBody.fromString('[]', 200, headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        });
      });
      dio.httpClientAdapter = adapter;

      // First request hits network and trips the 401 circuit breaker.
      await expectLater(
        dio.get<dynamic>(
          '/Users/u1/Items/Latest',
          options: Options(headers: {'X-Emby-Token': 'stale-token'}),
        ),
        throwsA(isA<DioException>().having(
          (e) => e.response?.statusCode,
          'statusCode',
          401,
        )),
      );
      expect(adapter.requestCount, 1);
      expect(unauthorizedCallbacks, 1);

      // Subsequent requests with the SAME stale token during cooldown are
      // rejected locally with zero network calls and no duplicate callback.
      for (var i = 0; i < 5; i++) {
        await expectLater(
          dio.get<dynamic>(
            '/Users/u1/Items/Resume',
            options: Options(headers: {'X-Emby-Token': 'stale-token'}),
          ),
          throwsA(isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            401,
          )),
        );
      }
      expect(adapter.requestCount, 1);
      expect(unauthorizedCallbacks, 1);

      // Once credentials rotate to a fresh token, traffic immediately resumes.
      final okResp = await dio.get<dynamic>(
        '/Users/u1/Items/Latest',
        options: Options(headers: {'X-Emby-Token': 'fresh-token'}),
      );
      expect(okResp.statusCode, 200);
      expect(adapter.requestCount, 2);

      // Re-trip with stale-token, then advance clock past cooldown.
      await expectLater(
        dio.get<dynamic>(
          '/Users/u1/Items/Latest',
          options: Options(headers: {'X-Emby-Token': 'stale-token'}),
        ),
        throwsA(isA<DioException>()),
      );
      expect(adapter.requestCount, 3);
      expect(unauthorizedCallbacks, 2);

      now = now.add(const Duration(seconds: 16));
      await expectLater(
        dio.get<dynamic>(
          '/Users/u1/Items/Latest',
          options: Options(headers: {'X-Emby-Token': 'stale-token'}),
        ),
        throwsA(isA<DioException>()),
      );
      expect(adapter.requestCount, 4);
      expect(unauthorizedCallbacks, 3);
    });

    test('does not trip circuit breaker on login endpoint 401', () async {
      var unauthorizedCallbacks = 0;
      final breaker = Auth401CircuitBreakerInterceptor(
        onUnauthorized: () => unauthorizedCallbacks++,
      );
      final dio = createDio(
        baseUrl: 'https://203.0.113.10:8095/emby',
        extraInterceptors: [breaker],
      );
      final adapter = _MockAdapter(
        (_) async => ResponseBody.fromString('Unauthorized', 401),
      );
      dio.httpClientAdapter = adapter;

      for (var i = 0; i < 2; i++) {
        await expectLater(
          dio.post<dynamic>(
            '/Users/AuthenticateByName',
            options: Options(headers: {'X-Emby-Token': 'any'}),
          ),
          throwsA(isA<DioException>()),
        );
      }
      expect(adapter.requestCount, 2);
      expect(unauthorizedCallbacks, 0);
    });
  });
}
