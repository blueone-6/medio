import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/player/danmaku/danmaku_layout.dart';
import '../../core/player/danmaku/danmaku_models.dart';

/// Cinema-restrained bullet-comment (danmaku) overlay.
///
/// Sits above the video frame and below subtitles/controls inside an
/// [IgnorePointer]. Uses a [Ticker] only while actively playing with comments
/// loaded, smoothly interpolating between discrete player position snapshots
/// for 60fps scrolling and stopping completely when paused or disabled.
class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.comments,
    required this.config,
    required this.position,
    required this.isPlaying,
    this.playbackRate = 1.0,
    this.offsetSeconds = 0.0,
  });

  final List<DanmakuItem> comments;
  final DanmakuConfig config;
  final Duration position;
  final bool isPlaying;
  final double playbackRate;
  final double offsetSeconds;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final DanmakuScheduler _scheduler;
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);

  // Anchor for smooth sub-frame playback clock interpolation.
  double _anchorPosSeconds = 0.0;
  DateTime _anchorWallTime = DateTime.now();
  double _currentTimeSeconds = 0.0;

  Size _viewportSize = Size.zero;

  // Cached TextPainters for active items to avoid per-frame text layout.
  final Map<_DanmakuPaintKey, _CachedDanmakuPainter> _painterCache = {};

  @override
  void initState() {
    super.initState();
    _scheduler = DanmakuScheduler(measureWidth: _measureTextWidth);
    _scheduler.setComments(widget.comments);
    _syncAnchor(widget.position);
    _ticker = createTicker(_onTick);
    _syncTickerState();
  }

  @override
  void didUpdateWidget(DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.comments, oldWidget.comments)) {
      _scheduler.setComments(widget.comments);
      _clearPainterCache();
    }
    if (widget.config.fontSize != oldWidget.config.fontSize ||
        widget.config.preferMonochrome != oldWidget.config.preferMonochrome ||
        widget.config.opacity != oldWidget.config.opacity) {
      _clearPainterCache();
    }
    if (widget.position != oldWidget.position ||
        widget.offsetSeconds != oldWidget.offsetSeconds ||
        widget.isPlaying != oldWidget.isPlaying ||
        widget.playbackRate != oldWidget.playbackRate) {
      _syncAnchor(widget.position);
    }
    if (!widget.config.enabled && oldWidget.config.enabled) {
      _scheduler.reset();
    }
    _syncTickerState();
    _stepAndPaint();
  }

  void _syncAnchor(Duration position) {
    final reported = position.inMilliseconds / 1000.0 + widget.offsetSeconds;
    final now = DateTime.now();
    // Keep smooth interpolation if drift is tiny (< 0.45s) while playing;
    // snap immediately on seek, pause, or initial load.
    final estimated = _estimateNow(now);
    if (!widget.isPlaying || (reported - estimated).abs() > 0.45) {
      _anchorPosSeconds = reported;
      _anchorWallTime = now;
      _currentTimeSeconds = reported;
    } else {
      // Gently blend toward the reported clock to avoid visual jumps.
      _anchorPosSeconds = estimated + (reported - estimated) * 0.35;
      _anchorWallTime = now;
      _currentTimeSeconds = _anchorPosSeconds;
    }
  }

  double _estimateNow(DateTime wallNow) {
    if (!widget.isPlaying) return _anchorPosSeconds;
    final dt = wallNow.difference(_anchorWallTime).inMicroseconds / 1e6;
    final rate = widget.playbackRate.clamp(0.25, 4.0);
    return _anchorPosSeconds + math.max(0.0, dt) * rate;
  }

  bool get _shouldTick =>
      widget.config.enabled &&
      widget.isPlaying &&
      widget.comments.isNotEmpty;

  void _syncTickerState() {
    if (_shouldTick) {
      if (!_ticker.isActive) {
        _anchorWallTime = DateTime.now();
        _ticker.start();
      }
    } else {
      if (_ticker.isActive) {
        _ticker.stop();
      }
    }
  }

  void _onTick(Duration _) {
    _currentTimeSeconds = _estimateNow(DateTime.now());
    _stepAndPaint();
  }

  void _stepAndPaint() {
    if (_viewportSize.isEmpty) return;
    final effectiveConfig = MediaQuery.disableAnimationsOf(context)
        ? widget.config.copyWith(speed: DanmakuConfig.minSpeed)
        : widget.config;
    _scheduler.update(
      nowSeconds: _currentTimeSeconds,
      viewportWidth: _viewportSize.width,
      viewportHeight: _viewportSize.height,
      config: effectiveConfig,
    );
    _prunePainterCache();
    _repaint.value = _repaint.value + 1;
  }

  double _measureTextWidth(String text, double fontSize) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'NotoSansSC',
          fontFamilyFallback: const ['BeVietnamPro'],
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final width = tp.width;
    tp.dispose();
    return width;
  }

  _CachedDanmakuPainter _painterFor(DanmakuItem item) {
    final key = _DanmakuPaintKey(
      id: item.id,
      text: item.text,
      colorValue: item.colorValue,
      fontSizeTenths: (widget.config.fontSize * 10).round(),
      monochrome: widget.config.preferMonochrome,
    );
    final existing = _painterCache[key];
    if (existing != null) return existing;

    final resolvedColor = _cinemaRestrainedColor(
      item.color,
      monochrome: widget.config.preferMonochrome,
      opacity: widget.config.opacity,
    );
    final strokeColor = Colors.black.withValues(
      alpha: (widget.config.opacity * 0.85).clamp(0.25, 0.85),
    );
    final baseStyle = TextStyle(
      fontFamily: 'NotoSansSC',
      fontFamilyFallback: const ['BeVietnamPro'],
      fontSize: widget.config.fontSize,
      fontWeight: FontWeight.w500,
      height: 1.2,
      letterSpacing: 0.15,
    );

    final strokeTp = TextPainter(
      text: TextSpan(
        text: item.text,
        style: baseStyle.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeJoin = StrokeJoin.round
            ..color = strokeColor,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();

    final fillTp = TextPainter(
      text: TextSpan(
        text: item.text,
        style: baseStyle.copyWith(
          color: resolvedColor,
          shadows: [
            Shadow(
              offset: const Offset(0, 1),
              blurRadius: 2,
              color: strokeColor,
            ),
          ],
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();

    final created = _CachedDanmakuPainter(stroke: strokeTp, fill: fillTp);
    _painterCache[key] = created;
    return created;
  }

  void _prunePainterCache() {
    if (_painterCache.length <= 48) return;
    final activeIds = _scheduler.activeItems.map((a) => a.item.id).toSet();
    final staleKeys = _painterCache.keys
        .where((k) => !activeIds.contains(k.id))
        .toList();
    for (final k in staleKeys) {
      _painterCache.remove(k)?.dispose();
    }
  }

  void _clearPainterCache() {
    for (final p in _painterCache.values) {
      p.dispose();
    }
    _painterCache.clear();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    _clearPainterCache();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.config.enabled || widget.comments.isEmpty) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final nextSize = constraints.biggest;
          if (nextSize != _viewportSize && !nextSize.isEmpty) {
            _viewportSize = nextSize;
            _stepAndPaint();
          }
          return RepaintBoundary(
            child: CustomPaint(
              size: nextSize,
              painter: _DanmakuCanvasPainter(
                repaint: _repaint,
                scheduler: _scheduler,
                nowSeconds: () => _currentTimeSeconds,
                painterFor: _painterFor,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Keeps danmaku colors legible and visually restrained over dark cinema video:
/// - In monochrome mode, renders warm cinema off-white `#EFECE8`.
/// - In color mode, gently lifts overly dark colors and softens extreme neon
///   saturation so comments never fight the movie palette.
Color _cinemaRestrainedColor(
  Color raw, {
  required bool monochrome,
  required double opacity,
}) {
  if (monochrome) {
    return const Color(0xFFEFECE8).withValues(alpha: opacity);
  }
  final hsl = HSLColor.fromColor(raw);
  final clampedLightness = hsl.lightness.clamp(0.62, 0.96);
  final clampedSaturation = hsl.saturation.clamp(0.0, 0.65);
  return hsl
      .withLightness(clampedLightness)
      .withSaturation(clampedSaturation)
      .toColor()
      .withValues(alpha: opacity);
}

class _DanmakuPaintKey {
  const _DanmakuPaintKey({
    required this.id,
    required this.text,
    required this.colorValue,
    required this.fontSizeTenths,
    required this.monochrome,
  });

  final int id;
  final String text;
  final int colorValue;
  final int fontSizeTenths;
  final bool monochrome;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _DanmakuPaintKey &&
          id == other.id &&
          text == other.text &&
          colorValue == other.colorValue &&
          fontSizeTenths == other.fontSizeTenths &&
          monochrome == other.monochrome;

  @override
  int get hashCode =>
      Object.hash(id, text, colorValue, fontSizeTenths, monochrome);
}

class _CachedDanmakuPainter {
  _CachedDanmakuPainter({required this.stroke, required this.fill});

  final TextPainter stroke;
  final TextPainter fill;

  void dispose() {
    stroke.dispose();
    fill.dispose();
  }
}

class _DanmakuCanvasPainter extends CustomPainter {
  _DanmakuCanvasPainter({
    required Listenable repaint,
    required this.scheduler,
    required this.nowSeconds,
    required this.painterFor,
  }) : super(repaint: repaint);

  final DanmakuScheduler scheduler;
  final double Function() nowSeconds;
  final _CachedDanmakuPainter Function(DanmakuItem item) painterFor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final items = scheduler.activeItems;
    if (items.isEmpty) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final t = nowSeconds();
    for (final active in items) {
      final x = active.xAt(t, size.width);
      if (x > size.width + 8 || x + active.textWidth < -8) continue;
      final cached = painterFor(active.item);
      final offset = Offset(x, active.y);
      cached.stroke.paint(canvas, offset);
      cached.fill.paint(canvas, offset);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DanmakuCanvasPainter oldDelegate) =>
      oldDelegate.scheduler != scheduler;
}
