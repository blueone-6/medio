/// Pure-Dart model and serialization for WYSIWYG subtitle appearance tuning
/// across desktop (libmpv), Android phone (ExoPlayer + overlay), and Android TV.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Persisted subtitle visual customization.
///
/// Font size continues to live in `SettingsService.subtitleFontSize` so
/// existing preferences stay 100% compatible; this config controls outline,
/// drop shadow, translucent background bar, vertical offset, and weight.
class SubtitleStyleConfig {
  const SubtitleStyleConfig({
    this.outlineWidth = 2.0,
    this.shadowBlur = 2.0,
    this.shadowOpacity = 0.75,
    this.backgroundOpacity = 0.0,
    this.bottomOffset = 0.0,
    this.bold = false,
  });

  static const double minOutlineWidth = 0.0;
  static const double maxOutlineWidth = 4.0;

  static const double minShadowBlur = 0.0;
  static const double maxShadowBlur = 8.0;

  static const double minShadowOpacity = 0.0;
  static const double maxShadowOpacity = 1.0;

  static const double minBackgroundOpacity = 0.0;
  static const double maxBackgroundOpacity = 0.85;

  static const double minBottomOffset = -40.0;
  static const double maxBottomOffset = 140.0;

  /// Outline thickness in logical pixels (`0` disables outline).
  final double outlineWidth;

  /// Drop shadow softness in logical pixels (`0` disables soft blur).
  final double shadowBlur;

  /// Drop shadow opacity (`0` disables shadow completely).
  final double shadowOpacity;

  /// Opacity of the translucent dark strip behind subtitles (`0` = none).
  final double backgroundOpacity;

  /// Extra vertical shift in logical pixels (`+` moves up, `-` moves down).
  final double bottomOffset;

  /// Whether to render subtitles with medium-bold weight (`FontWeight.w600`).
  final bool bold;

  bool get hasOutline => outlineWidth > 0.05;
  bool get hasShadow => shadowOpacity > 0.02;
  bool get hasBackgroundBar => backgroundOpacity > 0.02;

  Color get backgroundColor => hasBackgroundBar
      ? Colors.black.withValues(alpha: backgroundOpacity)
      : Colors.transparent;

  FontWeight get fontWeight => bold ? FontWeight.w600 : FontWeight.normal;

  SubtitleStyleConfig copyWith({
    double? outlineWidth,
    double? shadowBlur,
    double? shadowOpacity,
    double? backgroundOpacity,
    double? bottomOffset,
    bool? bold,
  }) {
    return SubtitleStyleConfig(
      outlineWidth:
          (outlineWidth ?? this.outlineWidth).clamp(minOutlineWidth, maxOutlineWidth),
      shadowBlur:
          (shadowBlur ?? this.shadowBlur).clamp(minShadowBlur, maxShadowBlur),
      shadowOpacity: (shadowOpacity ?? this.shadowOpacity)
          .clamp(minShadowOpacity, maxShadowOpacity),
      backgroundOpacity: (backgroundOpacity ?? this.backgroundOpacity)
          .clamp(minBackgroundOpacity, maxBackgroundOpacity),
      bottomOffset: (bottomOffset ?? this.bottomOffset)
          .clamp(minBottomOffset, maxBottomOffset),
      bold: bold ?? this.bold,
    );
  }

  /// Builds directional outline + soft drop shadow list for Flutter [TextStyle].
  List<Shadow> buildTextShadows() {
    final shadows = <Shadow>[];
    if (hasOutline) {
      final s = outlineWidth;
      const outlineColor = Colors.black;
      shadows.addAll([
        Shadow(offset: Offset(-s, -s), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(0, -s), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(s, -s), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(-s, 0), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(s, 0), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(-s, s), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(0, s), blurRadius: 0, color: outlineColor),
        Shadow(offset: Offset(s, s), blurRadius: 0, color: outlineColor),
        Shadow(
          offset: Offset(-s * 0.7, -s * 0.7),
          blurRadius: 0,
          color: outlineColor,
        ),
        Shadow(
          offset: Offset(s * 0.7, -s * 0.7),
          blurRadius: 0,
          color: outlineColor,
        ),
        Shadow(
          offset: Offset(-s * 0.7, s * 0.7),
          blurRadius: 0,
          color: outlineColor,
        ),
        Shadow(
          offset: Offset(s * 0.7, s * 0.7),
          blurRadius: 0,
          color: outlineColor,
        ),
      ]);
    }
    if (hasShadow) {
      final dropColor = Colors.black.withValues(alpha: shadowOpacity);
      shadows.add(
        Shadow(
          offset: Offset(0, math.max(1.0, shadowBlur * 0.45)),
          blurRadius: math.max(1.5, shadowBlur * 1.4),
          color: dropColor,
        ),
      );
    }
    return shadows;
  }

  /// Converts this configuration into libmpv runtime property key-values so
  /// texture-rendered external/SSA/SRT tracks on desktop stay consistent.
  Map<String, String> toMpvProperties() {
    // mpv `sub-pos` is 0 (top) .. 100 (bottom), default 100. Map bottomOffset
    // (-40..140) gently around 98 so positive values raise the subtitle.
    final subPos = (98.0 - (bottomOffset / 7.0)).clamp(72.0, 100.0);
    final bgAlpha = (backgroundOpacity * 255).round().clamp(0, 255);
    final shadowAlpha = (shadowOpacity * 255).round().clamp(0, 255);
    final shadowOffset =
        hasShadow ? (0.8 + shadowBlur * 0.4).clamp(0.0, 6.0) : 0.0;

    return {
      'sub-border-size': outlineWidth.toStringAsFixed(2),
      'sub-shadow-offset': shadowOffset.toStringAsFixed(2),
      'sub-shadow-color': '0.0/0.0/0.0/${(shadowAlpha / 255.0).toStringAsFixed(2)}',
      'sub-back-color': '0.0/0.0/0.0/${(bgAlpha / 255.0).toStringAsFixed(2)}',
      'sub-pos': subPos.toStringAsFixed(1),
      'sub-bold': bold ? 'yes' : 'no',
    };
  }

  /// Payload passed to native Android Media3 `SubtitleView` via MethodChannel.
  Map<String, dynamic> toNativeAndroidArgs({required double fontScale}) => {
        'outlineWidth': outlineWidth,
        'shadowBlur': shadowBlur,
        'shadowOpacity': shadowOpacity,
        'backgroundOpacity': backgroundOpacity,
        'bottomOffset': bottomOffset,
        'bold': bold,
        'fontScale': fontScale.clamp(0.3, 3.0),
      };

  Map<String, dynamic> toJson() => {
        'outlineWidth': outlineWidth,
        'shadowBlur': shadowBlur,
        'shadowOpacity': shadowOpacity,
        'backgroundOpacity': backgroundOpacity,
        'bottomOffset': bottomOffset,
        'bold': bold,
      };

  String encode() => jsonEncode(toJson());

  static SubtitleStyleConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SubtitleStyleConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const SubtitleStyleConfig();
      return fromJson(decoded);
    } catch (_) {
      return const SubtitleStyleConfig();
    }
  }

  static SubtitleStyleConfig fromJson(Map<dynamic, dynamic> json) {
    double readDouble(String key, double fallback, double min, double max) {
      final v = json[key];
      if (v is num && v.isFinite) {
        return v.toDouble().clamp(min, max);
      }
      return fallback;
    }

    return SubtitleStyleConfig(
      outlineWidth:
          readDouble('outlineWidth', 2.0, minOutlineWidth, maxOutlineWidth),
      shadowBlur: readDouble('shadowBlur', 2.0, minShadowBlur, maxShadowBlur),
      shadowOpacity:
          readDouble('shadowOpacity', 0.75, minShadowOpacity, maxShadowOpacity),
      backgroundOpacity: readDouble(
        'backgroundOpacity',
        0.0,
        minBackgroundOpacity,
        maxBackgroundOpacity,
      ),
      bottomOffset:
          readDouble('bottomOffset', 0.0, minBottomOffset, maxBottomOffset),
      bold: json['bold'] is bool ? json['bold'] as bool : false,
    );
  }

  /// Compact cache/widget key token for recreating [SubtitleView] when style
  /// or bottom padding changes.
  String get styleSignature =>
      '${outlineWidth.toStringAsFixed(2)}_'
      '${shadowBlur.toStringAsFixed(2)}_'
      '${shadowOpacity.toStringAsFixed(2)}_'
      '${backgroundOpacity.toStringAsFixed(2)}_'
      '${bottomOffset.toStringAsFixed(1)}_'
      '${bold ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SubtitleStyleConfig &&
          outlineWidth == other.outlineWidth &&
          shadowBlur == other.shadowBlur &&
          shadowOpacity == other.shadowOpacity &&
          backgroundOpacity == other.backgroundOpacity &&
          bottomOffset == other.bottomOffset &&
          bold == other.bold;

  @override
  int get hashCode => Object.hash(
        outlineWidth,
        shadowBlur,
        shadowOpacity,
        backgroundOpacity,
        bottomOffset,
        bold,
      );
}
