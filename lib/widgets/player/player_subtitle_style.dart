import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/player/subtitle_style_config.dart';

/// Subtitle overlay config; muxed text uses Flutter overlay ([visible] true),
/// PGS/external use libmpv texture rendering.
abstract final class PlayerSubtitleStyle {
  /// [SubtitleView] copies `configuration.padding` and `configuration.style`
  /// into its state on creation and has limited `didUpdateWidget` propagation.
  /// Including both [bottomPadding] and [styleConfig.styleSignature] in the key
  /// guarantees WYSIWYG edits take effect immediately.
  static Key viewKey(
    double bottomPadding, {
    SubtitleStyleConfig styleConfig = const SubtitleStyleConfig(),
    double fontSize = 48,
  }) =>
      ValueKey<String>(
        '${bottomPadding.toStringAsFixed(1)}_${fontSize.toStringAsFixed(1)}_${styleConfig.styleSignature}',
      );

  static SubtitleViewConfiguration configuration({
    double fontSize = 48,
    bool visible = true,
    double bottomPadding = 76,
    SubtitleStyleConfig styleConfig = const SubtitleStyleConfig(),
  }) {
    final effectiveBottom =
        (bottomPadding + styleConfig.bottomOffset).clamp(8.0, 360.0);

    return SubtitleViewConfiguration(
      visible: visible,
      style: TextStyle(
        height: 1.25,
        fontSize: fontSize,
        letterSpacing: 0.2,
        color: const Color(0xFFFFFFFF),
        fontWeight: styleConfig.fontWeight,
        backgroundColor: styleConfig.backgroundColor,
        shadows: styleConfig.buildTextShadows(),
      ),
      textAlign: TextAlign.center,
      padding: EdgeInsets.fromLTRB(24, 0, 24, effectiveBottom),
    );
  }
}
