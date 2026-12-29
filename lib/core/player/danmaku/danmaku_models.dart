/// Core immutable data models and persisted configuration for the cinema-restrained
/// danmaku (bullet comments) overlay.
library;

import 'dart:convert';
import 'dart:ui' show Color;

/// Display mode of a single danmaku comment.
enum DanmakuMode {
  /// Standard right-to-left scrolling comment (DandanPlay/Bilibili modes 1/2/3).
  scroll,

  /// Centered fixed comment near the top of the frame (mode 5).
  top,

  /// Centered fixed comment near the bottom of the frame (mode 4).
  bottom,
}

/// A single parsed danmaku comment item.
class DanmakuItem {
  const DanmakuItem({
    required this.id,
    required this.timeSeconds,
    required this.mode,
    required this.colorValue,
    required this.text,
  });

  /// Stable comment identifier (`cid` from API, or synthetic index fallback).
  final int id;

  /// Playback timestamp in seconds when this comment enters the screen.
  final double timeSeconds;

  /// Scroll / top-fixed / bottom-fixed placement mode.
  final DanmakuMode mode;

  /// 24-bit RGB color (e.g. `0xFFFFFF`), stored as ARGB `0xFFRRGGBB`.
  final int colorValue;

  /// Cleaned single-line display text.
  final String text;

  Color get color => Color(colorValue);

  /// Parses a single DandanPlay comment JSON entry (`{cid, p, m}`).
  ///
  /// Supports both DandanPlay's native 4-part `p` format:
  ///   `time,mode,color,uid`
  /// and Bilibili-style 8-part `p` format returned by some compatible proxies:
  ///   `time,mode,fontSize,color,timestamp,pool,uid,rowId`
  ///
  /// Returns `null` for malformed entries or empty text so corrupt server data
  /// never interrupts playback.
  static DanmakuItem? fromDandanPlayJson(Object? raw, {int fallbackId = 0}) {
    if (raw is! Map) return null;
    final rawText = raw['m'] ?? raw['text'] ?? raw['content'];
    if (rawText is! String) return null;
    final cleaned = _cleanDanmakuText(rawText);
    if (cleaned.isEmpty) return null;

    final pRaw = raw['p'];
    if (pRaw is! String || pRaw.trim().isEmpty) return null;
    final parts = pRaw.split(',');
    if (parts.length < 2) return null;

    final time = double.tryParse(parts[0].trim());
    if (time == null || time.isNaN || time.isInfinite || time < 0) {
      return null;
    }

    final modeCode = int.tryParse(parts[1].trim()) ?? 1;
    final mode = switch (modeCode) {
      5 => DanmakuMode.top,
      4 => DanmakuMode.bottom,
      _ => DanmakuMode.scroll,
    };

    // Native DandanPlay has 4 fields: [time, mode, color, uid].
    // Bilibili-style proxies have 6-8 fields: [time, mode, fontSize, color, ...].
    int rawColor = 0xFFFFFF;
    if (parts.length >= 6) {
      rawColor = int.tryParse(parts[3].trim()) ?? 0xFFFFFF;
    } else if (parts.length >= 3) {
      rawColor = int.tryParse(parts[2].trim()) ?? 0xFFFFFF;
    }
    final rgb = rawColor & 0xFFFFFF;

    final cidRaw = raw['cid'] ?? raw['id'];
    final id = cidRaw is num
        ? cidRaw.toInt()
        : (int.tryParse(cidRaw?.toString() ?? '') ?? fallbackId);

    return DanmakuItem(
      id: id,
      timeSeconds: time,
      mode: mode,
      colorValue: 0xFF000000 | rgb,
      text: cleaned,
    );
  }
}

String _cleanDanmakuText(String raw) {
  // Collapse newlines/control characters into spaces so a single comment never
  // spans multiple lanes vertically.
  final collapsed = raw
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '')
      .trim();
  if (collapsed.isEmpty) return '';
  if (collapsed.length > 80) {
    return '${collapsed.substring(0, 80)}…';
  }
  return collapsed;
}

/// One episode candidate returned by DandanPlay `/api/v2/search/episodes`.
class DanmakuEpisodeMatch {
  const DanmakuEpisodeMatch({
    required this.episodeId,
    required this.episodeTitle,
  });

  final int episodeId;
  final String episodeTitle;

  static DanmakuEpisodeMatch? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final idRaw = raw['episodeId'];
    final id = idRaw is num
        ? idRaw.toInt()
        : int.tryParse(idRaw?.toString() ?? '');
    if (id == null || id <= 0) return null;
    final title = (raw['episodeTitle'] ?? '').toString().trim();
    return DanmakuEpisodeMatch(
      episodeId: id,
      episodeTitle: title.isEmpty ? 'Episode $id' : title,
    );
  }
}

/// One anime/series group returned by DandanPlay `/api/v2/search/episodes`.
class DanmakuAnimeMatch {
  const DanmakuAnimeMatch({
    required this.animeId,
    required this.animeTitle,
    this.type = '',
    this.typeDescription = '',
    this.episodes = const [],
  });

  final int animeId;
  final String animeTitle;
  final String type;
  final String typeDescription;
  final List<DanmakuEpisodeMatch> episodes;

  bool get isMovieLike {
    final t = type.toLowerCase();
    final d = typeDescription.toLowerCase();
    return t == 'movie' || d.contains('电影') || d.contains('剧场版');
  }

  static DanmakuAnimeMatch? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final idRaw = raw['animeId'];
    final id = idRaw is num
        ? idRaw.toInt()
        : int.tryParse(idRaw?.toString() ?? '');
    if (id == null || id <= 0) return null;
    final title = (raw['animeTitle'] ?? '').toString().trim();
    if (title.isEmpty) return null;
    final rawEpisodes = raw['episodes'];
    final episodes = <DanmakuEpisodeMatch>[];
    if (rawEpisodes is List) {
      for (final e in rawEpisodes) {
        final parsed = DanmakuEpisodeMatch.fromJson(e);
        if (parsed != null) episodes.add(parsed);
      }
    }
    return DanmakuAnimeMatch(
      animeId: id,
      animeTitle: title,
      type: (raw['type'] ?? '').toString().trim(),
      typeDescription: (raw['typeDescription'] ?? '').toString().trim(),
      episodes: episodes,
    );
  }
}

/// Selected episode match paired with its parent anime title.
class DanmakuMatchedTarget {
  const DanmakuMatchedTarget({
    required this.animeId,
    required this.animeTitle,
    required this.episodeId,
    required this.episodeTitle,
  });

  final int animeId;
  final String animeTitle;
  final int episodeId;
  final String episodeTitle;

  String get displayLabel {
    if (episodeTitle.isEmpty || episodeTitle == animeTitle) {
      return animeTitle;
    }
    return '$animeTitle · $episodeTitle';
  }
}

/// Outcome of loading danmaku for a playback item.
class DanmakuLoadResult {
  const DanmakuLoadResult({
    this.target,
    this.comments = const [],
    this.candidates = const [],
    this.errorMessage,
    this.requiresAuth = false,
  });

  final DanmakuMatchedTarget? target;
  final List<DanmakuItem> comments;
  final List<DanmakuAnimeMatch> candidates;
  final String? errorMessage;
  final bool requiresAuth;

  bool get hasComments => comments.isNotEmpty;
}

/// Default DandanPlay API v2 base URL.
const String defaultDanmakuApiBaseUrl = 'https://api.dandanplay.net';

/// Persisted user preferences for the cinema-restrained danmaku overlay.
///
/// Defaults intentionally embody "私人影院" restraint:
/// - Off by default (`enabled: false`), remembered once toggled
/// - Low opacity (`0.62`) so the video picture stays the hero
/// - Top 45% region (`topAreaFraction: 0.45`) so bottom subtitles stay clear
/// - Bottom-fixed danmaku disabled by default to avoid subtitle overlap
class DanmakuConfig {
  const DanmakuConfig({
    this.enabled = false,
    this.opacity = 0.62,
    this.topAreaFraction = 0.45,
    this.fontSize = 18.0,
    this.speed = 1.0,
    this.density = 0.65,
    this.allowTopFixed = true,
    this.allowBottomFixed = false,
    this.preferMonochrome = false,
  });

  static const double minOpacity = 0.25;
  static const double maxOpacity = 0.95;

  static const double minTopAreaFraction = 0.25;
  static const double maxTopAreaFraction = 0.75;

  static const double minFontSize = 14.0;
  static const double maxFontSize = 28.0;

  static const double minSpeed = 0.6;
  static const double maxSpeed = 1.6;

  static const double minDensity = 0.25;
  static const double maxDensity = 1.0;

  final bool enabled;
  final double opacity;
  final double topAreaFraction;
  final double fontSize;
  final double speed;
  final double density;
  final bool allowTopFixed;
  final bool allowBottomFixed;
  final bool preferMonochrome;

  DanmakuConfig copyWith({
    bool? enabled,
    double? opacity,
    double? topAreaFraction,
    double? fontSize,
    double? speed,
    double? density,
    bool? allowTopFixed,
    bool? allowBottomFixed,
    bool? preferMonochrome,
  }) {
    return DanmakuConfig(
      enabled: enabled ?? this.enabled,
      opacity: (opacity ?? this.opacity).clamp(minOpacity, maxOpacity),
      topAreaFraction: (topAreaFraction ?? this.topAreaFraction)
          .clamp(minTopAreaFraction, maxTopAreaFraction),
      fontSize: (fontSize ?? this.fontSize).clamp(minFontSize, maxFontSize),
      speed: (speed ?? this.speed).clamp(minSpeed, maxSpeed),
      density: (density ?? this.density).clamp(minDensity, maxDensity),
      allowTopFixed: allowTopFixed ?? this.allowTopFixed,
      allowBottomFixed: allowBottomFixed ?? this.allowBottomFixed,
      preferMonochrome: preferMonochrome ?? this.preferMonochrome,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'opacity': opacity,
        'topAreaFraction': topAreaFraction,
        'fontSize': fontSize,
        'speed': speed,
        'density': density,
        'allowTopFixed': allowTopFixed,
        'allowBottomFixed': allowBottomFixed,
        'preferMonochrome': preferMonochrome,
      };

  String encode() => jsonEncode(toJson());

  static DanmakuConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const DanmakuConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const DanmakuConfig();
      return fromJson(decoded);
    } catch (_) {
      return const DanmakuConfig();
    }
  }

  static DanmakuConfig fromJson(Map<dynamic, dynamic> json) {
    double readDouble(String key, double fallback, double min, double max) {
      final v = json[key];
      if (v is num && v.isFinite) {
        return v.toDouble().clamp(min, max);
      }
      return fallback;
    }

    bool readBool(String key, bool fallback) {
      final v = json[key];
      return v is bool ? v : fallback;
    }

    return DanmakuConfig(
      enabled: readBool('enabled', false),
      opacity: readDouble('opacity', 0.62, minOpacity, maxOpacity),
      topAreaFraction: readDouble(
        'topAreaFraction',
        0.45,
        minTopAreaFraction,
        maxTopAreaFraction,
      ),
      fontSize: readDouble('fontSize', 18.0, minFontSize, maxFontSize),
      speed: readDouble('speed', 1.0, minSpeed, maxSpeed),
      density: readDouble('density', 0.65, minDensity, maxDensity),
      allowTopFixed: readBool('allowTopFixed', true),
      allowBottomFixed: readBool('allowBottomFixed', false),
      preferMonochrome: readBool('preferMonochrome', false),
    );
  }

  /// Human-readable density preset label.
  String get densityLabel {
    if (density <= 0.42) return '极简';
    if (density <= 0.72) return '克制';
    if (density <= 0.90) return '适中';
    return '丰富';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DanmakuConfig &&
          enabled == other.enabled &&
          opacity == other.opacity &&
          topAreaFraction == other.topAreaFraction &&
          fontSize == other.fontSize &&
          speed == other.speed &&
          density == other.density &&
          allowTopFixed == other.allowTopFixed &&
          allowBottomFixed == other.allowBottomFixed &&
          preferMonochrome == other.preferMonochrome;

  @override
  int get hashCode => Object.hash(
        enabled,
        opacity,
        topAreaFraction,
        fontSize,
        speed,
        density,
        allowTopFixed,
        allowBottomFixed,
        preferMonochrome,
      );
}
