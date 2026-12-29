import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('LocalStorage namespace', () {
    test('separates the same logical key by variant prefix', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final full = LocalStorage(prefs, keyPrefix: 'full.');
      final community = LocalStorage(prefs, keyPrefix: 'community.');

      await full.setString(StorageKeys.embyServerUrl, 'https://full.example');
      await community.setString(
        StorageKeys.embyServerUrl,
        'https://community.example',
      );

      expect(full.getString(StorageKeys.embyServerUrl), 'https://full.example');
      expect(
        community.getString(StorageKeys.embyServerUrl),
        'https://community.example',
      );
      expect(prefs.getString(StorageKeys.embyServerUrl), isNull);
      expect(
        prefs.getString('full.${StorageKeys.embyServerUrl}'),
        'https://full.example',
      );
      expect(
        prefs.getString('community.${StorageKeys.embyServerUrl}'),
        'https://community.example',
      );
    });

    test('clearSession only clears the current namespace', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final full = LocalStorage(prefs, keyPrefix: 'full.');
      final community = LocalStorage(prefs, keyPrefix: 'community.');

      await full.setString(StorageKeys.embyAccessToken, 'full-token');
      await community.setString(StorageKeys.embyAccessToken, 'community-token');

      await full.clearSession();

      expect(full.getString(StorageKeys.embyAccessToken), isNull);
      expect(community.getString(StorageKeys.embyAccessToken), 'community-token');
    });

    test('open uses the current community unprefixed key layout', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();
      final prefs = await SharedPreferences.getInstance();

      await storage.setString(StorageKeys.embyServerUrl, 'https://variant.example');

      expect(LocalStorage.defaultKeyPrefix, isEmpty);
      expect(
        prefs.getString(StorageKeys.embyServerUrl),
        'https://variant.example',
      );
    });
  });
}
