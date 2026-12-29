import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/layout/platform_layout.dart';
import '../models/emby/emby_media_item.dart';
import '../providers/emby_provider.dart';
import '../screens/media_detail_screen.dart';
import '../services/emby_service.dart';
import '../utils/media_navigation.dart';
import 'home/home_layout.dart';
import 'home/recommendation_section.dart';
import 'skeleton.dart';
import 'tv/tv_focus_ring.dart';
import 'tv/tv_grid_poster_card.dart';
import 'tv/tv_home_layout.dart';

/// 详情页「相关影视」单行影院策展货架：统一纯净 2:3 海报、1.3× 字号安全高度与三端版心。
class MediaSimilarItemsSliver extends ConsumerWidget {
  const MediaSimilarItemsSliver({
    super.key,
    required this.itemId,
    required this.emby,
  });

  final String itemId;
  final EmbyService emby;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTv = context.isTvUi;
    final asyncItems = ref.watch(embySimilarItemsProvider(itemId));
    // 没有相似条目或接口失败时整段隐藏，避免底部留空标题。
    final visible = asyncItems.when(
      data: (items) => items.isNotEmpty,
      loading: () => true,
      error: (_, __) => false,
    );
    if (!visible) return const SliverToBoxAdapter(child: SizedBox.shrink());

    return SliverToBoxAdapter(
      child: MediaDetailSectionFrame(
        topPadding: isTv ? 28 : 24,
        bottomPadding: isTv ? kTvSafeArea : 36,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '相关影视',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontSize: isTv ? 22 : 18,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            SizedBox(height: isTv ? 16 : 14),
            asyncItems.when(
              data: (items) => _SimilarPosterRail(items: items, emby: emby),
              loading: () => const _SimilarLoadingRail(),
              error: (_, __) => const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

double _similarTileWidth(BuildContext context) {
  if (context.isTvUi) return 178.0;
  if (context.isDesktopUi) return 156.0;
  return 118.0;
}

double _similarTileHeight(BuildContext context, double tileW) {
  final scaler = MediaQuery.textScalerOf(context);
  if (context.isTvUi) {
    return tileW / (2 / 3) +
        TvGridPosterCard.titleBandHeightFor(scaler) +
        TvHomeLayout.focusBorderWidth * 2;
  }
  return HomeLayout.recommendGridCellHeight(
    tileW,
    pcStyle: context.isDesktopUi,
    textScaler: scaler,
    showCaption: true,
  );
}

class _SimilarLoadingRail extends StatelessWidget {
  const _SimilarLoadingRail();

  @override
  Widget build(BuildContext context) {
    final tileW = _similarTileWidth(context);
    final tileH = _similarTileHeight(context, tileW);
    final gap = context.isTvUi ? 20.0 : (context.isDesktopUi ? 16.0 : 12.0);
    return SizedBox(
      height: tileH,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 6,
        separatorBuilder: (_, __) => SizedBox(width: gap),
        itemBuilder: (_, __) => SizedBox(
          width: tileW,
          child: const PosterSkeleton(aspectRatio: 2 / 3),
        ),
      ),
    );
  }
}

class _SimilarPosterRail extends StatefulWidget {
  const _SimilarPosterRail({required this.items, required this.emby});

  final List<EmbyMediaItem> items;
  final EmbyService emby;

  @override
  State<_SimilarPosterRail> createState() => _SimilarPosterRailState();
}

class _SimilarPosterRailState extends State<_SimilarPosterRail> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _canLeft = ValueNotifier(false);
  final ValueNotifier<bool> _canRight = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncArrows);
    _scroll.dispose();
    _canLeft.dispose();
    _canRight.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!mounted) return;
    final ready = _scroll.hasClients && _scroll.position.hasContentDimensions;
    _canLeft.value = ready && _scroll.offset > 1;
    _canRight.value =
        ready && _scroll.offset < _scroll.position.maxScrollExtent - 1;
  }

  void _nudge(int dir, double step) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final target = (_scroll.offset + dir * step).clamp(0.0, max);
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final tileW = _similarTileWidth(context);
    final tileH = _similarTileHeight(context, tileW);
    final posterH = tileW / (2 / 3);
    final gap = isTv ? 20.0 : (isDesktop ? 16.0 : 12.0);
    final focusPad = isTv ? TvHomeLayout.focusBorderWidth : 0.0;

    final rail = SizedBox(
      height: tileH,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _syncArrows();
          return false;
        },
        child: ListView.separated(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          clipBehavior: isTv ? Clip.none : Clip.hardEdge,
          padding: EdgeInsets.symmetric(
            horizontal: focusPad,
            vertical: focusPad,
          ),
          itemCount: widget.items.length,
          separatorBuilder: (_, __) => SizedBox(width: gap),
          itemBuilder: (context, index) {
            final item = widget.items[index];
            if (isTv) {
              return TvFocusRing(
                onActivate: () => openHomeMediaItemDetail(context, item),
                borderRadius: TvHomeLayout.cardRadius,
                onFocusChange: (focused) {
                  if (focused) {
                    Scrollable.ensureVisible(
                      context,
                      alignment: 0.5,
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                    );
                  }
                },
                child: TvGridPosterCard(
                  item: item,
                  emby: widget.emby,
                  posterWidth: tileW,
                  posterHeight: posterH,
                ),
              );
            }
            return SizedBox(
              width: tileW,
              child: HomeRecommendCard(
                item: item,
                emby: widget.emby,
                showCaption: true,
                useHomeTypography: isDesktop,
                onOpenDetail: () => openHomeMediaItemDetail(context, item),
              ),
            );
          },
        ),
      ),
    );

    if (!isDesktop) return rail;

    final cs = Theme.of(context).colorScheme;
    final nudgeStep = (tileW + gap) * 3;

    Widget arrowButton({
      required ValueNotifier<bool> notifier,
      required IconData icon,
      required String tooltip,
      required int direction,
    }) {
      return ValueListenableBuilder<bool>(
        valueListenable: notifier,
        builder: (_, canScroll, __) {
          if (!canScroll) return const SizedBox.shrink();
          return Material(
            color: cs.surfaceContainerHigh.withValues(alpha: 0.92),
            shape: CircleBorder(
              side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _nudge(direction, nudgeStep),
              customBorder: const CircleBorder(),
              child: Tooltip(
                message: tooltip,
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: Icon(icon, size: 22, color: cs.onSurface),
                ),
              ),
            ),
          );
        },
      );
    }

    return Stack(
      children: [
        rail,
        Positioned(
          left: 0,
          top: (posterH - 36) / 2,
          child: arrowButton(
            notifier: _canLeft,
            icon: Icons.chevron_left_rounded,
            tooltip: '向左翻页',
            direction: -1,
          ),
        ),
        Positioned(
          right: 0,
          top: (posterH - 36) / 2,
          child: arrowButton(
            notifier: _canRight,
            icon: Icons.chevron_right_rounded,
            tooltip: '向右翻页',
            direction: 1,
          ),
        ),
      ],
    );
  }
}
