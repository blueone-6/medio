import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/layout/platform_layout.dart';
import '../core/theme/app_accent_palette.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_text.dart';
import '../core/theme/app_theme.dart';
import '../providers/settings_provider.dart';
import '../widgets/settings/settings_list_tile.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_keyboard_handler.dart';

/// 主题设置页：8 套策展氛围主题（4 浅 + 4 暗）与可选「跟随系统明暗」日/夜配对。
class ThemeSettingsScreen extends ConsumerWidget {
  const ThemeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (context.isTvUi) {
      return _buildTv(context, ref);
    }
    return _buildStandard(context, ref);
  }

  bool _isSelected(ThemeSettingsState state, AppThemePreset preset) {
    if (state.followSystem) {
      return preset.isDark
          ? state.darkPreset == preset
          : state.lightPreset == preset;
    }
    return state.preset == preset;
  }

  String? _selectionTag(ThemeSettingsState state, AppThemePreset preset) {
    if (!_isSelected(state, preset)) return null;
    if (!state.followSystem) return '当前使用';
    return preset.isDark ? '夜间主题' : '日间主题';
  }

  Widget _buildTv(BuildContext context, WidgetRef ref) {
    final state = ref.watch(themeSettingsProvider);
    final notifier = ref.read(themeSettingsProvider.notifier);
    final darkPresets = AppThemePreset.darkPresets;
    final lightPresets = AppThemePreset.lightPresets;
    final cs = Theme.of(context).colorScheme;

    return TvScreenShell(
      title: '主题设置',
      body: ListView(
        children: [
          TvFocusListTile(
            traversalOrder: 1,
            icon: Icons.brightness_auto_outlined,
            title: '跟随系统',
            subtitle: state.followSystem
                ? '随系统外观自动切换深浅主题'
                : '手动选择固定主题',
            trailing: IgnorePointer(
              child: Switch(
                value: state.followSystem,
                onChanged: (_) {},
              ),
            ),
            onActivate: () => notifier.setFollowSystem(!state.followSystem),
          ),
          const SizedBox(height: AppSpacing.xl),
          _TvSectionHeader(
            title: '浅色主题',
            hint: state.followSystem ? '系统浅色模式时使用' : '',
            color: cs.onSurfaceVariant,
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.lg,
            children: [
              for (var i = 0; i < lightPresets.length; i++)
                _TvThemePresetCard(
                  preset: lightPresets[i],
                  selected: _isSelected(state, lightPresets[i]),
                  selectionTag: _selectionTag(state, lightPresets[i]),
                  autofocus: i == 0,
                  onActivate: () => notifier.selectPreset(lightPresets[i]),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          _TvSectionHeader(
            title: '深色主题',
            hint: state.followSystem ? '系统深色模式时使用' : '',
            color: cs.onSurfaceVariant,
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.lg,
            children: [
              for (final preset in darkPresets)
                _TvThemePresetCard(
                  preset: preset,
                  selected: _isSelected(state, preset),
                  selectionTag: _selectionTag(state, preset),
                  onActivate: () => notifier.selectPreset(preset),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
      ),
    );
  }

  Widget _buildStandard(BuildContext context, WidgetRef ref) {
    final state = ref.watch(themeSettingsProvider);
    final notifier = ref.read(themeSettingsProvider.notifier);
    final darkPresets = AppThemePreset.darkPresets;
    final lightPresets = AppThemePreset.lightPresets;

    return Scaffold(
      appBar: AppBar(title: const Text('主题设置')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
            children: [
              SettingsListGroup(
                title: '外观',
                children: [
                  SettingsListTile(
                    icon: Icons.brightness_auto_outlined,
                    title: '跟随系统',
                    subtitle: state.followSystem
                        ? '随系统自动切换深浅主题，播放页保持深色'
                        : '手动选择主题，播放页保持深色',
                    showChevron: false,
                    trailing: Switch(
                      value: state.followSystem,
                      onChanged: notifier.setFollowSystem,
                    ),
                    onTap: () => notifier.setFollowSystem(!state.followSystem),
                  ),
                ],
              ),
              _PresetGroupSection(
                title: '浅色主题',
                subtitle: state.followSystem
                    ? '日间：${state.lightPreset.label}'
                    : '',
                presets: lightPresets,
                isSelected: (p) => _isSelected(state, p),
                selectionTag: (p) => _selectionTag(state, p),
                onSelect: notifier.selectPreset,
              ),
              _PresetGroupSection(
                title: '深色主题',
                subtitle: state.followSystem
                    ? '夜间：${state.darkPreset.label}'
                    : '',
                presets: darkPresets,
                isSelected: (p) => _isSelected(state, p),
                selectionTag: (p) => _selectionTag(state, p),
                onSelect: notifier.selectPreset,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvSectionHeader extends StatelessWidget {
  const _TvSectionHeader({
    required this.title,
    required this.hint,
    required this.color,
  });

  final String title;
  final String hint;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
        if (hint.isNotEmpty) ...[
          const SizedBox(width: AppSpacing.md),
          Text(
            hint,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: color,
                ),
          ),
        ],
      ],
    );
  }
}

class _PresetGroupSection extends StatelessWidget {
  const _PresetGroupSection({
    required this.title,
    required this.subtitle,
    required this.presets,
    required this.isSelected,
    required this.selectionTag,
    required this.onSelect,
  });

  final String title;
  final String subtitle;
  final List<AppThemePreset> presets;
  final bool Function(AppThemePreset) isSelected;
  final String? Function(AppThemePreset) selectionTag;
  final ValueChanged<AppThemePreset> onSelect;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTextStyles.sectionTitle(context).copyWith(
              fontSize: 16,
              color: cs.onSurface,
            ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(subtitle, style: AppTextStyles.cardMeta(context)),
          ],
          const SizedBox(height: AppSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 720
                  ? 4
                  : (constraints.maxWidth >= 520 ? 3 : 2);
              const spacing = AppSpacing.md;
              final tileWidth =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final preset in presets)
                    SizedBox(
                      width: tileWidth,
                      child: _ThemePresetCard(
                        preset: preset,
                        selected: isSelected(preset),
                        selectionTag: selectionTag(preset),
                        onTap: () => onSelect(preset),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 手机 / 桌面端策展主题预览卡。
class _ThemePresetCard extends StatelessWidget {
  const _ThemePresetCard({
    required this.preset,
    required this.selected,
    required this.onTap,
    this.selectionTag,
  });

  final AppThemePreset preset;
  final bool selected;
  final String? selectionTag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final duration = AppMotion.effectiveDuration(context, AppMotion.base);

    return Semantics(
      button: true,
      selected: selected,
      label: '${preset.label}，${preset.subtitle}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.mdR,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.emphasized,
            decoration: BoxDecoration(
              color: selected
                  ? (cs.brightness == Brightness.dark
                      ? cs.primaryContainer.withValues(alpha: 0.62)
                      : cs.primaryContainer)
                  : (cs.brightness == Brightness.dark
                      ? cs.surfaceContainerHigh
                      : cs.surfaceContainerLowest),
              borderRadius: AppRadius.mdR,
              border: Border.all(
                color: selected ? cs.primary : cs.outlineVariant.withValues(alpha: 0.7),
                width: selected ? 2 : 1,
              ),
            ),
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ThemeCinemaPreview(preset: preset, height: 78),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        preset.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.cardTitle(context).copyWith(
                          color: selected ? cs.onPrimaryContainer : cs.onSurface,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(
                        Icons.check_circle,
                        size: 16,
                        color: cs.brightness == Brightness.dark
                            ? cs.primary
                            : cs.onPrimaryContainer,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  selectionTag ?? preset.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.cardMeta(context).copyWith(
                    color: selected
                        ? cs.onPrimaryContainer.withValues(alpha: 0.85)
                        : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// TV 端 D-Pad 策展主题预览卡。
class _TvThemePresetCard extends StatelessWidget {
  const _TvThemePresetCard({
    required this.preset,
    required this.selected,
    required this.onActivate,
    this.selectionTag,
    this.autofocus = false,
  });

  final AppThemePreset preset;
  final bool selected;
  final String? selectionTag;
  final VoidCallback onActivate;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final duration = AppMotion.effectiveDuration(context, AppMotion.base);

    return TvFocusRing(
      autofocus: autofocus,
      onActivate: onActivate,
      borderRadius: AppRadius.md,
      scaleFocused: true,
      child: AnimatedContainer(
        duration: duration,
        curve: AppMotion.emphasized,
        width: 210,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: selected
              ? cs.primaryContainer.withValues(alpha: cs.brightness == Brightness.dark ? 0.6 : 0.8)
              : (cs.brightness == Brightness.dark
                  ? cs.surfaceContainerHigh
                  : cs.surfaceContainerLowest),
          borderRadius: AppRadius.mdR,
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant.withValues(alpha: 0.7),
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ThemeCinemaPreview(preset: preset, height: 84),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    preset.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.cardTitle(context).copyWith(
                      color: selected ? cs.onPrimaryContainer : cs.onSurface,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle, size: 16, color: cs.primary),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              selectionTag ?? preset.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.cardMeta(context).copyWith(
                color: selected
                    ? cs.onPrimaryContainer.withValues(alpha: 0.85)
                    : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 微型「私人影院 × 家庭画册」主题预览：真实呈现画布底色、无边框大片舞台、
/// 播放强调色与 3 张 2:3 纯净海报货架。
class _ThemeCinemaPreview extends StatelessWidget {
  const _ThemeCinemaPreview({
    required this.preset,
    required this.height,
  });

  final AppThemePreset preset;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = AppThemePalettes.forPreset(preset);
    final pcs = palette.colorScheme;
    final pColors = AppColors.forPreset(preset, pcs);
    final posterSurface =
        preset.isDark ? pcs.surfaceContainerHigh : pcs.surfaceContainer;

    return ExcludeSemantics(
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: pcs.surface,
          borderRadius: AppRadius.smR,
          border: Border.all(
            color: pcs.outlineVariant.withValues(alpha: 0.72),
            width: 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 上半部：全出血影院 Hero 缩略舞台 + 主题色播放微标
            Expanded(
              flex: 5,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      pcs.primary.withValues(alpha: preset.isDark ? 0.28 : 0.22),
                      pcs.surfaceContainerHigh,
                    ],
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // 顶部极简色阶样本点（画布 / 表面 / 强调色）
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _SwatchDot(color: pcs.surfaceContainerHighest),
                        const SizedBox(width: 3),
                        _SwatchDot(color: pcs.primaryContainer),
                        const SizedBox(width: 3),
                        _SwatchDot(color: pcs.primary),
                      ],
                    ),
                    Row(
                      children: [
                        Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: pColors.playAction,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 11,
                            color: pColors.onPlayAction,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                height: 4.5,
                                width: 42,
                                decoration: BoxDecoration(
                                  color: pcs.onSurface.withValues(alpha: 0.88),
                                  borderRadius: AppRadius.pillR,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Container(
                                height: 3,
                                width: 26,
                                decoration: BoxDecoration(
                                  color: pcs.onSurfaceVariant
                                      .withValues(alpha: 0.65),
                                  borderRadius: AppRadius.pillR,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // 下半部：3 张纯净小海报货架
            Expanded(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
                child: Row(
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 5),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: i == 0
                                ? pcs.primaryContainer
                                    .withValues(alpha: preset.isDark ? 0.55 : 0.7)
                                : posterSurface,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: pcs.outlineVariant.withValues(alpha: 0.45),
                              width: 0.6,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwatchDot extends StatelessWidget {
  const _SwatchDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.black.withValues(alpha: 0.16),
          width: 0.5,
        ),
      ),
    );
  }
}
