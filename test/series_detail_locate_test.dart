import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:media_client/core/player/series_watch_anchor.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/providers/emby_provider.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/media_detail_screen.dart';

EmbyMediaItem _seriesItem(String id, String name) => EmbyMediaItem(
      id: id,
      name: name,
      type: 'Series',
    );

EmbyMediaItem _seasonItem(String id, String seriesId, int index) =>
    EmbyMediaItem(
      id: id,
      name: '第 $index 季',
      type: 'Season',
      seriesId: seriesId,
      indexNumber: index,
    );

List<EmbyMediaItem> _buildEpisodes({
  required String seriesId,
  required String seasonId,
  required int seasonNumber,
  required int count,
}) {
  return [
    for (var i = 1; i <= count; i++)
      EmbyMediaItem(
        id: '$seasonId-ep-$i',
        name: '第$i集',
        type: 'Episode',
        seriesId: seriesId,
        seasonId: seasonId,
        parentIndexNumber: seasonNumber,
        indexNumber: i,
      ),
  ];
}

void main() {
  testWidgets(
      'auto-scrolls to finished latest episode (E204/204) when Emby NextUp is empty',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const seriesId = 'series-8804';
      const seasonId = 'season-9706';
      final episodes = _buildEpisodes(
        seriesId: seriesId,
        seasonId: seasonId,
        seasonNumber: 1,
        count: 204,
      );
      final finished204 = EmbyMediaItem(
        id: '$seasonId-ep-204',
        name: '第204集',
        type: 'Episode',
        seriesId: seriesId,
        seasonId: seasonId,
        parentIndexNumber: 1,
        indexNumber: 204,
        userDataPlayed: true,
        userDataPlaybackPositionTicks: 0,
        lastPlayedDate: DateTime.utc(2026, 12, 12, 10, 42),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(storage),
            embyItemProvider(seriesId)
                .overrideWith((ref) async => _seriesItem(seriesId, '凡人修仙传')),
            embySeasonsProvider(seriesId)
                .overrideWith((ref) async => [_seasonItem(seasonId, seriesId, 1)]),
            embyEpisodesProvider(seasonId).overrideWith((ref) async => episodes),
            embySeriesWatchStateProvider(seriesId).overrideWith(
              (ref) async => SeriesRemoteWatchState(
                lastPlayedEpisode: finished204,
                nextUpEpisode: null,
              ),
            ),
            embySimilarItemsProvider(seriesId).overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: MediaDetailScreen(itemId: seriesId),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      // Episode 204 and its "上次看到" badge must be scrolled into view on screen,
      // not stuck back at Episode 1.
      expect(find.text('第204集'), findsOneWidget);
      expect(find.text('上次看到'), findsOneWidget);
      expect(find.text('第1集'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
      'auto-selects Season 2 and updates immediately when local watch anchor updates',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const seriesId = 'series-multi';
      const season1Id = 's1';
      const season2Id = 's2';
      final s1Eps = _buildEpisodes(
        seriesId: seriesId,
        seasonId: season1Id,
        seasonNumber: 1,
        count: 40,
      );
      final s2Eps = _buildEpisodes(
        seriesId: seriesId,
        seasonId: season2Id,
        seasonNumber: 2,
        count: 60,
      );

      final container = ProviderContainer(
        overrides: [
          localStorageProvider.overrideWithValue(storage),
          embyItemProvider(seriesId)
              .overrideWith((ref) async => _seriesItem(seriesId, '多季剧集')),
          embySeasonsProvider(seriesId).overrideWith(
            (ref) async => [
              _seasonItem(season1Id, seriesId, 1),
              _seasonItem(season2Id, seriesId, 2),
            ],
          ),
          embyEpisodesProvider(season1Id).overrideWith((ref) async => s1Eps),
          embyEpisodesProvider(season2Id).overrideWith((ref) async => s2Eps),
          embySeriesWatchStateProvider(seriesId).overrideWith(
            (ref) async => const SeriesRemoteWatchState(),
          ),
          embySimilarItemsProvider(seriesId).overrideWith((ref) async => const []),
        ],
      );
      addTearDown(container.dispose);

      // Pre-seed local anchor at Season 2 Episode 41 (in progress).
      await container.read(seriesWatchAnchorsProvider.notifier).record(
            const SeriesWatchAnchor(
              seriesId: seriesId,
              episodeId: '$season2Id-ep-41',
              seasonId: season2Id,
              seasonNumber: 2,
              episodeNumber: 41,
              positionTicks: 5000000000,
              runTimeTicks: 12000000000,
              completed: false,
              updatedAtMs: 1797070000000,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: MediaDetailScreen(itemId: seriesId),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(find.text('第 2 季'), findsOneWidget);
      expect(find.text('第41集'), findsOneWidget);
      expect(find.text('继续观看'), findsOneWidget);

      // Simulate returning from player after finishing Season 2 Episode 60 (latest).
      await container.read(seriesWatchAnchorsProvider.notifier).record(
            const SeriesWatchAnchor(
              seriesId: seriesId,
              episodeId: '$season2Id-ep-60',
              seasonId: season2Id,
              seasonNumber: 2,
              episodeNumber: 60,
              completed: true,
              updatedAtMs: 1797075000000,
            ),
          );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('第60集'), findsOneWidget);
      expect(find.text('上次看到'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
