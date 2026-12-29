import 'dart:io';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/storage/secure_store.dart';
import 'package:media_client/core/storage/windows_dpapi_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySecureStore implements SecureKeyValueStore {
  final Map<String, String> data = <String, String>{};
  bool failRead = false;
  bool failWrite = false;
  bool missingPlugin = false;

  @override
  Future<String?> read(String key) async {
    if (missingPlugin) throw MissingPluginException('test');
    if (failRead) throw StateError('keystore read error');
    return data[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (missingPlugin) throw MissingPluginException('test');
    if (failWrite) throw StateError('keystore write error');
    data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (missingPlugin) throw MissingPluginException('test');
    data.remove(key);
  }
}

void main() {
  group('LocalStorage encrypted credential storage', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test(
      'stores sensitive keys only in SecureKeyValueStore and non-sensitive keys only in SharedPreferences',
      () async {
        final secure = _MemorySecureStore();
        final storage = await LocalStorage.open(secureStore: secure);
        final prefs = await SharedPreferences.getInstance();

        expect(storage.isSecureStorageActive, isTrue);

        await storage.setString(
          StorageKeys.embyServerUrl,
          'https://emby.local',
        );
        await storage.setString(StorageKeys.embyAccessToken, 'secret-emby-tok');
        await storage.setString(StorageKeys.embyApiKey, 'secret-api-key');
        await storage.setString(StorageKeys.embyTlsCertSha256, 'AA:BB:CC:DD');
        await storage.setString(
          StorageKeys.danmakuAppSecret,
          'secret-dandan-key',
        );

        // Readable synchronously via LocalStorage.
        expect(
          storage.getString(StorageKeys.embyServerUrl),
          'https://emby.local',
        );
        expect(storage.getString(StorageKeys.embyAccessToken), 'secret-emby-tok');
        expect(storage.getString(StorageKeys.embyApiKey), 'secret-api-key');
        expect(storage.getString(StorageKeys.embyTlsCertSha256), 'AA:BB:CC:DD');
        expect(
          storage.getString(StorageKeys.danmakuAppSecret),
          'secret-dandan-key',
        );

        // Plaintext SharedPreferences must NOT contain any sensitive keys.
        expect(
          prefs.getString(StorageKeys.embyServerUrl),
          'https://emby.local',
        );
        for (final sensitive in StorageKeys.sensitiveKeys) {
          expect(prefs.containsKey(sensitive), isFalse);
          expect(secure.data[sensitive], isNotNull);
        }
        expect(secure.data.containsKey(StorageKeys.embyServerUrl), isFalse);
      },
    );

    test(
      'migrates legacy plaintext credentials from SharedPreferences on open and removes plaintext',
      () async {
        SharedPreferences.setMockInitialValues({
          StorageKeys.embyServerUrl: 'https://emby.local',
          StorageKeys.embyAccessToken: 'legacy-emby-token',
          StorageKeys.embyApiKey: 'legacy-api-key',
        });
        final secure = _MemorySecureStore();

        final storage = await LocalStorage.open(secureStore: secure);
        final prefs = await SharedPreferences.getInstance();

        expect(storage.isSecureStorageActive, isTrue);
        expect(
          storage.getString(StorageKeys.embyAccessToken),
          'legacy-emby-token',
        );
        expect(storage.getString(StorageKeys.embyApiKey), 'legacy-api-key');

        // Migrated into secure store and removed from plaintext SharedPreferences.
        expect(secure.data[StorageKeys.embyAccessToken], 'legacy-emby-token');
        expect(secure.data[StorageKeys.embyApiKey], 'legacy-api-key');
        expect(prefs.containsKey(StorageKeys.embyAccessToken), isFalse);
        expect(prefs.containsKey(StorageKeys.embyApiKey), isFalse);
        // Non-sensitive key untouched.
        expect(
          prefs.getString(StorageKeys.embyServerUrl),
          'https://emby.local',
        );
      },
    );

    test(
      'preserves plaintext legacy credentials without data loss if secure migration write fails',
      () async {
        SharedPreferences.setMockInitialValues({
          StorageKeys.embyAccessToken: 'legacy-emby-token',
        });
        final secure = _MemorySecureStore()..failWrite = true;

        final storage = await LocalStorage.open(secureStore: secure);
        final prefs = await SharedPreferences.getInstance();

        expect(storage.isSecureStorageActive, isFalse);
        expect(
          storage.getString(StorageKeys.embyAccessToken),
          'legacy-emby-token',
        );
        expect(
          prefs.getString(StorageKeys.embyAccessToken),
          'legacy-emby-token',
        );
      },
    );

    test(
      'isolates secure credentials by namespace and clearSession deletes only current namespace',
      () async {
        final secure = _MemorySecureStore();
        final nsA = await LocalStorage.open(
          secureStore: secure,
          keyPrefix: 'a.',
        );
        final nsB = await LocalStorage.open(
          secureStore: secure,
          keyPrefix: 'b.',
        );

        await nsA.setString(StorageKeys.embyAccessToken, 'secret-a');
        await nsB.setString(StorageKeys.embyAccessToken, 'secret-b');

        await nsA.clearSession();

        expect(nsA.getString(StorageKeys.embyAccessToken), isNull);
        expect(
          secure.data.containsKey('a.${StorageKeys.embyAccessToken}'),
          isFalse,
        );
        expect(nsB.getString(StorageKeys.embyAccessToken), 'secret-b');
        expect(secure.data['b.${StorageKeys.embyAccessToken}'], 'secret-b');
      },
    );

    test('fails closed without writing plaintext when secure write fails', () async {
      final secure = _MemorySecureStore();
      final storage = await LocalStorage.open(secureStore: secure);
      final prefs = await SharedPreferences.getInstance();

      secure.failWrite = true;
      await storage.setString(StorageKeys.embyAccessToken, 'ephemeral-token');
      expect(storage.getString(StorageKeys.embyAccessToken), 'ephemeral-token');
      expect(prefs.containsKey(StorageKeys.embyAccessToken), isFalse);
    });

    test('falls back cleanly to in-memory when MissingPluginException occurs', () async {
      final secure = _MemorySecureStore()..missingPlugin = true;
      final storage = await LocalStorage.open(secureStore: secure);
      final prefs = await SharedPreferences.getInstance();

      expect(storage.isSecureStorageActive, isFalse);
      await storage.setString(StorageKeys.embyAccessToken, 'fallback-token');
      expect(storage.getString(StorageKeys.embyAccessToken), 'fallback-token');
      expect(prefs.containsKey(StorageKeys.embyAccessToken), isFalse);
    });

    test('reloadSensitiveKeys syncs credentials rotated externally in SecureKeyValueStore', () async {
      final secure = _MemorySecureStore();
      final storage = await LocalStorage.open(secureStore: secure);
      await storage.setString(StorageKeys.embyAccessToken, 'emby-v1');

      secure.data[StorageKeys.embyAccessToken] = 'emby-v2';
      expect(storage.getString(StorageKeys.embyAccessToken), 'emby-v1');

      final changed = await storage.reloadSensitiveKeys(const [
        StorageKeys.embyAccessToken,
      ]);

      expect(changed, contains(StorageKeys.embyAccessToken));
      expect(storage.getString(StorageKeys.embyAccessToken), 'emby-v2');

      final changedAgain = await storage.reloadSensitiveKeys(const [
        StorageKeys.embyAccessToken,
      ]);
      expect(changedAgain, isEmpty);
    });

    test(
      'WindowsDpapiSecureStore encrypts on disk and round-trips across instances',
      () async {
        final tmpDir =
            await Directory.systemTemp.createTemp('medio_dpapi_test_');
        addTearDown(() async {
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });

        final writer = WindowsDpapiSecureStore(
          directoryProvider: () async => tmpDir,
        );
        await writer.write('emby_access_token', 'super-secret-中文-token');

        final file = File(
          '${tmpDir.path}${Platform.pathSeparator}medio_secure_store.json',
        );
        expect(await file.exists(), isTrue);
        final rawOnDisk = await file.readAsString();
        expect(rawOnDisk, isNot(contains('super-secret')));

        final reader = WindowsDpapiSecureStore(
          directoryProvider: () async => tmpDir,
        );
        expect(
          await reader.read('emby_access_token'),
          'super-secret-中文-token',
        );

        await reader.delete('emby_access_token');
        expect(await reader.read('emby_access_token'), isNull);
        expect(await file.exists(), isFalse);
      },
      skip: !Platform.isWindows,
    );
  });
}
