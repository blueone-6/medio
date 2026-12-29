/// Pure decision logic & per-series LRU memory for skipping intro / outro
/// and triggering the next-episode card.
library;

import 'dart:convert';

import '../../models/emby/emby_chapter.dart';

/// Maximum configurable intro/outro skip seconds (5 minutes).
const int skipIntroMaxSeconds = 300;
const int skipOutroMaxSeconds = 300;

/// Step increments for the player skip configuration sheet.
const int skipAdjustStepSeconds = 5;
const int skipAdjustCoarseStepSeconds = 15;

/// Maximum series entries kept in the LRU map.
const int seriesSkipMemoryMaxEntries = 100;

/// Lead time before the end of an episode to reveal the next-episode card
/// when no explicit outro lead or Emby Credits marker is present.
const Duration defaultNextEpisodeCardLead = Duration(seconds: 15);

/// Auto-next countdown seconds when an early outro (manual or Emby Credits)
/// triggers.
const int earlyOutroAutoNextCountdownSeconds = 10;

/// Clamps [seconds] into `[0, skipIntroMaxSeconds]`.
int clampSkipSeconds(int seconds, {int maxSeconds = skipIntroMaxSeconds}) =>
    seconds.clamp(0, maxSeconds);

/// Per-series skip configuration persisted in [StorageKeys.seriesSkipBySeries].
class SeriesSkipConfig {
  const SeriesSkipConfig({
    this.introSkipSeconds = 0,
    this.outroLeadSeconds = 0,
    this.autoSkipIntro = false,
  });

  final int introSkipSeconds;
  final int outroLeadSeconds;
  final bool autoSkipIntro;

  bool get isEmpty =>
      introSkipSeconds <= 0 && outroLeadSeconds <= 0 && !autoSkipIntro;

  SeriesSkipConfig copyWith({
    int? introSkipSeconds,
    int? outroLeadSeconds,
    bool? autoSkipIntro,
  }) {
    return SeriesSkipConfig(
      introSkipSeconds: clampSkipSeconds(
        introSkipSeconds ?? this.introSkipSeconds,
        maxSeconds: skipIntroMaxSeconds,
      ),
      outroLeadSeconds: clampSkipSeconds(
        outroLeadSeconds ?? this.outroLeadSeconds,
        maxSeconds: skipOutroMaxSeconds,
      ),
      autoSkipIntro: autoSkipIntro ?? this.autoSkipIntro,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (introSkipSeconds > 0) map['intro'] = introSkipSeconds;
    if (outroLeadSeconds > 0) map['outro'] = outroLeadSeconds;
    if (autoSkipIntro) map['auto'] = true;
    return map;
  }

  static SeriesSkipConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final introRaw = raw['intro'];
    final outroRaw = raw['outro'];
    final autoRaw = raw['auto'];

    final intro = introRaw is num
        ? clampSkipSeconds(introRaw.toInt(), maxSeconds: skipIntroMaxSeconds)
        : 0;
    final outro = outroRaw is num
        ? clampSkipSeconds(outroRaw.toInt(), maxSeconds: skipOutroMaxSeconds)
        : 0;
    final auto = autoRaw is bool ? autoRaw : false;

    final config = SeriesSkipConfig(
      introSkipSeconds: intro,
      outroLeadSeconds: outro,
      autoSkipIntro: auto,
    );
    return config.isEmpty ? null : config;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SeriesSkipConfig &&
          introSkipSeconds == other.introSkipSeconds &&
          outroLeadSeconds == other.outroLeadSeconds &&
          autoSkipIntro == other.autoSkipIntro;

  @override
  int get hashCode =>
      Object.hash(introSkipSeconds, outroLeadSeconds, autoSkipIntro);
}

/// Decodes `seriesId -> SeriesSkipConfig` JSON payload, ignoring malformed
/// entries while preserving insertion order (oldest-first, most-recent-last).
Map<String, SeriesSkipConfig> decodeSeriesSkipMemory(String? raw) {
  if (raw == null || raw.isEmpty) return <String, SeriesSkipConfig>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, SeriesSkipConfig>{};
    final out = <String, SeriesSkipConfig>{};
    decoded.forEach((key, value) {
      final seriesId = key?.toString().trim() ?? '';
      if (seriesId.isEmpty) return;
      final config = SeriesSkipConfig.fromJson(value);
      if (config != null) out[seriesId] = config;
    });
    return out;
  } catch (_) {
    return <String, SeriesSkipConfig>{};
  }
}

/// Encodes [memory] to compact JSON.
String encodeSeriesSkipMemory(Map<String, SeriesSkipConfig> memory) {
  final payload = <String, Map<String, dynamic>>{};
  memory.forEach((seriesId, config) {
    if (seriesId.isNotEmpty && !config.isEmpty) {
      payload[seriesId] = config.toJson();
    }
  });
  return jsonEncode(payload);
}

/// Returns an updated LRU-bounded map with [seriesId] updated to [config]
/// (or removed when [config] is null/empty).
Map<String, SeriesSkipConfig> seriesSkipMemoryWith(
  Map<String, SeriesSkipConfig> current,
  String seriesId,
  SeriesSkipConfig? config, {
  int maxEntries = seriesSkipMemoryMaxEntries,
}) {
  final next = Map<String, SeriesSkipConfig>.from(current);
  final key = seriesId.trim();
  if (key.isNotEmpty) {
    next.remove(key);
    if (config != null && !config.isEmpty) {
      next[key] = config.copyWith();
    }
  }
  final limit = maxEntries < 0 ? 0 : maxEntries;
  while (next.length > limit) {
    next.remove(next.keys.first);
  }
  return next;
}

/// Resolved intro window `[start, end)` for the current episode.
class SkipIntroWindow {
  const SkipIntroWindow({
    required this.start,
    required this.end,
    required this.fromMarker,
  });

  final Duration start;
  final Duration end;
  final bool fromMarker;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SkipIntroWindow &&
          start == other.start &&
          end == other.end &&
          fromMarker == other.fromMarker;

  @override
  int get hashCode => Object.hash(start, end, fromMarker);
}

/// Extracts an Emby/Jellyfin intro window solely from [chapters], if valid.
SkipIntroWindow? resolveMarkerIntroWindow({
  required List<EmbyChapter>? chapters,
  required Duration duration,
}) {
  if (chapters == null ||
      chapters.isEmpty ||
      duration < const Duration(seconds: 60)) {
    return null;
  }
  final sorted = [...chapters]
    ..sort((a, b) => a.startPositionTicks.compareTo(b.startPositionTicks));
  final maxEnd = duration - const Duration(seconds: 30);

  for (var i = 0; i < sorted.length; i++) {
    final c = sorted[i];
    if (!c.isIntroStart) continue;
    final start = c.startPosition;
    if (start >= maxEnd) continue;

    Duration? end;
    for (var j = i + 1; j < sorted.length; j++) {
      if (sorted[j].isIntroEnd) {
        end = sorted[j].startPosition;
        break;
      }
    }
    if (end == null && i + 1 < sorted.length) {
      final nextPos = sorted[i + 1].startPosition;
      final span = nextPos - start;
      if (span >= const Duration(seconds: 5) &&
          span <= const Duration(seconds: skipIntroMaxSeconds)) {
        end = nextPos;
      }
    }
    if (end == null) continue;
    final span = end - start;
    if (span >= const Duration(seconds: 5) && end < maxEnd) {
      return SkipIntroWindow(start: start, end: end, fromMarker: true);
    }
  }
  return null;
}

/// Extracts an Emby/Jellyfin credits start position from [chapters], if valid.
Duration? resolveMarkerCreditsStart({
  required List<EmbyChapter>? chapters,
  required Duration duration,
}) {
  if (chapters == null ||
      chapters.isEmpty ||
      duration < const Duration(seconds: 60)) {
    return null;
  }
  final minTrigger =
      Duration(milliseconds: (duration.inMilliseconds * 0.5).round());
  final maxTrigger = duration - const Duration(seconds: 5);

  Duration? best;
  for (final c in chapters) {
    if (!c.isCreditsStart) continue;
    final pos = c.startPosition;
    if (pos >= minTrigger && pos <= maxTrigger) {
      if (best == null || pos > best) {
        best = pos;
      }
    }
  }
  return best;
}

/// Resolves the active intro window for an episode (manual series config takes
/// precedence over Emby chapter markers).
SkipIntroWindow? resolveIntroWindow({
  List<EmbyChapter>? chapters,
  SeriesSkipConfig? seriesConfig,
  required Duration duration,
}) {
  if (duration < const Duration(seconds: 60)) return null;

  final manualSeconds = seriesConfig?.introSkipSeconds ?? 0;
  if (manualSeconds > 0) {
    final maxAllowedEnd = duration - const Duration(seconds: 30);
    if (maxAllowedEnd < const Duration(seconds: 5)) return null;
    final rawEnd = Duration(seconds: clampSkipSeconds(manualSeconds));
    final clampedEnd = rawEnd > maxAllowedEnd ? maxAllowedEnd : rawEnd;
    if (clampedEnd < const Duration(seconds: 5)) return null;
    return SkipIntroWindow(
      start: Duration.zero,
      end: clampedEnd,
      fromMarker: false,
    );
  }

  return resolveMarkerIntroWindow(chapters: chapters, duration: duration);
}

/// Resolves when the next-episode card should appear (`isEarlyOutro == true`
/// when driven by a manual outro lead or an Emby CreditsStart marker).
({Duration triggerAt, bool isEarlyOutro})? resolveOutroTrigger({
  List<EmbyChapter>? chapters,
  SeriesSkipConfig? seriesConfig,
  required Duration duration,
  required bool hasNextEpisode,
  required bool autoPlayNext,
}) {
  if (!hasNextEpisode || duration < const Duration(seconds: 60)) return null;

  final minTrigger =
      Duration(milliseconds: (duration.inMilliseconds * 0.5).round());

  final manualLead = seriesConfig?.outroLeadSeconds ?? 0;
  if (manualLead > 0) {
    final rawTrigger = duration -
        Duration(
          seconds: clampSkipSeconds(manualLead, maxSeconds: skipOutroMaxSeconds),
        );
    final triggerAt = rawTrigger < minTrigger ? minTrigger : rawTrigger;
    if (triggerAt >= duration - const Duration(seconds: 3)) return null;
    return (triggerAt: triggerAt, isEarlyOutro: true);
  }

  final markerCredits =
      resolveMarkerCreditsStart(chapters: chapters, duration: duration);
  if (markerCredits != null) {
    return (triggerAt: markerCredits, isEarlyOutro: true);
  }

  if (autoPlayNext) {
    return (
      triggerAt: duration - defaultNextEpisodeCardLead,
      isEarlyOutro: false,
    );
  }
  return null;
}

/// Effective auto-skip-intro toggle: when a series has explicit configuration,
/// respect its own `autoSkipIntro`; otherwise inherit [globalDefault].
bool resolveEffectiveAutoSkipIntro({
  SeriesSkipConfig? seriesConfig,
  required bool globalDefault,
}) {
  if (seriesConfig != null && !seriesConfig.isEmpty) {
    return seriesConfig.autoSkipIntro;
  }
  return globalDefault;
}

/// Whether the floating "跳过片头" pill should currently be visible.
bool shouldShowSkipIntroPill({
  required Duration position,
  required SkipIntroWindow? window,
  required bool dismissed,
  required bool alreadySkipped,
}) {
  if (window == null || dismissed || alreadySkipped) return false;
  final endMargin = window.end - const Duration(seconds: 2);
  if (endMargin <= window.start) return false;
  return position >= window.start && position < endMargin;
}

/// Whether playback should automatically jump over [window] right now.
bool shouldAutoSkipIntro({
  required Duration position,
  required SkipIntroWindow? window,
  required bool autoSkipEnabled,
  required bool alreadyAutoSkipped,
  required bool isResumingMidEpisode,
}) {
  if (!autoSkipEnabled ||
      alreadyAutoSkipped ||
      isResumingMidEpisode ||
      window == null) {
    return false;
  }
  final endMargin = window.end - const Duration(seconds: 2);
  if (endMargin <= window.start) return false;
  return position >= window.start && position < endMargin;
}

/// Formats seconds into a concise Chinese label (`关闭` / `45秒` / `1分30秒`).
String formatSkipSeconds(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  if (s == 0) return '关闭';
  final m = s ~/ 60;
  final rem = s % 60;
  if (m == 0) return '$rem秒';
  if (rem == 0) return '$m分';
  return '$m分$rem秒';
}

/// Formats [d] as `MM:SS` (or `HH:MM:SS` if ≥ 1h) for pill / sheet display.
String formatSkipClock(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  if (h > 0) {
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}
