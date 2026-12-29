import 'package:flutter/material.dart';

/// Desktop / web: no gesture handling.
class PlayerGestureLayer extends StatelessWidget {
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
  final void Function(int deltaSeconds)? onSeekPreview;
  final void Function(double fraction)? onSeekToFraction;
  final void Function(double delta)? onVolumeDelta;
  final void Function(double delta)? onBrightnessDelta;
  final VoidCallback? onUserInteraction;
  final void Function(bool active)? onHoldSpeedChanged;
  final bool isPlaying;
  final dynamic player;
  final ({String? title, String? imageUrl})? Function(Duration target)?
      seekChapterPreviewBuilder;
  final Map<String, String> imageHeaders;

  @override
  Widget build(BuildContext context) => child;
}
