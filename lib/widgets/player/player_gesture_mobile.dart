import 'dart:async';

import 'package:flutter/material.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../../core/layout/platform_layout.dart';
import '../../core/player/hold_speed.dart';
import '../../core/player/seek_step.dart';
import 'player_gesture_hud.dart';

enum _LockedPanAxis { none, horizontal, vertical }

/// Double-tap thirds: left = rewind, middle = play/pause, right = forward.
enum _TapZone { left, middle, right }

/// Android touch gestures following platform conventions:
/// - Single tap: show/hide controls
/// - Double tap left third: rewind 10s · middle third: play/pause ·
///   right third: forward 10s, each with a ripple
/// - Horizontal drag: preview timeline offset, commit on release
/// - Vertical drag left half: brightness
/// - Vertical drag right half: volume
/// - Long press right half: play at [holdFastForwardRate] until release
/// - Long press left half: accelerated rewind
/// - When paused: a translucent full-screen gesture cheat-sheet
class PlayerGestureLayer extends StatefulWidget {
  const PlayerGestureLayer({
    super.key,
    required this.child,
    this.onTap,
    this.onPlayPause,
    this.onSeekRelative,
    this.onSeekPreview,
    this.onSeekToFraction,
    this.onVolumeDelta,
    this.onBrightnessDelta,
    this.onUserInteraction,
    this.onHoldSpeedChanged,
    this.isPlaying = true,
    this.player,
    this.seekChapterPreviewBuilder,
    this.imageHeaders = const <String, String>{},
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onPlayPause;
  final void Function(int seconds)? onSeekRelative;
  /// Temporary horizontal seek offset (seconds); pass 0 to clear preview.
  final void Function(int deltaSeconds)? onSeekPreview;
  final void Function(double fraction)? onSeekToFraction;
  final void Function(double delta)? onVolumeDelta;
  final void Function(double delta)? onBrightnessDelta;
  final VoidCallback? onUserInteraction;

  /// Hold-to-fast-forward: `true` on long-press start (right half only),
  /// `false` on release. When set, the right half no longer performs the
  /// accelerated seek — it temporarily plays at [holdFastForwardRate] instead.
  final void Function(bool active)? onHoldSpeedChanged;

  /// Current playback state, used to pick the middle double-tap ripple icon
  /// and to show the paused gesture cheat-sheet.
  final bool isPlaying;
  final dynamic player;
  final ({String? title, String? imageUrl})? Function(Duration target)?
      seekChapterPreviewBuilder;
  final Map<String, String> imageHeaders;

  @override
  State<PlayerGestureLayer> createState() => _PlayerGestureLayerState();
}

class _PlayerGestureLayerState extends State<PlayerGestureLayer> {
  final GlobalKey _gestureKey = GlobalKey();
  double _layoutWidth = 400;
  double _layoutHeight = 800;
  PlayerGestureHudKind _hudKind = PlayerGestureHudKind.none;
  bool _hudVisible = false;
  double _hudValue = 0;
  int _hudSeekSeconds = 0;
  Timer? _hudHideTimer;

  double? _brightnessBaseline;
  double? _volumeBaseline;

  // Horizontal seek preview
  Duration? _horizSeekBase;
  int _horizSeekAccumulated = 0;
  double _horizSeekAccumulatedExact = 0;

  // Unified pan with axis lock (avoids H/V drag arena fighting on real devices)
  _LockedPanAxis _panAxis = _LockedPanAxis.none;
  Offset? _panStartLocal;
  static const _axisLockSlop = 12.0;

  // Long-press accelerated seek state
  Timer? _longPressTimer;
  Timer? _longPressSeekTimer;
  bool _longPressActive = false;
  bool _holdSpeedActive = false;
  int _longPressDirection = 0;
  int _longPressAccumulatedSeconds = 0;
  DateTime? _longPressStartTime;

  // Double-tap ripple
  Offset? _rippleCenter;
  bool _rippleForward = true;
  IconData? _rippleIcon;

  // Debounce for double-tap vs single-tap
  Timer? _singleTapTimer;
  bool _awaitingDoubleTap = false;
  static const _doubleTapTimeout = Duration(milliseconds: 300);
  static const _hudHideDelay = Duration(milliseconds: 500);
  /// Full-screen vertical swipe = 100% adjustment range (MX Player / VLC).
  static const _volumeRangePerFullHeight = 100.0;
  static const _brightnessRangePerFullHeight = 1.0;

  @override
  void dispose() {
    // Leaving the screen mid-hold must not leave the player stuck at 2x.
    if (_holdSpeedActive) widget.onHoldSpeedChanged?.call(false);
    _hudHideTimer?.cancel();
    _longPressTimer?.cancel();
    _longPressSeekTimer?.cancel();
    _singleTapTimer?.cancel();
    super.dispose();
  }

  void _notify() => widget.onUserInteraction?.call();

  Duration _readPosition() {
    final pos = widget.player?.state?.position;
    if (pos is Duration) return pos;
    return Duration.zero;
  }

  Duration _readDuration() {
    final dur = widget.player?.state?.duration;
    if (dur is Duration) return dur;
    return Duration.zero;
  }

  bool _isRightHalf(Offset localPosition, double width) =>
      localPosition.dx >= width / 2;

  _TapZone _tapZoneFor(Offset localPosition, double width) {
    if (width <= 0) return _TapZone.middle;
    if (localPosition.dx < width / 3) return _TapZone.left;
    if (localPosition.dx > width * 2 / 3) return _TapZone.right;
    return _TapZone.middle;
  }

  void _showHud(
    PlayerGestureHudKind kind, {
    double value = 0,
    int seekSeconds = 0,
  }) {
    if (!isAndroidMobileUi || !mounted) return;
    setState(() {
      _hudKind = kind;
      _hudVisible = true;
      _hudValue = value;
      _hudSeekSeconds = seekSeconds;
    });
    _hudHideTimer?.cancel();
    _hudHideTimer = Timer(_hudHideDelay, () {
      if (mounted) setState(() => _hudVisible = false);
    });
  }

  void _hideHudNow() {
    _hudHideTimer?.cancel();
    if (mounted) setState(() => _hudVisible = false);
  }

  void _clearSeekPreview() {
    _horizSeekBase = null;
    _horizSeekAccumulated = 0;
    _horizSeekAccumulatedExact = 0;
    widget.onSeekPreview?.call(0);
  }

  void _updateHorizontalSeekFromTotalDx(double totalDx, double gestureWidth) {
    final dur = _readDuration();
    if (gestureWidth <= 0 || dur <= Duration.zero) return;

    final fractionDelta = totalDx / gestureWidth;
    final deltaMs = (fractionDelta * dur.inMilliseconds).round();
    _horizSeekAccumulatedExact = deltaMs / 1000.0;
    _horizSeekAccumulated = _horizSeekAccumulatedExact.round();
    widget.onSeekPreview?.call(_horizSeekAccumulated);
    _showHud(
      PlayerGestureHudKind.seek,
      seekSeconds: _horizSeekAccumulated,
    );
  }

  void _onPanStart(DragStartDetails details) {
    _notify();
    _cancelLongPress(commit: false);
    _panAxis = _LockedPanAxis.none;
    _panStartLocal = details.localPosition;
    _horizSeekBase = _readPosition();
    _horizSeekAccumulated = 0;
    _horizSeekAccumulatedExact = 0;
    if (details.localPosition.dx < _layoutWidth / 2) {
      _brightnessBaseline = null;
      _volumeBaseline = null;
    } else {
      _volumeBaseline =
          (widget.player?.state?.volume as num?)?.toDouble() ?? 50.0;
      _brightnessBaseline = null;
    }
  }

  void _onPanUpdate(DragUpdateDetails details, double gestureWidth, double gestureHeight) {
    _notify();
    if (_panAxis == _LockedPanAxis.none && _panStartLocal != null) {
      final totalDx = (details.localPosition.dx - _panStartLocal!.dx).abs();
      final totalDy = (details.localPosition.dy - _panStartLocal!.dy).abs();
      if (totalDx < _axisLockSlop && totalDy < _axisLockSlop) return;
      _panAxis =
          totalDx >= totalDy ? _LockedPanAxis.horizontal : _LockedPanAxis.vertical;
    }

    switch (_panAxis) {
      case _LockedPanAxis.horizontal:
        if (_panStartLocal != null) {
          final totalDx = details.localPosition.dx - _panStartLocal!.dx;
          _updateHorizontalSeekFromTotalDx(totalDx, gestureWidth);
        }
      case _LockedPanAxis.vertical:
        if (_panStartLocal == null) break;
        final startX = _panStartLocal!.dx;
        final totalDy = details.localPosition.dy - _panStartLocal!.dy;
        if (startX < gestureWidth / 2) {
          unawaited(_applyBrightnessFromTotalDy(totalDy, gestureHeight));
        } else {
          _applyVolumeFromTotalDy(totalDy, gestureHeight);
        }
      case _LockedPanAxis.none:
        break;
    }
  }

  void _onPanEnd(DragEndDetails details) {
    if (_panAxis == _LockedPanAxis.horizontal && _horizSeekAccumulated != 0) {
      widget.onSeekRelative?.call(_horizSeekAccumulated);
    }
    if (_panAxis == _LockedPanAxis.horizontal) {
      _clearSeekPreview();
    }
    _panAxis = _LockedPanAxis.none;
    _panStartLocal = null;
    _volumeBaseline = null;
    _brightnessBaseline = null;
    _brightnessDragGen++;
  }

  void _onPanCancel() {
    if (_panAxis == _LockedPanAxis.horizontal) {
      _clearSeekPreview();
    }
    _panAxis = _LockedPanAxis.none;
    _panStartLocal = null;
    _volumeBaseline = null;
    _brightnessBaseline = null;
    _brightnessDragGen++;
  }

  Duration? _seekTargetDuration() {
    final base = _horizSeekBase ?? _readPosition();
    final dur = _readDuration();
    if (dur <= Duration.zero) return null;
    var target = base + Duration(seconds: _horizSeekAccumulated);
    if (target < Duration.zero) target = Duration.zero;
    if (target > dur) target = dur;
    return target;
  }

  void _cancelLongPress({bool commit = true}) {
    _longPressTimer?.cancel();
    _longPressSeekTimer?.cancel();
    if (_holdSpeedActive) {
      _holdSpeedActive = false;
      widget.onHoldSpeedChanged?.call(false);
      _hideHudNow();
    }
    if (commit && _longPressActive && _longPressAccumulatedSeconds != 0) {
      widget.onSeekRelative?.call(_longPressAccumulatedSeconds);
      widget.onSeekPreview?.call(0);
    }
    _longPressActive = false;
    _longPressDirection = 0;
    _longPressAccumulatedSeconds = 0;
    _longPressStartTime = null;
  }

  /// Right half with an [PlayerGestureLayer.onHoldSpeedChanged] handler boosts
  /// playback speed; otherwise (and on the left half) fall back to accelerated
  /// seek, which is the only way to move backwards.
  void _startLongPressSeek(int direction) {
    if (direction > 0 && widget.onHoldSpeedChanged != null) {
      _holdSpeedActive = true;
      _longPressDirection = direction;
      _longPressStartTime = DateTime.now();
      widget.onHoldSpeedChanged!(true);
      _showHud(PlayerGestureHudKind.speed, value: holdFastForwardRate);
      // Keep the HUD up for the whole hold instead of the usual 500 ms fade.
      _hudHideTimer?.cancel();
      return;
    }
    _longPressDirection = direction;
    _longPressAccumulatedSeconds = 0;
    _longPressStartTime = DateTime.now();
    _longPressActive = true;
    _horizSeekBase = _readPosition();
    _longPressSeekTimer?.cancel();
    _longPressSeekTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!_longPressActive || !mounted) return;
      _notify();
      final elapsed = DateTime.now().difference(_longPressStartTime!);
      final step = _seekStepForDuration(elapsed);
      _longPressAccumulatedSeconds += step * _longPressDirection;
      _horizSeekAccumulated = _longPressAccumulatedSeconds;
      widget.onSeekPreview?.call(_horizSeekAccumulated);
      _showHud(PlayerGestureHudKind.seek, seekSeconds: _horizSeekAccumulated);
    });
  }

  static int _seekStepForDuration(Duration held) =>
      gestureSeekStepForHold(held);

  int _brightnessDragGen = 0;

  Future<void> _applyBrightnessFromTotalDy(
    double totalDy,
    double height,
  ) async {
    if (!isAndroidMobileUi || height <= 0) return;
    final gen = _brightnessDragGen;
    try {
      final sb = ScreenBrightness();
      var baseline = _brightnessBaseline;
      if (baseline == null) {
        baseline = await sb.application;
        if (!mounted || gen != _brightnessDragGen) return;
        _brightnessBaseline ??= baseline;
        baseline = _brightnessBaseline!;
      }
      final delta =
          -(totalDy / height) * _brightnessRangePerFullHeight;
      final next = (baseline + delta).clamp(0.0, 1.0);
      await sb.setApplicationScreenBrightness(next);
      if (!mounted || gen != _brightnessDragGen) return;
      _showHud(PlayerGestureHudKind.brightness, value: next);
      widget.onBrightnessDelta?.call(next - baseline);
    } catch (_) {
      // Brightness control unavailable on this device — silently ignore.
    }
  }

  void _applyVolumeFromTotalDy(double totalDy, double height) {
    if (height <= 0 || _volumeBaseline == null) return;
    final delta = -(totalDy / height) * _volumeRangePerFullHeight;
    final next = (_volumeBaseline! + delta).clamp(0.0, 100.0);
    final currentVol =
        (widget.player?.state?.volume as num?)?.toDouble() ?? _volumeBaseline!;
    final change = next - currentVol;
    if (change.abs() < 0.01) return;
    widget.onVolumeDelta?.call(change);
    _showHud(PlayerGestureHudKind.volume, value: next);
  }

  void _onDoubleTapDown(TapDownDetails details) {
    _singleTapTimer?.cancel();
    _awaitingDoubleTap = false;
    _notify();

    final box = _gestureKey.currentContext?.findRenderObject() as RenderBox?;
    final width =
        (box != null && box.hasSize && box.size.width > 0)
            ? box.size.width
            : _layoutWidth;
    final zone = _tapZoneFor(details.localPosition, width);

    if (zone == _TapZone.middle) {
      widget.onPlayPause?.call();
      setState(() {
        _rippleCenter = details.localPosition;
        _rippleForward = true;
        _rippleIcon =
            widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded;
      });
      return;
    }

    final forward = zone == _TapZone.right;
    final seconds = forward ? 10 : -10;
    widget.onSeekRelative?.call(seconds);
    _showHud(PlayerGestureHudKind.seek, seekSeconds: seconds);

    setState(() {
      _rippleCenter = details.localPosition;
      _rippleForward = forward;
      _rippleIcon = null;
    });
  }

  void _onRippleFinished() {
    if (!mounted) return;
    setState(() => _rippleCenter = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!isAndroidMobileUi) return widget.child;

    final seekDur = _readDuration();
    final seekTarget = _hudKind == PlayerGestureHudKind.seek &&
            _horizSeekAccumulated != 0
        ? _seekTargetDuration()
        : null;

    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned.fill(
            child: LayoutBuilder(
            builder: (context, constraints) {
              _layoutWidth = constraints.maxWidth.isFinite &&
                      constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : 400.0;
              _layoutHeight = constraints.maxHeight.isFinite &&
                      constraints.maxHeight > 0
                  ? constraints.maxHeight
                  : 800.0;
              final gestureWidth = _layoutWidth;
              final gestureHeight = _layoutHeight;
              return GestureDetector(
            key: _gestureKey,
            behavior: HitTestBehavior.translucent,

            onTap: () {
              if (_awaitingDoubleTap) return;
              _singleTapTimer?.cancel();
              _awaitingDoubleTap = true;
              _singleTapTimer = Timer(_doubleTapTimeout, () {
                _awaitingDoubleTap = false;
                widget.onTap?.call();
              });
            },
            onDoubleTapDown: _onDoubleTapDown,

            onPanStart: _onPanStart,
            onPanUpdate: (details) =>
                _onPanUpdate(details, gestureWidth, gestureHeight),
            onPanEnd: _onPanEnd,
            onPanCancel: _onPanCancel,

            onLongPressStart: (details) {
              _notify();
              final direction =
                  _isRightHalf(details.localPosition, gestureWidth) ? 1 : -1;
              _startLongPressSeek(direction);
            },
            onLongPressMoveUpdate: (details) {
              if (!_longPressActive) return;
              final newDir =
                  _isRightHalf(details.localPosition, gestureWidth) ? 1 : -1;
              if (newDir != _longPressDirection) {
                _longPressDirection = newDir;
                _longPressStartTime = DateTime.now();
              }
            },
            onLongPressEnd: (_) => _cancelLongPress(),
            onLongPressCancel: () => _cancelLongPress(commit: false),
              );
            },
          ),
        ),
        PlayerGestureHints(
          visible: !widget.isPlaying && seekDur > Duration.zero,
        ),
        PlayerGestureHud(
          visible: _hudVisible && _hudKind != PlayerGestureHudKind.none,
          kind: _hudKind,
          value: _hudValue,
          seekSeconds: _hudSeekSeconds,
          seekTarget: seekTarget,
          seekDuration: seekDur > Duration.zero ? seekDur : null,
          seekChapterTitle: seekTarget != null
              ? widget.seekChapterPreviewBuilder?.call(seekTarget)?.title
              : null,
          seekPreviewImageUrl: seekTarget != null
              ? widget.seekChapterPreviewBuilder?.call(seekTarget)?.imageUrl
              : null,
          seekPreviewImageHeaders: widget.imageHeaders,
        ),
        if (_rippleCenter != null)
          PlayerGestureDoubleTapRipple(
            center: _rippleCenter!,
            forward: _rippleForward,
            icon: _rippleIcon,
            onFinished: _onRippleFinished,
          ),
      ],
      ),
    );
  }
}
