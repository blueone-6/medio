import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/player/exo/subtitle_text_parse.dart';
import '../../core/player/exo/video_fit_mode.dart';
import '../../core/player/player_subtitle_position.dart';
import '../../core/player/subtitle_style_config.dart';

/// Renders the active external Emby subtitle cue as a Flutter overlay.
///
/// Rendering text subtitles ourselves (instead of a MediaItem sidecar) keeps
/// the full cue timeline client-side, which powers both-direction subtitle
/// delay, letterbox-aware positioning, and WYSIWYG style tuning on ExoPlayer.
class ExoSubtitleOverlay extends StatelessWidget {
  const ExoSubtitleOverlay({
    super.key,
    required this.cues,
    required this.position,
    required this.delayMs,
    required this.fontSizeSetting,
    required this.viewportWidth,
    required this.viewportHeight,
    this.styleConfig = const SubtitleStyleConfig(),
    this.fitMode = VideoFitMode.fit,
    this.videoWidth,
    this.videoHeight,
    this.baseBottomPadding = 24,
  });

  final List<ParsedSubtitleCue> cues;
  final Duration position;
  final int delayMs;
  final double fontSizeSetting;
  final SubtitleStyleConfig styleConfig;

  final double viewportWidth;
  final double viewportHeight;
  final VideoFitMode fitMode;
  final int? videoWidth;
  final int? videoHeight;
  final double baseBottomPadding;

  static const double _referenceFontSize = 42;
  static const double _heightFraction = 0.055;

  @override
  Widget build(BuildContext context) {
    final activeCues = activeSubtitleCues(cues, position, delayMs);
    if (activeCues.isEmpty) return const SizedBox.shrink();
    final lines = [for (final c in activeCues) ...c.lines];

    final frameAspect = (videoWidth != null &&
            videoHeight != null &&
            videoWidth! > 0 &&
            videoHeight! > 0)
        ? videoWidth! / videoHeight!
        : (viewportHeight > 0 ? viewportWidth / viewportHeight : 16 / 9);

    final displayHeight = fitMode == VideoFitMode.fit
        ? math.min(viewportHeight, viewportWidth / frameAspect)
        : viewportHeight;

    final scale = displayHeight * _heightFraction / _referenceFontSize;
    final fontSize = (_referenceFontSize * scale).clamp(8.0, 64.0) *
        (fontSizeSetting / _referenceFontSize);

    final letterbox = fitMode == VideoFitMode.fit
        ? subtitleLetterboxBottom(
            viewportWidth: viewportWidth,
            viewportHeight: viewportHeight,
            w: videoWidth,
            h: videoHeight,
          )
        : 0.0;
    final maxBottom = math.max(24.0, viewportHeight * 0.55);
    final bottom = (baseBottomPadding + letterbox + styleConfig.bottomOffset)
        .clamp(4.0, maxBottom);

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 16,
            right: 16,
            bottom: bottom,
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 640),
                padding: EdgeInsets.symmetric(
                  horizontal: styleConfig.hasBackgroundBar ? 14 : 12,
                  vertical: styleConfig.hasBackgroundBar ? 5 : 3,
                ),
                decoration: styleConfig.hasBackgroundBar
                    ? BoxDecoration(
                        color: styleConfig.backgroundColor,
                        borderRadius: BorderRadius.circular(6),
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    for (final line in lines)
                      Text(
                        line,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: fontSize,
                          fontWeight: styleConfig.fontWeight,
                          height: 1.35,
                          shadows: styleConfig.buildTextShadows(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
