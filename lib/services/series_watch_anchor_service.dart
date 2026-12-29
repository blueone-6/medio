import 'dart:convert';

import '../core/player/series_watch_anchor.dart';
import '../core/storage/local_storage.dart';

/// Persists per-series last watched episode anchors locally in [LocalStorage].
///
/// Complements Emby's server-side `DatePlayed` / `/Shows/NextUp` so series
/// detail screens can immediately locate the user's last watched episode even
/// when the latest episode is completed (where Emby `/Shows/NextUp` returns
/// empty) or before Emby finishes ingesting a stop report.
class SeriesWatchAnchorService {
  SeriesWatchAnchorService(this._storage);

  final LocalStorage _storage;

  static const int _maxSeries = 200;

  Map<String, SeriesWatchAnchor>? _cache;

  Map<String, SeriesWatchAnchor> _ensureLoaded() {
    final existing = _cache;
    if (existing != null) return existing;

    final loaded = <String, SeriesWatchAnchor>{};
    final raw = _storage.getString(StorageKeys.seriesWatchAnchors);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final value = entry.value;
            if (value is Map) {
              final anchor = SeriesWatchAnchor.fromJson(
                Map<String, dynamic>.from(
                  value.map((k, v) => MapEntry(k.toString(), v)),
                ),
              );
              if (anchor != null) {
                loaded[anchor.seriesId] = anchor;
              }
            }
          }
        }
      } catch (_) {
        // Malformed storage payload — start fresh without crashing.
      }
    }
    _cache = loaded;
    return loaded;
  }

  /// Returns an unmodifiable snapshot of all stored anchors keyed by seriesId.
  Map<String, SeriesWatchAnchor> loadAll() {
    return Map<String, SeriesWatchAnchor>.unmodifiable(_ensureLoaded());
  }

  /// Returns the stored anchor for [seriesId], optionally scoped to [userId].
  SeriesWatchAnchor? anchorForSeries(String seriesId, {String? userId}) {
    final anchor = _ensureLoaded()[seriesId];
    if (anchor == null) return null;
    if (userId != null &&
        userId.isNotEmpty &&
        anchor.userId != null &&
        anchor.userId!.isNotEmpty &&
        anchor.userId != userId) {
      return null;
    }
    return anchor;
  }

  /// Saves [anchor] for its series, updating the in-memory map synchronously
  /// and persisting to [LocalStorage].
  Future<void> record(SeriesWatchAnchor anchor) async {
    final map = _ensureLoaded();
    map[anchor.seriesId] = anchor;
    _pruneInPlace(map);
    await _persist(map);
  }

  /// Removes any locally stored anchor for [seriesId].
  Future<void> remove(String seriesId) async {
    final map = _ensureLoaded();
    if (map.remove(seriesId) == null) return;
    await _persist(map);
  }

  void _pruneInPlace(Map<String, SeriesWatchAnchor> map) {
    if (map.length <= _maxSeries) return;
    final sortedKeys = map.keys.toList()
      ..sort((a, b) => map[b]!.updatedAtMs.compareTo(map[a]!.updatedAtMs));
    for (final key in sortedKeys.skip(_maxSeries)) {
      map.remove(key);
    }
  }

  Future<void> _persist(Map<String, SeriesWatchAnchor> map) async {
    final encoded = <String, dynamic>{
      for (final entry in map.entries) entry.key: entry.value.toJson(),
    };
    await _storage.setString(
      StorageKeys.seriesWatchAnchors,
      jsonEncode(encoded),
    );
  }
}
