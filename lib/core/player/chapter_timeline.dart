/// Pure logic for rendering chapter tick marks, intro/outro highlight spans,
/// and hover/scrub preview labels on the player timeline.
library;

import 'dart:math' as math;

import '../../models/emby/emby_chapter.dart';
import 'skip_intro_outro.dart';

/// A single hairline tick on the progress bar representing a chapter boundary.
class ChapterTickMark {
  const ChapterTickMark({
    required this.fraction,
    required this.chapter,
    required this.isMarker,
  });

  /// Normalized position along the track, strictly inside `(0.0, 1.0)`.
  final double fraction;
  final EmbyChapter chapter;

  /// True for semantic Intro/Credits markers (subtle accent emphasis).
  final bool isMarker;
}

/// Highlight span kind on the progress bar.
enum TimelineRangeKind { intro, outro }

/// A normalized `[startFraction, endFraction]` highlight band on the timeline.
class TimelineHighlightRange {
  const TimelineHighlightRange({
    required this.startFraction,
    required this.endFraction,
    required this.kind,
  });

  final double startFraction;
  final double endFraction;
  final TimelineRangeKind kind;
}

/// Computes deduplicated chapter tick positions strictly inside `(0, duration)`.
///
/// Edge ticks within 2 seconds of `0` or [duration] are suppressed so the track
/// ends stay clean, and ticks closer than `0.005` of track width are merged
/// (preferring semantic markers over generic chapters).
List<ChapterTickMark> computeChapterTicks({
  required List<EmbyChapter>? chapters,
  required Duration duration,
}) {
  if (chapters == null || chapters.isEmpty) return const [];
  final durMs = duration.inMilliseconds;
  if (durMs <= 4000) return const [];

  final sorted = [...chapters]
    ..sort((a, b) => a.startPositionTicks.compareTo(b.startPositionTicks));

  final ticks = <ChapterTickMark>[];
  for (final c in sorted) {
    final posMs = c.startPosition.inMilliseconds;
    if (posMs <= 2000 || posMs >= durMs - 2000) continue;
    final frac = (posMs / durMs).clamp(0.0, 1.0);
    final isMarker = c.isIntroStart || c.isIntroEnd || c.isCreditsStart;
    if (ticks.isNotEmpty && (frac - ticks.last.fraction).abs() < 0.005) {
      if (isMarker && !ticks.last.isMarker) {
        ticks[ticks.length - 1] = ChapterTickMark(
          fraction: frac,
          chapter: c,
          isMarker: true,
        );
      }
      continue;
    }
    ticks.add(
      ChapterTickMark(
        fraction: frac,
        chapter: c,
        isMarker: isMarker,
      ),
    );
  }
  return ticks;
}

/// Computes subtle intro/outro highlight spans for the progress bar.
List<TimelineHighlightRange> computeTimelineHighlightRanges({
  SkipIntroWindow? introWindow,
  ({Duration triggerAt, bool isEarlyOutro})? outroTrigger,
  required Duration duration,
}) {
  final durMs = duration.inMilliseconds;
  if (durMs <= 0) return const [];

  final ranges = <TimelineHighlightRange>[];
  if (introWindow != null && introWindow.end > introWindow.start) {
    final start = (introWindow.start.inMilliseconds / durMs).clamp(0.0, 1.0);
    final end = (introWindow.end.inMilliseconds / durMs).clamp(0.0, 1.0);
    if (end - start >= 0.002) {
      ranges.add(
        TimelineHighlightRange(
          startFraction: start,
          endFraction: end,
          kind: TimelineRangeKind.intro,
        ),
      );
    }
  }
  if (outroTrigger != null && outroTrigger.isEarlyOutro) {
    final start =
        (outroTrigger.triggerAt.inMilliseconds / durMs).clamp(0.0, 1.0);
    if (1.0 - start >= 0.002) {
      ranges.add(
        TimelineHighlightRange(
          startFraction: start,
          endFraction: 1.0,
          kind: TimelineRangeKind.outro,
        ),
      );
    }
  }
  return ranges;
}

/// Finds the latest chapter whose start position is `<= position`.
EmbyChapter? chapterAtPosition({
  required List<EmbyChapter>? chapters,
  required Duration position,
}) {
  if (chapters == null || chapters.isEmpty) return null;
  EmbyChapter? matched;
  for (final c in chapters) {
    if (c.startPosition <= position) {
      if (matched == null ||
          c.startPositionTicks >= matched.startPositionTicks) {
        matched = c;
      }
    }
  }
  return matched;
}

/// Resolves a concise human-readable chapter/segment label for [position].
///
/// Combines Emby chapters with the resolved [introWindow] and [outroTrigger]
/// so manual per-series intro/outro settings also show meaningful labels
/// (`片头` / `片尾`) even when the file has no chapter metadata.
String? previewLabelForPosition({
  required List<EmbyChapter>? chapters,
  SkipIntroWindow? introWindow,
  ({Duration triggerAt, bool isEarlyOutro})? outroTrigger,
  required Duration position,
}) {
  if (introWindow != null &&
      position >= introWindow.start &&
      position < introWindow.end) {
    final ch = chapterAtPosition(chapters: chapters, position: position);
    if (ch != null && ch.isIntroStart && ch.displayTitle != null) {
      return ch.displayTitle;
    }
    return '片头';
  }

  if (outroTrigger != null &&
      outroTrigger.isEarlyOutro &&
      position >= outroTrigger.triggerAt) {
    final ch = chapterAtPosition(chapters: chapters, position: position);
    if (ch != null && ch.isCreditsStart && ch.displayTitle != null) {
      return ch.displayTitle;
    }
    return '片尾';
  }

  final ch = chapterAtPosition(chapters: chapters, position: position);
  if (ch == null) return null;
  // Do not keep labelling the entire episode "片头" after introWindow ended.
  if (ch.isIntroStart && introWindow != null && position >= introWindow.end) {
    return null;
  }
  return ch.displayTitle;
}

/// Clamps a floating timeline preview card horizontally within `[margin, trackWidth - tooltipWidth - margin]`.
double computeTooltipLeft({
  required double fraction,
  required double trackWidth,
  required double tooltipWidth,
  double margin = 4.0,
}) {
  final clampedFraction = fraction.clamp(0.0, 1.0);
  final desired = clampedFraction * trackWidth - tooltipWidth / 2;
  final maxLeft = math.max(margin, trackWidth - tooltipWidth - margin);
  return desired.clamp(margin, maxLeft);
}
