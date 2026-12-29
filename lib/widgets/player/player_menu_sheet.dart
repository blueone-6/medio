import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import 'player_hud_surface.dart';

/// One row in a [PlayerMenuSheet]. A row is either a section header
/// ([sectionTitle] != null), a leaf action ([onTap]), or a submenu entry
/// ([children] != null) that pushes a nested page inside the sheet.
@immutable
class PlayerMenuRow {
  const PlayerMenuRow({
    this.label,
    this.value,
    this.selected = false,
    this.onTap,
    this.children,
    this.sectionTitle,
    this.custom,
  });

  /// Required for regular rows; omitted when [sectionTitle] is set.
  final String? label;
  final String? value;
  final bool selected;
  final VoidCallback? onTap;
  final List<PlayerMenuRow>? children;
  final String? sectionTitle;

  /// Replaces the standard label/value layout with an interactive control.
  ///
  /// The sheet gives it a [PlayerMenuSheet.rowHeight] tall slot and the widget
  /// owns its horizontal padding, so controls such as the A/V offset stepper
  /// can put buttons on both sides of a centered value.
  final Widget? custom;
}

class _PlayerMenuPage {
  const _PlayerMenuPage(
      {required this.title, this.countText, required this.rows});

  final String title;
  final String? countText;
  final List<PlayerMenuRow> rows;
}

/// Centered frosted dark-cinema menu sheet used by desktop & mobile player
/// controls (subtitles, audio tracks, playback speed, and "more").
///
/// Dimensions and row rhythm: 300-400 logical pixels wide, 48 logical pixel
/// row height, frosted translucent cinema panel with hairline rim.
/// Rows with [PlayerMenuRow.children] push a nested page inside the same panel.
class PlayerMenuSheet extends StatefulWidget {
  const PlayerMenuSheet({
    super.key,
    required this.title,
    required this.rows,
    this.countText,
  });

  final String title;
  final String? countText;
  final List<PlayerMenuRow> rows;

  static const double rowHeight = 48;

  @override
  State<PlayerMenuSheet> createState() => _PlayerMenuSheetState();
}

class _PlayerMenuSheetState extends State<PlayerMenuSheet> {
  final List<_PlayerMenuPage> _stack = [];
  bool _animatingForward = true;

  @override
  void initState() {
    super.initState();
    _stack.add(_PlayerMenuPage(
      title: widget.title,
      countText: widget.countText,
      rows: widget.rows,
    ));
  }

  /// Refresh the root page when the caller rebuilds with new rows — sheets whose
  /// actions change a displayed value (e.g. subtitle offset) then update live
  /// instead of looking unresponsive. Sub-pages keep their own snapshot.
  @override
  void didUpdateWidget(PlayerMenuSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.rows, oldWidget.rows) && _stack.isNotEmpty) {
      setState(() {
        _stack[0] = _PlayerMenuPage(
          title: widget.title,
          countText: widget.countText,
          rows: widget.rows,
        );
      });
    }
  }

  _PlayerMenuPage get _page => _stack.last;

  void _push(List<PlayerMenuRow> rows, String title, String? countText) {
    setState(() {
      _animatingForward = true;
      _stack
          .add(_PlayerMenuPage(title: title, countText: countText, rows: rows));
    });
  }

  void _pop() {
    if (_stack.length <= 1) return;
    setState(() {
      _animatingForward = false;
      _stack.removeLast();
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width * 0.72).clamp(300.0, 400.0);
    // Size the panel to its content (capped at ~72% of the available height)
    // instead of filling the whole screen.
    final available = size.height - MediaQuery.paddingOf(context).vertical - 24;
    var contentH = 16.0; // ListView vertical padding
    for (final r in _page.rows) {
      contentH += r.sectionTitle != null ? 26.0 : PlayerMenuSheet.rowHeight;
    }
    contentH += 70.0; // header + divider + spacing
    final height = contentH.clamp(0.0, available * 0.72).toDouble();

    return Theme(
      data: playerCinemaTheme(context),
      child: SizedBox(
        width: width,
        height: height,
        child: ClipRRect(
          borderRadius: AppRadius.lgR,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Material(
              color: palette.panel.withValues(alpha: 0.84),
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.lgR,
                side: BorderSide(color: palette.hudBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: SafeArea(
                top: true,
                bottom: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(palette),
                    const SizedBox(height: 8),
                    Divider(height: 1, color: palette.hudBorder),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        transitionBuilder: (child, animation) {
                          final begin = _animatingForward
                              ? const Offset(0.08, 0)
                              : const Offset(-0.08, 0);
                          return SlideTransition(
                            position:
                                Tween<Offset>(begin: begin, end: Offset.zero)
                                    .animate(animation),
                            child: FadeTransition(opacity: animation, child: child),
                          );
                        },
                        child: ListView.builder(
                          key: ValueKey<int>(_stack.length),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: _page.rows.length,
                          itemBuilder: (context, index) =>
                              _buildRow(_page.rows[index], palette),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(PlayerColors palette) {
    final canPop = _stack.length > 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: canPop
                ? Material(
                    color: const Color(0x18FFFFFF),
                    borderRadius: AppRadius.smR,
                    child: InkWell(
                      borderRadius: AppRadius.smR,
                      onTap: _pop,
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: Icon(
                          Icons.arrow_back_rounded,
                          color: palette.foreground,
                          size: 20,
                        ),
                      ),
                    ),
                  )
                : null,
          ),
          Expanded(
            child: Text(
              _page.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.foreground,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
          ),
          if (_page.countText != null)
            Text(
              _page.countText!,
              style: TextStyle(
                color: palette.foregroundDim,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          const SizedBox(width: 10),
          Material(
            color: const Color(0x18FFFFFF),
            borderRadius: AppRadius.smR,
            child: InkWell(
              borderRadius: AppRadius.smR,
              onTap: () => Navigator.maybePop(context),
              child: SizedBox(
                width: 36,
                height: 36,
                child: Icon(
                  Icons.close_rounded,
                  color: palette.foreground,
                  size: 20,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(PlayerMenuRow row, PlayerColors palette) {
    if (row.sectionTitle != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          row.sectionTitle!,
          style: TextStyle(
            color: palette.foregroundDim,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
      );
    }

    if (row.custom != null) {
      return SizedBox(
        height: PlayerMenuSheet.rowHeight,
        child: row.custom,
      );
    }

    final label = row.label ?? '';
    final hasChildren = row.children != null && row.children!.isNotEmpty;
    final disabled = !hasChildren && row.onTap == null;
    final labelColor = row.selected
        ? palette.accent
        : (disabled
            ? palette.foregroundFaint
            : palette.foreground.withValues(alpha: 0.88));

    return Material(
      color: row.selected
          ? palette.accent.withValues(alpha: 0.14)
          : Colors.transparent,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Color(0x0EFFFFFF), width: 1),
          ),
        ),
        child: InkWell(
          onTap: disabled
              ? null
              : () {
                  if (hasChildren) {
                    _push(row.children!, row.label ?? '', null);
                  } else {
                    row.onTap?.call();
                  }
                },
          child: SizedBox(
            height: PlayerMenuSheet.rowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: labelColor,
                        fontSize: 14,
                        fontWeight:
                            row.selected ? FontWeight.w600 : FontWeight.w400,
                        height: 1.25,
                      ),
                    ),
                  ),
                  if (row.value != null) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 116),
                      child: Text(
                        row.value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: row.selected
                              ? palette.accent.withValues(alpha: 0.85)
                              : palette.foregroundDim,
                          fontSize: 12,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  if (hasChildren)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: palette.foregroundFaint,
                    )
                  else
                    Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: row.selected ? palette.accent : Colors.transparent,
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
