import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_motion.dart';
import '../../core/tv/tv_remote_actions.dart';
import 'tv_home_layout.dart';

/// Stitch `.tv-focus-ring` — scale + outline on D-Pad focus.
class TvFocusRing extends StatefulWidget {
  const TvFocusRing({
    super.key,
    required this.child,
    this.onActivate,
    this.autofocus = false,
    this.canRequestFocus = true,
    this.focusNode,
    this.onFocusChange,
    this.borderRadius = TvHomeLayout.cardRadius,
    this.scaleFocused = true,
    this.showBorder = true,
    this.borderWidth = TvHomeLayout.focusBorderWidth,
  });

  final Widget child;
  final VoidCallback? onActivate;
  final bool autofocus;
  final bool canRequestFocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final double borderRadius;
  final bool scaleFocused;
  final bool showBorder;
  final double borderWidth;

  @override
  State<TvFocusRing> createState() => _TvFocusRingState();
}

class _TvFocusRingState extends State<TvFocusRing> {
  FocusNode? _ownedNode;
  late FocusNode _node;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _attachNode(widget.focusNode);
  }

  void _attachNode(FocusNode? external) {
    if (external != null) {
      _node = external;
    } else {
      _ownedNode = FocusNode();
      _node = _ownedNode!;
    }
    _node.addListener(_onNodeChange);
    _focused = _node.hasFocus;
  }

  @override
  void didUpdateWidget(covariant TvFocusRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _node.removeListener(_onNodeChange);
      _ownedNode?.dispose();
      _ownedNode = null;
      _attachNode(widget.focusNode);
    }
  }

  @override
  void dispose() {
    _node.removeListener(_onNodeChange);
    _ownedNode?.dispose();
    _ownedNode = null;
    super.dispose();
  }

  void _onNodeChange() {
    if (!mounted) return;
    final f = _node.hasFocus;
    if (f != _focused) {
      setState(() => _focused = f);
      widget.onFocusChange?.call(f);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (!TvRemoteSelectKeys.isSelect(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    widget.onActivate?.call();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = _focused && widget.canRequestFocus;
    final borderW = widget.borderWidth;
    final motion = AppMotion.animationsEnabled(context);
    final duration = AppMotion.effectiveDuration(context, AppMotion.fast);

    return Semantics(
      button: widget.onActivate != null,
      focused: active,
      enabled: widget.canRequestFocus,
      child: Focus(
        focusNode: _node,
        autofocus: widget.autofocus && widget.canRequestFocus,
        canRequestFocus: widget.canRequestFocus,
        skipTraversal: !widget.canRequestFocus,
        onKeyEvent: _onKey,
        child: AnimatedScale(
          scale: (motion && active && widget.scaleFocused)
              ? TvHomeLayout.focusScale
              : 1.0,
          duration: duration,
          curve: AppMotion.emphasized,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.passthrough,
            children: [
              widget.child,
              if (widget.showBorder)
                Positioned(
                  left: -borderW,
                  top: -borderW,
                  right: -borderW,
                  bottom: -borderW,
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: duration,
                      curve: AppMotion.emphasized,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          widget.borderRadius + borderW,
                        ),
                        border: Border.all(
                          color: active ? cs.primary : Colors.transparent,
                          width: borderW,
                        ),
                        boxShadow: active && cs.brightness == Brightness.dark
                            ? [
                                BoxShadow(
                                  color: cs.primary.withValues(alpha: 0.28),
                                  blurRadius: 18,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
