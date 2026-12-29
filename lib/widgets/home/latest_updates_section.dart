import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import '../../models/emby/emby_media_item.dart';
import '../../providers/emby_provider.dart';
import '../../providers/home_recommendation_provider.dart';
import '../../providers/settings_provider.dart';
import '../../utils/user_facing_error.dart';
import '../empty_state_view.dart';
import '../error_view.dart';
import '../library/library_browse_recommend_card.dart';
import '../media_grid.dart';
import 'home_layout.dart';
import 'home_section_header.dart';
import 'home_typography.dart';

/// 首页「最近更新」：新入库的剧集 / 电影，支持 全部 / 剧集 / 电影 轻量筛选。
class LatestUpdatesSection extends ConsumerStatefulWidget {
  const LatestUpdatesSection({
    super.key,
    this.columns = 3,
    this.pcStyle = false,
    this.horizontalPadding = HomeLayout.horizontalMargin,
    this.paddingTop = HomeLayout.sectionGap,
  });

  final int columns;
  final bool pcStyle;
  final double horizontalPadding;
  final double paddingTop;

  @override
  ConsumerState<LatestUpdatesSection> createState() =>
      _LatestUpdatesSectionState();
}

class _LatestUpdatesSectionState extends ConsumerState<LatestUpdatesSection> {
  static const _mobileGap = 12.0;
  static const _pcGap = 16.0;
  static const _maxItems = 15;

  HomeRecommendationFilter _filter = HomeRecommendationFilter.all;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final latest = ref.watch(embyLatestProvider);
    final emby = ref.watch(embyServiceProvider);
    final items = _takeLatest(latest.value ?? const <EmbyMediaItem>[]);
    final gap = widget.pcStyle ? _pcGap : _mobileGap;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.horizontalPadding,
        widget.paddingTop,
        widget.horizontalPadding,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HomeSectionHeader(
            title: '最近更新',
            titleStyle: widget.pcStyle
                ? HomeTypography.headlineLg(cs.onSurface).copyWith(
                    fontSize: HomeLayout.pcSectionTitleFontSize,
                    height: HomeLayout.pcSectionTitleLineHeight,
                    fontWeight: FontWeight.w700,
                  )
                : null,
            trailing: _LatestFilterPills(
              selected: _filter,
              onChanged: (f) => setState(() => _filter = f),
            ),
          ),
          const SizedBox(height: HomeLayout.sectionHeaderGap),
          if (latest.hasError && latest.value == null)
            ErrorView.forHomeSection(
              error: latest.error!,
              section: HomeLoadSection.latest,
              onRetry: () => ref.invalidate(embyLatestProvider),
              onOpenSettings: () => context.push('/settings/servers'),
              compact: true,
            )
          else if (latest.isLoading && latest.value == null)
            MediaGridSkeleton(
              placeholderCount: widget.pcStyle ? 10 : 6,
              homeRecommendStyle: true,
              pcRecommendStyle: false,
              crossAxisCount: widget.columns,
              horizontalPadding: 0,
              spacing: gap,
              paddingTop: 0,
            )
          else if (items.isEmpty)
            EmptyStateView(
              compact: true,
              centered: false,
              icon: Icons.new_releases_outlined,
              title: _filter == HomeRecommendationFilter.all
                  ? '暂无最近更新'
                  : '该分类暂无更新',
              subtitle: _filter == HomeRecommendationFilter.all
                  ? '新入库的影片和剧集会显示在这里'
                  : '切换筛选或下拉刷新查看全部',
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final width =
                    (constraints.maxWidth - gap * (widget.columns - 1)) /
                        widget.columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: widget.pcStyle ? 22 : 18,
                  children: [
                    for (final item in items)
                      SizedBox(
                        width: width,
                        child: LibraryBrowseRecommendCard(
                          item: item,
                          usePcRecommendStyle: widget.pcStyle,
                          onBrowseIntoFolder: null,
                          emby: emby,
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

  List<EmbyMediaItem> _takeLatest(List<EmbyMediaItem> items) {
    final seen = <String>{};
    final deduped = <EmbyMediaItem>[];
    for (final item in items) {
      if (item.type != 'Series' &&
          item.type != 'Movie' &&
          item.type != 'Video') {
        continue;
      }
      if (!seen.add(item.id)) continue;
      deduped.add(item);
    }
    final filtered = filterHomeRecommendations(deduped, _filter);
    final cap = widget.pcStyle ? _maxItems : 12;
    if (filtered.length <= cap) return filtered;
    return filtered.sublist(0, cap);
  }
}

class _LatestFilterPills extends StatelessWidget {
  const _LatestFilterPills({
    required this.selected,
    required this.onChanged,
  });

  final HomeRecommendationFilter selected;
  final ValueChanged<HomeRecommendationFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    const filters = HomeRecommendationFilter.values;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < filters.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          _FilterPill(
            label: homeRecommendationFilterLabel(filters[i]),
            selected: selected == filters[i],
            isDark: isDark,
            onTap: () => onChanged(filters[i]),
          ),
        ],
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = selected
        ? cs.primaryContainer.withValues(alpha: isDark ? 0.45 : 0.85)
        : Colors.transparent;
    final fg = selected
        ? (isDark ? cs.primary : cs.onPrimaryContainer)
        : cs.onSurfaceVariant;

    return Material(
      color: Colors.transparent,
      borderRadius: AppRadius.pillR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.pillR,
        child: AnimatedContainer(
          duration: AppMotion.effectiveDuration(context, AppMotion.fast),
          curve: AppMotion.standard,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: AppRadius.pillR,
          ),
          child: Text(
            label,
            style: HomeTypography.cjkLabel(
              fontSize: 12,
              height: 16 / 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
