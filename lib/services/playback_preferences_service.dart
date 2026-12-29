import '../core/player/playback_preferences_store.dart';
import '../core/storage/local_storage.dart';

/// Persisted per-item playback UI choices (subtitle track, local resume ticks).
///
/// Backed by a single LRU-bounded JSON map ([StorageKeys.playbackPreferences])
/// so SharedPreferences key counts stay O(1) regardless of library size.
/// Legacy per-item keys (`playback_subtitle_*`, `playback_position_ticks_*`)
/// are transparently read as fallback and migrated/cleaned up via
/// [migrateLegacyKeys] or on item write.
class PlaybackPreferencesService {
  PlaybackPreferencesService(
    this._storage, {
    int maxEntries = playbackPreferencesMaxEntries,
  }) : _maxEntries = maxEntries;

  final LocalStorage _storage;
  final int _maxEntries;

  static const subtitleOff = 'no';
  static const subtitleAuto = 'auto';
  static const subtitleEmbyPrefix = 'emby:';
  static const subtitleTrackPrefix = 'track:';

  static const _legacySubtitlePrefix = 'playback_subtitle_';
  static const _legacyPositionPrefix = 'playback_position_ticks_';

  static String _legacySubtitleKey(String itemId) =>
      '$_legacySubtitlePrefix$itemId';
  static String _legacyPositionKey(String itemId) =>
      '$_legacyPositionPrefix$itemId';

  String? _cachedRaw;
  Map<String, PlaybackItemPreference> _cachedMap =
      const <String, PlaybackItemPreference>{};

  Map<String, PlaybackItemPreference> _readMap() {
    final raw = _storage.getString(StorageKeys.playbackPreferences);
    if (_cachedRaw != raw) {
      _cachedMap = decodePlaybackPreferences(raw);
      _cachedRaw = raw;
    }
    return _cachedMap;
  }

  Future<void> _writeMap(Map<String, PlaybackItemPreference> next) async {
    if (next.isEmpty) {
      await _storage.setString(StorageKeys.playbackPreferences, null);
      _cachedRaw = null;
      _cachedMap = const <String, PlaybackItemPreference>{};
      return;
    }
    final encoded = encodePlaybackPreferences(next);
    await _storage.setString(StorageKeys.playbackPreferences, encoded);
    _cachedRaw = encoded;
    _cachedMap = next;
  }

  String? getSubtitleSelection(String itemId) {
    if (itemId.isEmpty) return null;
    final map = _readMap();
    final entry = map[itemId];
    if (entry?.subtitle != null) return entry!.subtitle;
    return _storage.getString(_legacySubtitleKey(itemId));
  }

  Future<void> setSubtitleSelection(String itemId, String? selection) async {
    if (itemId.isEmpty) return;
    final normalized =
        (selection != null && selection.isNotEmpty) ? selection : null;
    final current = _readMap();
    final existing = current[itemId];
    // Preserve any unmigrated legacy position ticks for this item before
    // removing legacy keys.
    final preservedTicks = existing?.positionTicks ??
        _storage.getInt(_legacyPositionKey(itemId));
    final updated = PlaybackItemPreference(
      subtitle: normalized,
      positionTicks: preservedTicks,
    );
    final next = playbackPreferencesWith(
      current,
      itemId,
      updated,
      maxEntries: _maxEntries,
    );
    await _writeMap(next);
    await _removeLegacyForItem(itemId);
  }

  int? getPlaybackPositionTicks(String itemId) {
    if (itemId.isEmpty) return null;
    final map = _readMap();
    final entry = map[itemId];
    if (entry?.positionTicks != null) return entry!.positionTicks;
    return _storage.getInt(_legacyPositionKey(itemId));
  }

  Future<void> setPlaybackPositionTicks(String itemId, int? ticks) async {
    if (itemId.isEmpty) return;
    final current = _readMap();
    final existing = current[itemId];
    // Preserve any unmigrated legacy subtitle selection for this item before
    // removing legacy keys.
    final preservedSubtitle = existing?.subtitle ??
        _storage.getString(_legacySubtitleKey(itemId));
    final updated = PlaybackItemPreference(
      subtitle: preservedSubtitle,
      positionTicks: ticks,
    );
    final next = playbackPreferencesWith(
      current,
      itemId,
      updated,
      maxEntries: _maxEntries,
    );
    await _writeMap(next);
    await _removeLegacyForItem(itemId);
  }

  /// One-time migration that folds all legacy per-item SharedPreferences keys
  /// (`playback_subtitle_*` and `playback_position_ticks_*`) into the single
  /// LRU-bounded JSON key and removes the old keys after persistence succeeds.
  ///
  /// Returns the number of legacy keys migrated and removed.
  Future<int> migrateLegacyKeys() async {
    final legacySubKeys =
        _storage.keysWithPrefix(_legacySubtitlePrefix).toList();
    final legacyPosKeys =
        _storage.keysWithPrefix(_legacyPositionPrefix).toList();
    if (legacySubKeys.isEmpty && legacyPosKeys.isEmpty) return 0;

    final current = _readMap();
    final legacyByItem = <String, PlaybackItemPreference>{};

    for (final key in legacySubKeys) {
      final itemId = key.substring(_legacySubtitlePrefix.length);
      if (itemId.isEmpty) continue;
      final sub = _storage.getString(key);
      if (sub == null || sub.isEmpty) continue;
      final prev = legacyByItem[itemId] ?? const PlaybackItemPreference();
      legacyByItem[itemId] = prev.copyWith(subtitle: sub);
    }

    for (final key in legacyPosKeys) {
      final itemId = key.substring(_legacyPositionPrefix.length);
      if (itemId.isEmpty) continue;
      final ticks = _storage.getInt(key);
      if (ticks == null) continue;
      final prev = legacyByItem[itemId] ?? const PlaybackItemPreference();
      legacyByItem[itemId] = prev.copyWith(positionTicks: ticks);
    }

    // Place legacy items first, then overlay any already-migrated newer entries
    // so newer JSON values always win and stay at the most-recent LRU tail.
    var merged = <String, PlaybackItemPreference>{};
    for (final entry in legacyByItem.entries) {
      merged = playbackPreferencesWith(
        merged,
        entry.key,
        entry.value,
        maxEntries: _maxEntries,
      );
    }
    for (final entry in current.entries) {
      final legacy = legacyByItem[entry.key];
      final combined = PlaybackItemPreference(
        subtitle: entry.value.subtitle ?? legacy?.subtitle,
        positionTicks: entry.value.positionTicks ?? legacy?.positionTicks,
      );
      merged = playbackPreferencesWith(
        merged,
        entry.key,
        combined,
        maxEntries: _maxEntries,
      );
    }

    await _writeMap(merged);

    for (final key in legacySubKeys) {
      await _storage.remove(key);
    }
    for (final key in legacyPosKeys) {
      await _storage.remove(key);
    }
    return legacySubKeys.length + legacyPosKeys.length;
  }

  Future<void> _removeLegacyForItem(String itemId) async {
    final subKey = _legacySubtitleKey(itemId);
    if (_storage.getString(subKey) != null) {
      await _storage.remove(subKey);
    }
    final posKey = _legacyPositionKey(itemId);
    if (_storage.getInt(posKey) != null) {
      await _storage.remove(posKey);
    }
  }

  static String selectionForEmbyIndex(int index) => '$subtitleEmbyPrefix$index';

  static String selectionForTrack(String trackId) =>
      '$subtitleTrackPrefix$trackId';
}
