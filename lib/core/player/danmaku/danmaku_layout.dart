/// Pure-Dart collision-avoiding danmaku lane scheduler.
///
/// Keeps danmaku strictly bounded within the configured top region so bottom
/// subtitles stay unobstructed, enforces density caps by dropping overflow
/// comments instead of overlapping, and guarantees fast scrolling items never
/// overtake slower ones on the same lane.
library;

import 'dart:math' as math;

import 'danmaku_models.dart';

/// A scheduled danmaku comment currently visible on screen.
class ActiveDanmaku {
  ActiveDanmaku({
    required this.item,
    required this.lane,
    required this.startTime,
    required this.duration,
    required this.textWidth,
    required this.y,
  });

  final DanmakuItem item;
  final int lane;

  /// Effective playback timestamp (seconds) when this item entered.
  final double startTime;

  /// Total lifetime on screen (seconds).
  final double duration;

  /// Measured pixel width of the comment text.
  final double textWidth;

  /// Top-left Y position in logical pixels.
  final double y;

  double progressAt(double nowSeconds) {
    if (duration <= 0) return 1.0;
    return (nowSeconds - startTime) / duration;
  }

  bool isExpiredAt(double nowSeconds) => nowSeconds >= startTime + duration;

  /// Left X coordinate at [nowSeconds] for a viewport of [viewportWidth].
  double xAt(double nowSeconds, double viewportWidth) {
    if (item.mode == DanmakuMode.scroll) {
      final p = progressAt(nowSeconds);
      return viewportWidth - p * (viewportWidth + textWidth);
    }
    return ((viewportWidth - textWidth) * 0.5).clamp(8.0, double.infinity);
  }
}

/// Callback that measures single-line text width for a given comment & fontSize.
typedef DanmakuWidthMeasurer = double Function(String text, double fontSize);

/// Stateful lane scheduler driven by playback clock ticks.
class DanmakuScheduler {
  DanmakuScheduler({
    required DanmakuWidthMeasurer measureWidth,
  }) : _measureWidth = measureWidth;

  static const double baseScrollDurationSeconds = 9.5;
  static const double fixedDurationSeconds = 4.2;
  static const double _seekResetThresholdSeconds = 1.6;
  static const double _topSafeMargin = 14.0;
  static const double _bottomSubtitleReserve = 78.0;

  final DanmakuWidthMeasurer _measureWidth;

  List<DanmakuItem> _sortedComments = const [];
  int _cursor = 0;
  double? _lastNowSeconds;

  final List<ActiveDanmaku> _activeScroll = [];
  final List<ActiveDanmaku> _activeTop = [];
  final List<ActiveDanmaku> _activeBottom = [];

  /// All currently visible comments in paint order.
  List<ActiveDanmaku> get activeItems => [
        ..._activeScroll,
        ..._activeTop,
        ..._activeBottom,
      ];

  /// Replaces the sorted comment timeline and clears active items.
  void setComments(List<DanmakuItem> comments) {
    final sorted = List<DanmakuItem>.from(comments)
      ..sort((a, b) {
        final cmp = a.timeSeconds.compareTo(b.timeSeconds);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    _sortedComments = sorted;
    reset();
  }

  /// Clears all active comments and resets the timeline cursor.
  void reset() {
    _activeScroll.clear();
    _activeTop.clear();
    _activeBottom.clear();
    _cursor = 0;
    _lastNowSeconds = null;
  }

  /// Advances the scheduler to [nowSeconds] (already adjusted for user offset)
  /// within a viewport of [viewportWidth] × [viewportHeight].
  void update({
    required double nowSeconds,
    required double viewportWidth,
    required double viewportHeight,
    required DanmakuConfig config,
  }) {
    if (!config.enabled ||
        _sortedComments.isEmpty ||
        viewportWidth <= 0 ||
        viewportHeight <= 0) {
      _activeScroll.clear();
      _activeTop.clear();
      _activeBottom.clear();
      _lastNowSeconds = nowSeconds;
      return;
    }

    // Detect seek (backward or large forward jump) and cleanly re-anchor.
    final prev = _lastNowSeconds;
    if (prev == null ||
        nowSeconds < prev - 0.15 ||
        nowSeconds > prev + _seekResetThresholdSeconds) {
      _activeScroll.clear();
      _activeTop.clear();
      _activeBottom.clear();
      _cursor = _lowerBound(_sortedComments, nowSeconds - 0.35);
    }
    _lastNowSeconds = nowSeconds;

    // Expire finished items.
    _activeScroll.removeWhere((a) => a.isExpiredAt(nowSeconds));
    _activeTop.removeWhere((a) => a.isExpiredAt(nowSeconds));
    _activeBottom.removeWhere((a) => a.isExpiredAt(nowSeconds));

    final laneHeight = config.fontSize * 1.42;
    final usableTopHeight =
        math.max(laneHeight, viewportHeight * config.topAreaFraction - _topSafeMargin);
    final rawTopLanes = math.max(1, (usableTopHeight / laneHeight).floor());

    // Restrained density scales both usable lane count and inter-item spacing.
    final effectiveScrollLanes = math.max(
      1,
      (rawTopLanes * config.density).round().clamp(1, rawTopLanes).toInt(),
    );
    final effectiveTopFixedLanes = math.max(
      1,
      (rawTopLanes * 0.6 * config.density)
          .round()
          .clamp(1, math.max(1, rawTopLanes ~/ 2 + 1))
          .toInt(),
    );
    final effectiveBottomFixedLanes = math.max(
      1,
      math.min(3, (rawTopLanes * 0.35).ceil()),
    );

    // Emit all comments whose timestamp has arrived, skipping any stale ones
    // more than 1.2s behind the clock (e.g. after app resume).
    while (_cursor < _sortedComments.length &&
        _sortedComments[_cursor].timeSeconds <= nowSeconds) {
      final item = _sortedComments[_cursor++];
      if (nowSeconds - item.timeSeconds > 1.2) continue;

      switch (item.mode) {
        case DanmakuMode.scroll:
          _tryPlaceScroll(
            item: item,
            nowSeconds: nowSeconds,
            viewportWidth: viewportWidth,
            laneHeight: laneHeight,
            maxLanes: effectiveScrollLanes,
            config: config,
          );
          break;
        case DanmakuMode.top:
          if (!config.allowTopFixed) break;
          _tryPlaceFixed(
            item: item,
            nowSeconds: nowSeconds,
            laneHeight: laneHeight,
            maxLanes: effectiveTopFixedLanes,
            targetList: _activeTop,
            yForLane: (lane) => _topSafeMargin + lane * laneHeight,
            config: config,
          );
          break;
        case DanmakuMode.bottom:
          if (!config.allowBottomFixed) break;
          final bottomAnchor =
              math.max(_topSafeMargin + laneHeight, viewportHeight - _bottomSubtitleReserve);
          _tryPlaceFixed(
            item: item,
            nowSeconds: nowSeconds,
            laneHeight: laneHeight,
            maxLanes: effectiveBottomFixedLanes,
            targetList: _activeBottom,
            yForLane: (lane) => bottomAnchor - (lane + 1) * laneHeight,
            config: config,
          );
          break;
      }
    }
  }

  void _tryPlaceScroll({
    required DanmakuItem item,
    required double nowSeconds,
    required double viewportWidth,
    required double laneHeight,
    required int maxLanes,
    required DanmakuConfig config,
  }) {
    final textWidth = _measureWidth(item.text, config.fontSize);
    // Slightly longer comments move a bit faster (standard danmaku feel) while
    // respecting the user's speed multiplier.
    final duration = (baseScrollDurationSeconds / config.speed).clamp(4.0, 18.0);
    final newSpeed = (viewportWidth + textWidth) / duration;
    // Wider horizontal breathing room at lower density for a calmer frame.
    final minGap = 28.0 + (1.0 - config.density) * 64.0;

    for (var lane = 0; lane < maxLanes; lane++) {
      var blocked = false;
      for (final existing in _activeScroll) {
        if (existing.lane != lane) continue;
        final existingRight =
            existing.xAt(nowSeconds, viewportWidth) + existing.textWidth;
        // Condition 1: existing comment's tail must be clear of right edge + gap.
        if (existingRight + minGap > viewportWidth) {
          blocked = true;
          break;
        }
        // Condition 2: if new comment is faster, ensure it won't overtake the
        // existing comment before the existing one exits the left edge.
        final existingRemaining =
            (existing.startTime + existing.duration) - nowSeconds;
        final existingSpeed =
            (viewportWidth + existing.textWidth) / existing.duration;
        if (newSpeed > existingSpeed && existingRemaining > 0) {
          final existingTailAtExit = -existing.textWidth;
          final newHeadAtExit = viewportWidth - newSpeed * existingRemaining;
          if (newHeadAtExit < existingTailAtExit + existing.textWidth + minGap) {
            blocked = true;
            break;
          }
        }
      }
      if (!blocked) {
        _activeScroll.add(
          ActiveDanmaku(
            item: item,
            lane: lane,
            startTime: nowSeconds,
            duration: duration,
            textWidth: textWidth,
            y: _topSafeMargin + lane * laneHeight,
          ),
        );
        return;
      }
    }
    // All lanes busy: drop gracefully instead of overlapping.
  }

  void _tryPlaceFixed({
    required DanmakuItem item,
    required double nowSeconds,
    required double laneHeight,
    required int maxLanes,
    required List<ActiveDanmaku> targetList,
    required double Function(int lane) yForLane,
    required DanmakuConfig config,
  }) {
    final textWidth = _measureWidth(item.text, config.fontSize);
    for (var lane = 0; lane < maxLanes; lane++) {
      final occupied = targetList.any((a) => a.lane == lane);
      if (!occupied) {
        targetList.add(
          ActiveDanmaku(
            item: item,
            lane: lane,
            startTime: nowSeconds,
            duration: fixedDurationSeconds,
            textWidth: textWidth,
            y: yForLane(lane),
          ),
        );
        return;
      }
    }
  }

  static int _lowerBound(List<DanmakuItem> list, double targetSeconds) {
    var lo = 0;
    var hi = list.length;
    while (lo < hi) {
      final mid = lo + ((hi - lo) >> 1);
      if (list[mid].timeSeconds < targetSeconds) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}
