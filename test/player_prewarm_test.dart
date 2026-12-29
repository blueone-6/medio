import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/playback_prewarm.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/models/emby/emby_playback_info.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:media_client/utils/player_route.dart';
import 'package:shared_preferences/shared_preferences.dart';

EmbyPlaybackInfo _info() => const EmbyPlaybackInfo(
      playSessionId: 'ps',
      mediaSourceId: 'ms',
      streamUrl: 'https://cdn.example/a.mkv',
    );

EmbyMediaItem _item({String id = '1'}) =>
    EmbyMediaItem(id: id, name: 'ep', type: 'Episode');

/// Counts the cold calls so a hit/miss is observable without a server.
class _CountingEmby extends EmbyService {
  _CountingEmby(super.settings);

  int infoCalls = 0;
  int itemCalls = 0;

  @override
  Future<EmbyPlaybackInfo> getPlaybackInfo(
    String itemId, {
    int startTimeTicks = 0,
  }) async {
    infoCalls++;
    return _info();
  }

  @override
  Future<EmbyMediaItem> getItemForPlayer(String itemId) async {
    itemCalls++;
    return _item(id: itemId);
  }
}

void main() {
  group('playerStartTimeTicks', () {
    test('no item returns 0', () {
      expect(playerStartTimeTicks(null), 0);
    });

    test('unwatched percentage with a position still uses the ticks', () {
      // The route carries the ticks whenever they exist (Emby reports a
      // position with PlayedPercentage 0), so prewarm must key on them too.
      const item = EmbyMediaItem(
        id: '1',
        name: 'ep',
        type: 'Episode',
        userDataPlayedPercentage: 0,
        userDataPlaybackPositionTicks: 10000000,
      );
      expect(playerStartTimeTicks(item), 10000000);
    });

    test('partially watched returns position ticks', () {
      const item = EmbyMediaItem(
        id: '1',
        name: 'ep',
        type: 'Episode',
        userDataPlayedPercentage: 42,
        userDataPlaybackPositionTicks: 1230000000,
      );
      expect(playerStartTimeTicks(item), 1230000000);
    });

    test('nearly watched still uses the ticks, matching the route', () {
      const item = EmbyMediaItem(
        id: '1',
        name: 'ep',
        type: 'Episode',
        userDataPlayedPercentage: 99.6,
        userDataPlaybackPositionTicks: 1230000000,
      );
      expect(playerStartTimeTicks(item), 1230000000);
    });

    test('no position ticks returns 0', () {
      const item = EmbyMediaItem(
        id: '1',
        name: 'ep',
        type: 'Episode',
        userDataPlayedPercentage: 10,
      );
      expect(playerStartTimeTicks(item), 0);
    });

    test('warm ticks equal the ticks the player route carries', () {
      // Prewarm keys its cache on (itemId, ticks) and the player keys its lookup
      // on the route's `positionTicks`; if these two ever disagree the warm is
      // silently never used and the player pays a cold PlaybackInfo.
      for (final ticks in [0, 1230000000, 9990000000]) {
        for (final pct in [0.0, 1.0, 42.0, 99.5, 99.9, null]) {
          final item = EmbyMediaItem(
            id: '1',
            name: 'ep',
            type: 'Episode',
            userDataPlayedPercentage: pct,
            userDataPlaybackPositionTicks: ticks == 0 ? null : ticks,
          );
          final uri = Uri.parse(playerRouteForItem(item.id, item: item));
          final routeTicks =
              int.tryParse(uri.queryParameters['positionTicks'] ?? '') ?? 0;
          expect(
            playerStartTimeTicks(item),
            routeTicks,
            reason: 'pct=$pct ticks=$ticks',
          );
        }
      }
    });
  });

  group('PlaybackPrewarm.resolve', () {
    late _CountingEmby emby;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();
      emby = _CountingEmby(SettingsService(storage));
    });

    setUp(PlaybackPrewarm.clear);

    test('a warm entry for the same ticks is used without cold calls',
        () async {
      PlaybackPrewarm.debugPut(
        'item',
        0,
        WarmPlayback.forTest(
          info: Future.value(_info()),
          item: Future.value(_item()),
        ),
      );

      final seed = await PlaybackPrewarm.resolve(
        emby: emby,
        itemId: 'item',
        startTimeTicks: 0,
      );

      expect(seed.fromWarm, isTrue);
      expect(emby.infoCalls, 0, reason: 'the warm entry was not reused');
      expect(emby.itemCalls, 0);
      expect(seed.info.mediaSourceId, 'ms');
    });

    test('a different start position misses and refetches', () async {
      PlaybackPrewarm.debugPut(
        'item',
        0,
        WarmPlayback.forTest(
          info: Future.value(_info()),
          item: Future.value(_item()),
        ),
      );

      final seed = await PlaybackPrewarm.resolve(
        emby: emby,
        itemId: 'item',
        startTimeTicks: 1230000000,
      );

      expect(seed.fromWarm, isFalse);
      expect(emby.infoCalls, 1);
      expect(emby.itemCalls, 1);
    });

    test('expired and failed entries fall back instead of being returned',
        () async {
      PlaybackPrewarm.debugPut(
        'item',
        0,
        WarmPlayback.forTest(
          info: Future.value(_info()),
          item: Future.value(_item()),
          warmedAt: DateTime.now().subtract(
            PlaybackPrewarm.ttl + const Duration(seconds: 1),
          ),
        ),
      );
      final expired = await PlaybackPrewarm.resolve(
        emby: emby,
        itemId: 'item',
        startTimeTicks: 0,
      );
      expect(expired.fromWarm, isFalse);

      final failed = WarmPlayback.forTest(
        info: Future.value(_info()),
        item: Future.value(_item()),
      )..failed = true;
      PlaybackPrewarm.debugPut('item', 0, failed);
      final missed = await PlaybackPrewarm.resolve(
        emby: emby,
        itemId: 'item',
        startTimeTicks: 0,
      );
      expect(missed.fromWarm, isFalse);
    });
  });

  group('PlaybackPrewarm cache', () {
    setUp(PlaybackPrewarm.clear);

    test('take is single-use', () {
      PlaybackPrewarm.debugPut(
        'item',
        0,
        WarmPlayback.forTest(
          info: Future.value(_info()),
          item: Future.value(_item()),
        ),
      );
      expect(PlaybackPrewarm.take('item', 0), isNotNull);
      expect(PlaybackPrewarm.take('item', 0), isNull);
      expect(PlaybackPrewarm.debugEntryCount, 0);
    });

    test('expired entries are not reused', () {
      PlaybackPrewarm.debugPut(
        'item',
        0,
        WarmPlayback.forTest(
          info: Future.value(_info()),
          item: Future.value(_item()),
          warmedAt: DateTime.now().subtract(
            PlaybackPrewarm.ttl + const Duration(seconds: 1),
          ),
        ),
      );
      expect(PlaybackPrewarm.take('item', 0), isNull);
    });

    test('keys on start ticks, not just the item id', () {
      PlaybackPrewarm.debugPut(
        'item',
        0,
        WarmPlayback.forTest(
          info: Future.value(_info()),
          item: Future.value(_item()),
        ),
      );
      expect(PlaybackPrewarm.take('item', 123), isNull);
      expect(PlaybackPrewarm.take('item', 0), isNotNull);
    });

    test('failed entries are dropped instead of being returned', () {
      final failed = WarmPlayback.forTest(
        info: Future.value(_info()),
        item: Future.value(_item()),
      )..failed = true;
      PlaybackPrewarm.debugPut('item', 0, failed);
      expect(PlaybackPrewarm.take('item', 0), isNull);
      expect(PlaybackPrewarm.debugEntryCount, 0);
    });
  });
}
