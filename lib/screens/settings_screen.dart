import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/layout/platform_layout.dart';
import '../core/player/danmaku/danmaku_models.dart';
import '../integrations/mp_facade.dart';
import '../providers/emby_provider.dart';
import '../providers/home_hub_section_provider.dart';
import '../providers/home_recommendation_provider.dart';
import '../providers/settings_provider.dart';
import '../services/settings_service.dart';
import '../startup/netdisk_cache_setup.dart';
import '../core/theme/app_spacing.dart';
import '../widgets/settings/desktop_shortcuts_settings_group.dart';
import '../widgets/settings/settings_list_tile.dart';
import '../widgets/tv/tv_keyboard_handler.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key, this.embedded = false});

  /// PC 首页壳层内嵌：无 [Scaffold]/[AppBar]。
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsServiceProvider);

    if (context.isTvUi) {
      return _buildTv(context, ref, settings);
    }
    if (embedded) {
      return _buildSettingsList(context, ref, settings);
    }
    return _buildMobile(context, ref, settings);
  }

  Widget _buildTv(BuildContext context, WidgetRef ref, SettingsService settings) {
    return TvScreenShell(
      title: '设置',
      body: ListView(
        padding: const EdgeInsets.all(6),
        children: [
          TvFocusListTile(
            autofocus: true,
            traversalOrder: 1,
            icon: Icons.dns_outlined,
            title: '服务器配置',
            subtitle: MpFacade.instance.appSubtitle,
            onActivate: () => context.push('/settings/servers'),
          ),
          if (MpFacade.instance.buildTvFamilySwitchSettingsTile(
                context,
                settings,
                traversalOrder: 1.2,
              )
              case final tvSwitchTile?)
            tvSwitchTile,
          if (MpFacade.instance.buildTvFamilyMembersSettingsTile(
                context,
                settings,
                traversalOrder: 1.35,
              )
              case final tvMembersTile?)
            tvMembersTile,
          if (MpFacade.instance.canAccessServerAdmin(settings) &&
              MpFacade.instance.buildTvServerStatusSettingsTile(
                context,
                traversalOrder: 1.5,
              ) !=
                  null)
            MpFacade.instance.buildTvServerStatusSettingsTile(
              context,
              traversalOrder: 1.5,
            )!,
          _TvHomeRecentPlayLimitTile(settings: settings, ref: ref, order: 2),
          _TvRecentAddedWindowTile(settings: settings, ref: ref, order: 3),
          _TvSubtitleFontSizeTile(settings: settings, order: 4),
          _TvNetdiskCacheTile(
            settings: settings,
            type: context.deviceType,
            order: 4.5,
          ),
          _TvSwitchTile(
            traversalOrder: 4.6,
            icon: Icons.skip_next_outlined,
            title: '自动播放下一集',
            subtitleOn: '播完后自动衔接下一集',
            subtitleOff: '播完后停留在当前集',
            initialValue: settings.autoPlayNext,
            onSave: settings.setAutoPlayNext,
          ),
          _TvSwitchTile(
            traversalOrder: 4.7,
            icon: Icons.fast_forward_outlined,
            title: '自动跳过片头',
            subtitleOn: '自动跳过已识别片头',
            subtitleOff: '仅显示跳过按钮',
            initialValue: settings.autoSkipIntroDefault,
            onSave: settings.setAutoSkipIntroDefault,
          ),
          _TvSwitchTile(
            traversalOrder: 4.8,
            icon: Icons.comment_outlined,
            title: '默认开启弹幕',
            subtitleOn: '播放时自动加载弹幕',
            subtitleOff: '可在播放页随时开启',
            initialValue: settings.danmakuConfig.enabled,
            onSave: (v) => settings.setDanmakuConfig(
              settings.danmakuConfig.copyWith(enabled: v),
            ),
          ),
          _TvDanmakuServiceTile(settings: settings, order: 4.9),
          TvFocusListTile(
            traversalOrder: 5,
            icon: Icons.palette_outlined,
            title: '主题设置',
            subtitle: ref.watch(themeSettingsProvider).summaryLabel,
            onActivate: () => context.push('/settings/theme'),
          ),
          if (MpFacade.instance.canAccessServerAdmin(settings))
            TvFocusListTile(
              traversalOrder: 6,
              icon: Icons.bug_report_outlined,
              title: '诊断',
              subtitle: '运行日志与性能诊断',
              onActivate: () => context.push('/diagnostics'),
            ),
          TvFocusListTile(
            traversalOrder: 7,
            icon: Icons.info_outline,
            title: '关于',
            onActivate: () => context.push('/about'),
          ),
        ],
      ),
    );
  }

  Widget _buildMobile(
    BuildContext context,
    WidgetRef ref,
    SettingsService settings,
  ) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: _buildSettingsList(context, ref, settings),
    );
  }

  Widget _buildSettingsList(
    BuildContext context,
    WidgetRef ref,
    SettingsService settings,
  ) {
    final list = ListView(
      padding: EdgeInsets.only(
        top: embedded ? AppSpacing.md : AppSpacing.xs,
        bottom: AppSpacing.xxl,
      ),
      children: [
        if (embedded)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Text(
              '设置',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        SettingsListGroup(
          title: '连接',
          children: [
            SettingsListTile(
              icon: Icons.dns_outlined,
              title: '服务器配置',
              subtitle: MpFacade.instance.appSubtitle,
              onTap: () => context.push('/settings/servers'),
            ),
            if (MpFacade.instance.buildFamilySwitchSettingsTile(
                  context,
                  settings,
                )
                case final switchTile?)
              switchTile,
            if (MpFacade.instance.buildFamilyMembersSettingsTile(
                  context,
                  settings,
                )
                case final membersTile?)
              membersTile,
            if (MpFacade.instance.canAccessServerAdmin(settings) &&
                MpFacade.instance.buildServerStatusSettingsTile(context) !=
                    null)
              MpFacade.instance.buildServerStatusSettingsTile(context)!,
          ],
        ),
        SettingsListGroup(
          title: '播放',
          children: [
            _HomeRecentPlayLimitTile(settings: settings, ref: ref),
            _RecentAddedWindowTile(settings: settings, ref: ref),
            _SubtitleFontSizeTile(settings: settings),
            _NetdiskCacheTile(settings: settings, type: context.deviceType),
            _SettingsSwitchTile(
              icon: Icons.skip_next_outlined,
              title: '自动播放下一集',
              subtitleOn: '播完后自动衔接下一集',
              subtitleOff: '播完后停留在当前集',
              initialValue: settings.autoPlayNext,
              onSave: settings.setAutoPlayNext,
            ),
            _SettingsSwitchTile(
              icon: Icons.fast_forward_outlined,
              title: '自动跳过片头',
              subtitleOn: '自动跳过已识别片头',
              subtitleOff: '仅显示跳过按钮',
              initialValue: settings.autoSkipIntroDefault,
              onSave: settings.setAutoSkipIntroDefault,
            ),
            _SettingsSwitchTile(
              icon: Icons.comment_outlined,
              title: '默认开启弹幕',
              subtitleOn: '播放时自动加载弹幕',
              subtitleOff: '可在播放页随时开启',
              initialValue: settings.danmakuConfig.enabled,
              onSave: (v) => settings.setDanmakuConfig(
                settings.danmakuConfig.copyWith(enabled: v),
              ),
            ),
            _DanmakuServiceTile(settings: settings),
            if (isWindowsPlatform) ...[
              _AudioPassthroughTile(settings: settings),
              _DolbyVisionLibplaceboTile(settings: settings),
            ],
          ],
        ),
        SettingsListGroup(
          title: '外观',
          children: [
            SettingsListTile(
              icon: Icons.palette_outlined,
              title: '主题设置',
              subtitle: ref.watch(themeSettingsProvider).summaryLabel,
              onTap: () => context.push('/settings/theme'),
            ),
          ],
        ),
        if (isDesktopPlatform) const DesktopShortcutsSettingsGroup(),
        SettingsListGroup(
          title: '其他',
          children: [
            if (MpFacade.instance.canAccessServerAdmin(settings))
              SettingsListTile(
                icon: Icons.bug_report_outlined,
                title: '诊断',
                subtitle: '运行日志与性能诊断',
                onTap: () => context.push('/diagnostics'),
              ),
            SettingsListTile(
              icon: Icons.info_outline,
              title: '关于',
              onTap: () => context.push('/about'),
            ),
          ],
        ),
      ],
    );
    // 带 divisions 的滑杆默认画出密集刻度，远看像虚线；去掉刻度只留
    // 圆点与两端数值，保持设置页的静态整洁。
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: list,
        ),
      ),
    );
  }
}

class _TvHomeRecentPlayLimitTile extends StatefulWidget {
  const _TvHomeRecentPlayLimitTile({
    required this.settings,
    required this.ref,
    required this.order,
  });

  final SettingsService settings;
  final WidgetRef ref;
  final double order;

  @override
  State<_TvHomeRecentPlayLimitTile> createState() =>
      _TvHomeRecentPlayLimitTileState();
}

class _TvHomeRecentPlayLimitTileState extends State<_TvHomeRecentPlayLimitTile> {
  late double _limit;

  @override
  void initState() {
    super.initState();
    _limit = widget.settings.homeRecentPlayLimit.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final max = SettingsService.homeRecentPlayLimitMax.toDouble();
    final min = SettingsService.homeRecentPlayLimitMin.toDouble();

    return TvFocusSlider(
      traversalOrder: widget.order,
      icon: Icons.history,
      label: '首页最近播放条数',
      value: _limit,
      min: min,
      max: max,
      divisions:
          SettingsService.homeRecentPlayLimitMax - SettingsService.homeRecentPlayLimitMin,
      valueLabel: '最多 ${_limit.toInt()} 条',
      onChanged: (v) => setState(() => _limit = v),
      onChangeEnd: (v) async {
        final n = v.round();
        await widget.settings.setHomeRecentPlayLimit(n);
        if (!mounted) return;
        widget.ref.invalidate(embyResumeProvider);
        widget.ref.invalidate(homeHubSectionProvider('recent'));
        setState(() => _limit = n.toDouble());
      },
    );
  }
}

class _TvRecentAddedWindowTile extends StatefulWidget {
  const _TvRecentAddedWindowTile({
    required this.settings,
    required this.ref,
    required this.order,
  });

  final SettingsService settings;
  final WidgetRef ref;
  final double order;

  @override
  State<_TvRecentAddedWindowTile> createState() =>
      _TvRecentAddedWindowTileState();
}

class _TvRecentAddedWindowTileState extends State<_TvRecentAddedWindowTile> {
  late double _days;

  @override
  void initState() {
    super.initState();
    _days = widget.settings.recentAddedWindowDays.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final max = SettingsService.recentAddedWindowDaysMax.toDouble();
    final min = SettingsService.recentAddedWindowDaysMin.toDouble();

    return TvFocusSlider(
      traversalOrder: widget.order,
      icon: Icons.new_releases_outlined,
      label: '最近入库天数',
      value: _days,
      min: min,
      max: max,
      divisions:
          SettingsService.recentAddedWindowDaysMax - SettingsService.recentAddedWindowDaysMin,
      valueLabel: '推荐优先展示 ${_days.toInt()} 天内入库的媒体',
      onChanged: (v) => setState(() => _days = v),
      onChangeEnd: (v) async {
        final n = v.round();
        await widget.settings.setRecentAddedWindowDays(n);
        if (!mounted) return;
        widget.ref.invalidate(homeRecommendationProvider);
        setState(() => _days = n.toDouble());
      },
    );
  }
}

class _TvSubtitleFontSizeTile extends StatefulWidget {
  const _TvSubtitleFontSizeTile({required this.settings, required this.order});

  final SettingsService settings;
  final double order;

  @override
  State<_TvSubtitleFontSizeTile> createState() =>
      _TvSubtitleFontSizeTileState();
}

class _TvSubtitleFontSizeTileState extends State<_TvSubtitleFontSizeTile> {
  late double _fontSize;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.settings.subtitleFontSize;
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusSlider(
      traversalOrder: widget.order,
      icon: Icons.closed_caption_outlined,
      label: '字幕字号',
      value: _fontSize,
      min: 12,
      max: 72,
      divisions: 30,
      valueLabel: '${_fontSize.toStringAsFixed(0)} px',
      onChanged: (v) => setState(() => _fontSize = v),
      onChangeEnd: (v) async {
        await widget.settings.setSubtitleFontSize(v);
        if (mounted) setState(() => _fontSize = v);
      },
    );
  }
}

class _HomeRecentPlayLimitTile extends StatefulWidget {
  const _HomeRecentPlayLimitTile({required this.settings, required this.ref});

  final SettingsService settings;
  final WidgetRef ref;

  @override
  State<_HomeRecentPlayLimitTile> createState() =>
      _HomeRecentPlayLimitTileState();
}

class _HomeRecentPlayLimitTileState extends State<_HomeRecentPlayLimitTile> {
  late double _limit;

  @override
  void initState() {
    super.initState();
    _limit = widget.settings.homeRecentPlayLimit.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final max = SettingsService.homeRecentPlayLimitMax.toDouble();
    final min = SettingsService.homeRecentPlayLimitMin.toDouble();

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history, size: 22, color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('首页最近播放条数', style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      '最多显示 ${_limit.toInt()} 条',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Slider(
            value: _limit,
            min: min,
            max: max,
            divisions: SettingsService.homeRecentPlayLimitMax -
                SettingsService.homeRecentPlayLimitMin,
            label: _limit.toInt().toString(),
            onChanged: (v) => setState(() => _limit = v),
            onChangeEnd: (v) async {
              final n = v.round();
              await widget.settings.setHomeRecentPlayLimit(n);
              if (!mounted) return;
              widget.ref.invalidate(embyResumeProvider);
              widget.ref.invalidate(homeHubSectionProvider('recent'));
              setState(() => _limit = n.toDouble());
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('${min.toInt()}',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                      fontSize: 12)),
              Text('${max.toInt()}',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                      fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecentAddedWindowTile extends StatefulWidget {
  const _RecentAddedWindowTile({required this.settings, required this.ref});

  final SettingsService settings;
  final WidgetRef ref;

  @override
  State<_RecentAddedWindowTile> createState() => _RecentAddedWindowTileState();
}

class _RecentAddedWindowTileState extends State<_RecentAddedWindowTile> {
  late double _days;

  @override
  void initState() {
    super.initState();
    _days = widget.settings.recentAddedWindowDays.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final max = SettingsService.recentAddedWindowDaysMax.toDouble();
    final min = SettingsService.recentAddedWindowDaysMin.toDouble();

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.new_releases_outlined, size: 22, color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('最近入库天数', style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      '推荐优先展示 ${_days.toInt()} 天内入库的媒体',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Slider(
            value: _days,
            min: min,
            max: max,
            divisions: SettingsService.recentAddedWindowDaysMax -
                SettingsService.recentAddedWindowDaysMin,
            label: _days.toInt().toString(),
            onChanged: (v) => setState(() => _days = v),
            onChangeEnd: (v) async {
              final n = v.round();
              await widget.settings.setRecentAddedWindowDays(n);
              if (!mounted) return;
              widget.ref.invalidate(homeRecommendationProvider);
              setState(() => _days = n.toDouble());
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('${min.toInt()}',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                      fontSize: 12)),
              Text('${max.toInt()}',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                      fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }
}

class _SubtitleFontSizeTile extends StatefulWidget {
  const _SubtitleFontSizeTile({required this.settings});

  final SettingsService settings;

  @override
  State<_SubtitleFontSizeTile> createState() => _SubtitleFontSizeTileState();
}

class _SubtitleFontSizeTileState extends State<_SubtitleFontSizeTile> {
  late double _fontSize;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.settings.subtitleFontSize;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.closed_caption_outlined, size: 22, color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('字幕字号', style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      '${_fontSize.toStringAsFixed(0)} px',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Slider(
            value: _fontSize,
            min: 12,
            max: 72,
            divisions: 30,
            label: _fontSize.toStringAsFixed(0),
            onChanged: (v) {
              setState(() => _fontSize = v);
            },
            onChangeEnd: (v) async {
              await widget.settings.setSubtitleFontSize(v);
              if (mounted) {
                setState(() => _fontSize = v);
              }
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('小',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                      fontSize: 12)),
              Text('大',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                      fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Windows 音频直通（Atmos / DTS:X）开关。
///
/// 开启后 mpv 用 WASAPI 独占 + `audio-spdif` 把 TrueHD/EAC3/DTS 源码送到
/// HDMI 上的 AVR/回音壁；需要把功放/回音壁设为系统默认输出。开启期间其他
/// 应用可能没有声音（独占设备）。
class _AudioPassthroughTile extends StatefulWidget {
  const _AudioPassthroughTile({required this.settings});

  final SettingsService settings;

  @override
  State<_AudioPassthroughTile> createState() => _AudioPassthroughTileState();
}

class _AudioPassthroughTileState extends State<_AudioPassthroughTile> {
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    _enabled = widget.settings.audioPassthrough;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Icon(Icons.surround_sound_outlined,
              size: 22, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '音频直通（Atmos / DTS:X）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  _enabled
                      ? '源码直出至 HDMI 功放'
                      : '由本机解码输出',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          Switch(
            value: _enabled,
            onChanged: (v) async {
              setState(() => _enabled = v);
              await widget.settings.setAudioPassthrough(v);
            },
          ),
        ],
      ),
    );
  }
}

/// Windows Dolby Vision P5 兼容渲染（FFmpeg libplacebo）。
///
/// 当前 media_kit 的 Windows 纹理路径不处理 DV RPU，P5 会发紫/发绿。
/// 开启后把 FFmpeg `libplacebo` 滤镜挂到 mpv 的 vf 链上，先应用 RPU 并
/// tone-map 到 BT.709，再交给现有渲染器。关闭只剥离 DV 元数据，P5 仍偏色。
class _DolbyVisionLibplaceboTile extends StatefulWidget {
  const _DolbyVisionLibplaceboTile({required this.settings});

  final SettingsService settings;

  @override
  State<_DolbyVisionLibplaceboTile> createState() =>
      _DolbyVisionLibplaceboTileState();
}

class _DolbyVisionLibplaceboTileState
    extends State<_DolbyVisionLibplaceboTile> {
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    _enabled = widget.settings.dolbyVisionLibplacebo;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Icon(Icons.hdr_on_outlined, size: 22, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '杜比视界色彩兼容',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  _enabled ? '校正部分杜比视界片源偏色' : '保持默认硬件渲染',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          Switch(
            value: _enabled,
            onChanged: (v) async {
              setState(() => _enabled = v);
              await widget.settings.setDolbyVisionLibplacebo(v);
            },
          ),
        ],
      ),
    );
  }
}

/// 网盘播放磁盘块缓存设置（手机 / 平板 / 嵌入式）。
class _NetdiskCacheTile extends StatefulWidget {
  const _NetdiskCacheTile({required this.settings, required this.type});

  final SettingsService settings;
  final DeviceType type;

  @override
  State<_NetdiskCacheTile> createState() => _NetdiskCacheTileState();
}

class _NetdiskCacheTileState extends State<_NetdiskCacheTile> {
  late bool _enabled;
  late double _limit;

  @override
  void initState() {
    super.initState();
    _enabled = widget.settings.netdiskCacheEnabledFor(widget.type);
    _limit = widget.settings.netdiskCacheLimitMbFor(widget.type).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sd_storage_outlined,
                  size: 22, color: cs.onSurfaceVariant),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('网盘播放缓存',
                        style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      _enabled ? '已开启 · 上限 ${_limit.toInt()} MB' : '已关闭（不写入磁盘）',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _enabled,
                onChanged: (v) async {
                  setState(() => _enabled = v);
                  await widget.settings.setNetdiskCacheEnabled(v);
                  await configureNetdiskCache(widget.settings, widget.type);
                },
              ),
            ],
          ),
          if (_enabled) ...[
            const SizedBox(height: AppSpacing.sm),
            Slider(
              value: _limit.clamp(256, 20480),
              min: 256,
              max: 20480,
              divisions: 79,
              label: '${_limit.toInt()} MB',
              onChanged: (v) => setState(() => _limit = v),
              onChangeEnd: (v) async {
                final n = v.round();
                await widget.settings.setNetdiskCacheLimitMb(n);
                await configureNetdiskCache(widget.settings, widget.type);
                if (mounted) setState(() => _limit = n.toDouble());
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// 网盘播放磁盘块缓存设置（TV / D-Pad）。
class _TvNetdiskCacheTile extends StatefulWidget {
  const _TvNetdiskCacheTile({
    required this.settings,
    required this.type,
    required this.order,
  });

  final SettingsService settings;
  final DeviceType type;
  final double order;

  @override
  State<_TvNetdiskCacheTile> createState() => _TvNetdiskCacheTileState();
}

class _TvNetdiskCacheTileState extends State<_TvNetdiskCacheTile> {
  late bool _enabled;
  late double _limit;

  @override
  void initState() {
    super.initState();
    _enabled = widget.settings.netdiskCacheEnabledFor(widget.type);
    _limit = widget.settings.netdiskCacheLimitMbFor(widget.type).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TvFocusListTile(
          traversalOrder: widget.order,
          icon: Icons.sd_storage_outlined,
          title: '网盘播放缓存',
          subtitle: _enabled ? '已开启 · 上限 ${_limit.toInt()} MB' : '已关闭（不写入磁盘）',
          trailing: ExcludeFocus(
            child: IgnorePointer(
              child: Switch(value: _enabled, onChanged: (_) {}),
            ),
          ),
          onActivate: () async {
            setState(() => _enabled = !_enabled);
            await widget.settings.setNetdiskCacheEnabled(_enabled);
            await configureNetdiskCache(widget.settings, widget.type);
          },
        ),
        if (_enabled)
          TvFocusSlider(
            traversalOrder: widget.order + 0.01,
            icon: Icons.sd_storage_outlined,
            label: '缓存上限',
            value: _limit.clamp(256, 20480),
            min: 256,
            max: 20480,
            divisions: 79,
            valueLabel: '${_limit.toInt()} MB',
            onChanged: (v) => setState(() => _limit = v),
            onChangeEnd: (v) async {
              final n = v.round();
              await widget.settings.setNetdiskCacheLimitMb(n);
              await configureNetdiskCache(widget.settings, widget.type);
              if (mounted) setState(() => _limit = n.toDouble());
            },
          ),
      ],
    );
  }
}

class _SettingsSwitchTile extends StatefulWidget {
  const _SettingsSwitchTile({
    required this.icon,
    required this.title,
    required this.subtitleOn,
    required this.subtitleOff,
    required this.initialValue,
    required this.onSave,
  });

  final IconData icon;
  final String title;
  final String subtitleOn;
  final String subtitleOff;
  final bool initialValue;
  final Future<void> Function(bool) onSave;

  @override
  State<_SettingsSwitchTile> createState() => _SettingsSwitchTileState();
}

class _SettingsSwitchTileState extends State<_SettingsSwitchTile> {
  late bool _value;

  @override
  void initState() {
    super.initState();
    _value = widget.initialValue;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Icon(widget.icon, size: 22, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.title, style: Theme.of(context).textTheme.titleSmall),
                Text(
                  _value ? widget.subtitleOn : widget.subtitleOff,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Switch(
            value: _value,
            onChanged: (v) async {
              setState(() => _value = v);
              await widget.onSave(v);
            },
          ),
        ],
      ),
    );
  }
}

class _TvSwitchTile extends StatefulWidget {
  const _TvSwitchTile({
    required this.traversalOrder,
    required this.icon,
    required this.title,
    required this.subtitleOn,
    required this.subtitleOff,
    required this.initialValue,
    required this.onSave,
  });

  final double traversalOrder;
  final IconData icon;
  final String title;
  final String subtitleOn;
  final String subtitleOff;
  final bool initialValue;
  final Future<void> Function(bool) onSave;

  @override
  State<_TvSwitchTile> createState() => _TvSwitchTileState();
}

class _TvSwitchTileState extends State<_TvSwitchTile> {
  late bool _value;

  @override
  void initState() {
    super.initState();
    _value = widget.initialValue;
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusListTile(
      traversalOrder: widget.traversalOrder,
      icon: widget.icon,
      title: widget.title,
      subtitle: _value ? widget.subtitleOn : widget.subtitleOff,
      trailing: ExcludeFocus(
        child: IgnorePointer(
          child: Switch(value: _value, onChanged: (_) {}),
        ),
      ),
      onActivate: () async {
        setState(() => _value = !_value);
        await widget.onSave(_value);
      },
    );
  }
}

class _DanmakuServiceTile extends StatefulWidget {
  const _DanmakuServiceTile({required this.settings});

  final SettingsService settings;

  @override
  State<_DanmakuServiceTile> createState() => _DanmakuServiceTileState();
}

class _DanmakuServiceTileState extends State<_DanmakuServiceTile> {
  String _summary() {
    final base = widget.settings.danmakuApiBaseUrl;
    final hasCreds =
        (widget.settings.danmakuAppId?.trim().isNotEmpty ?? false) &&
            (widget.settings.danmakuAppSecret?.trim().isNotEmpty ?? false);
    final isCustom = base != defaultDanmakuApiBaseUrl;
    if (isCustom) {
      return hasCreds ? '自定义服务 · 已配置签名凭证' : base;
    }
    return hasCreds
        ? '弹弹play 官方 · 已配置 AppId'
        : '弹弹play 官方 · 可配置 AppId 或自建服务地址';
  }

  @override
  Widget build(BuildContext context) {
    return SettingsListTile(
      icon: Icons.cloud_sync_outlined,
      title: '弹幕服务（弹弹play）',
      subtitle: _summary(),
      onTap: () async {
        await _showDanmakuServiceDialog(context, widget.settings);
        if (mounted) setState(() {});
      },
    );
  }
}

class _TvDanmakuServiceTile extends StatefulWidget {
  const _TvDanmakuServiceTile({
    required this.settings,
    required this.order,
  });

  final SettingsService settings;
  final double order;

  @override
  State<_TvDanmakuServiceTile> createState() => _TvDanmakuServiceTileState();
}

class _TvDanmakuServiceTileState extends State<_TvDanmakuServiceTile> {
  @override
  Widget build(BuildContext context) {
    final base = widget.settings.danmakuApiBaseUrl;
    final hasCreds =
        (widget.settings.danmakuAppId?.trim().isNotEmpty ?? false) &&
            (widget.settings.danmakuAppSecret?.trim().isNotEmpty ?? false);
    final subtitle = base != defaultDanmakuApiBaseUrl
        ? base
        : (hasCreds ? '弹弹play 官方 · 已配置 AppId' : '弹弹play 官方 · 未配置凭证');
    return TvFocusListTile(
      traversalOrder: widget.order,
      icon: Icons.cloud_sync_outlined,
      title: '弹幕服务（弹弹play）',
      subtitle: subtitle,
      onActivate: () async {
        await _showDanmakuServiceDialog(context, widget.settings);
        if (mounted) setState(() {});
      },
    );
  }
}

Future<void> _showDanmakuServiceDialog(
  BuildContext context,
  SettingsService settings,
) async {
  final urlCtrl = TextEditingController(text: settings.danmakuApiBaseUrl);
  final appIdCtrl = TextEditingController(text: settings.danmakuAppId ?? '');
  final secretCtrl =
      TextEditingController(text: settings.danmakuAppSecret ?? '');
  var obscureSecret = true;

  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('弹幕服务（弹弹play）'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '支持弹弹play 开放 API v2 或兼容的自建弹幕代理服务。AppSecret 将加密存储。',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: '接口地址',
                      hintText: defaultDanmakuApiBaseUrl,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: appIdCtrl,
                    decoration: const InputDecoration(
                      labelText: 'AppId（官方接口必填，自建代理可留空）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: secretCtrl,
                    obscureText: obscureSecret,
                    decoration: InputDecoration(
                      labelText: 'AppSecret（官方接口必填，自建代理可留空）',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureSecret
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setDialogState(
                          () => obscureSecret = !obscureSecret,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                urlCtrl.text = defaultDanmakuApiBaseUrl;
                appIdCtrl.clear();
                secretCtrl.clear();
              },
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      await settings.setDanmakuApiBaseUrl(urlCtrl.text);
      await settings.setDanmakuAppId(appIdCtrl.text);
      await settings.setDanmakuAppSecret(secretCtrl.text);
    }
  } finally {
    urlCtrl.dispose();
    appIdCtrl.dispose();
    secretCtrl.dispose();
  }
}
