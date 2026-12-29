import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../../core/tv/tv_image_cache.dart';
import '../../models/emby/emby_media_item.dart';
import '../../services/emby_service.dart';
import '../../utils/media_navigation.dart';
import '../empty_state_view.dart';
import '../home/glass_surface.dart';
import '../home/home_hero_logo_or_title.dart';
import '../home/home_typography.dart';
import 'tv_focus_ring.dart';
import 'tv_home_layout.dart';

/// TV 首页（方案 A · 全幅无边框客厅影院舞台）：
/// - 取消矩形 Hero 框，让 Emby 艺术字 Logo / 36sp 标题、元信息、剧情导语与双操作胶囊
///   直接悬浮在全屏动态剧照（[TvAmbientBackdrop]）之上；
/// - 右下角为半透磨砂「接下来观看」快捷切换卡（D-Pad 聚焦即时联动全屏背景）。
class TvContinueSection extends StatelessWidget {
  const TvContinueSection({
    super.key,
    required this.items,
    required this.emby,
    this.autofocusHero = false,
    this.onViewAll,
    this.onItemFocused,
  });

  final List<EmbyMediaItem> items;
  final EmbyService emby;
  final bool autofocusHero;
  final VoidCallback? onViewAll;
  final ValueChanged<EmbyMediaItem>? onItemFocused;

  @override
  Widget build(BuildContext context) {
    final viewportW = TvHomeLayout.viewportWidthOf(context);
    final cs = Theme.of(context).colorScheme;

    if (items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TvContinueSectionHeader(
            viewportWidth: viewportW,
            onViewAll: onViewAll,
          ),
          SizedBox(height: TvHomeLayout.sectionHeaderGapFor(viewportW)),
          EmptyStateView(
            compact: true,
            centered: false,
            icon: Icons.play_circle_outline,
            title: '暂无最近播放',
            subtitle: '开始观看后，进度会显示在这里',
            titleStyle: HomeTypography.bodyMd(cs.onSurfaceVariant),
            subtitleStyle: HomeTypography.bodyMd(
              cs.onSurfaceVariant.withValues(alpha: 0.8),
            ),
          ),
        ],
      );
    }

    final featured = items.first;
    final secondary = items.length > 1
        ? items.sublist(1, items.length.clamp(1, 4))
        : <EmbyMediaItem>[];
    final viewportH = MediaQuery.sizeOf(context).height;
    final stageH = (viewportH * 0.43).clamp(240.0, 420.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final showDock = secondary.isNotEmpty && constraints.maxWidth >= 780;
        final compact = stageH < 285;

        return SizedBox(
          height: stageH,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TvContinueSectionHeader(
                viewportWidth: viewportW,
                onViewAll: onViewAll,
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: _TvBorderlessHeroStage(
                        item: featured,
                        emby: emby,
                        viewportWidth: viewportW,
                        compact: compact,
                        autofocus: autofocusHero,
                        onFocused: onItemFocused == null
                            ? null
                            : () => onItemFocused!(featured),
                      ),
                    ),
                    if (showDock) ...[
                      const SizedBox(width: 24),
                      _TvUpNextFrostedDock(
                        items: secondary,
                        emby: emby,
                        compact: compact,
                        onItemFocused: onItemFocused,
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

class _TvContinueSectionHeader extends StatelessWidget {
  const _TvContinueSectionHeader({
    required this.viewportWidth,
    this.onViewAll,
  });

  final double viewportWidth;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sectionTitleSize =
        math.max(16.0, TvHomeLayout.sectionTitleSizeFor(viewportWidth) * 0.85);
    final linkStyle = HomeTypography.labelSm(
      cs.onSurfaceVariant.withValues(alpha: 0.85),
    ).copyWith(letterSpacing: 0.4);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            '最近播放',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HomeTypography.cjkLabel(
              fontSize: sectionTitleSize,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: cs.primary,
            ),
            textHeightBehavior: TvHomeLayout.sectionHeaderTextBehavior,
          ),
        ),
        if (onViewAll != null)
          TvFocusRing(
            onActivate: onViewAll!,
            scaleFocused: false,
            borderRadius: 999,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '全部',
                    style: linkStyle.copyWith(height: 1.0),
                    textHeightBehavior: TvHomeLayout.sectionHeaderTextBehavior,
                  ),
                  Icon(Icons.chevron_right, size: 16, color: linkStyle.color),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 无边框客厅主舞台内容：Emby 艺术字 Logo + 元信息 + 简介 + 进度条 + 双胶囊按钮。
class _TvBorderlessHeroStage extends StatelessWidget {
  const _TvBorderlessHeroStage({
    required this.item,
    required this.emby,
    required this.viewportWidth,
    required this.compact,
    required this.autofocus,
    this.onFocused,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final double viewportWidth;
  final bool compact;
  final bool autofocus;
  final VoidCallback? onFocused;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final logoUrl = emby.logoUrlForItem(item, maxHeight: 112, maxWidth: 420);
    final fraction = _playedFraction(item);
    final progressLine = item.continueWatchingProgressLine;
    final remaining = item.remainingWatchLabel;
    final metaParts = <String>[
      if (item.productionYear != null) '${item.productionYear}',
      item.mediaTypeLabel,
      if (progressLine != null) progressLine,
      if (remaining != null &&
          (progressLine == null || !progressLine.contains(remaining)))
        remaining,
    ];
    final overview = item.overview?.trim();
    final titleSize = compact
        ? TvHomeLayout.scaled(32, viewportWidth).clamp(24.0, 32.0)
        : TvHomeLayout.scaled(42, viewportWidth).clamp(28.0, 38.0);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HomeHeroLogoOrTitle(
              title: _heroTitle(item),
              logoUrl: logoUrl,
              headers: emby.imageAuthHeaders,
              maxHeight: compact ? 52 : 72,
              maxWidth: 420,
              maxLines: 1,
              textStyle: HomeTypography.displayLg(cs.onSurface).copyWith(
                fontSize: titleSize,
                height: 1.2,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
            if (metaParts.isNotEmpty) ...[
              SizedBox(height: compact ? 4 : 8),
              Text(
                metaParts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HomeTypography.bodyMd(
                  cs.onSurfaceVariant,
                ).copyWith(
                  fontSize: compact ? 13 : 15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (!compact && overview != null && overview.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                overview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: HomeTypography.bodyMd(
                  cs.onSurface.withValues(alpha: 0.80),
                ).copyWith(fontSize: 14, height: 1.45),
              ),
            ],
            if (fraction != null) ...[
              SizedBox(height: compact ? 8 : 12),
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
                          color: cs.onSurface.withValues(alpha: 0.18),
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
            SizedBox(height: compact ? 12 : 16),
            Row(
              children: [
                _TvActionButton(
                  label: '继续播放',
                  filled: true,
                  autofocus: autofocus,
                  compact: compact,
                  onFocused: onFocused,
                  onActivate: () => playMediaFromCard(context, emby, item),
                ),
                SizedBox(width: compact ? 10 : 14),
                _TvActionButton(
                  label: '详情',
                  filled: false,
                  onBackdrop: true,
                  compact: compact,
                  onFocused: onFocused,
                  onActivate: () => openHomeMediaItemDetail(context, item),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// TV 右下角半透磨砂「接下来观看」快捷切换坞（D-Pad 聚焦即时切换全屏剧照氛围）。
class _TvUpNextFrostedDock extends StatelessWidget {
  const _TvUpNextFrostedDock({
    required this.items,
    required this.emby,
    required this.compact,
    this.onItemFocused,
  });

  final List<EmbyMediaItem> items;
  final EmbyService emby;
  final bool compact;
  final ValueChanged<EmbyMediaItem>? onItemFocused;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final cardW = compact ? 132.0 : 156.0;
    final cardH = compact ? 76.0 : 90.0;

    return ClipRRect(
      borderRadius: AppRadius.lgR,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0x88121216)
                : cs.surfaceContainerLowest.withValues(alpha: 0.82),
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
                Text(
                  '接下来观看',
                  style: HomeTypography.cjkLabel(
                    fontSize: compact ? 12 : 13,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      _TvDockMiniCard(
                        item: items[i],
                        emby: emby,
                        width: cardW,
                        height: cardH,
                        onFocused: onItemFocused == null
                            ? null
                            : () => onItemFocused!(items[i]),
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

class _TvDockMiniCard extends StatelessWidget {
  const _TvDockMiniCard({
    required this.item,
    required this.emby,
    required this.width,
    required this.height,
    this.onFocused,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final double width;
  final double height;
  final VoidCallback? onFocused;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final url = emby.backdropUrlForItem(
          item,
          maxWidth: TvImageCache.backdropRequestMaxWidth,
          maxHeight: TvImageCache.backdropRequestMaxHeight,
        ) ??
        emby.posterUrlForItem(item, maxHeight: 200);
    final fraction = _playedFraction(item);
    final compact = _secondaryProgressLine(item);

    return TvFocusRing(
      onActivate: () => playMediaFromCard(context, emby, item),
      onFocusChange: onFocused == null
          ? null
          : (f) {
              if (f) onFocused!();
            },
      borderRadius: AppRadius.sm,
      child: SizedBox(
        width: width,
        height: height,
        child: ClipRRect(
          borderRadius: AppRadius.smR,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _HeroImage(
                url: url,
                headers: emby.imageAuthHeaders,
                memCacheWidth: TvImageCache.memCachePx(context, width),
                memCacheHeight: TvImageCache.memCachePx(context, height),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.88),
                      Colors.black.withValues(alpha: 0.22),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.55, 1.0],
                  ),
                ),
              ),
              Positioned(
                left: 8,
                right: 8,
                bottom: fraction != null ? 7 : 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _heroTitle(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.2,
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
                          fontSize: 10.5,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.78),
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
                    height: 3,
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

class _TvActionButton extends StatefulWidget {
  const _TvActionButton({
    required this.label,
    required this.filled,
    required this.onActivate,
    this.autofocus = false,
    this.compact = false,
    this.onBackdrop = false,
    this.onFocused,
  });

  final String label;
  final bool filled;
  final VoidCallback onActivate;
  final bool autofocus;
  final bool compact;
  final bool onBackdrop;
  final VoidCallback? onFocused;

  @override
  State<_TvActionButton> createState() => _TvActionButtonState();
}

class _TvActionButtonState extends State<_TvActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final colors = context.appColors;
    final filled = widget.filled;
    final focused = _focused;

    final Color bg;
    final Color fg;
    final Border? border;

    if (filled) {
      bg = focused ? colors.playAction.withValues(alpha: 0.88) : colors.playAction;
      fg = colors.onPlayAction;
      border = null;
    } else if (widget.onBackdrop) {
      if (isDark) {
        bg = focused
            ? Colors.white.withValues(alpha: 0.24)
            : HomeGlassTokens.backdropGlassButtonFill(cs);
        fg = HomeGlassTokens.backdropGlassButtonLabel(cs);
        border = Border.all(
          color: HomeGlassTokens.backdropGlassButtonBorder(cs),
          width: 0.7,
        );
      } else {
        bg = focused
            ? cs.surfaceContainerHigh
            : cs.surface.withValues(alpha: 0.86);
        fg = cs.onSurface;
        border = Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.65),
          width: 1.0,
        );
      }
    } else if (focused) {
      bg = cs.onSurface.withValues(alpha: 0.18);
      fg = cs.onSurface;
      border = null;
    } else {
      bg = cs.onSurface.withValues(alpha: 0.1);
      fg = cs.onSurface;
      border = Border.all(color: cs.onSurface.withValues(alpha: 0.1));
    }

    final child = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 18 : 24,
        vertical: widget.compact ? 9 : 11,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (filled) ...[
            Icon(
              Icons.play_arrow_rounded,
              size: widget.compact ? 18 : 20,
              color: fg,
            ),
            const SizedBox(width: 5),
          ],
          Text(
            widget.label,
            style: HomeTypography.cjkLabel(
              fontSize: widget.compact ? 14 : 15,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );

    return TvFocusRing(
      autofocus: widget.autofocus,
      onActivate: widget.onActivate,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) widget.onFocused?.call();
      },
      borderRadius: 999,
      scaleFocused: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: AppRadius.pillR,
          border: border,
        ),
        child: child,
      ),
    );
  }
}

class _HeroImage extends StatelessWidget {
  const _HeroImage({
    required this.url,
    this.headers,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  final String? url;
  final Map<String, String>? headers;
  final int? memCacheWidth;
  final int? memCacheHeight;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (url != null && url!.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: url!,
        httpHeaders: headers,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        memCacheWidth: memCacheWidth,
        memCacheHeight: memCacheHeight,
        errorWidget: (_, __, ___) => ColoredBox(color: cs.surfaceContainerHigh),
      );
    }
    return ColoredBox(color: cs.surfaceContainerHigh);
  }
}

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
