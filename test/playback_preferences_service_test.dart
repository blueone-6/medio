import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/playback_preferences_store.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/services/playback_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('playback_preferences_store pure helpers', () {
    test('decodes, encodes, and ignores malformed JSON safely', () {
      expect(decodePlaybackPreferences(null), isEmpty);
      expect(decodePlaybackPreferences('not-json'), isEmpty);
      expect(decodePlaybackPreferences('[]'), isEmpty);

      final encoded = encodePlaybackPreferences(const {
        'a': PlaybackItemPreference(subtitle: 'emby:2', positionTicks: 500),
        'b': PlaybackItemPreference(subtitle: 'no'),
        'empty': PlaybackItemPreference(),
      });
      final decoded = decodePlaybackPreferences(encoded);
      expect(decoded.keys.toList(), ['a', 'b']);
      expect(decoded['a']?.subtitle, 'emby:2');
      expect(decoded['a']?.positionTicks, 500);
      expect(decoded['b']?.subtitle, 'no');
      expect(decoded['b']?.positionTicks, isNull);
    });

    test('evicts least-recently-updated items beyond maxEntries and promotes touched items', () {
      var map = <String, PlaybackItemPreference>{};
      map = playbackPreferencesWith(
        map,
        'item-1',
        const PlaybackItemPreference(subtitle: 'emby:1'),
        maxEntries: 3,
      );
      map = playbackPreferencesWith(
        map,
        'item-2',
        const PlaybackItemPreference(subtitle: 'emby:2'),
        maxEntries: 3,
      );
      map = playbackPreferencesWith(
        map,
        'item-3',
        const PlaybackItemPreference(subtitle: 'emby:3'),
        maxEntries: 3,
      );
      // Touch item-1 so item-2 becomes the oldest.
      map = playbackPreferencesWith(
        map,
        'item-1',
        const PlaybackItemPreference(subtitle: 'emby:1', positionTicks: 999),
        maxEntries: 3,
      );
      // Adding item-4 should evict item-2, keeping item-3, item-1, item-4.
      map = playbackPreferencesWith(
        map,
        'item-4',
        const PlaybackItemPreference(subtitle: 'emby:4'),
        maxEntries: 3,
      );
      expect(map.keys.toList(), ['item-3', 'item-1', 'item-4']);
    });
  });

  group('PlaybackPreferencesService', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('stores all per-item preferences in a single JSON key with LRU eviction', () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorage(prefs, keyPrefix: 'full.');
      final svc = PlaybackPreferencesService(storage, maxEntries: 2);

      await svc.setSubtitleSelection('a', 'emby:1');
      await svc.setPlaybackPositionTicks('a', 10000);
      await svc.setSubtitleSelection('b', 'no');
      await svc.setPlaybackPositionTicks('c', 30000);

      // 'a' was evicted when 'c' arrived (cap = 2).
      expect(svc.getSubtitleSelection('a'), isNull);
      expect(svc.getPlaybackPositionTicks('a'), isNull);
      expect(svc.getSubtitleSelection('b'), 'no');
      expect(svc.getPlaybackPositionTicks('c'), 30000);

      // Only one logical key is stored in SharedPreferences.
      expect(prefs.getKeys(), {'full.${StorageKeys.playbackPreferences}'});

      // Clearing both fields removes the item cleanly; clearing all removes key.
      await svc.setSubtitleSelection('b', null);
      await svc.setPlaybackPositionTicks('c', null);
      expect(prefs.getKeys(), isEmpty);
    });

    test('migrates legacy per-item keys into single JSON key and deletes old keys', () async {
      SharedPreferences.setMockInitialValues({
        'full.playback_subtitle_item1': 'track:zh',
        'full.playback_position_ticks_item1': 420000,
        'full.playback_subtitle_item2': 'no',
        // Other namespace must remain untouched.
        'community.playback_subtitle_item1': 'auto',
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorage(prefs, keyPrefix: 'full.');
      final svc = PlaybackPreferencesService(storage);

      // Fallback reads work even before migration runs.
      expect(svc.getSubtitleSelection('item1'), 'track:zh');
      expect(svc.getPlaybackPositionTicks('item1'), 420000);

      final migratedCount = await svc.migrateLegacyKeys();
      expect(migratedCount, 3);

      // Data preserved in new single key.
      expect(svc.getSubtitleSelection('item1'), 'track:zh');
      expect(svc.getPlaybackPositionTicks('item1'), 420000);
      expect(svc.getSubtitleSelection('item2'), 'no');

      // Legacy keys in 'full.' removed, while 'community.' untouched.
      expect(prefs.containsKey('full.playback_subtitle_item1'), isFalse);
      expect(prefs.containsKey('full.playback_position_ticks_item1'), isFalse);
      expect(prefs.containsKey('full.playback_subtitle_item2'), isFalse);
      expect(prefs.containsKey('full.${StorageKeys.playbackPreferences}'), isTrue);
      expect(prefs.getString('community.playback_subtitle_item1'), 'auto');

      // Second migration is a no-op.
      expect(await svc.migrateLegacyKeys(), 0);
    });

    test('writing one field preserves sibling legacy field and removes legacy keys for that item', () async {
      SharedPreferences.setMockInitialValues({
        'full.playback_subtitle_ep1': 'emby:5',
        'full.playback_position_ticks_ep1': 123456,
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorage(prefs, keyPrefix: 'full.');
      final svc = PlaybackPreferencesService(storage);

      await svc.setPlaybackPositionTicks('ep1', 999999);

      expect(svc.getSubtitleSelection('ep1'), 'emby:5');
      expect(svc.getPlaybackPositionTicks('ep1'), 999999);
      expect(prefs.containsKey('full.playback_subtitle_ep1'), isFalse);
      expect(prefs.containsKey('full.playback_position_ticks_ep1'), isFalse);
    });
  });
}
