/// Bounded LRU JSON serialization for per-item playback preferences
/// (subtitle selection and last known playback position ticks).
///
/// Replaces unbounded per-item `SharedPreferences` keys (`playback_subtitle_*`
/// and `playback_position_ticks_*`) with a single JSON map capped at
/// [playbackPreferencesMaxEntries] entries in most-recently-updated-last order.
library;

import 'dart:convert';

/// Maximum number of media items retained in the single-key preferences map.
const int playbackPreferencesMaxEntries = 200;

/// Per-item persisted playback preferences.
class PlaybackItemPreference {
  const PlaybackItemPreference({
    this.subtitle,
    this.positionTicks,
  });

  final String? subtitle;
  final int? positionTicks;

  bool get isEmpty =>
      (subtitle == null || subtitle!.isEmpty) && positionTicks == null;

  PlaybackItemPreference copyWith({
    String? subtitle,
    bool clearSubtitle = false,
    int? positionTicks,
    bool clearPositionTicks = false,
  }) {
    return PlaybackItemPreference(
      subtitle: clearSubtitle ? null : (subtitle ?? this.subtitle),
      positionTicks:
          clearPositionTicks ? null : (positionTicks ?? this.positionTicks),
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (subtitle != null && subtitle!.isNotEmpty) {
      map['sub'] = subtitle;
    }
    if (positionTicks != null) {
      map['pos'] = positionTicks;
    }
    return map;
  }

  static PlaybackItemPreference? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final subRaw = raw['sub'];
    final posRaw = raw['pos'];
    final subtitle =
        subRaw is String && subRaw.isNotEmpty ? subRaw : null;
    final positionTicks = posRaw is num ? posRaw.toInt() : null;
    final pref = PlaybackItemPreference(
      subtitle: subtitle,
      positionTicks: positionTicks,
    );
    return pref.isEmpty ? null : pref;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlaybackItemPreference &&
          subtitle == other.subtitle &&
          positionTicks == other.positionTicks;

  @override
  int get hashCode => Object.hash(subtitle, positionTicks);
}

/// Decodes the stored `itemId -> PlaybackItemPreference` JSON payload,
/// ignoring malformed entries while preserving insertion order.
Map<String, PlaybackItemPreference> decodePlaybackPreferences(String? raw) {
  if (raw == null || raw.isEmpty) return <String, PlaybackItemPreference>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, PlaybackItemPreference>{};
    final out = <String, PlaybackItemPreference>{};
    decoded.forEach((key, value) {
      final itemId = key?.toString() ?? '';
      if (itemId.isEmpty) return;
      final pref = PlaybackItemPreference.fromJson(value);
      if (pref != null) out[itemId] = pref;
    });
    return out;
  } catch (_) {
    return <String, PlaybackItemPreference>{};
  }
}

/// Encodes [preferences] to a compact JSON string.
String encodePlaybackPreferences(
  Map<String, PlaybackItemPreference> preferences,
) {
  final payload = <String, Map<String, dynamic>>{};
  preferences.forEach((itemId, pref) {
    if (itemId.isNotEmpty && !pref.isEmpty) {
      payload[itemId] = pref.toJson();
    }
  });
  return jsonEncode(payload);
}

/// Returns a new LRU-bounded map with [itemId] moved to the most-recent tail
/// and updated to [preference] (or removed if [preference] is empty/null).
Map<String, PlaybackItemPreference> playbackPreferencesWith(
  Map<String, PlaybackItemPreference> current,
  String itemId,
  PlaybackItemPreference? preference, {
  int maxEntries = playbackPreferencesMaxEntries,
}) {
  final next = Map<String, PlaybackItemPreference>.from(current);
  if (itemId.isEmpty) return _trimToLimit(next, maxEntries);
  next.remove(itemId);
  if (preference != null && !preference.isEmpty) {
    next[itemId] = preference;
  }
  return _trimToLimit(next, maxEntries);
}

Map<String, PlaybackItemPreference> _trimToLimit(
  Map<String, PlaybackItemPreference> map,
  int maxEntries,
) {
  final limit = maxEntries < 0 ? 0 : maxEntries;
  while (map.length > limit) {
    map.remove(map.keys.first);
  }
  return map;
}
