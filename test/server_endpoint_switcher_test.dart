import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/network/server_endpoint_switcher.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ServerEndpointSwitcher.selectEndpoint', () {
    test('prefers LAN when both LAN and WAN are reachable', () async {
      final res = await ServerEndpointSwitcher.selectEndpoint(
        lanUrl: 'http://192.168.1.10:8096',
        wanUrl: 'https://emby.example.com',
        currentUrl: 'https://emby.example.com',
        probe: (url, _) async => true,
      );
      expect(res, isNotNull);
      expect(res!.kind, EndpointRouteKind.lan);
      expect(res.activeUrl, 'http://192.168.1.10:8096');
      expect(res.switched, isTrue);
    });

    test('falls back to WAN when LAN is unreachable', () async {
      final res = await ServerEndpointSwitcher.selectEndpoint(
        lanUrl: 'http://192.168.1.10:8096',
        wanUrl: 'https://emby.example.com',
        currentUrl: 'http://192.168.1.10:8096',
        probe: (url, _) async => url.contains('example.com'),
      );
      expect(res, isNotNull);
      expect(res!.kind, EndpointRouteKind.wan);
      expect(res.activeUrl, 'https://emby.example.com');
      expect(res.switched, isTrue);
    });

    test('keeps current URL unchanged when both LAN and WAN are offline', () async {
      final res = await ServerEndpointSwitcher.selectEndpoint(
        lanUrl: 'http://192.168.1.10:8096',
        wanUrl: 'https://emby.example.com',
        currentUrl: 'https://emby.example.com',
        probe: (_, __) async => false,
      );
      expect(res, isNotNull);
      expect(res!.kind, EndpointRouteKind.unchanged);
      expect(res.activeUrl, 'https://emby.example.com');
      expect(res.switched, isFalse);
    });

    test('returns null when neither LAN nor WAN is configured', () async {
      final res = await ServerEndpointSwitcher.selectEndpoint(
        lanUrl: '',
        wanUrl: null,
        currentUrl: null,
        probe: (_, __) async => true,
      );
      expect(res, isNull);
    });
  });

  group('ServerEndpointSwitcher.probeAndApply', () {
    test('persists switched Emby endpoint to SettingsService', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();
      final settings = SettingsService(storage);

      await settings.setEmbyServerUrlWan('https://emby.example.com');
      await settings.setEmbyServerUrlLan('192.168.1.10:8096');
      await settings.setEmbyServerUrl('https://emby.example.com');

      expect(settings.hasDualEmbyEndpoints, isTrue);

      final summary = await ServerEndpointSwitcher.probeAndApply(
        settings,
        embyProbe: (url, _) async => url.startsWith('http://192.168.1.10'),
      );

      expect(summary.anySwitched, isTrue);
      expect(summary.emby?.kind, EndpointRouteKind.lan);
      expect(settings.embyServerUrl, 'http://192.168.1.10:8096');
      expect(settings.activeEmbyRouteLabel, '局域网直连');
    });
  });
}
