import 'package:flutter/material.dart';

import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';

/// 全站统一的搜索框视觉：48dp 胶囊、`surfaceContainerHigh` 底、聚焦金色描边。
///
/// 首页的只读入口用 [MediaSearchEntry]；搜索页、发现页和影视页的可输入框用
/// [MediaSearchField]，三者共享同一套高度、圆角、边框与图标尺寸，避免同
/// 一个「搜索」在不同页面长出三种样子。
abstract final class _SearchSurface {
  static const double height = 48;
  static const EdgeInsets padding = EdgeInsets.symmetric(
    horizontal: AppSpacing.lg,
  );

  static Color fill(BuildContext context) =>
      Theme.of(context).colorScheme.surfaceContainerHigh;

  static ShapeBorder shape(BuildContext context, {required bool focused}) {
    final cs = Theme.of(context).colorScheme;
    return RoundedRectangleBorder(
      borderRadius: AppRadius.pillR,
      side: BorderSide(
        color: focused
            ? cs.primary.withValues(alpha: 0.55)
            : cs.outlineVariant.withValues(alpha: 0.45),
        width: focused ? 2 : 1,
      ),
    );
  }

  static Widget searchIcon(BuildContext context, {required bool focused}) {
    final cs = Theme.of(context).colorScheme;
    return Icon(
      Icons.search_rounded,
      size: 20,
      color: focused
          ? cs.primary
          : cs.onSurfaceVariant.withValues(alpha: 0.7),
    );
  }
}

/// 可输入的搜索框，供搜索页 / 发现页 / 影视页共用。
class MediaSearchField extends StatefulWidget {
  const MediaSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.textInputAction = TextInputAction.search,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// 清空回调；不传时默认清空 controller 并触发一次 [onChanged]。
  final VoidCallback? onClear;
  final TextInputAction textInputAction;

  @override
  State<MediaSearchField> createState() => _MediaSearchFieldState();
}

class _MediaSearchFieldState extends State<MediaSearchField> {
  var _focused = false;

  void _clear() {
    if (widget.onClear != null) {
      widget.onClear!();
      return;
    }
    widget.controller.clear();
    widget.onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      height: _SearchSurface.height,
      child: Material(
        color: _SearchSurface.fill(context),
        shape: _SearchSurface.shape(context, focused: _focused),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: _SearchSurface.padding,
          child: Row(
            children: [
              _SearchSurface.searchIcon(context, focused: _focused),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (focused) =>
                      setState(() => _focused = focused),
                  child: TextField(
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    autofocus: widget.autofocus,
                    textInputAction: widget.textInputAction,
                    onChanged: widget.onChanged,
                    onSubmitted: widget.onSubmitted,
                    style: textTheme.bodyMedium?.copyWith(color: cs.onSurface),
                    cursorColor: cs.primary,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: widget.hintText,
                      hintStyle: textTheme.bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) {
                  if (widget.controller.text.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return IconButton(
                    tooltip: '清空搜索',
                    onPressed: _clear,
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 只读搜索入口（首页）：与 [MediaSearchField] 同一视觉，点击进入搜索页。
class MediaSearchEntry extends StatelessWidget {
  const MediaSearchEntry({
    super.key,
    required this.hintText,
    required this.onTap,
    this.semanticLabel,
  });

  final String hintText;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: _SearchSurface.height,
      child: Material(
        color: _SearchSurface.fill(context),
        shape: _SearchSurface.shape(context, focused: false),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          label: semanticLabel ?? hintText,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: _SearchSurface.padding,
              child: Row(
                children: [
                  _SearchSurface.searchIcon(context, focused: false),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      hintText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
