import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_motion.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_library.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/providers/emby_provider.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/tv/tv_home_shell.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:media_client/widgets/tv/tv_ambient_backdrop.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late LocalStorage storage;
  late SettingsService settings;
  late EmbyService emby;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      StorageKeys.embyServerUrl: 'http://emby.local:8096',
      StorageKeys.embyUserId: 'u1',
      StorageKeys.embyAccessToken: 'tok',
    });
    final prefs = await SharedPreferences.getInstance();
    storage = LocalStorage(prefs);
    settings = SettingsService(storage);
    emby = EmbyService(settings);
  });

  group('tvAmbientBackdropUrlForItem', () {
    test('prefers backdrop URL and falls back to poster URL', () {
      const withBackdrop = EmbyMediaItem(
        id: 'm1',
        name: 'A',
        type: 'Movie',
        backdropImageTags: ['btag1'],
        primaryImageTag: 'ptag1',
      );
      const posterOnly = EmbyMediaItem(
        id: 'm2',
        name: 'B',
        type: 'Movie',
        primaryImageTag: 'ptag2',
      );
      const noArt = EmbyMediaItem(
        id: 'm3',
        name: 'C',
        type: 'Movie',
      );

      final url1 = tvAmbientBackdropUrlForItem(emby, withBackdrop);
      final url2 = tvAmbientBackdropUrlForItem(emby, posterOnly);
      final url3 = tvAmbientBackdropUrlForItem(emby, noArt);

      expect(url1, isNotNull);
      expect(url1, contains('/Images/Backdrop/0'));
      expect(url2, isNotNull);
      expect(url2, contains('/Images/Primary'));
      expect(url3, isNull);
      expect(tvAmbientBackdropUrlForItem(emby, null), isNull);
    });
  });

  group('TvAmbientBackdrop motion & debounce', () {
    testWidgets('respects reduced-motion accessibility setting', (tester) async {
      late Duration normalDuration;
      late Duration reducedDuration;

      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              MediaQuery(
                data: const MediaQueryData(disableAnimations: false),
                child: Builder(
                  builder: (ctx) {
                    normalDuration = tvAmbientCrossfadeDuration(ctx);
                    return const SizedBox.shrink();
                  },
                ),
              ),
              MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: Builder(
                  builder: (ctx) {
                    reducedDuration = tvAmbientCrossfadeDuration(ctx);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ],
          ),
        ),
      );

      expect(normalDuration, AppMotion.slow);
      expect(reducedDuration, Duration.zero);
    });

    testWidgets('debounces rapid focus changes and updates after delay',
        (tester) async {
      const itemA = EmbyMediaItem(
        id: 'mA',
        name: 'A',
        type: 'Movie',
        backdropImageTags: ['tagA'],
      );
      const itemB = EmbyMediaItem(
        id: 'mB',
        name: 'B',
        type: 'Movie',
        backdropImageTags: ['tagB'],
      );

      final urlA = tvAmbientBackdropUrlForItem(emby, itemA)!;
      final urlB = tvAmbientBackdropUrlForItem(emby, itemB)!;

      Widget wrap(EmbyMediaItem? item) => MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
            home: SizedBox(
              width: 1280,
              height: 720,
              child: TvAmbientBackdrop(
                item: item,
                emby: emby,
                debounceDuration: const Duration(milliseconds: 180),
              ),
            ),
          );

      await tester.pumpWidget(wrap(itemA));
      expect(find.byKey(ValueKey<String>(urlA)), findsOneWidget);

      await tester.pumpWidget(wrap(itemB));
      await tester.pump(const Duration(milliseconds: 60));
      // Still showing itemA during debounce window
      expect(find.byKey(ValueKey<String>(urlA)), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(ValueKey<String>(urlB)), findsOneWidget);
    });

    testWidgets('TvHomeShell updates ambient backdrop when focus moves to latest rail',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const resumeItem = EmbyMediaItem(
        id: 'r1',
        name: '续播电影',
        type: 'Movie',
        backdropImageTags: ['resumeTag'],
      );
      const latestItem = EmbyMediaItem(
        id: 'l1',
        name: '新入库剧集',
        type: 'Series',
        backdropImageTags: ['latestTag'],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsServiceProvider.overrideWithValue(settings),
            embyServiceProvider.overrideWithValue(emby),
            embyLatestProvider.overrideWith((_) async => [latestItem]),
          ],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.trueOled),
            home: TvHomeShell(
              libraries: const <EmbyLibrary>[],
              resume: const [resumeItem],
              emby: emby,
              onRefresh: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially ambient backdrop shows resumeItem
      final backdropBefore =
          tester.widget<TvAmbientBackdrop>(find.byType(TvAmbientBackdrop));
      expect(backdropBefore.item?.id, 'r1');

      // Focus the latest rail card
      final latestFocusFinder = find.byKey(const ValueKey('tv-latest-focus-l1'));
      expect(latestFocusFinder, findsOneWidget);
      final focusWidget = tester.widget<Focus>(
        find.descendant(
          of: latestFocusFinder,
          matching: find.byType(Focus),
        ),
      );
      focusWidget.focusNode!.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final backdropAfter =
          tester.widget<TvAmbientBackdrop>(find.byType(TvAmbientBackdrop));
      expect(backdropAfter.item?.id, 'l1');
    });
  });
}
