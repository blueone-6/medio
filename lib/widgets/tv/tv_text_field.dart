import 'package:flutter/material.dart';

import '../../core/theme/app_motion.dart';
import 'tv_home_layout.dart';

/// TV 遥控器友好的输入框：有序焦点遍历 + 聚焦高亮。
class TvTextField extends StatefulWidget {
  const TvTextField({
    super.key,
    required this.controller,
    required this.labelText,
    this.hintText,
    this.obscureText = false,
    this.focusNode,
    this.autofocus = false,
    this.traversalOrder = 0,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
    this.keyboardType,
  });

  final TextEditingController controller;
  final String labelText;
  final String? hintText;
  final bool obscureText;
  final FocusNode? focusNode;
  final bool autofocus;
  final double traversalOrder;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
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
    _node.addListener(_onFocusChange);
    _focused = _node.hasFocus;
  }

  @override
  void didUpdateWidget(covariant TvTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _node.removeListener(_onFocusChange);
      _ownedNode?.dispose();
      _ownedNode = null;
      _attachNode(widget.focusNode);
    }
  }

  @override
  void dispose() {
    _node.removeListener(_onFocusChange);
    _ownedNode?.dispose();
    _ownedNode = null;
    super.dispose();
  }

  void _onFocusChange() {
    if (!mounted) return;
    final f = _node.hasFocus;
    if (f != _focused) setState(() => _focused = f);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return FocusTraversalOrder(
      order: NumericFocusOrder(widget.traversalOrder),
      child: AnimatedContainer(
        duration: AppMotion.effectiveDuration(context, AppMotion.fast),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(TvHomeLayout.cardRadius),
          border: Border.all(
            color: _focused ? cs.primary : cs.outline.withValues(alpha: 0.5),
            width: _focused ? 3 : 1,
          ),
        ),
        child: TextField(
          controller: widget.controller,
          focusNode: _node,
          autofocus: widget.autofocus,
          obscureText: widget.obscureText,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          onSubmitted: widget.onSubmitted,
          style: textTheme.titleMedium,
          decoration: InputDecoration(
            labelText: widget.labelText,
            hintText: widget.hintText,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            focusedErrorBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            labelStyle: textTheme.titleSmall,
            hintStyle: textTheme.bodyLarge?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.5),
            ),
          ),
        ),
      ),
    );
  }
}
