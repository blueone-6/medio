import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_library.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/models/emby/emby_search_result.dart';
import 'package:media_client/providers/emby_provider.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/library_folders_screen.dart';
import 'package:media_client/screens/recent_play_screen.dart';
import 'package:media_client/screens/search_screen.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/widgets/library/library_browse_recommend_card.dart';
import 'package:media_client/widgets/library/media_browse_view.dart';
import 'package:media_client/widgets/tv/tv_grid_poster_card.dart';

const _r3Libraries = [
  EmbyLibrary(id: 'lib-guoman', name: '国漫', collectionType: 'tvshows'),
  EmbyLibrary(id: 'lib-riban', name: '日番', collectionType: 'tvshows'),
  EmbyLibrary(id: 'lib-movie', name: '华语电影', collectionType: 'movies'),
];

final _r3Items = [
  for (var i = 0; i < 12; i++)
    EmbyMediaItem(
      id: 'media-$i',
      name: '长安三万里之长标题测试剧集 $i',
      type: i.isEven ? 'Series' : 'Movie',
      productionYear: 2024,
      communityRating: 8.7,
      genres: const ['动画', '奇幻'],
      userDataPlayedPercentage: 42.0,
    ),
];

final _r3SearchHints = [
  const EmbySearchHint(
    item: EmbyMediaItem(
      id: 's1',
      name: '凡人修仙传',
      type: 'Series',
      productionYear: 2020,
      communityRating: 9.1,
    ),
  ),
  const EmbySearchHint(
    item: EmbyMediaItem(
      id: 'm1',
      name: '沙丘 2',
      type: 'Movie',
      productionYear: 2024,
      communityRating: 8.6,
    ),
  ),
  const EmbySearchHint(
    item: EmbyMediaItem(
      id: 'e1',
      name: '星海飞驰',
      type: 'Episode',
      seriesName: '凡人修仙传',
      parentIndexNumber: 1,
      indexNumber: 108,
      productionYear: 2024,
    ),
  ),
];

class _R3FakeEmbyService extends EmbyService {
  _R3FakeEmbyService(super.settings);

  @override
  Future<EmbyItemsPage> getItemsPage({
    String? parentId,
    int startIndex = 0,
    int limit = 50,
    String? includeItemTypes,
    bool recursive = false,
    String? sortBy,
    String? sortOrder,
    String? years,
    String? filters,
    String? searchTerm,
    bool enableUserData = false,
  }) async {
    return (items: _r3Items, total: _r3Items.length);
  }

  @override
  Future<List<EmbySearchHint>> searchHints(String query, {int limit = 25}) async {
    return _r3SearchHints;
  }
}

void main() {
  group('R3 search categorization helpers', () {
    test('categorizes and summarizes search hints cleanly', () {
      final summary = summarizeSearchCategories(_r3SearchHints);
      expect(
        summary.map((e) => (e.category, e.count)).toList(),
        [
          (SearchResultCategory.all, 3),
          (SearchResultCategory.series, 1),
          (SearchResultCategory.movie, 1),
          (SearchResultCategory.episode, 1),
        ],
      );
      expect(
        filterSearchHintsByCategory(_r3SearchHints, SearchResultCategory.movie)
            .map((e) => e.item.id),
        ['m1'],
      );
    });
  });

  group('R3 MediaBrowseView zero occlusion across platforms', () {
    testWidgets(
      'Desktop 1440x900 warmPaper + 1.3x text scale: rows never overlap or clip',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;

        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorage.open();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localStorageProvider.overrideWithValue(storage),
              embyLibrariesProvider.overrideWith((_) async => _r3Libraries),
              embyServiceProvider.overrideWith(
                (ref) => _R3FakeEmbyService(ref.watch(settingsServiceProvider)),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const Scaffold(
                body: MediaBrowseView(allTypes: true),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
        expect(find.text('影视'), findsOneWidget);
        expect(find.text('共 12 部'), findsOneWidget);

        // Verify row 0 card bottom sits strictly above row 1 card top (no occlusion).
        final cards = find.byType(LibraryBrowseRecommendCard);
        expect(cards, findsAtLeastNWidgets(6));
        final row0Bottom = tester.getBottomLeft(cards.at(0)).dy;
        final row1Top = tester.getTopLeft(cards.at(5)).dy;
        expect(row1Top, greaterThan(row0Bottom));

        // Verify right-hand action cluster is pinned flush to the right edge of column 5.
        final rightMostCardRight = tester.getTopRight(cards.at(4)).dx;
        final searchActionRight = tester.getTopRight(find.byTooltip('搜索')).dx;
        expect((rightMostCardRight - searchActionRight).abs(), lessThan(16));

        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'Mobile 420x933 obsidianGold + 1.3x text scale: 3-col grid has zero occlusion',
      (tester) async {
        tester.view.physicalSize = const Size(420, 933);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;

        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorage.open();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localStorageProvider.overrideWithValue(storage),
              embyLibrariesProvider.overrideWith((_) async => _r3Libraries),
              embyServiceProvider.overrideWith(
                (ref) => _R3FakeEmbyService(ref.watch(settingsServiceProvider)),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const Scaffold(
                body: MediaBrowseView(allTypes: true),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
        final cards = find.byType(LibraryBrowseRecommendCard);
        expect(cards, findsAtLeastNWidgets(6));
        final row0Bottom = tester.getBottomLeft(cards.at(0)).dy;
        final row1Top = tester.getTopLeft(cards.at(3)).dy;
        expect(row1Top, greaterThan(row0Bottom));

        // Toggle favorite filter and verify active summary strip & reset.
        await tester.tap(find.byTooltip('仅看收藏'));
        await tester.pumpAndSettle();
        expect(find.text('仅看收藏'), findsOneWidget);
        expect(find.text('重置'), findsOneWidget);
        await tester.tap(find.text('重置'));
        await tester.pumpAndSettle();
        expect(find.text('仅看收藏'), findsNothing);

        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'TV 1920x1080 obsidianGold + 1.3x text scale: clean 2:3 posters with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;

        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorage.open();
        EmbyMediaItem? focused;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localStorageProvider.overrideWithValue(storage),
              embyLibrariesProvider.overrideWith((_) async => _r3Libraries),
              embyServiceProvider.overrideWith(
                (ref) => _R3FakeEmbyService(ref.watch(settingsServiceProvider)),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(48),
                  child: MediaBrowseView(
                    tv: true,
                    showSearch: false,
                    onItemFocused: (item) => focused = item,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
        expect(find.byType(TvGridPosterCard), findsWidgets);
        final cardWidget =
            tester.widget<TvGridPosterCard>(find.byType(TvGridPosterCard).first);
        // Strictly 2:3 poster geometry.
        expect(
          cardWidget.posterWidth / cardWidget.posterHeight,
          closeTo(2 / 3, 0.02),
        );
        expect(focused?.id, 'media-0');

        debugDefaultTargetPlatformOverride = null;
      },
    );
  });

  group('R3 SearchScreen, RecentPlayScreen & LibraryFoldersScreen', () {
    testWidgets('SearchScreen desktop renders category tabs & 2-col results at 1.3x',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;

      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(storage),
            embyLatestProvider.overrideWith((_) async => _r3Items.take(5).toList()),
            embySearchProvider.overrideWith((ref, q) async {
              return q.isEmpty ? const [] : _r3SearchHints;
            }),
            embyServiceProvider.overrideWith(
              (ref) => _R3FakeEmbyService(ref.watch(settingsServiceProvider)),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const SearchScreen(initialQuery: '凡人'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('全部 3'), findsOneWidget);
      expect(find.text('剧集 1'), findsOneWidget);
      expect(find.text('电影 1'), findsOneWidget);
      expect(find.text('单集 1'), findsOneWidget);

      await tester.tap(find.text('电影 1'));
      await tester.pumpAndSettle();
      expect(find.text('沙丘 2'), findsOneWidget);
      expect(find.text('凡人修仙传'), findsNothing);

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('RecentPlayScreen mobile renders still cards & filters at 1.3x',
        (tester) async {
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(storage),
            embyResumeProvider.overrideWith((_) async => _r3Items.take(4).toList()),
            embyServiceProvider.overrideWith(
              (ref) => _R3FakeEmbyService(ref.watch(settingsServiceProvider)),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const RecentPlayScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('最近播放'), findsOneWidget);
      expect(find.text('共 4 部'), findsOneWidget);

      await tester.tap(find.text('电影'));
      await tester.pumpAndSettle();
      expect(find.text('共 2 部'), findsOneWidget);

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('LibraryFoldersScreen mobile renders horizontal pill picker without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(storage),
            embyLibrariesProvider.overrideWith((_) async => _r3Libraries),
            embyServiceProvider.overrideWith(
              (ref) => _R3FakeEmbyService(ref.watch(settingsServiceProvider)),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const LibraryFoldersScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('国漫'), findsOneWidget);
      expect(find.text('日番'), findsOneWidget);
      expect(find.text('华语电影'), findsOneWidget);

      debugDefaultTargetPlatformOverride = null;
    });
  });
}
