import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/perf.dart';
import '../../core/theme/app_motion.dart';
import '../../models/emby/emby_media_item.dart';
import '../../providers/emby_provider.dart';
import '../../providers/home_recommendation_provider.dart';
import '../../services/emby_service.dart';
import '../../utils/media_navigation.dart';
import '../empty_state_view.dart';
import '../home/home_typography.dart';
import '../loading_indicator.dart';
import 'tv_error_panel.dart';
import 'tv_focus_ring.dart';
import 'tv_home_layout.dart';
import 'tv_media_poster_card.dart';

/// 过滤并去重 Emby「最近更新」条目（仅保留 Series / Movie / Video，并按筛选条件归类）。
List<EmbyMediaItem> filterTvLatestUpdates(
  List<EmbyMediaItem> raw,
  HomeRecommendationFilter filter, {
  int maxItems = 16,
}) {
  final seen = <String>{};
  final deduped = <EmbyMediaItem>[];
  for (final item in raw) {
    if (item.type != 'Series' && item.type != 'Movie' && item.type != 'Video') {
      continue;
    }
    if (!seen.add(item.id)) continue;
    deduped.add(item);
  }
  final filtered = filterHomeRecommendations(deduped, filter);
  if (filtered.length <= maxItems) return filtered;
  return filtered.sublist(0, maxItems);
}

/// TV 首页「最近更新」横向海报货架（与桌面/手机 v2.0 对齐，支持 D-Pad 焦点自动居中滚动）。
class TvLatestUpdatesRail extends ConsumerStatefulWidget {
  const TvLatestUpdatesRail({
    super.key,
    required this.emby,
    this.onItemFocused,
  });

  final EmbyService emby;
  final ValueChanged<EmbyMediaItem>? onItemFocused;

  @override
  ConsumerState<TvLatestUpdatesRail> createState() =>
      _TvLatestUpdatesRailState();
}

class _TvLatestUpdatesRailState extends ConsumerState<TvLatestUpdatesRail> {
  HomeRecommendationFilter _filter = HomeRecommendationFilter.all;
  final _scrollController = ScrollController();
  DateTime? _lastFocusScrollAt;
  PerfSpan? _readySpan;
  bool _readyLogged = false;

  @override
  void initState() {
    super.initState();
    _readySpan = PerfTracer.start('tv.latest_rail.ready');
  }

  @override
  void dispose() {
    _readySpan?.end(extraContext: {'first_frame_via': 'cancelled'});
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToFocusedItem(int index, double itemStride, double itemW) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (!position.hasContentDimensions) return;
      final viewport = position.viewportDimension;
      final maxOffset = position.maxScrollExtent;
      final target = index * itemStride;

      var offset = target - (viewport - itemW) / 2;
      if (target + itemW > offset + viewport) {
        offset = target + itemW - viewport;
      }
      if (target < offset) {
        offset = target;
      }
      offset = offset.clamp(0.0, maxOffset);

      final now = DateTime.now();
      final rapid = _lastFocusScrollAt != null &&
          now.difference(_lastFocusScrollAt!) <
              const Duration(milliseconds: 150);
      _lastFocusScrollAt = now;

      if (rapid || !AppMotion.animationsEnabled(context)) {
        _scrollController.jumpTo(offset);
      } else {
        _scrollController.animateTo(
          offset,
          duration: AppMotion.base,
          curve: AppMotion.decelerate,
        );
      }
    });
  }

  void _markRailReady(int count) {
    if (_readyLogged || count <= 0) return;
    _readyLogged = true;
    _readySpan?.end(extraContext: {'count': count});
    _readySpan = null;
  }

  Widget _buildRail({
    required List<EmbyMediaItem> items,
    required bool showLoadingShell,
    required Object? error,
    required ColorScheme cs,
    required double contentW,
    required double viewportW,
    required double maxRailH,
  }) {
    final approxPosterW =
        TvHomeLayout.scaled(TvHomeLayout.designPosterWidth, viewportW);
    final focusMargin = TvHomeLayout.focusMarginFor(approxPosterW);
    // v2.1 Clean Poster + 10-foot legibility: reserve clean caption block under the poster
    // with generous font-metric headroom (CJK ascent/descent slop) so it never overflows.
    final showMetaLine = maxRailH >= 200;
    final captionTitleSize = viewportW >= 1600 ? 16.0 : 14.0;
    final captionMetaSize = viewportW >= 1600 ? 13.0 : 12.0;
    final captionH = showMetaLine
        ? (captionTitleSize * 1.35 + 2.0 + captionMetaSize * 1.35 + 10.0)
        : (captionTitleSize * 1.35 + 8.0);
    final posterBudgetH =
        (maxRailH - focusMargin * 2 - captionH).clamp(0.0, maxRailH);
    final posterSize = TvHomeLayout.recommendPosterSize(
      contentWidth: contentW,
      viewportWidth: viewportW,
      maxRailHeight: posterBudgetH,
    );

    if (error != null && items.isEmpty) {
      return TvErrorPanel(
        error: error,
        compact: true,
        onRetry: () => ref.invalidate(embyLatestProvider),
      );
    }

    if (showLoadingShell && items.isEmpty) {
      return SizedBox(
        height: posterSize.height + focusMargin * 2,
        child: LoadingIndicator.posterRow(
          posterRowHeight: posterSize.height + focusMargin * 2,
          posterRowItemWidth: posterSize.width,
          posterRowItemCount: 5,
          showPosterTitle: false,
        ),
      );
    }

    if (items.isEmpty) {
      if (maxRailH < 72) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '暂无最近更新',
            style: HomeTypography.bodyMd(cs.onSurfaceVariant),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      }
      final railCompact = maxRailH < 140;
      return Align(
        alignment: Alignment.centerLeft,
        child: EmptyStateView(
          compact: true,
          centered: false,
          icon: Icons.new_releases_outlined,
          title: '暂无最近更新',
          subtitle: railCompact ? null : '新入库的影片和剧集会显示在这里',
          actionLabel: railCompact ? null : '刷新',
          autofocusAction: !railCompact,
          onAction:
              railCompact ? null : () => ref.invalidate(embyLatestProvider),
          titleStyle: HomeTypography.bodyMd(cs.onSurfaceVariant),
          subtitleStyle: HomeTypography.bodyMd(
            cs.onSurfaceVariant.withValues(alpha: 0.8),
          ),
        ),
      );
    }

    final itemFocusMargin = TvHomeLayout.focusMarginFor(posterSize.width);
    final itemW = posterSize.width + itemFocusMargin * 2;
    final posterSlotH = posterSize.height + itemFocusMargin * 2;
    final itemH = posterSlotH + captionH;
    final itemStride = itemW + TvHomeLayout.railGap;
    _markRailReady(items.length);

    return ClipRect(
      child: SizedBox(
        height: itemH,
        child: ListView.separated(
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          scrollCacheExtent: ScrollCacheExtent.pixels(itemStride * 2),
          padding: EdgeInsets.only(right: itemFocusMargin),
          itemCount: items.length,
          separatorBuilder: (_, __) =>
              const SizedBox(width: TvHomeLayout.railGap),
          itemBuilder: (context, i) {
            final item = items[i];
            final metaLine = item.mediaCardRecommendSubtitle;
            return RepaintBoundary(
              child: SizedBox(
                width: itemW,
                height: itemH,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: itemW,
                      height: posterSlotH,
                      child: Padding(
                        padding: EdgeInsets.all(itemFocusMargin),
                        child: TvFocusRing(
                          key: ValueKey('tv-latest-focus-${item.id}'),
                          onActivate: () =>
                              openHomeMediaItemDetail(context, item),
                          onFocusChange: (f) {
                            if (f) {
                              _scrollToFocusedItem(i, itemStride, itemW);
                              widget.onItemFocused?.call(item);
                            }
                          },
                          child: TvMediaPosterCard(
                            item: item,
                            emby: widget.emby,
                            maxPosterHeight: posterSize.height,
                            showTitleOverlay: false,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          itemFocusMargin,
                          2,
                          itemFocusMargin,
                          0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.mediaCardDisplayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HomeTypography.cjkLabel(
                                fontSize: captionTitleSize,
                                height: 1.3,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                            ),
                            if (showMetaLine && metaLine.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                metaLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HomeTypography.cjkLabel(
                                  fontSize: captionMetaSize,
                                  height: 1.3,
                                  fontWeight: FontWeight.w400,
                                  color: cs.onSurfaceVariant,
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
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final latestAsync = ref.watch(embyLatestProvider);
    final rawItems = latestAsync.value ?? const <EmbyMediaItem>[];
    final items = filterTvLatestUpdates(rawItems, _filter);
    final showLoadingShell = latestAsync.isLoading && rawItems.isEmpty;
    final error =
        latestAsync.hasError && rawItems.isEmpty ? latestAsync.error : null;
    final viewportW = TvHomeLayout.viewportWidthOf(context);
    final sectionTitleSize = TvHomeLayout.sectionTitleSizeFor(viewportW);
    final headerGap = TvHomeLayout.sectionHeaderGapFor(viewportW);

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentW = constraints.maxWidth;
        if (contentW < 200) {
          return const SizedBox.shrink();
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    '最近更新',
                    style: HomeTypography.headlineLg(cs.onSurface).copyWith(
                      fontSize: sectionTitleSize,
                      height: 1.0,
                    ),
                    textHeightBehavior: TvHomeLayout.sectionHeaderTextBehavior,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                _TvLatestFilterTabs(
                  selected: _filter,
                  onChanged: (f) {
                    setState(() => _filter = f);
                    if (_scrollController.hasClients) {
                      _scrollController.jumpTo(0);
                    }
                  },
                ),
              ],
            ),
            SizedBox(height: headerGap),
            Expanded(
              child: LayoutBuilder(
                builder: (context, railConstraints) {
                  return _buildRail(
                    items: items,
                    showLoadingShell: showLoadingShell,
                    error: error,
                    cs: cs,
                    contentW: contentW,
                    viewportW: viewportW,
                    maxRailH: railConstraints.maxHeight,
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TvLatestFilterTabs extends StatelessWidget {
  const _TvLatestFilterTabs({
    required this.selected,
    required this.onChanged,
  });

  final HomeRecommendationFilter selected;
  final ValueChanged<HomeRecommendationFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    const filters = HomeRecommendationFilter.values;

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          for (var i = 0; i < filters.length; i++) ...[
            if (i > 0) const SizedBox(width: 16),
            _TvLatestFilterChip(
              label: homeRecommendationFilterLabel(filters[i]),
              selected: selected == filters[i],
              onActivate: () => onChanged(filters[i]),
              isFirst: i == 0,
              isLast: i == filters.length - 1,
            ),
          ],
        ],
      ),
    );
  }
}

class _TvLatestFilterChip extends StatefulWidget {
  const _TvLatestFilterChip({
    required this.label,
    required this.selected,
    required this.onActivate,
    this.isFirst = false,
    this.isLast = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onActivate;
  final bool isFirst;
  final bool isLast;

  @override
  State<_TvLatestFilterChip> createState() => _TvLatestFilterChipState();
}

class _TvLatestFilterChipState extends State<_TvLatestFilterChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final focused = _focused;
    final selected = widget.selected;

    final Color bg;
    final Color fg;
    final Border? border;

    if (focused) {
      bg = cs.primary;
      fg = cs.onPrimary;
      border = null;
    } else if (selected) {
      bg = cs.primaryContainer.withValues(alpha: isDark ? 0.34 : 0.78);
      fg = isDark ? cs.primary : cs.onPrimaryContainer;
      border = Border.all(
        color: cs.primary.withValues(alpha: isDark ? 0.48 : 0.36),
        width: 1,
      );
    } else {
      bg = cs.surfaceContainerHighest.withValues(alpha: isDark ? 0.28 : 0.45);
      fg = cs.onSurfaceVariant;
      border = Border.all(
        color: cs.outlineVariant.withValues(alpha: 0.4),
        width: 1,
      );
    }

    final style = HomeTypography.labelSm(fg).copyWith(
      fontWeight: selected || focused ? FontWeight.w700 : FontWeight.w500,
    );

    const focusPadH = 4.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.isFirst ? 0 : focusPadH,
        0,
        widget.isLast ? 0 : focusPadH,
        0,
      ),
      child: TvFocusRing(
        onActivate: widget.onActivate,
        onFocusChange: (f) => setState(() => _focused = f),
        borderRadius: 999,
        scaleFocused: false,
        child: AnimatedContainer(
          duration: AppMotion.effectiveDuration(context, AppMotion.fast),
          curve: AppMotion.standard,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: border,
          ),
          child: Text(
            widget.label,
            style: style.copyWith(height: 1.0),
            textHeightBehavior: TvHomeLayout.sectionHeaderTextBehavior,
          ),
        ),
      ),
    );
  }
}
