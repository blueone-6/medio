import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../config/app_config.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_text.dart';
import '../../models/emby/emby_media_item.dart';
import '../../services/emby_service.dart';
import '../../utils/media_navigation.dart';
import '../skeleton.dart';
import 'home_hero_logo_or_title.dart';
import 'home_typography.dart';

String _mobileContinueTitle(EmbyMediaItem item) {
  if (item.type == 'Episode') {
    final sn = item.seriesName?.trim();
    if (sn != null && sn.isNotEmpty) {
      final p = item.parentIndexNumber;
      if (p != null) return '$sn · S$p';
      return sn;
    }
  }
  return item.mediaCardSeriesSeasonLine;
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

/// 手机端首页（影院通栏大片）：
/// - 顶部无边框全幅大片舞台，剧照无缝穿透状态栏并按当前深浅主题自然羽化融入画布；
/// - 支持左右滑动切换前 5 部最近在看影片（居中片名 / 暗色艺术字 Logo + 进度条 + 主色「继续播放」胶囊 + 详情圆钮 + 分页指示点）；
/// - 下方直接衔接「最近更新」，不再重复展示「最近播放」横轨（完整历史入口收口至「更多」抽屉）。
class ContinueWatchingSection extends StatefulWidget {
  const ContinueWatchingSection({
    super.key,
    required this.items,
    required this.emby,
    this.compact = false,
    this.onViewAll,
    this.isLoading = false,
  });

  final List<EmbyMediaItem> items;
  final EmbyService emby;
  final bool compact;
  final VoidCallback? onViewAll;
  final bool isLoading;

  @override
  State<ContinueWatchingSection> createState() =>
      _ContinueWatchingSectionState();
}

class _ContinueWatchingSectionState extends State<ContinueWatchingSection> {
  late final PageController _pageController;
  int _activeIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void didUpdateWidget(covariant ContinueWatchingSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final heroCount = widget.items.length.clamp(0, 5);
    if (heroCount > 0 && _activeIndex >= heroCount) {
      _activeIndex = 0;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final screenW = MediaQuery.sizeOf(context).width;
    final billboardH = (screenW * 1.06 + topInset).clamp(430.0, 540.0);

    if (widget.isLoading) {
      return SizedBox(
        height: billboardH,
        child: const Skeleton(borderRadius: BorderRadius.zero),
      );
    }

    if (widget.items.isEmpty) {
      return SizedBox(height: topInset + 56);
    }

    final heroItems = widget.items.take(5).toList();
    final safeActive = _activeIndex.clamp(0, heroItems.length - 1);

    return SizedBox(
      height: billboardH,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _pageController,
            itemCount: heroItems.length,
            onPageChanged: (i) => setState(() => _activeIndex = i),
            itemBuilder: (context, index) => _FullBleedBillboardSlide(
              item: heroItems[index],
              emby: widget.emby,
              topInset: topInset,
            ),
          ),
          if (heroItems.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 6,
              child: _BillboardPagerDots(
                count: heroItems.length,
                activeIndex: safeActive,
              ),
            ),
        ],
      ),
    );
  }
}

class _FullBleedBillboardSlide extends StatelessWidget {
  const _FullBleedBillboardSlide({
    required this.item,
    required this.emby,
    required this.topInset,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final colors = context.appColors;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final backdropUrl = emby.backdropUrlForItem(item, maxWidth: 1080) ??
        emby.posterUrlForItem(item, maxHeight: AppConfig.posterMaxHeight);
    // 浅色画布底部融色为高明度浅底，而 Emby 透明艺术字 Logo 绝大多数为白色/浅金，
    // 仅在深色主题下展示 Logo，浅色主题统一使用高对比排版标题，避免发灰或发白不可读。
    final logoUrl = isDark
        ? emby.logoUrlForItem(item, maxHeight: 112, maxWidth: 420)
        : null;
    final fraction = _playedFraction(item);
    final progressLine = item.continueWatchingProgressLine;
    final remaining = item.remainingWatchLabel;
    final metaParts = <String>[
      item.mediaTypeLabel,
      if (progressLine != null) progressLine,
      if (remaining != null &&
          (progressLine == null || !progressLine.contains(remaining)))
        remaining,
    ];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => openHomeMediaItemDetail(context, item),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 剧照全出血铺底
          _ThumbImage(url: backdropUrl, headers: emby.imageAuthHeaders),
          // 顶部柔和护底：暗色用柔和暗角，浅色用画布轻羽化，保证状态栏与悬浮图标自然融洽
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topInset + (isDark ? 92 : 68),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          Colors.black.withValues(alpha: 0.56),
                          Colors.black.withValues(alpha: 0.18),
                          Colors.transparent,
                        ]
                      : [
                          scaffoldBg.withValues(alpha: 0.82),
                          scaffoldBg.withValues(alpha: 0.34),
                          Colors.transparent,
                        ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
            ),
          ),
          // 底部多段羽化渐变：浅色直接纯画布丝滑羽化（去掉发灰暗带），深色保持影院深场过渡
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.14),
                          scaffoldBg.withValues(alpha: 0.72),
                          scaffoldBg.withValues(alpha: 0.96),
                          scaffoldBg,
                        ]
                      : [
                          Colors.transparent,
                          scaffoldBg.withValues(alpha: 0.18),
                          scaffoldBg.withValues(alpha: 0.76),
                          scaffoldBg.withValues(alpha: 0.96),
                          scaffoldBg,
                        ],
                  stops: isDark
                      ? const [0.22, 0.44, 0.66, 0.86, 1.0]
                      : const [0.28, 0.48, 0.68, 0.84, 1.0],
                ),
              ),
            ),
          ),
          // 居中大片信息与操作区
          Positioned(
            left: 22,
            right: 22,
            bottom: 26,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HomeHeroLogoOrTitle(
                  title: _mobileContinueTitle(item),
                  logoUrl: logoUrl,
                  headers: emby.imageAuthHeaders,
                  maxHeight: 64,
                  maxWidth: 300,
                  alignment: Alignment.center,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  textStyle: HomeTypography.displayLg(cs.onSurface).copyWith(
                    fontSize: 28,
                    height: 34 / 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                if (metaParts.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.cardMeta(context).copyWith(
                      fontSize: 12.5,
                      color: cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                if (fraction != null) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: AppRadius.pillR,
                    child: SizedBox(
                      height: 3.5,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                            color: cs.onSurface.withValues(alpha: 0.16),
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
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Material(
                        color: colors.playAction,
                        borderRadius: AppRadius.pillR,
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => playMediaFromCard(context, emby, item),
                          onTapDown: (_) => warmPlaybackOnPress(emby, item),
                          borderRadius: AppRadius.pillR,
                          child: SizedBox(
                            height: 46,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.play_arrow_rounded,
                                  color: colors.onPlayAction,
                                  size: 22,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '继续播放',
                                  style: HomeTypography.cjkLabel(
                                    fontSize: 15,
                                    height: 20 / 15,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onPlayAction,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ClipOval(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                        child: Material(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.12)
                              : cs.surfaceContainerLowest.withValues(alpha: 0.90),
                          shape: CircleBorder(
                            side: BorderSide(
                              color: isDark
                                  ? cs.onSurface.withValues(alpha: 0.18)
                                  : cs.outlineVariant.withValues(alpha: 0.75),
                              width: 0.8,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => openHomeMediaItemDetail(context, item),
                            customBorder: const CircleBorder(),
                            child: Tooltip(
                              message: '详情',
                              child: SizedBox(
                                width: 46,
                                height: 46,
                                child: Icon(
                                  Icons.info_outline_rounded,
                                  color: cs.onSurface,
                                  size: 21,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BillboardPagerDots extends StatelessWidget {
  const _BillboardPagerDots({
    required this.count,
    required this.activeIndex,
  });

  final int count;
  final int activeIndex;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dur = AppMotion.effectiveDuration(context, AppMotion.fast);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          AnimatedContainer(
            duration: dur,
            curve: AppMotion.standard,
            width: i == activeIndex ? 18 : 5,
            height: 5,
            decoration: BoxDecoration(
              color: i == activeIndex
                  ? cs.primary
                  : cs.onSurface.withValues(alpha: 0.28),
              borderRadius: AppRadius.pillR,
            ),
          ),
        ],
      ],
    );
  }
}

class _ThumbImage extends StatelessWidget {
  const _ThumbImage({required this.url, this.headers});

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
        errorWidget: (_, __, ___) => ColoredBox(
          color: cs.surfaceContainerHighest,
          child: Icon(Icons.movie, color: cs.outline, size: 24),
        ),
      );
    }
    return ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Icon(Icons.movie, color: cs.outline, size: 24),
    );
  }
}
