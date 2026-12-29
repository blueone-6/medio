import 'package:flutter/material.dart';

import '../../core/player/skip_intro_outro.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';

/// Opens a centered dark cinema modal to configure per-series intro/outro skip
/// durations and auto-skip behavior.
Future<SeriesSkipConfig?> showSeriesSkipSheet(
  BuildContext context, {
  required String seriesName,
  required SeriesSkipConfig initial,
  required Duration currentPosition,
  required Duration duration,
  SkipIntroWindow? detectedMarkerIntro,
  Duration? detectedMarkerCredits,
  bool isTv = false,
}) {
  return showDialog<SeriesSkipConfig>(
    context: context,
    barrierColor: Colors.black54,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: _SeriesSkipSheetBody(
        seriesName: seriesName,
        initial: initial,
        currentPosition: currentPosition,
        duration: duration,
        detectedMarkerIntro: detectedMarkerIntro,
        detectedMarkerCredits: detectedMarkerCredits,
        isTv: isTv,
      ),
    ),
  );
}

class _SeriesSkipSheetBody extends StatefulWidget {
  const _SeriesSkipSheetBody({
    required this.seriesName,
    required this.initial,
    required this.currentPosition,
    required this.duration,
    this.detectedMarkerIntro,
    this.detectedMarkerCredits,
    required this.isTv,
  });

  final String seriesName;
  final SeriesSkipConfig initial;
  final Duration currentPosition;
  final Duration duration;
  final SkipIntroWindow? detectedMarkerIntro;
  final Duration? detectedMarkerCredits;
  final bool isTv;

  @override
  State<_SeriesSkipSheetBody> createState() => _SeriesSkipSheetBodyState();
}

class _SeriesSkipSheetBodyState extends State<_SeriesSkipSheetBody> {
  late SeriesSkipConfig _config;

  @override
  void initState() {
    super.initState();
    _config = widget.initial;
  }

  int? get _currentIntroCandidateSeconds {
    final s = widget.currentPosition.inSeconds;
    if (s < 5 || s > skipIntroMaxSeconds) return null;
    if (widget.duration > Duration.zero &&
        widget.currentPosition >=
            widget.duration - const Duration(seconds: 30)) {
      return null;
    }
    return s;
  }

  int? get _currentOutroCandidateSeconds {
    if (widget.duration <= const Duration(seconds: 60)) return null;
    final remaining = (widget.duration - widget.currentPosition).inSeconds;
    if (remaining < 5 || remaining > skipOutroMaxSeconds) return null;
    final halfSec = widget.duration.inSeconds ~/ 2;
    if (remaining > halfSec) return null;
    return remaining;
  }

  void _adjustIntro(int delta) {
    setState(() {
      _config = _config.copyWith(
        introSkipSeconds: clampSkipSeconds(
          _config.introSkipSeconds + delta,
          maxSeconds: skipIntroMaxSeconds,
        ),
      );
    });
  }

  void _adjustOutro(int delta) {
    setState(() {
      _config = _config.copyWith(
        outroLeadSeconds: clampSkipSeconds(
          _config.outroLeadSeconds + delta,
          maxSeconds: skipOutroMaxSeconds,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width * 0.82).clamp(320.0, 420.0);
    final introCandidate = _currentIntroCandidateSeconds;
    final outroCandidate = _currentOutroCandidateSeconds;

    final markerSummary = _buildMarkerSummary();

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: width,
        maxHeight: size.height * 0.86,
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
                icon: Icons.fast_forward_rounded,
                title: '片头片尾',
                subtitle:
                    '${widget.seriesName.isEmpty ? '当前剧集' : widget.seriesName} · 按剧集记忆',
                onClose: () => Navigator.of(context).pop(null),
                isTv: widget.isTv,
              ),
              if (markerSummary != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0x14FFFFFF),
                    borderRadius: AppRadius.smR,
                  ),
                  child: Text(
                    markerSummary,
                    style: TextStyle(
                      color: palette.foregroundDim,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _StepperSection(
                title: '跳过片头',
                valueText: formatSkipSeconds(_config.introSkipSeconds),
                canDecCoarse: _config.introSkipSeconds > 0,
                canDecFine: _config.introSkipSeconds > 0,
                canIncFine: _config.introSkipSeconds < skipIntroMaxSeconds,
                canIncCoarse: _config.introSkipSeconds < skipIntroMaxSeconds,
                onAdjust: _adjustIntro,
                onReset: _config.introSkipSeconds == 0
                    ? null
                    : () => setState(
                          () => _config = _config.copyWith(introSkipSeconds: 0),
                        ),
                quickLabel: introCandidate != null
                    ? '设为当前位置 (${formatSkipClock(Duration(seconds: introCandidate))})'
                    : null,
                onQuickTap: introCandidate != null
                    ? () => setState(
                          () => _config = _config.copyWith(
                            introSkipSeconds: introCandidate,
                          ),
                        )
                    : null,
                isTv: widget.isTv,
                palette: palette,
              ),
              const SizedBox(height: 14),
              _StepperSection(
                title: '片尾提前切下集',
                valueText: formatSkipSeconds(_config.outroLeadSeconds),
                canDecCoarse: _config.outroLeadSeconds > 0,
                canDecFine: _config.outroLeadSeconds > 0,
                canIncFine: _config.outroLeadSeconds < skipOutroMaxSeconds,
                canIncCoarse: _config.outroLeadSeconds < skipOutroMaxSeconds,
                onAdjust: _adjustOutro,
                onReset: _config.outroLeadSeconds == 0
                    ? null
                    : () => setState(
                          () => _config = _config.copyWith(outroLeadSeconds: 0),
                        ),
                quickLabel: outroCandidate != null
                    ? '设为当前剩余 (${formatSkipClock(Duration(seconds: outroCandidate))})'
                    : null,
                onQuickTap: outroCandidate != null
                    ? () => setState(
                          () => _config = _config.copyWith(
                            outroLeadSeconds: outroCandidate,
                          ),
                        )
                    : null,
                isTv: widget.isTv,
                palette: palette,
              ),
              const SizedBox(height: 12),
              _AutoSkipRow(
                value: _config.autoSkipIntro,
                isTv: widget.isTv,
                palette: palette,
                onToggle: () => setState(
                  () => _config = _config.copyWith(
                    autoSkipIntro: !_config.autoSkipIntro,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _SheetActionButton(
                    label: '重置本剧',
                    onTap: _config.isEmpty
                        ? null
                        : () => setState(
                              () => _config = const SeriesSkipConfig(),
                            ),
                    isTv: widget.isTv,
                    background: const Color(0x1AFFFFFF),
                    foreground: _config.isEmpty
                        ? palette.foregroundFaint
                        : palette.foregroundDim,
                  ),
                  const Spacer(),
                  _SheetActionButton(
                    label: '取消',
                    onTap: () => Navigator.of(context).pop(null),
                    isTv: widget.isTv,
                    background: const Color(0x1AFFFFFF),
                    foreground: palette.foregroundDim,
                  ),
                  const SizedBox(width: 8),
                  _SheetActionButton(
                    label: '保存',
                    autofocus: widget.isTv,
                    onTap: () => Navigator.of(context).pop(_config),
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

  String? _buildMarkerSummary() {
    final parts = <String>[];
    final intro = widget.detectedMarkerIntro;
    if (intro != null) {
      parts.add(
        '片头 ${formatSkipClock(intro.start)}–${formatSkipClock(intro.end)}',
      );
    }
    final credits = widget.detectedMarkerCredits;
    if (credits != null) {
      parts.add('片尾起始 ${formatSkipClock(credits)}');
    }
    if (parts.isEmpty) return null;
    return '服务端标记：${parts.join(' · ')}';
  }
}

class _StepperSection extends StatelessWidget {
  const _StepperSection({
    required this.title,
    required this.valueText,
    required this.canDecCoarse,
    required this.canDecFine,
    required this.canIncFine,
    required this.canIncCoarse,
    required this.onAdjust,
    required this.onReset,
    this.quickLabel,
    this.onQuickTap,
    required this.isTv,
    required this.palette,
  });

  final String title;
  final String valueText;
  final bool canDecCoarse;
  final bool canDecFine;
  final bool canIncFine;
  final bool canIncCoarse;
  final ValueChanged<int> onAdjust;
  final VoidCallback? onReset;
  final String? quickLabel;
  final VoidCallback? onQuickTap;
  final bool isTv;
  final PlayerColors palette;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                color: palette.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            if (onReset != null)
              InkWell(
                borderRadius: AppRadius.xsR,
                onTap: onReset,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    '清零',
                    style: TextStyle(
                      color: palette.foregroundDim,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _StepButton(
                label: '-15s',
                enabled: canDecCoarse,
                onTap: () => onAdjust(-skipAdjustCoarseStepSeconds),
                isTv: isTv,
                palette: palette,
              ),
              const SizedBox(width: 6),
              _StepButton(
                label: '-5s',
                enabled: canDecFine,
                onTap: () => onAdjust(-skipAdjustStepSeconds),
                isTv: isTv,
                palette: palette,
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 82,
                child: Text(
                  valueText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: valueText == '关闭'
                        ? palette.foregroundDim
                        : palette.accent,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _StepButton(
                label: '+5s',
                enabled: canIncFine,
                onTap: () => onAdjust(skipAdjustStepSeconds),
                isTv: isTv,
                palette: palette,
              ),
              const SizedBox(width: 6),
              _StepButton(
                label: '+15s',
                enabled: canIncCoarse,
                onTap: () => onAdjust(skipAdjustCoarseStepSeconds),
                isTv: isTv,
                palette: palette,
              ),
            ],
          ),
        ),
        if (quickLabel != null && onQuickTap != null) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: _QuickChipButton(
              label: quickLabel!,
              onTap: onQuickTap!,
              isTv: isTv,
              palette: palette,
            ),
          ),
        ],
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.label,
    required this.enabled,
    required this.onTap,
    required this.isTv,
    required this.palette,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool isTv;
  final PlayerColors palette;

  @override
  Widget build(BuildContext context) {
    final btn = SizedBox(
      width: 48,
      height: 34,
      child: Material(
        color: const Color(0x1AFFFFFF),
        borderRadius: AppRadius.smR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: enabled ? palette.foreground : palette.foregroundFaint,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
    if (!isTv || !enabled) return btn;
    return TvFocusRing(
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: btn,
    );
  }
}

class _QuickChipButton extends StatelessWidget {
  const _QuickChipButton({
    required this.label,
    required this.onTap,
    required this.isTv,
    required this.palette,
  });

  final String label;
  final VoidCallback onTap;
  final bool isTv;
  final PlayerColors palette;

  @override
  Widget build(BuildContext context) {
    final chip = Material(
      color: const Color(0x14FFFFFF),
      borderRadius: AppRadius.smR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.my_location_rounded, size: 13, color: palette.accent),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: palette.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!isTv) return chip;
    return TvFocusRing(
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: chip,
    );
  }
}

class _AutoSkipRow extends StatelessWidget {
  const _AutoSkipRow({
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '自动跳过片头',
                      style: TextStyle(
                        color: palette.foreground,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      '新剧集起播时直接跳至片头结束',
                      style: TextStyle(
                        color: palette.foregroundDim,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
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

class _SheetActionButton extends StatelessWidget {
  const _SheetActionButton({
    required this.label,
    required this.onTap,
    required this.isTv,
    required this.background,
    required this.foreground,
    this.bold = false,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool isTv;
  final Color background;
  final Color foreground;
  final bool bold;
  final bool autofocus;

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
    if (!isTv || onTap == null) return btn;
    return TvFocusRing(
      autofocus: autofocus,
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: btn,
    );
  }
}
