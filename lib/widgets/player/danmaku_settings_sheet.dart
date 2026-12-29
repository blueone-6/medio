import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/player/danmaku/danmaku_models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';

/// Callback to search DandanPlay anime/episodes manually from inside the sheet.
typedef DanmakuManualSearchCallback = Future<
    ({List<DanmakuAnimeMatch> animes, String? error, bool requiresAuth})> Function(
  String keyword,
);

/// Callback when the user picks a specific DandanPlay episode manually.
typedef DanmakuEpisodePickCallback = Future<void> Function(
  DanmakuMatchedTarget target,
);

/// Opens the cinema-styled danmaku settings & manual-match modal.
///
/// All appearance tweaks call [onConfigChanged] live so the user can see the
/// restrained overlay adjust immediately against the video frame.
Future<void> showDanmakuSettingsSheet(
  BuildContext context, {
  required DanmakuConfig initialConfig,
  required ValueChanged<DanmakuConfig> onConfigChanged,
  required double initialOffsetSeconds,
  required ValueChanged<double> onOffsetChanged,
  required DanmakuMatchedTarget? matchedTarget,
  required int commentCount,
  required bool loading,
  required String? errorMessage,
  required List<DanmakuAnimeMatch> initialCandidates,
  required String defaultSearchKeyword,
  required DanmakuManualSearchCallback onSearch,
  required DanmakuEpisodePickCallback onSelectEpisode,
  bool isTv = false,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: _DanmakuSettingsBody(
        initialConfig: initialConfig,
        onConfigChanged: onConfigChanged,
        initialOffsetSeconds: initialOffsetSeconds,
        onOffsetChanged: onOffsetChanged,
        matchedTarget: matchedTarget,
        commentCount: commentCount,
        loading: loading,
        errorMessage: errorMessage,
        initialCandidates: initialCandidates,
        defaultSearchKeyword: defaultSearchKeyword,
        onSearch: onSearch,
        onSelectEpisode: onSelectEpisode,
        isTv: isTv,
      ),
    ),
  );
}

class _DanmakuSettingsBody extends StatefulWidget {
  const _DanmakuSettingsBody({
    required this.initialConfig,
    required this.onConfigChanged,
    required this.initialOffsetSeconds,
    required this.onOffsetChanged,
    required this.matchedTarget,
    required this.commentCount,
    required this.loading,
    required this.errorMessage,
    required this.initialCandidates,
    required this.defaultSearchKeyword,
    required this.onSearch,
    required this.onSelectEpisode,
    required this.isTv,
  });

  final DanmakuConfig initialConfig;
  final ValueChanged<DanmakuConfig> onConfigChanged;
  final double initialOffsetSeconds;
  final ValueChanged<double> onOffsetChanged;
  final DanmakuMatchedTarget? matchedTarget;
  final int commentCount;
  final bool loading;
  final String? errorMessage;
  final List<DanmakuAnimeMatch> initialCandidates;
  final String defaultSearchKeyword;
  final DanmakuManualSearchCallback onSearch;
  final DanmakuEpisodePickCallback onSelectEpisode;
  final bool isTv;

  @override
  State<_DanmakuSettingsBody> createState() => _DanmakuSettingsBodyState();
}

class _DanmakuSettingsBodyState extends State<_DanmakuSettingsBody> {
  late DanmakuConfig _config;
  late double _offsetSeconds;
  late final TextEditingController _searchCtrl;

  bool _showManualMatch = false;
  bool _searching = false;
  bool _pickingEpisode = false;
  String? _searchError;
  List<DanmakuAnimeMatch> _candidates = const [];
  DanmakuAnimeMatch? _selectedAnime;
  DanmakuMatchedTarget? _activeTarget;

  static const _areaPresets = <double>[0.25, 0.35, 0.45, 0.60, 0.75];
  static const _densityPresets = <(String label, double value)>[
    ('极简', 0.35),
    ('克制', 0.65),
    ('适中', 0.85),
    ('丰富', 1.0),
  ];

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig;
    _offsetSeconds = widget.initialOffsetSeconds;
    _candidates = widget.initialCandidates;
    _activeTarget = widget.matchedTarget;
    _searchCtrl = TextEditingController(text: widget.defaultSearchKeyword);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _updateConfig(DanmakuConfig next) {
    setState(() => _config = next);
    widget.onConfigChanged(next);
  }

  void _adjustOffset(double delta) {
    final next = (_offsetSeconds + delta).clamp(-60.0, 60.0);
    setState(() => _offsetSeconds = next);
    widget.onOffsetChanged(next);
  }

  Future<void> _runSearch() async {
    final kw = _searchCtrl.text.trim();
    if (kw.isEmpty) return;
    setState(() {
      _searching = true;
      _searchError = null;
      _selectedAnime = null;
    });
    final res = await widget.onSearch(kw);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _candidates = res.animes;
      _searchError = res.error ?? (res.animes.isEmpty ? '未搜索到匹配番剧' : null);
    });
  }

  Future<void> _pickEpisode(
    DanmakuAnimeMatch anime,
    DanmakuEpisodeMatch ep,
  ) async {
    final target = DanmakuMatchedTarget(
      animeId: anime.animeId,
      animeTitle: anime.animeTitle,
      episodeId: ep.episodeId,
      episodeTitle: ep.episodeTitle,
    );
    setState(() => _pickingEpisode = true);
    await widget.onSelectEpisode(target);
    if (!mounted) return;
    setState(() {
      _pickingEpisode = false;
      _activeTarget = target;
      _showManualMatch = false;
    });
  }

  String _formatOffset(double sec) {
    if (sec.abs() < 0.05) return '无偏移';
    final sign = sec > 0 ? '+' : '';
    if ((sec - sec.roundToDouble()).abs() < 0.05) {
      return '$sign${sec.round()}s';
    }
    return '$sign${sec.toStringAsFixed(1)}s';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width * 0.84).clamp(320.0, 440.0);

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
                icon: Icons.comment_outlined,
                title: '弹幕设置',
                iconColor:
                    _config.enabled ? palette.accent : palette.foregroundDim,
                onClose: () => Navigator.of(context).pop(),
                isTv: widget.isTv,
              ),
              const SizedBox(height: 10),
              _buildStatusBanner(palette),
              if (_showManualMatch) ...[
                const SizedBox(height: 12),
                _buildManualMatchSection(palette),
              ] else ...[
                const SizedBox(height: 12),
                _ToggleRow(
                  title: '显示弹幕',
                  subtitle: '避让底部字幕',
                  value: _config.enabled,
                  isTv: widget.isTv,
                  palette: palette,
                  autofocus: widget.isTv,
                  onToggle: () => _updateConfig(
                    _config.copyWith(enabled: !_config.enabled),
                  ),
                ),
                const SizedBox(height: 12),
                _TuningRow(
                  label: '不透明度',
                  valueText: '${(_config.opacity * 100).round()}%',
                  value: _config.opacity,
                  min: DanmakuConfig.minOpacity,
                  max: DanmakuConfig.maxOpacity,
                  step: 0.05,
                  isTv: widget.isTv,
                  palette: palette,
                  onChanged: (v) => _updateConfig(_config.copyWith(opacity: v)),
                ),
                const SizedBox(height: 10),
                _buildAreaPicker(palette),
                const SizedBox(height: 10),
                _TuningRow(
                  label: '字号',
                  valueText: '${_config.fontSize.round()}',
                  value: _config.fontSize,
                  min: DanmakuConfig.minFontSize,
                  max: DanmakuConfig.maxFontSize,
                  step: 2.0,
                  isTv: widget.isTv,
                  palette: palette,
                  onChanged: (v) =>
                      _updateConfig(_config.copyWith(fontSize: v)),
                ),
                const SizedBox(height: 10),
                _TuningRow(
                  label: '速度',
                  valueText: '${_config.speed.toStringAsFixed(1)}x',
                  value: _config.speed,
                  min: DanmakuConfig.minSpeed,
                  max: DanmakuConfig.maxSpeed,
                  step: 0.1,
                  isTv: widget.isTv,
                  palette: palette,
                  onChanged: (v) => _updateConfig(_config.copyWith(speed: v)),
                ),
                const SizedBox(height: 10),
                _buildDensityPicker(palette),
                const SizedBox(height: 10),
                _ToggleRow(
                  title: '柔和单色',
                  subtitle: '彩色弹幕统一为柔白',
                  value: _config.preferMonochrome,
                  isTv: widget.isTv,
                  palette: palette,
                  onToggle: () => _updateConfig(
                    _config.copyWith(
                      preferMonochrome: !_config.preferMonochrome,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _ToggleRow(
                  title: '屏蔽底部弹幕',
                  subtitle: '减少与底部字幕重叠',
                  value: !_config.allowBottomFixed,
                  isTv: widget.isTv,
                  palette: palette,
                  onToggle: () => _updateConfig(
                    _config.copyWith(
                      allowBottomFixed: !_config.allowBottomFixed,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _buildOffsetRow(palette),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  _ActionPill(
                    label: _showManualMatch ? '返回外观' : '手动匹配',
                    onTap: () => setState(
                      () => _showManualMatch = !_showManualMatch,
                    ),
                    isTv: widget.isTv,
                    background: const Color(0x1AFFFFFF),
                    foreground: palette.foregroundDim,
                  ),
                  if (!_showManualMatch) ...[
                    const SizedBox(width: 8),
                    _ActionPill(
                      label: '恢复默认',
                      onTap: () => _updateConfig(
                        const DanmakuConfig().copyWith(enabled: _config.enabled),
                      ),
                      isTv: widget.isTv,
                      background: const Color(0x1AFFFFFF),
                      foreground: palette.foregroundDim,
                    ),
                  ],
                  const Spacer(),
                  _ActionPill(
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

  Widget _buildStatusBanner(PlayerColors palette) {
    final String text;
    final Color textColor;
    if (widget.loading || _pickingEpisode) {
      text = '正在匹配弹幕…';
      textColor = palette.foregroundDim;
    } else if (_activeTarget != null) {
      final countPart =
          widget.commentCount > 0 ? ' · ${widget.commentCount} 条' : ' · 0 条';
      text = '${_activeTarget!.displayLabel}$countPart';
      textColor = palette.accent;
    } else if (widget.errorMessage != null && widget.errorMessage!.isNotEmpty) {
      text = widget.errorMessage!;
      textColor = palette.foregroundDim;
    } else {
      text = _config.enabled ? '未自动匹配，可点「手动匹配」搜索' : '开启后将按剧名与集号自动匹配';
      textColor = palette.foregroundDim;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: AppRadius.smR,
        border: Border.all(color: palette.hudBorder),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: textColor,
          fontSize: widget.isTv ? 13 : 11.5,
          height: 1.35,
        ),
      ),
    );
  }

  Widget _buildAreaPicker(PlayerColors palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '显示区域',
              style: TextStyle(
                color: palette.foreground,
                fontSize: widget.isTv ? 14.5 : 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              '顶部 ${(_config.topAreaFraction * 100).round()}%',
              style: TextStyle(
                color: palette.accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final frac in _areaPresets)
              _ChoiceChipBtn(
                label: '${(frac * 100).round()}%',
                selected: (_config.topAreaFraction - frac).abs() < 0.03,
                isTv: widget.isTv,
                palette: palette,
                onTap: () =>
                    _updateConfig(_config.copyWith(topAreaFraction: frac)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildDensityPicker(PlayerColors palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '同屏密度',
              style: TextStyle(
                color: palette.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              _config.densityLabel,
              style: TextStyle(
                color: palette.accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in _densityPresets)
              _ChoiceChipBtn(
                label: preset.$1,
                selected: (_config.density - preset.$2).abs() < 0.1,
                isTv: widget.isTv,
                palette: palette,
                onTap: () =>
                    _updateConfig(_config.copyWith(density: preset.$2)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildOffsetRow(PlayerColors palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '时间偏移',
              style: TextStyle(
                color: palette.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              _formatOffset(_offsetSeconds),
              style: TextStyle(
                color: _offsetSeconds.abs() < 0.05
                    ? palette.foregroundDim
                    : palette.accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              _MiniStepBtn(
                label: '-5s',
                isTv: widget.isTv,
                palette: palette,
                onTap: () => _adjustOffset(-5.0),
              ),
              const SizedBox(width: 6),
              _MiniStepBtn(
                label: '-1s',
                isTv: widget.isTv,
                palette: palette,
                onTap: () => _adjustOffset(-1.0),
              ),
              const SizedBox(width: 6),
              _MiniStepBtn(
                label: '归零',
                isTv: widget.isTv,
                palette: palette,
                onTap: () {
                  setState(() => _offsetSeconds = 0.0);
                  widget.onOffsetChanged(0.0);
                },
              ),
              const SizedBox(width: 6),
              _MiniStepBtn(
                label: '+1s',
                isTv: widget.isTv,
                palette: palette,
                onTap: () => _adjustOffset(1.0),
              ),
              const SizedBox(width: 6),
              _MiniStepBtn(
                label: '+5s',
                isTv: widget.isTv,
                palette: palette,
                onTap: () => _adjustOffset(5.0),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildManualMatchSection(PlayerColors palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                style: TextStyle(color: palette.foreground, fontSize: 13.5),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_runSearch()),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '输入番剧 / 剧集关键词',
                  hintStyle: TextStyle(
                    color: palette.foregroundFaint,
                    fontSize: 13,
                  ),
                  filled: true,
                  fillColor: const Color(0x16FFFFFF),
                  border: OutlineInputBorder(
                    borderRadius: AppRadius.smR,
                    borderSide: BorderSide(color: palette.hudBorder),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: AppRadius.smR,
                    borderSide: BorderSide(color: palette.hudBorder),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: AppRadius.smR,
                    borderSide: BorderSide(color: palette.accent),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _ActionPill(
              label: _searching ? '搜索中' : '搜索',
              onTap: _searching ? null : () => unawaited(_runSearch()),
              isTv: widget.isTv,
              background: palette.accent,
              foreground: AppColors.contrastForeground(palette.accent),
              bold: true,
            ),
          ],
        ),
        if (_searchError != null) ...[
          const SizedBox(height: 8),
          Text(
            _searchError!,
            style: TextStyle(color: palette.foregroundDim, fontSize: 12),
          ),
        ],
        const SizedBox(height: 10),
        if (_selectedAnime != null) ...[
          Row(
            children: [
              InkWell(
                borderRadius: AppRadius.xsR,
                onTap: () => setState(() => _selectedAnime = null),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.arrow_back_rounded,
                        size: 16,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _selectedAnime!.animeTitle,
                        style: TextStyle(
                          color: palette.accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _selectedAnime!.episodes.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: Color(0x14FFFFFF)),
              itemBuilder: (ctx, i) {
                final ep = _selectedAnime!.episodes[i];
                final isActive = _activeTarget?.episodeId == ep.episodeId;
                return _ManualListTile(
                  title: ep.episodeTitle,
                  selected: isActive,
                  isTv: widget.isTv,
                  palette: palette,
                  onTap: () => unawaited(_pickEpisode(_selectedAnime!, ep)),
                );
              },
            ),
          ),
        ] else if (_candidates.isNotEmpty) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _candidates.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: Color(0x14FFFFFF)),
              itemBuilder: (ctx, i) {
                final anime = _candidates[i];
                return _ManualListTile(
                  title: anime.animeTitle,
                  subtitle: [
                    if (anime.typeDescription.isNotEmpty) anime.typeDescription,
                    '${anime.episodes.length} 集',
                  ].join(' · '),
                  selected: _activeTarget?.animeId == anime.animeId,
                  trailingChevron: true,
                  isTv: widget.isTv,
                  palette: palette,
                  onTap: () => setState(() => _selectedAnime = anime),
                );
              },
            ),
          ),
        ] else if (!_searching) ...[
          Text(
            '点击「搜索」检索弹弹play 番剧与分集列表',
            style: TextStyle(color: palette.foregroundFaint, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.isTv,
    required this.palette,
    required this.onToggle,
    this.autofocus = false,
  });

  final String title;
  final String subtitle;
  final bool value;
  final bool isTv;
  final PlayerColors palette;
  final VoidCallback onToggle;
  final bool autofocus;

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
                      title,
                      style: TextStyle(
                        color: palette.foreground,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      subtitle,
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
      autofocus: autofocus,
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onToggle,
      child: row,
    );
  }
}

class _TuningRow extends StatelessWidget {
  const _TuningRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.isTv,
    required this.palette,
    required this.onChanged,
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
              _MiniStepBtn(
                label: '−',
                isTv: true,
                palette: palette,
                onTap: () => onChanged((value - step).clamp(min, max)),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: LinearProgressIndicator(
                    value: max > min ? ((value - min) / (max - min)).clamp(0.0, 1.0) : 0,
                    backgroundColor: const Color(0x28FFFFFF),
                    valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                    minHeight: 4,
                    borderRadius: AppRadius.pillR,
                  ),
                ),
              ),
              _MiniStepBtn(
                label: '+',
                isTv: true,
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
              divisions: ((max - min) / step).round().clamp(1, 40),
              onChanged: onChanged,
            ),
          ),
      ],
    );
  }
}

class _ChoiceChipBtn extends StatelessWidget {
  const _ChoiceChipBtn({
    required this.label,
    required this.selected,
    required this.isTv,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isTv;
  final PlayerColors palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: selected ? palette.accent : const Color(0x1AFFFFFF),
      borderRadius: AppRadius.smR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: selected
                  ? AppColors.contrastForeground(palette.accent)
                  : palette.foreground,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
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

class _MiniStepBtn extends StatelessWidget {
  const _MiniStepBtn({
    required this.label,
    required this.isTv,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool isTv;
  final PlayerColors palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final btn = SizedBox(
      height: 32,
      child: Material(
        color: const Color(0x1AFFFFFF),
        borderRadius: AppRadius.smR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: palette.foreground,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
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

class _ManualListTile extends StatelessWidget {
  const _ManualListTile({
    required this.title,
    this.subtitle,
    required this.selected,
    this.trailingChevron = false,
    required this.isTv,
    required this.palette,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final bool trailingChevron;
  final bool isTv;
  final PlayerColors palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tile = Material(
      color: selected ? const Color(0x1AFFFFFF) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? palette.accent : palette.foreground,
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.foregroundDim,
                          fontSize: 11.5,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailingChevron)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: palette.foregroundFaint,
                )
              else if (selected)
                Icon(Icons.check_rounded, size: 17, color: palette.accent),
            ],
          ),
        ),
      ),
    );
    if (!isTv) return tile;
    return TvFocusRing(
      borderRadius: AppRadius.xs,
      scaleFocused: false,
      onActivate: onTap,
      child: tile,
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.label,
    required this.onTap,
    required this.isTv,
    required this.background,
    required this.foreground,
    this.bold = false,
  });

  final String label;
  final VoidCallback? onTap;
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
    if (!isTv || onTap == null) return btn;
    return TvFocusRing(
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: btn,
    );
  }
}
