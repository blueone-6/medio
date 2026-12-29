import 'package:flutter/material.dart';

import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import 'home_layout.dart';
import 'home_typography.dart';

/// Sticky top search bar for PC home (`streaming-home-pc-navigation-restored`).
class HomePcSearchHeader extends StatefulWidget {
  const HomePcSearchHeader({
    super.key,
    this.query,
    this.hintText = '搜索电影、剧集...',
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.focusNode,
    this.trailing,
  });

  /// When non-null, renders as an inline editable search field.
  final String? query;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final Widget? trailing;

  @override
  State<HomePcSearchHeader> createState() => _HomePcSearchHeaderState();
}

class _HomePcSearchHeaderState extends State<HomePcSearchHeader> {
  late final TextEditingController _controller;
  var _hovered = false;
  var _focused = false;

  bool get _isInlineSearch => widget.query != null;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.query ?? '');
  }

  @override
  void didUpdateWidget(covariant HomePcSearchHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final query = widget.query;
    if (query != null && query != _controller.text) {
      _controller.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    widget.onSubmitted?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;

    final searchPill = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: isDark
            ? cs.surfaceContainerHigh.withValues(alpha: 0.72)
            : cs.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.pillR,
          side: BorderSide(
            color: _focused
                ? cs.primary.withValues(alpha: 0.65)
                : cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.65),
            width: _focused ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: _isInlineSearch
            ? _InlineSearchField(
                controller: _controller,
                hintText: widget.hintText,
                focused: _focused,
                hovered: _hovered,
                onFocusChange: (f) => setState(() => _focused = f),
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                onClear: _clear,
                focusNode: widget.focusNode,
              )
            : _SearchEntryButton(
                hintText: widget.hintText,
                focused: _focused,
                hovered: _hovered,
                onFocusChange: (f) => setState(() => _focused = f),
                onTap: widget.onTap,
              ),
      ),
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints:
            const BoxConstraints(maxWidth: HomeLayout.pcContentMaxWidth),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HomeLayout.horizontalMargin,
            AppSpacing.lg,
            HomeLayout.horizontalMargin,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: _isInlineSearch ? double.infinity : 420,
                    ),
                    child: searchPill,
                  ),
                ),
              ),
              if (widget.trailing != null) ...[
                const SizedBox(width: AppSpacing.sm),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineSearchField extends StatelessWidget {
  const _InlineSearchField({
    required this.controller,
    required this.hintText,
    required this.focused,
    required this.hovered,
    required this.onFocusChange,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.focusNode,
  });

  final TextEditingController controller;
  final String hintText;
  final bool focused;
  final bool hovered;
  final ValueChanged<bool> onFocusChange;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback onClear;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: onFocusChange,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              color: hovered || focused ? cs.primary : cs.onSurfaceVariant,
              size: 18,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: TextField(
                focusNode: focusNode,
                controller: controller,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                textInputAction: TextInputAction.search,
                style: HomeTypography.bodyMd(cs.onSurface),
                cursorColor: cs.primary,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  hintText: hintText,
                  hintStyle: HomeTypography.bodyMd(cs.onSurfaceVariant),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                if (controller.text.isEmpty) return const SizedBox.shrink();
                return InkWell(
                  onTap: onClear,
                  borderRadius: BorderRadius.circular(12),
                  child: Tooltip(
                    message: '清空搜索',
                    child: Padding(
                      padding: const EdgeInsets.only(left: AppSpacing.xs),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchEntryButton extends StatelessWidget {
  const _SearchEntryButton({
    required this.hintText,
    required this.focused,
    required this.hovered,
    required this.onFocusChange,
    required this.onTap,
  });

  final String hintText;
  final bool focused;
  final bool hovered;
  final ValueChanged<bool> onFocusChange;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      label: '搜索电影、剧集，快捷键 Ctrl+F',
      child: InkWell(
        onTap: onTap,
        onFocusChange: onFocusChange,
        borderRadius: AppRadius.pillR,
        hoverColor: cs.onSurface.withValues(alpha: 0.06),
        focusColor: cs.primary.withValues(alpha: 0.08),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  color: hovered || focused ? cs.primary : cs.onSurfaceVariant,
                  size: 18,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  hintText,
                  style: HomeTypography.bodyMd(cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
  }
}
