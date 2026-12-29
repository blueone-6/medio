import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/player/chapter_timeline.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import 'player_hud_surface.dart';

/// Hairline chapter ticks and subtle intro/outro highlight bands overlaid onto
/// the player timeline track.
class TimelineChapterTrackOverlay extends StatelessWidget {
  const TimelineChapterTrackOverlay({
    super.key,
    required this.ticks,
    this.highlightRanges = const [],
    required this.playedFraction,
    this.trackHeight = 4.0,
  });

  final List<ChapterTickMark> ticks;
  final List<TimelineHighlightRange> highlightRanges;
  final double playedFraction;
  final double trackHeight;

  @override
  Widget build(BuildContext context) {
    if (ticks.isEmpty && highlightRanges.isEmpty) {
      return const SizedBox.shrink();
    }
    final palette = context.playerColors;
    return IgnorePointer(
      child: Center(
        child: SizedBox(
          height: trackHeight,
          width: double.infinity,
          child: CustomPaint(
            painter: _ChapterTrackPainter(
              ticks: ticks,
              highlightRanges: highlightRanges,
              playedFraction: playedFraction.clamp(0.0, 1.0),
              accent: palette.accent,
              trackHeight: trackHeight,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChapterTrackPainter extends CustomPainter {
  const _ChapterTrackPainter({
    required this.ticks,
    required this.highlightRanges,
    required this.playedFraction,
    required this.accent,
    required this.trackHeight,
  });

  final List<ChapterTickMark> ticks;
  final List<TimelineHighlightRange> highlightRanges;
  final double playedFraction;
  final Color accent;
  final double trackHeight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final radius = Radius.circular(trackHeight / 2);
    final trackRRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      radius,
    );

    canvas.save();
    canvas.clipRRect(trackRRect);

    for (final range in highlightRanges) {
      final left = (range.startFraction * size.width).clamp(0.0, size.width);
      final right = (range.endFraction * size.width).clamp(left, size.width);
      if (right - left < 1.0) continue;
      final paint = Paint()
        ..color = range.kind == TimelineRangeKind.intro
            ? accent.withValues(alpha: 0.34)
            : accent.withValues(alpha: 0.22);
      canvas.drawRect(
        Rect.fromLTRB(left, 0, right, size.height),
        paint,
      );
    }

    const tickWidth = 1.5;
    for (final tick in ticks) {
      final x = (tick.fraction * size.width).clamp(1.0, size.width - 1.0);
      final isBehindPlayhead = tick.fraction <= playedFraction;
      final Color tickColor;
      if (isBehindPlayhead) {
        tickColor = const Color(0xCC0A0A0C);
      } else if (tick.isMarker) {
        tickColor = accent.withValues(alpha: 0.94);
      } else {
        tickColor = const Color(0xAAFFFFFF);
      }
      final paint = Paint()..color = tickColor;
      canvas.drawRect(
        Rect.fromLTWH(x - tickWidth / 2, 0, tickWidth, size.height),
        paint,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ChapterTrackPainter oldDelegate) {
    return oldDelegate.ticks != ticks ||
        oldDelegate.highlightRanges != highlightRanges ||
        (oldDelegate.playedFraction - playedFraction).abs() > 0.002 ||
        oldDelegate.accent != accent ||
        oldDelegate.trackHeight != trackHeight;
  }
}

/// Floating dark-cinema hover/scrub preview card above the timeline bar.
///
/// Shows timestamp + chapter title, and optionally a 16:9 chapter thumbnail
/// when the Emby server provides chapter images.
class TimelinePreviewTooltip extends StatelessWidget {
  const TimelinePreviewTooltip({
    super.key,
    required this.formattedTime,
    required this.formattedDuration,
    required this.dragging,
    this.chapterTitle,
    this.previewImageUrl,
    this.imageHeaders = const <String, String>{},
  });

  final String formattedTime;
  final String formattedDuration;
  final bool dragging;
  final String? chapterTitle;
  final String? previewImageUrl;
  final Map<String, String> imageHeaders;

  static const double imageCardWidth = 176.0;

  static double estimatedWidth({
    required bool hasImage,
    required bool hasTitle,
    required bool dragging,
  }) {
    if (hasImage) return imageCardWidth;
    if (hasTitle) return dragging ? 164.0 : 148.0;
    return dragging ? 124.0 : 72.0;
  }

  static double topOffset({
    required bool hasImage,
    required bool hasTitle,
    required bool dragging,
  }) {
    if (hasImage) return hasTitle ? -144.0 : -128.0;
    if (hasTitle) return dragging ? -56.0 : -50.0;
    return dragging ? -38.0 : -32.0;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final hasImage =
        previewImageUrl != null && previewImageUrl!.trim().isNotEmpty;
    final title = chapterTitle?.trim();
    final hasTitle = title != null && title.isNotEmpty;
    final timeLine =
        dragging ? '$formattedTime / $formattedDuration' : formattedTime;

    if (hasImage) {
      return IgnorePointer(
        child: SizedBox(
          width: imageCardWidth,
          child: PlayerCinemaGlass(
            borderRadius: AppRadius.mdR,
            blurSigma: 14,
            opacity: 0.90,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                  child: ClipRRect(
                    borderRadius: AppRadius.smR,
                    child: SizedBox(
                      height: 94,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: palette.panelRaised),
                          CachedNetworkImage(
                            imageUrl: previewImageUrl!,
                            httpHeaders:
                                imageHeaders.isEmpty ? null : imageHeaders,
                            fit: BoxFit.cover,
                            fadeInDuration: const Duration(milliseconds: 80),
                            errorWidget: (_, __, ___) => Icon(
                              Icons.movie_outlined,
                              color: palette.foregroundFaint,
                              size: 22,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasTitle) ...[
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: (title == '片头' || title == '片尾')
                                ? palette.accent
                                : palette.foreground,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        timeLine,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: hasTitle
                              ? palette.foregroundDim
                              : palette.foreground,
                          fontSize: dragging ? 12 : 11.5,
                          fontWeight:
                              dragging ? FontWeight.w600 : FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return IgnorePointer(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 196),
        child: PlayerCinemaGlass(
          borderRadius: AppRadius.smR,
          blurSigma: 14,
          opacity: 0.88,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: dragging ? 11 : 9,
              vertical: hasTitle ? 6 : (dragging ? 6 : 5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasTitle) ...[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: (title == '片头' || title == '片尾')
                          ? palette.accent
                          : palette.foregroundDim,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  timeLine,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: dragging ? 12.5 : 11.5,
                    fontWeight:
                        dragging ? FontWeight.w600 : FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
