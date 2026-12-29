import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../config/app_config.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import '../../models/emby/emby_media_item.dart';
import '../../services/emby_service.dart';
import '../../utils/media_navigation.dart';
import '../../utils/user_facing_error.dart';
import '../empty_state_view.dart';
import '../error_view.dart';
import '../skeleton.dart';
import 'glass_surface.dart';
import 'home_hero_logo_or_title.dart';
import 'home_section_header.dart';
import 'home_typography.dart';

double? _playedFraction(EmbyMediaItem item) {
  final pct = item.userDataPlayedPercentage;
  if (pct != null) return (pct / 100).clamp(0.0, 1.0);
  final total = item.runTimeTicks;
  final pos = item.userDataPlaybackPositionTicks;
  if (total != null && total > 0 && pos != null) {
    return (pos / total).clamp(0.0, 1.0);
  }
  return null;
}

String _heroTitle(EmbyMediaItem item) {
  if (item.type == 'Episode') {
    final sn = item.seriesName?.trim();
    if (sn != null && sn.isNotEmpty) {
      final p = item.parentIndexNumber;
      if (p != null) return '$sn · S$p';
      return sn;
    }
  }
  return item.name;
}

String? _secondaryProgressLine(EmbyMediaItem item) =>
    item.continueWatchingCompactProgressLine ??
    item.continueWatchingShortProgressLine;

/// 桌面端首页全幅无边框影院舞台（方案 A · Apple TV+ × Infuse 8）：
/// - 顶/右全出血剧照舞台，左、下平滑羽化融入画布；
/// - 右上角悬浮磨砂搜索胶囊与刷新按钮；
/// - 左下角 Emby 透明艺术字 Logo（回退 34px 大标题）+ 元信息 + 2 行剧情导语 + 进度条 +「继续播放 / 详情」双胶囊；
/// - 右下角悬浮磨砂「接下来观看」切换坞，点击任意剧集平滑切换全幅舞台。
class ContinueWatchingPcSection extends StatefulWidget {
  const ContinueWatchingPcSection({
    super.key,
    required this.items,
    required this.emby,
    this.onViewAll,
    this.isLoading = false,
    this.loadError,
    this.onRetry,
    this.onOpenSettings,
    this.onSearchTap,
    this.onRefresh,
    this.isRefreshing = false,
    this.onHeroChanged,
  });

  final List<EmbyMediaItem> items;
  final EmbyService emby;
  final VoidCallback? onViewAll;
  final bool isLoading;
  final Object? loadError;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onSearchTap;
  final VoidCallback? onRefresh;
  final bool isRefreshing;
  final ValueChanged<EmbyMediaItem>? onHeroChanged;

  @override
  State<ContinueWatchingPcSection> createState() =>
      _ContinueWatchingPcSectionState();
}

class _ContinueWatchingPcSectionState extends State<ContinueWatchingPcSection> {
  int _selectedIndex = 0;
  Timer? _hoverWarmTimer;

  @override
  void didUpdateWidget(covariant ContinueWatchingPcSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dockCount = widget.items.length.clamp(0, 4);
    if (dockCount > 0 && _selectedIndex >= dockCount) {
      _selectedIndex = 0;
    }
  }

  @override
  void dispose() {
    _hoverWarmTimer?.cancel();
    super.dispose();
  }

  void _selectIndex(int index) {
    if (index == _selectedIndex || index < 0 || index >= widget.items.length) {
      return;
    }
    setState(() => _selectedIndex = index);
    final item = widget.items[index];
    widget.onHeroChanged?.call(item);
    _hoverWarmTimer?.cancel();
    _hoverWarmTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      warmPlaybackOnHover(widget.emby, item);
    });
  }

  @override
  Widget build(BuildContext context) {
    final viewportH = MediaQuery.sizeOf(context).height;
    final stageH = (viewportH * 0.56).clamp(430.0, 540.0);

    if (widget.isLoading) {
      return SizedBox(
        height: stageH,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const Skeleton(borderRadius: BorderRadius.zero),
            if (widget.onSearchTap != null)
              Positioned(
                top: 20,
                right: 28,
                child: _DesktopFloatingTopTools(
                  onSearchTap: widget.onSearchTap!,
                  onRefresh: widget.onRefresh,
                  isRefreshing: widget.isRefreshing,
                ),
              ),
          ],
        ),
      );
    }

    if (widget.loadError != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 20, 32, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.onSearchTap != null)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _DesktopFloatingTopTools(
                    onSearchTap: widget.onSearchTap!,
                    onRefresh: widget.onRefresh,
                    isRefreshing: widget.isRefreshing,
                  ),
                ),
              ),
            HomeSectionHeader(
              title: '最近播放',
              trailingLabel: widget.onViewAll == null ? null : '查看全部',
              onTrailingTap: widget.onViewAll,
            ),
            const SizedBox(height: AppSpacing.md),
            ErrorView.forHomeSection(
              error: widget.loadError!,
              section: HomeLoadSection.resume,
              compact: true,
              onRetry: widget.onRetry,
              onOpenSettings: widget.onOpenSettings,
            ),
          ],
        ),
      );
    }

    if (widget.items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 20, 32, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.onSearchTap != null)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _DesktopFloatingTopTools(
                    onSearchTap: widget.onSearchTap!,
                    onRefresh: widget.onRefresh,
                    isRefreshing: widget.isRefreshing,
                  ),
                ),
              ),
            HomeSectionHeader(
              title: '最近播放',
              trailingLabel: widget.onViewAll == null ? null : '查看全部',
              onTrailingTap: widget.onViewAll,
            ),
            const SizedBox(height: AppSpacing.md),
            const EmptyStateView(
              compact: true,
              centered: false,
              icon: Icons.play_circle_outline,
              title: '暂无最近播放',
              subtitle: '开始观看后，进度会显示在这里',
            ),
          ],
        ),
      );
    }

    final dockItems = widget.items.take(3).toList();
    final activeIdx = _selectedIndex.clamp(0, dockItems.length - 1);
    final hero = dockItems[activeIdx];
    final cs = Theme.of(context).colorScheme;
    final colors = context.appColors;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final backdropUrl = widget.emby.backdropUrlForItem(hero, maxWidth: 1440) ??
        widget.emby.posterUrlForItem(hero, maxHeight: AppConfig.posterMaxHeight);
    final logoUrl = widget.emby.logoUrlForItem(hero, maxHeight: 120, maxWidth: 460);
    final fraction = _playedFraction(hero);
    final progressLine = hero.continueWatchingProgressLine;
    final remaining = hero.remainingWatchLabel;
    final metaParts = <String>[
      if (hero.productionYear != null) '${hero.productionYear}',
      hero.mediaTypeLabel,
      if (progressLine != null) progressLine,
      if (remaining != null &&
          (progressLine == null || !progressLine.contains(remaining)))
        remaining,
    ];
    final overview = hero.overview?.trim();

    return LayoutBuilder(
      builder: (context, constraints) {
        final showDock = dockItems.length > 1 && constraints.maxWidth >= 820;

        return SizedBox(
          height: stageH,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. 全幅无边框剧照（平滑 crossfade）
              AnimatedSwitcher(
                duration: AppMotion.effectiveDuration(context, AppMotion.slow),
                switchInCurve: AppMotion.decelerate,
                switchOutCurve: AppMotion.accelerate,
                child: SizedBox.expand(
                  key: ValueKey('pc-billboard-${hero.id}'),
                  child: _BackdropImage(
                    url: backdropUrl,
                    headers: widget.emby.imageAuthHeaders,
                  ),
                ),
              ),
              // 2. 左侧羽化暗场：让文字与左侧栏无缝衔接，同时保留右侧主角画面通透
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      scaffoldBg.withValues(alpha: 0.94),
                      scaffoldBg.withValues(alpha: 0.72),
                      scaffoldBg.withValues(alpha: 0.24),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.28, 0.56, 0.85],
                  ),
                ),
              ),
              // 3. 底部无缝羽化：直接融进下方「最近更新」画布，彻底无边框割裂感
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      scaffoldBg,
                      scaffoldBg.withValues(alpha: 0.82),
                      scaffoldBg.withValues(alpha: 0.22),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.18, 0.44, 0.76],
                  ),
                ),
              ),
              // 4. 顶部护底：暗色下柔和暗角，浅色下轻画布羽化避免灰黑条割裂
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 88,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: cs.brightness == Brightness.dark
                          ? [
                              Colors.black.withValues(alpha: 0.36),
                              Colors.transparent,
                            ]
                          : [
                              scaffoldBg.withValues(alpha: 0.45),
                              Colors.transparent,
                            ],
                    ),
                  ),
                ),
              ),
              // 5. 右上角悬浮磨砂搜索胶囊 & 刷新按钮
              if (widget.onSearchTap != null)
                Positioned(
                  top: 20,
                  right: 32,
                  child: _DesktopFloatingTopTools(
                    onSearchTap: widget.onSearchTap!,
                    onRefresh: widget.onRefresh,
                    isRefreshing: widget.isRefreshing,
                  ),
                ),
              // 6. 左下角大片信息舞台 + 右下角悬浮「接下来观看」磨砂切换坞
              Positioned(
                left: 36,
                right: 32,
                bottom: 28,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 500),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            HomeHeroLogoOrTitle(
                              title: _heroTitle(hero),
                              logoUrl: cs.brightness == Brightness.dark
                                  ? logoUrl
                                  : null,
                              headers: widget.emby.imageAuthHeaders,
                              maxHeight: 72,
                              maxWidth: 420,
                              textStyle:
                                  HomeTypography.displayLg(cs.onSurface).copyWith(
                                fontSize: 34,
                                height: 42 / 34,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                              ),
                            ),
                            if (metaParts.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                metaParts.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HomeTypography.bodyMd(
                                  cs.onSurfaceVariant,
                                ).copyWith(
                                  fontSize: 13.5,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                            if (overview != null && overview.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                overview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: HomeTypography.bodyMd(
                                  cs.onSurface.withValues(alpha: 0.78),
                                ).copyWith(
                                  fontSize: 13.5,
                                  height: 1.5,
                                ),
                              ),
                            ],
                            if (fraction != null) ...[
                              const SizedBox(height: 14),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 380),
                                child: ClipRRect(
                                  borderRadius: AppRadius.pillR,
                                  child: SizedBox(
                                    height: 4,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        ColoredBox(
                                          color: cs.onSurface
                                              .withValues(alpha: 0.16),
                                        ),
                                        FractionallySizedBox(
                                          alignment: Alignment.centerLeft,
                                          widthFactor: fraction,
                                          child: ColoredBox(color: cs.primary),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            Row(
                              children: [
                                _PcBillboardPlayButton(
                                  colors: colors,
                                  onPressed: () =>
                                      playMediaFromCard(context, widget.emby, hero),
                                  onPressedDown: () =>
                                      warmPlaybackOnPress(widget.emby, hero),
                                ),
                                const SizedBox(width: 12),
                                _PcBillboardGlassButton(
                                  label: '详情',
                                  onPressed: () =>
                                      openHomeMediaItemDetail(context, hero),
                                ),
                                if (!showDock && widget.onViewAll != null) ...[
                                  const SizedBox(width: 14),
                                  TextButton(
                                    onPressed: widget.onViewAll,
                                    child: Text(
                                      '查看全部',
                                      style: HomeTypography.cjkLabel(
                                        fontSize: 13,
                                        height: 18 / 13,
                                        fontWeight: FontWeight.w500,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (showDock) ...[
                      const SizedBox(width: 24),
                      _DesktopUpNextGlassDock(
                        items: dockItems,
                        selectedIndex: activeIdx,
                        emby: widget.emby,
                        onSelect: _selectIndex,
                        onPlay: (item) =>
                            playMediaFromCard(context, widget.emby, item),
                        onViewAll: widget.onViewAll,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 桌面端右上角悬浮磨砂搜索胶囊 + 刷新圆钮（悬浮在全幅剧照上方，告别 SaaS 顶栏条）。
class _DesktopFloatingTopTools extends StatelessWidget {
  const _DesktopFloatingTopTools({
    required this.onSearchTap,
    this.onRefresh,
    this.isRefreshing = false,
  });

  final VoidCallback onSearchTap;
  final VoidCallback? onRefresh;
  final bool isRefreshing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final pillBg = isDark
        ? const Color(0x8816161B)
        : cs.surfaceContainerLowest.withValues(alpha: 0.82);
    final rimColor = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : cs.outlineVariant.withValues(alpha: 0.65);
    final fg = isDark ? const Color(0xFFE5E1E4) : cs.onSurface;
    final hintFg = isDark ? const Color(0xFFA8A8B3) : cs.onSurfaceVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: AppRadius.pillR,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Material(
              color: pillBg,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.pillR,
                side: BorderSide(color: rimColor, width: 0.7),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onSearchTap,
                borderRadius: AppRadius.pillR,
                child: SizedBox(
                  width: 272,
                  height: 40,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded, size: 18, color: hintFg),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '搜索电影、剧集...',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: HomeTypography.bodyMd(hintFg)
                                .copyWith(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (onRefresh != null) ...[
          const SizedBox(width: 10),
          ClipOval(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Material(
                color: pillBg,
                shape: CircleBorder(
                  side: BorderSide(color: rimColor, width: 0.7),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: isRefreshing ? null : onRefresh,
                  customBorder: const CircleBorder(),
                  child: Tooltip(
                    message: '刷新首页',
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        Icons.refresh_rounded,
                        size: 19,
                        color: isRefreshing
                            ? fg.withValues(alpha: 0.4)
                            : fg,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 桌面端右下角悬浮磨砂「接下来观看」3 卡切换坞。
class _DesktopUpNextGlassDock extends StatelessWidget {
  const _DesktopUpNextGlassDock({
    required this.items,
    required this.selectedIndex,
    required this.emby,
    required this.onSelect,
    required this.onPlay,
    this.onViewAll,
  });

  final List<EmbyMediaItem> items;
  final int selectedIndex;
  final EmbyService emby;
  final ValueChanged<int> onSelect;
  final ValueChanged<EmbyMediaItem> onPlay;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: AppRadius.lgR,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0x94141418)
                : cs.surfaceContainerLowest.withValues(alpha: 0.84),
            borderRadius: AppRadius.lgR,
            border: Border.all(
              color: (isDark ? Colors.white : cs.outlineVariant)
                  .withValues(alpha: isDark ? 0.14 : 0.65),
              width: 0.7,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: items.length * 144.0 + (items.length - 1) * 10.0,
                  child: Row(
                    children: [
                      Text(
                        '最近播放',
                        style: HomeTypography.cjkLabel(
                          fontSize: 12,
                          height: 16 / 12,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface.withValues(alpha: 0.88),
                        ),
                      ),
                      const Spacer(),
                      if (onViewAll != null)
                        InkWell(
                          onTap: onViewAll,
                          borderRadius: AppRadius.xsR,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '查看全部',
                                  style: HomeTypography.cjkLabel(
                                    fontSize: 11.5,
                                    height: 15 / 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 14,
                                  color: cs.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      _DockThumbTile(
                        item: items[i],
                        emby: emby,
                        selected: i == selectedIndex,
                        onTap: () {
                          if (i == selectedIndex) {
                            onPlay(items[i]);
                          } else {
                            onSelect(i);
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DockThumbTile extends StatelessWidget {
  const _DockThumbTile({
    required this.item,
    required this.emby,
    required this.selected,
    required this.onTap,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final url = emby.backdropUrlForItem(item, maxWidth: 360) ??
        emby.posterUrlForItem(item, maxHeight: 180);
    final compact = _secondaryProgressLine(item);
    final fraction = _playedFraction(item);

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.effectiveDuration(context, AppMotion.fast),
        width: 144,
        height: 82,
        decoration: BoxDecoration(
          borderRadius: AppRadius.smR,
          border: Border.all(
            color: selected
                ? cs.primary
                : (cs.brightness == Brightness.dark
                    ? Colors.white.withValues(alpha: 0.14)
                    : cs.outlineVariant.withValues(alpha: 0.6)),
            width: selected ? 1.6 : 0.8,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.sm - 1),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _BackdropImage(url: url, headers: emby.imageAuthHeaders),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.90),
                      Colors.black.withValues(alpha: 0.28),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.58, 1.0],
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: cs.onPrimary,
                      size: 15,
                    ),
                  ),
                ),
              Positioned(
                left: 8,
                right: 8,
                bottom: fraction != null ? 6 : 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _heroTitle(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 15 / 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF2F0F4),
                      ),
                    ),
                    if (compact != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        compact,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          height: 13 / 10,
                          color: Colors.white.withValues(alpha: 0.78),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (fraction != null)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: 2.5,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: Colors.white.withValues(alpha: 0.22)),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: fraction,
                          child: ColoredBox(color: cs.primary),
                        ),
                      ],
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

class _PcBillboardPlayButton extends StatelessWidget {
  const _PcBillboardPlayButton({
    required this.colors,
    required this.onPressed,
    this.onPressedDown,
  });

  final AppColors colors;
  final VoidCallback onPressed;
  final VoidCallback? onPressedDown;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colors.playAction,
      borderRadius: AppRadius.pillR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        onTapDown: onPressedDown == null ? null : (_) => onPressedDown!(),
        borderRadius: AppRadius.pillR,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.play_arrow_rounded,
                size: 21,
                color: colors.onPlayAction,
              ),
              const SizedBox(width: 6),
              Text(
                '继续播放',
                style: HomeTypography.cjkLabel(
                  fontSize: 14,
                  height: 18 / 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onPlayAction,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PcBillboardGlassButton extends StatelessWidget {
  const _PcBillboardGlassButton({
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: AppRadius.pillR,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Material(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : cs.surfaceContainerLowest.withValues(alpha: 0.88),
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.pillR,
            side: BorderSide(
              color: (isDark ? Colors.white : cs.outlineVariant)
                  .withValues(alpha: isDark ? 0.22 : 0.75),
              width: 0.8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            borderRadius: AppRadius.pillR,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
              child: Text(
                label,
                style: HomeTypography.cjkLabel(
                  fontSize: 14,
                  height: 18 / 14,
                  fontWeight: FontWeight.w600,
                  color: isDark ? HomeGlassTokens.badgeForeground : cs.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackdropImage extends StatelessWidget {
  const _BackdropImage({
    required this.url,
    this.headers,
  });

  final String? url;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (url != null && url!.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: url!,
        httpHeaders: headers,
        fit: BoxFit.cover,
        alignment: const Alignment(0.25, -0.15),
        filterQuality: FilterQuality.medium,
        errorWidget: (_, __, ___) => ColoredBox(
          color: cs.surfaceContainerHighest,
          child: Icon(Icons.movie, color: cs.outline, size: 32),
        ),
      );
    }
    return ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Icon(Icons.movie, color: cs.outline, size: 32),
    );
  }
}
