import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:media_client/core/player/series_watch_anchor.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/services/series_watch_anchor_service.dart';

EmbyMediaItem _ep({
  required String id,
  String seriesId = 'series-1',
  String seasonId = 'season-1',
  int seasonNumber = 1,
  int indexNumber = 1,
  bool? played,
  double? playedPercentage,
  int? positionTicks,
  int? runTimeTicks = 12000000000, // 20 min
  DateTime? lastPlayedDate,
}) {
  return EmbyMediaItem(
    id: id,
    name: 'Episode $indexNumber',
    type: 'Episode',
    seriesId: seriesId,
    seasonId: seasonId,
    parentIndexNumber: seasonNumber,
    indexNumber: indexNumber,
    userDataPlayed: played,
    userDataPlayedPercentage: playedPercentage,
    userDataPlaybackPositionTicks: positionTicks,
    runTimeTicks: runTimeTicks,
    lastPlayedDate: lastPlayedDate,
  );
}

void main() {
  group('resolveSeriesLocateTarget', () {
    test('returns null when series has never been watched locally or remotely', () {
      final unwatched = _ep(
        id: 'ep-1',
        played: false,
        positionTicks: 0,
        lastPlayedDate: null,
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: null,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: unwatched,
          nextUpEpisode: null,
        ),
      );
      expect(target, isNull);
    });

    test('locates finished latest episode when Emby NextUp is empty (光阴之外/凡人修仙传)', () {
      final ep204 = _ep(
        id: 'ep-204',
        seasonId: 'season-1',
        seasonNumber: 1,
        indexNumber: 204,
        played: true,
        positionTicks: 0,
        lastPlayedDate: DateTime.utc(2026, 12, 12, 10, 42),
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: null,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: ep204,
          nextUpEpisode: null,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 'ep-204');
      expect(target.seasonId, 'season-1');
      expect(target.kind, SeriesLocateKind.lastWatched);
    });

    test('locates mid-progress episode even when Emby marks Played=true (沧元图/死神)', () {
      // Emby can return Played=true alongside non-zero PlaybackPositionTicks
      // (e.g. 51.7% or 83.8% watched).
      final ep41 = _ep(
        id: 'ep-41',
        seasonId: 'season-2',
        seasonNumber: 2,
        indexNumber: 41,
        played: true,
        playedPercentage: 51.7,
        positionTicks: 7394050000,
        lastPlayedDate: DateTime.utc(2026, 12, 12, 6, 29),
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: null,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: ep41,
          nextUpEpisode: ep41,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 'ep-41');
      expect(target.seasonId, 'season-2');
      expect(target.kind, SeriesLocateKind.inProgress);
    });

    test('advances to immediate next unwatched episode when Emby NextUp has it (剑来)', () {
      final ep5 = _ep(
        id: 'ep-5',
        indexNumber: 5,
        played: true,
        positionTicks: 0,
        lastPlayedDate: DateTime.utc(2026, 12, 10, 15, 41),
      );
      final ep6 = _ep(
        id: 'ep-6',
        indexNumber: 6,
        played: false,
        positionTicks: 0,
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: null,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: ep5,
          nextUpEpisode: ep6,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 'ep-6');
      expect(target.kind, SeriesLocateKind.nextEpisode);
    });

    test('advances across season boundary from S1 finale to S2E1', () {
      final s1e10 = _ep(
        id: 's1e10',
        seasonId: 'season-1',
        seasonNumber: 1,
        indexNumber: 10,
        played: true,
        positionTicks: 0,
        lastPlayedDate: DateTime.utc(2026, 12, 11, 10, 0),
      );
      final s2e1 = _ep(
        id: 's2e1',
        seasonId: 'season-2',
        seasonNumber: 2,
        indexNumber: 1,
        played: false,
        positionTicks: 0,
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: null,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: s1e10,
          nextUpEpisode: s2e1,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 's2e1');
      expect(target.seasonId, 'season-2');
      expect(target.kind, SeriesLocateKind.nextEpisode);
    });

    test('does not jump to unrelated season/episode when rewatching (风骚律师)', () {
      final s2e9 = _ep(
        id: 's2e9',
        seasonId: 'season-2',
        seasonNumber: 2,
        indexNumber: 9,
        played: true,
        positionTicks: 0,
        lastPlayedDate: DateTime.utc(2026, 12, 9, 16, 12),
      );
      final s4e4 = _ep(
        id: 's4e4',
        seasonId: 'season-4',
        seasonNumber: 4,
        indexNumber: 4,
        played: false,
        positionTicks: 0,
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: null,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: s2e9,
          nextUpEpisode: s4e4,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 's2e9');
      expect(target.seasonId, 'season-2');
      expect(target.kind, SeriesLocateKind.lastWatched);
    });

    test('prefers newer local anchor over stale Emby state immediately on return', () {
      final staleEmbyEp10 = _ep(
        id: 'ep-10',
        indexNumber: 10,
        played: true,
        positionTicks: 0,
        lastPlayedDate: DateTime.utc(2026, 12, 12, 8, 0),
      );
      final localEp12 = SeriesWatchAnchor(
        seriesId: 'series-1',
        episodeId: 'ep-12',
        seasonId: 'season-1',
        seasonNumber: 1,
        episodeNumber: 12,
        completed: true,
        updatedAtMs: DateTime.utc(2026, 12, 12, 11, 0).millisecondsSinceEpoch,
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: localEp12,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: staleEmbyEp10,
          nextUpEpisode: null,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 'ep-12');
      expect(target.kind, SeriesLocateKind.lastWatched);
    });

    test('advances locally to next unwatched episode in loaded season when local completed', () {
      final localEp5 = SeriesWatchAnchor(
        seriesId: 'series-1',
        episodeId: 'ep-5',
        seasonId: 'season-1',
        seasonNumber: 1,
        episodeNumber: 5,
        completed: true,
        updatedAtMs: DateTime.utc(2026, 12, 12, 11, 0).millisecondsSinceEpoch,
      );
      final seasonEps = [
        _ep(id: 'ep-5', indexNumber: 5, played: true),
        _ep(id: 'ep-6', indexNumber: 6, played: false),
      ];
      final target = resolveSeriesLocateTarget(
        localAnchor: localEp5,
        remote: null,
        currentSeasonEpisodes: seasonEps,
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 'ep-6');
      expect(target.kind, SeriesLocateKind.nextEpisode);
    });

    test('prefers newer Emby state when user watched on another device', () {
      final localEp5 = SeriesWatchAnchor(
        seriesId: 'series-1',
        episodeId: 'ep-5',
        seasonId: 'season-1',
        seasonNumber: 1,
        episodeNumber: 5,
        completed: true,
        updatedAtMs: DateTime.utc(2026, 12, 10, 10, 0).millisecondsSinceEpoch,
      );
      final remoteEp8 = _ep(
        id: 'ep-8',
        seasonId: 'season-2',
        seasonNumber: 2,
        indexNumber: 8,
        played: false,
        playedPercentage: 40.0,
        positionTicks: 4800000000,
        lastPlayedDate: DateTime.utc(2026, 12, 12, 12, 0),
      );
      final target = resolveSeriesLocateTarget(
        localAnchor: localEp5,
        remote: SeriesRemoteWatchState(
          lastPlayedEpisode: remoteEp8,
          nextUpEpisode: remoteEp8,
        ),
      );
      expect(target, isNotNull);
      expect(target!.episodeId, 'ep-8');
      expect(target.seasonId, 'season-2');
      expect(target.kind, SeriesLocateKind.inProgress);
    });

    test('handles SeriesWatchAnchor malformed JSON defensively', () {
      expect(SeriesWatchAnchor.fromJson({}), isNull);
      expect(
        SeriesWatchAnchor.fromJson({'seriesId': 's1', 'episodeId': ''}),
        isNull,
      );
      final ok = SeriesWatchAnchor.fromJson({
        'seriesId': 's1',
        'episodeId': 'e1',
        'seasonNumber': 2.0,
        'episodeNumber': 10,
        'completed': true,
        'updatedAtMs': 1700000000000,
      });
      expect(ok, isNotNull);
      expect(ok!.seasonNumber, 2);
      expect(ok.episodeNumber, 10);
      expect(ok.completed, isTrue);
    });
  });

  group('SeriesWatchAnchorService', () {
    test('persists, reloads, scopes by userId, and removes anchors', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorage(prefs, keyPrefix: 'test.');
      final svc = SeriesWatchAnchorService(storage);

      const anchor = SeriesWatchAnchor(
        seriesId: 'series-8799',
        episodeId: 'ep-11865',
        seasonId: 'season-9034',
        seasonNumber: 1,
        episodeNumber: 52,
        completed: true,
        updatedAtMs: 1797073112000,
        userId: 'user-a',
      );
      await svc.record(anchor);

      // Fresh service reading from same storage sees persisted anchor.
      final reloaded = SeriesWatchAnchorService(storage);
      final hit = reloaded.anchorForSeries('series-8799', userId: 'user-a');
      expect(hit, isNotNull);
      expect(hit!.episodeId, 'ep-11865');
      expect(hit.completed, isTrue);

      // Different user does not see user-a's anchor.
      expect(
        reloaded.anchorForSeries('series-8799', userId: 'user-b'),
        isNull,
      );

      await reloaded.remove('series-8799');
      expect(reloaded.anchorForSeries('series-8799', userId: 'user-a'), isNull);
    });

    test('recovers cleanly from corrupted JSON in LocalStorage', () async {
      SharedPreferences.setMockInitialValues({
        'test.${StorageKeys.seriesWatchAnchors}': '{not-valid-json',
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorage(prefs, keyPrefix: 'test.');
      final svc = SeriesWatchAnchorService(storage);
      expect(svc.loadAll(), isEmpty);
    });
  });
}
