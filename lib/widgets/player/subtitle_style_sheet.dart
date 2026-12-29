import 'package:flutter/material.dart';

import '../../core/player/subtitle_style_config.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';

/// Opens a WYSIWYG subtitle appearance tuning modal.
///
/// Uses a light translucent backdrop plus an in-sheet scene preview strip AND
/// invokes [onChanged] immediately on every tweak so the live video subtitle
/// updates in real time behind the dialog.
Future<void> showSubtitleStyleSheet(
  BuildContext context, {
  required double initialFontSize,
  required SubtitleStyleConfig initialStyle,
  required double defaultFontSize,
  required void Function(double fontSize, SubtitleStyleConfig style) onChanged,
  bool isTv = false,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black26,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: _SubtitleStyleSheetBody(
        initialFontSize: initialFontSize,
        initialStyle: initialStyle,
        defaultFontSize: defaultFontSize,
        onChanged: onChanged,
        isTv: isTv,
      ),
    ),
  );
}

class _SubtitleStyleSheetBody extends StatefulWidget {
  const _SubtitleStyleSheetBody({
    required this.initialFontSize,
    required this.initialStyle,
    required this.defaultFontSize,
    required this.onChanged,
    required this.isTv,
  });

  final double initialFontSize;
  final SubtitleStyleConfig initialStyle;
  final double defaultFontSize;
  final void Function(double fontSize, SubtitleStyleConfig style) onChanged;
  final bool isTv;

  @override
  State<_SubtitleStyleSheetBody> createState() =>
      _SubtitleStyleSheetBodyState();
}

class _SubtitleStyleSheetBodyState extends State<_SubtitleStyleSheetBody> {
  static const double _minFontSize = 24.0;
  static const double _maxFontSize = 72.0;

  late double _fontSize;
  late SubtitleStyleConfig _style;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.initialFontSize.clamp(_minFontSize, _maxFontSize);
    _style = widget.initialStyle;
  }

  void _emit(double nextFontSize, SubtitleStyleConfig nextStyle) {
    final clampedSize = nextFontSize.clamp(_minFontSize, _maxFontSize);
    setState(() {
      _fontSize = clampedSize;
      _style = nextStyle;
    });
    widget.onChanged(clampedSize, nextStyle);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width * 0.84).clamp(320.0, 440.0);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: width,
        maxHeight: size.height * 0.88,
      ),
      child: PlayerCinemaGlass(
        borderRadius: AppRadius.lgR,
        blurSigma: 18,
        opacity: 0.90,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PlayerCinemaSheetHeader(
                icon: Icons.subtitles_outlined,
                title: '字幕外观',
                onClose: () => Navigator.of(context).pop(),
                isTv: widget.isTv,
              ),
              const SizedBox(height: 12),
              _buildPreviewStage(palette),
              const SizedBox(height: 14),
              _SliderRow(
                label: '字号',
                valueText: '${_fontSize.round()}',
                value: _fontSize,
                min: _minFontSize,
                max: _maxFontSize,
                step: 2.0,
                isTv: widget.isTv,
                palette: palette,
                autofocus: widget.isTv,
                onChanged: (v) => _emit(v, _style),
              ),
              const SizedBox(height: 8),
              _SliderRow(
                label: '描边粗细',
                valueText: _style.hasOutline
                    ? '${_style.outlineWidth.toStringAsFixed(1)} px'
                    : '关闭',
                value: _style.outlineWidth,
                min: SubtitleStyleConfig.minOutlineWidth,
                max: SubtitleStyleConfig.maxOutlineWidth,
                step: 0.5,
                isTv: widget.isTv,
                palette: palette,
                onChanged: (v) => _emit(_fontSize, _style.copyWith(outlineWidth: v)),
              ),
              const SizedBox(height: 8),
              _SliderRow(
                label: '阴影强度',
                valueText: _style.hasShadow
                    ? '${(_style.shadowOpacity * 100).round()}%'
                    : '关闭',
                value: _style.shadowOpacity,
                min: SubtitleStyleConfig.minShadowOpacity,
                max: SubtitleStyleConfig.maxShadowOpacity,
                step: 0.1,
                isTv: widget.isTv,
                palette: palette,
                onChanged: (v) => _emit(
                  _fontSize,
                  _style.copyWith(
                    shadowOpacity: v,
                    shadowBlur: v <= 0.02 ? 0.0 : (1.5 + v * 3.5),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _SliderRow(
                label: '背景透明条',
                valueText: _style.hasBackgroundBar
                    ? '${(_style.backgroundOpacity * 100).round()}%'
                    : '关闭',
                value: _style.backgroundOpacity,
                min: SubtitleStyleConfig.minBackgroundOpacity,
                max: SubtitleStyleConfig.maxBackgroundOpacity,
                step: 0.05,
                isTv: widget.isTv,
                palette: palette,
                onChanged: (v) =>
                    _emit(_fontSize, _style.copyWith(backgroundOpacity: v)),
              ),
              const SizedBox(height: 8),
              _SliderRow(
                label: '垂直位置',
                valueText: _style.bottomOffset.abs() < 0.5
                    ? '默认'
                    : '${_style.bottomOffset > 0 ? '+' : ''}${_style.bottomOffset.round()} px',
                value: _style.bottomOffset,
                min: SubtitleStyleConfig.minBottomOffset,
                max: SubtitleStyleConfig.maxBottomOffset,
                step: 10.0,
                isTv: widget.isTv,
                palette: palette,
                onChanged: (v) =>
                    _emit(_fontSize, _style.copyWith(bottomOffset: v)),
              ),
              const SizedBox(height: 10),
              _BoldToggleRow(
                value: _style.bold,
                isTv: widget.isTv,
                palette: palette,
                onToggle: () =>
                    _emit(_fontSize, _style.copyWith(bold: !_style.bold)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _SheetBtn(
                    label: '恢复默认',
                    onTap: () => _emit(
                      widget.defaultFontSize,
                      const SubtitleStyleConfig(),
                    ),
                    isTv: widget.isTv,
                    background: const Color(0x1AFFFFFF),
                    foreground: palette.foregroundDim,
                  ),
                  const Spacer(),
                  _SheetBtn(
                    label: '完成',
                    onTap: () => Navigator.of(context).pop(),
                    isTv: widget.isTv,
                    background: palette.accent,
                    foreground: AppColors.contrastForeground(palette.accent),
                    bold: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Miniature cinema frame showing live outline, shadow, translucent strip,
  /// weight, and relative vertical shift.
  Widget _buildPreviewStage(PlayerColors palette) {
    final previewFontSize = (_fontSize / 48.0 * 16.5).clamp(11.0, 24.0);
    // Map bottomOffset (-40..140) to 4..34 px inside the 92 px preview stage.
    final normalizedShift =
        ((_style.bottomOffset - SubtitleStyleConfig.minBottomOffset) /
                (SubtitleStyleConfig.maxBottomOffset -
                    SubtitleStyleConfig.minBottomOffset))
            .clamp(0.0, 1.0);
    final previewBottom = 6.0 + normalizedShift * 28.0;

    return Container(
      height: 96,
      decoration: BoxDecoration(
        borderRadius: AppRadius.mdR,
        border: Border.all(color: palette.hudBorder),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1F2733),
            Color(0xFF39414C),
            Color(0xFF16181D),
          ],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 10,
            right: 10,
            bottom: previewBottom,
            child: Center(
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: _style.hasBackgroundBar ? 10 : 6,
                  vertical: _style.hasBackgroundBar ? 4 : 2,
                ),
                decoration: _style.hasBackgroundBar
                    ? BoxDecoration(
                        color: _style.backgroundColor,
                        borderRadius: BorderRadius.circular(5),
                      )
                    : null,
                child: Text(
                  '中文字幕预览效果\nSubtitle Preview',
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: previewFontSize,
                    fontWeight: _style.fontWeight,
                    height: 1.3,
                    shadows: _style.buildTextShadows(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.isTv,
    required this.palette,
    required this.onChanged,
    this.autofocus = false,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final double step;
  final bool isTv;
  final PlayerColors palette;
  final ValueChanged<double> onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              label,
              style: TextStyle(
                color: palette.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              valueText,
              style: TextStyle(
                color: palette.accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        if (isTv) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              _TvStepBtn(
                label: '−',
                autofocus: autofocus,
                palette: palette,
                onTap: () => onChanged((value - step).clamp(min, max)),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: LinearProgressIndicator(
                    value: max > min
                        ? ((value - min) / (max - min)).clamp(0.0, 1.0)
                        : 0.0,
                    backgroundColor: const Color(0x28FFFFFF),
                    valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                    minHeight: 4,
                    borderRadius: AppRadius.pillR,
                  ),
                ),
              ),
              _TvStepBtn(
                label: '+',
                palette: palette,
                onTap: () => onChanged((value + step).clamp(min, max)),
              ),
            ],
          ),
        ] else
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: palette.accent,
              inactiveTrackColor: const Color(0x33FFFFFF),
              thumbColor: palette.accent,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) / step).round().clamp(1, 50),
              onChanged: onChanged,
            ),
          ),
      ],
    );
  }
}

class _TvStepBtn extends StatelessWidget {
  const _TvStepBtn({
    required this.label,
    required this.palette,
    required this.onTap,
    this.autofocus = false,
  });

  final String label;
  final PlayerColors palette;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TvFocusRing(
      autofocus: autofocus,
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: SizedBox(
        width: 36,
        height: 32,
        child: Material(
          color: const Color(0x1AFFFFFF),
          borderRadius: AppRadius.smR,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: palette.foreground,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BoldToggleRow extends StatelessWidget {
  const _BoldToggleRow({
    required this.value,
    required this.isTv,
    required this.palette,
    required this.onToggle,
  });

  final bool value;
  final bool isTv;
  final PlayerColors palette;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final row = Material(
      color: const Color(0x10FFFFFF),
      borderRadius: AppRadius.smR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '字幕适度加粗',
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Switch(
                value: value,
                onChanged: (_) => onToggle(),
              ),
            ],
          ),
        ),
      ),
    );
    if (!isTv) return row;
    return TvFocusRing(
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onToggle,
      child: row,
    );
  }
}

class _SheetBtn extends StatelessWidget {
  const _SheetBtn({
    required this.label,
    required this.onTap,
    required this.isTv,
    required this.background,
    required this.foreground,
    this.bold = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool isTv;
  final Color background;
  final Color foreground;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: background,
      borderRadius: AppRadius.smR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 13,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    if (!isTv) return btn;
    return TvFocusRing(
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: btn,
    );
  }
}
