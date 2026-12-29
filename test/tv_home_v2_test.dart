import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/layout/platform_layout.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_library.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/providers/emby_provider.dart';
import 'package:media_client/providers/home_recommendation_provider.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/tv/tv_home_shell.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:media_client/widgets/tv/tv_home_layout.dart';
import 'package:media_client/widgets/tv/tv_latest_updates_rail.dart';
import 'package:media_client/widgets/tv/tv_sidebar_nav.dart';
import 'package:shared_preferences/shared_preferences.dart';

EmbyMediaItem _sampleItem({
  required String id,
  required String name,
  required String type,
  String? seriesName,
}) {
  return EmbyMediaItem(
    id: id,
    name: name,
    type: type,
    seriesName: seriesName,
  );
}

void main() {
  group('filterTvLatestUpdates', () {
    test('deduplicates by id and excludes non-card types', () {
      final raw = [
        _sampleItem(id: 's1', name: '剧集 A', type: 'Series'),
        _sampleItem(id: 's1', name: '剧集 A 重复', type: 'Series'),
        _sampleItem(id: 'ep1', name: '第 1 集', type: 'Episode'),
        _sampleItem(id: 'f1', name: '文件夹', type: 'Folder'),
        _sampleItem(id: 'm1', name: '电影 B', type: 'Movie'),
        _sampleItem(id: 'v1', name: '视频 C', type: 'Video'),
      ];

      final all = filterTvLatestUpdates(raw, HomeRecommendationFilter.all);
      expect(all.map((e) => e.id).toList(), ['s1', 'm1', 'v1']);

      final series =
          filterTvLatestUpdates(raw, HomeRecommendationFilter.series);
      expect(series.map((e) => e.id).toList(), ['s1']);

      final movies = filterTvLatestUpdates(raw, HomeRecommendationFilter.movie);
      expect(movies.map((e) => e.id).toList(), ['m1', 'v1']);
    });

    test('caps results to maxItems', () {
      final raw = [
        for (var i = 0; i < 25; i++)
          _sampleItem(id: 'm$i', name: '电影 $i', type: 'Movie'),
      ];
      final limited = filterTvLatestUpdates(
        raw,
        HomeRecommendationFilter.all,
        maxItems: 12,
      );
      expect(limited.length, 12);
    });
  });

  group('TvHomeShell v2.0 layout & themes', () {
    late LocalStorage storage;
    late SettingsService settings;
    late EmbyService emby;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      storage = LocalStorage(prefs);
      settings = SettingsService(storage);
      emby = EmbyService(settings);
    });

    testWidgets('renders two-section 最近播放 + 最近更新 and respects safe-area',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final resume = [
        _sampleItem(
          id: 'ep10',
          name: '第 10 集',
          type: 'Episode',
          seriesName: '凡人修仙传',
        ),
      ];
      final latest = [
        _sampleItem(id: 's1', name: '牧神记', type: 'Series'),
        _sampleItem(id: 'm1', name: '星际穿越', type: 'Movie'),
      ];

      late double rightPad;
      late double topPad;
      late double bottomPad;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsServiceProvider.overrideWithValue(settings),
            embyServiceProvider.overrideWithValue(emby),
            embyLatestProvider.overrideWith((_) async => latest),
          ],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
            home: Builder(
              builder: (context) {
                rightPad = TvHomeLayout.contentPaddingRight(context);
                topPad = TvHomeLayout.contentPaddingTop(context);
                bottomPad = TvHomeLayout.contentPaddingBottom(context);
                return TvHomeShell(
                  libraries: const <EmbyLibrary>[],
                  resume: resume,
                  emby: emby,
                  onRefresh: () async {},
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('最近播放'), findsOneWidget);
      expect(find.text('最近更新'), findsOneWidget);
      expect(find.text('继续观看'), findsNothing);
      expect(find.text('为你推荐'), findsNothing);
      expect(find.text('牧神记'), findsOneWidget);
      expect(find.text('星际穿越'), findsOneWidget);

      expect(rightPad, greaterThanOrEqualTo(kTvSafeArea));
      expect(topPad, greaterThanOrEqualTo(24.0));
      expect(bottomPad, greaterThanOrEqualTo(24.0));
    });

    testWidgets('renders cleanly across all 6 curated AppThemePreset themes',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final preset in AppThemePreset.values) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsServiceProvider.overrideWithValue(settings),
              embyServiceProvider.overrideWithValue(emby),
              embyLatestProvider.overrideWith(
                (_) async => [_sampleItem(id: 's1', name: '仙逆', type: 'Series')],
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.fromPreset(preset),
              home: TvHomeShell(
                libraries: const <EmbyLibrary>[],
                resume: const [],
                emby: emby,
                onRefresh: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('最近播放'), findsOneWidget);
        expect(find.text('最近更新'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'TvSidebarNav pins Settings fully visible at 960x540 (1080p@320dpi) with all modules enabled',
        (tester) async {
      // Mirrors JMGO J10 projector logical viewport: 1920x1080 @ 320dpi = 960x540dp.
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var settingsTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: Scaffold(
            body: Row(
              children: [
                TvSidebarNav(
                  selected: TvNavItem.home,
                  headerAccessory: const SizedBox(height: 52),
                  onHome: () {},
                  onTitles: () {},
                  onLibrary: () {},
                  onPhotos: () {},
                  onDiscover: () {},
                  onSubscriptions: () {},
                  onSearch: () {},
                  onNotifications: () {},
                  onSettings: () => settingsTapped = true,
                ),
                const Expanded(child: SizedBox.shrink()),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final settingsFinder = find.text('设置');
      expect(settingsFinder, findsOneWidget);
      final rect = tester.getRect(settingsFinder);
      expect(rect.bottom, lessThanOrEqualTo(540.0));
      expect(rect.top, greaterThanOrEqualTo(0.0));

      await tester.tap(settingsFinder);
      await tester.pump();
      expect(settingsTapped, isTrue);
    });
  });
}
