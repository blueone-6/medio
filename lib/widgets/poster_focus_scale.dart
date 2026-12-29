import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/layout/platform_layout.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../core/tv/tv_remote_actions.dart';

/// Poster hover/focus scale for pointer + D-Pad input.
///
/// On hover or keyboard/remote focus the child scales up slightly and gains a
/// soft shadow plus a primary-colored focus border — matching the Netflix/Plex
/// poster affordance. On touch-only devices this widget is a passthrough.
///
/// Extracted from `MediaCard` so discover and library poster cards share the
/// same interaction vocabulary.
class PosterFocusScale extends StatefulWidget {
  const PosterFocusScale({
    super.key,
    required this.child,
    this.borderRadius = AppRadius.mdR,
    this.scale = 1.05,
    this.hoverScale,
    this.focusScale,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double scale;

  /// Override scale on hover (defaults to [scale]).
  final double? hoverScale;

  /// Override scale on focus (defaults to [scale]).
  final double? focusScale;

  @override
  State<PosterFocusScale> createState() => _PosterFocusScaleState();
}

class _PosterFocusScaleState extends State<PosterFocusScale> {
  bool _hover = false;
  bool _focused = false;

  bool get _active => _hover || _focused;

  double get _effectiveScale {
    if (_focused && widget.focusScale != null) return widget.focusScale!;
    if (_hover && widget.hoverScale != null) return widget.hoverScale!;
    return widget.scale;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final modality = context.inputModality;
    final interactive = modality == InputModality.pointer ||
        modality == InputModality.dpad;

    if (!interactive) return widget.child;

    final duration = AppMotion.effectiveDuration(context, AppMotion.fast);
    final motion = AppMotion.animationsEnabled(context);
    final active = _active;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Focus(
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (TvRemoteSelectKeys.isSelect(event.logicalKey)) {
            Actions.invoke(context, const ActivateIntent());
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: AnimatedScale(
          scale: (motion && active) ? _effectiveScale : 1.0,
          duration: duration,
          curve: AppMotion.emphasized,
          child: AnimatedContainer(
            duration: duration,
            foregroundDecoration: BoxDecoration(
              borderRadius: widget.borderRadius,
              border: Border.all(
                color: _focused ? cs.primary : Colors.transparent,
                width: 2.5,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
