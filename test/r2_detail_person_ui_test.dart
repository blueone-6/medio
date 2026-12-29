import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:media_client/core/layout/platform_layout.dart';
import 'package:media_client/core/player/series_watch_anchor.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/models/emby/emby_person.dart';
import 'package:media_client/providers/emby_provider.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/media_detail_screen.dart';
import 'package:media_client/screens/person_detail_screen.dart';
import 'package:media_client/screens/season_episode_screen.dart';
import 'package:media_client/widgets/media_cast_section.dart';
import 'package:media_client/widgets/tv/tv_grid_poster_card.dart';

const _samplePeople = [
  EmbyPerson(id: 'p-dir', name: '王裕仁', type: 'Director'),
  EmbyPerson(id: 'p-1', name: '钱文青', role: '韩立', type: 'Actor'),
  EmbyPerson(id: 'p-2', name: '李诗萌', role: '南宫婉', type: 'Actor'),
  EmbyPerson(id: 'p-1', name: '钱文青', role: '韩立', type: 'Actor'),
];

const _sampleMovie = EmbyMediaItem(
  id: 'movie-1',
  name: '长安三万里',
  type: 'Movie',
  productionYear: 2023,
  communityRating: 8.8,
  runTimeTicks: 100800000000,
  productionLocations: ['中国大陆'],
  genres: ['动画', '历史', '剧情'],
  videoWidth: 3840,
  videoHeight: 2160,
  videoRange: 'HDR10',
  isAtmos: true,
  overview:
      '安史之乱爆发后数年，吐蕃大军攻打西南。大唐节度使高适交战不利，长安岌岌可危。困守孤城的高适向监军太监回忆起自己与李白的一生往事，大唐盛世的诗意与命运洪流在岁月长河中徐徐展开。',
  people: _samplePeople,
);

const _sampleSeries = EmbyMediaItem(
  id: 'series-r2',
  name: '凡人修仙传',
  type: 'Series',
  productionYear: 2020,
  communityRating: 9.2,
  productionLocations: ['中国大陆'],
  genres: ['动画', '奇幻'],
  overview:
      '一个普通山村穷小子，偶然之下，跨入到一个江湖小门派，虽然资质平庸，但依靠自身努力和合理算计最后修炼成仙的故事。',
  people: _samplePeople,
);

const _sampleSeasons = [
  EmbyMediaItem(
    id: 'season-r2-1',
    name: '第 1 季',
    type: 'Season',
    seriesId: 'series-r2',
    indexNumber: 1,
  ),
  EmbyMediaItem(
    id: 'season-r2-2',
    name: '第 2 季',
    type: 'Season',
    seriesId: 'series-r2',
    indexNumber: 2,
  ),
];

final _sampleEpisodes = [
  for (var i = 1; i <= 12; i++)
    EmbyMediaItem(
      id: 'ep-r2-$i',
      name: '星海初临 $i',
      type: 'Episode',
      seriesId: 'series-r2',
      seasonId: 'season-r2-1',
      parentIndexNumber: 1,
      indexNumber: i,
      runTimeTicks: 14400000000,
      overview: '第 $i 集剧情摘要，展示清晰稳定的多行排版测试。',
      userDataPlayed: i <= 2,
      userDataPlayedPercentage: i == 3 ? 45.0 : null,
    ),
];

final _sampleSimilar = [
  for (var i = 1; i <= 8; i++)
    EmbyMediaItem(
      id: 'sim-$i',
      name: '推荐佳片测试 $i',
      type: i.isEven ? 'Series' : 'Movie',
      productionYear: 2024,
      communityRating: 8.5,
      genres: const ['动画', '冒险'],
    ),
];

const _samplePerson = EmbyMediaItem(
  id: 'p-1',
  name: '钱文青',
  type: 'Person',
  productionLocations: ['北京'],
  overview:
      '中国内地配音演员，参与多部高分动画与剧集配音工作，声线沉稳富有层次，深受家庭观影成员喜爱。',
);

void main() {
  test('curateCastPeople prioritizes directors then actors and deduplicates', () {
    final curated = curateCastPeople(_samplePeople);
    expect(curated.map((p) => p.id).toList(), ['p-dir', 'p-1', 'p-2']);
  });

  group('R2 MediaDetailScreen zero overflow across platforms at 1.3x', () {
    testWidgets(
      'Desktop 1440x900 warmPaper + 1.3x text scale: movie detail & similar rail',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyItemProvider('movie-1')
                    .overrideWith((_) async => _sampleMovie),
                embySimilarItemsProvider('movie-1')
                    .overrideWith((_) async => _sampleSimilar),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const MediaDetailScreen(itemId: 'movie-1'),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.text('长安三万里'), findsOneWidget);
          expect(find.text('4K'), findsOneWidget);
          expect(find.text('HDR'), findsOneWidget);
          expect(find.text('ATMOS'), findsOneWidget);
          expect(find.text('演职员'), findsOneWidget);
          expect(find.text('相关影视'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'Desktop narrow 1024x720 obsidianGold + 1.3x: series detail, no redundant 1-12 chip',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyItemProvider('series-r2')
                    .overrideWith((_) async => _sampleSeries),
                embySeasonsProvider('series-r2')
                    .overrideWith((_) async => _sampleSeasons),
                embyEpisodesProvider('season-r2-1')
                    .overrideWith((_) async => _sampleEpisodes),
                embySeriesWatchStateProvider('series-r2').overrideWith(
                  (_) async => SeriesRemoteWatchState(
                    nextUpEpisode: _sampleEpisodes[2],
                  ),
                ),
                embySimilarItemsProvider('series-r2')
                    .overrideWith((_) async => _sampleSimilar),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const MediaDetailScreen(itemId: 'series-r2'),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.text('分集'), findsOneWidget);
          // 12 episodes must not show a useless "1-12" range pill.
          expect(find.text('1-12'), findsNothing);
          // Redundant AI helper copy removed.
          expect(find.text('或从下方选择一集'), findsNothing);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'Mobile 420x933 obsidianGold + 1.3x: series detail zero overflow and >=48dp actions',
      (tester) async {
        tester.view.physicalSize = const Size(420, 933);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyItemProvider('series-r2')
                    .overrideWith((_) async => _sampleSeries),
                embySeasonsProvider('series-r2')
                    .overrideWith((_) async => _sampleSeasons),
                embyEpisodesProvider('season-r2-1')
                    .overrideWith((_) async => _sampleEpisodes),
                embySeriesWatchStateProvider('series-r2')
                    .overrideWith((_) async => const SeriesRemoteWatchState()),
                embySimilarItemsProvider('series-r2')
                    .overrideWith((_) async => _sampleSimilar),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const MediaDetailScreen(itemId: 'series-r2'),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.text('凡人修仙传'), findsOneWidget);
          expect(find.text('分集'), findsOneWidget);

          // Verify 48dp touch target on compact action buttons.
          final favBox = tester.getSize(find.byTooltip('收藏'));
          expect(favBox.width, greaterThanOrEqualTo(48));
          expect(favBox.height, greaterThanOrEqualTo(48));
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'TV 1920x1080 obsidianGold + 1.3x: frameless Hero, 48dp safe area, 10ft cards',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        setAndroidTvDetected(true);
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyItemProvider('series-r2')
                    .overrideWith((_) async => _sampleSeries),
                embySeasonsProvider('series-r2')
                    .overrideWith((_) async => _sampleSeasons),
                embyEpisodesProvider('season-r2-1')
                    .overrideWith((_) async => _sampleEpisodes),
                embySeriesWatchStateProvider('series-r2')
                    .overrideWith((_) async => const SeriesRemoteWatchState()),
                embySimilarItemsProvider('series-r2')
                    .overrideWith((_) async => _sampleSimilar),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const MediaDetailScreen(itemId: 'series-r2'),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.text('凡人修仙传'), findsOneWidget);
          expect(find.text('分集'), findsOneWidget);

          // Verify TV horizontal safe-area alignment (48dp from left edge).
          final sectionHeadingLeft = tester.getTopLeft(find.text('分集')).dx;
          expect(sectionHeadingLeft, greaterThanOrEqualTo(48.0));
        } finally {
          setAndroidTvDetected(false);
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });

  group('R2 PersonDetailScreen & SeasonEpisodeScreen across platforms', () {
    testWidgets(
      'PersonDetailScreen Desktop warmPaper + 1.3x: circular portrait, filter pills, zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyPersonDetailProvider('p-1')
                    .overrideWith((_) async => _samplePerson),
                embyPersonItemsProvider('p-1')
                    .overrideWith((_) async => _sampleSimilar),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const PersonDetailScreen(personId: 'p-1'),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.text('钱文青'), findsOneWidget);
          expect(find.text('收录作品'), findsOneWidget);
          expect(find.text('电影'), findsOneWidget);
          expect(find.text('剧集'), findsOneWidget);

          await tester.tap(find.text('电影'));
          await tester.pumpAndSettle();
          expect(find.text('4'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'PersonDetailScreen TV 1920x1080 obsidianGold + 1.3x: uses TvGridPosterCard',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        setAndroidTvDetected(true);
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyPersonDetailProvider('p-1')
                    .overrideWith((_) async => _samplePerson),
                embyPersonItemsProvider('p-1')
                    .overrideWith((_) async => _sampleSimilar),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const PersonDetailScreen(personId: 'p-1'),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.byType(TvGridPosterCard), findsWidgets);
        } finally {
          setAndroidTvDetected(false);
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'SeasonEpisodeScreen Mobile 420x933 + 1.3x: rich episode cards with sort toggle',
      (tester) async {
        tester.view.physicalSize = const Size(420, 933);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          SharedPreferences.setMockInitialValues({});
          final storage = await LocalStorage.open();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStorageProvider.overrideWithValue(storage),
                embyEpisodesProvider('season-r2-1')
                    .overrideWith((_) async => _sampleEpisodes),
              ],
              child: MaterialApp(
                theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const SeasonEpisodeScreen(
                  seriesId: 'series-r2',
                  seasonId: 'season-r2-1',
                  seasonName: '第 1 季',
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.text('第 1 季'), findsOneWidget);
          expect(find.text('星海初临 1'), findsOneWidget);

          await tester.tap(find.text('正序'));
          await tester.pumpAndSettle();
          expect(find.text('倒序'), findsOneWidget);
          expect(find.text('星海初临 12'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}
