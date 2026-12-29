import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../models/emby/emby_media_item.dart';
import '../models/emby/emby_search_result.dart';
import '../providers/emby_provider.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../utils/media_navigation.dart';
import '../utils/user_facing_error.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_view.dart';
import '../widgets/home/home_layout.dart';
import '../widgets/home/home_typography.dart';
import '../widgets/library/library_browse_recommend_card.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/search/media_search_field.dart';
import '../widgets/tv/tv_ambient_backdrop.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_home_layout.dart';
import '../widgets/tv/tv_keyboard_handler.dart';
import '../widgets/tv/tv_text_field.dart';

/// 搜索结果分类维度。
enum SearchResultCategory { all, series, movie, episode, other }

extension SearchResultCategoryX on SearchResultCategory {
  String get label => switch (this) {
        SearchResultCategory.all => '全部',
        SearchResultCategory.series => '剧集',
        SearchResultCategory.movie => '电影',
        SearchResultCategory.episode => '单集',
        SearchResultCategory.other => '其他',
      };
}

/// 将 Emby `SearchHint` 条目归类为简洁的搜索结果分类。
SearchResultCategory searchCategoryOfItem(EmbyMediaItem item) {
  return switch (item.type) {
    'Series' || 'Season' => SearchResultCategory.series,
    'Movie' || 'BoxSet' => SearchResultCategory.movie,
    'Episode' => SearchResultCategory.episode,
    _ => SearchResultCategory.other,
  };
}

/// 过滤指定分类的搜索结果。
List<EmbySearchHint> filterSearchHintsByCategory(
  List<EmbySearchHint> hints,
  SearchResultCategory category,
) {
  if (category == SearchResultCategory.all) return hints;
  return hints
      .where((h) => searchCategoryOfItem(h.item) == category)
      .toList(growable: false);
}

/// 统计各分类命中数量（按展示顺序，仅含 > 0 的分类）。
List<({SearchResultCategory category, int count})> summarizeSearchCategories(
  List<EmbySearchHint> hints,
) {
  final counts = <SearchResultCategory, int>{};
  for (final h in hints) {
    final cat = searchCategoryOfItem(h.item);
    counts[cat] = (counts[cat] ?? 0) + 1;
  }
  return [
    (category: SearchResultCategory.all, count: hints.length),
    for (final cat in const [
      SearchResultCategory.series,
      SearchResultCategory.movie,
      SearchResultCategory.episode,
      SearchResultCategory.other,
    ])
      if ((counts[cat] ?? 0) > 0) (category: cat, count: counts[cat]!),
  ];
}

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  static const _kRecentQueriesKey = 'search.recentQueries';
  static const _maxRecentQueries = 8;

  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';
  SearchResultCategory _category = SearchResultCategory.all;
  List<String> _recentQueries = const [];
  EmbyMediaItem? _tvFocusedItem;

  @override
  void initState() {
    super.initState();
    _loadRecentQueries();
    final q = widget.initialQuery?.trim();
    if (q != null && q.isNotEmpty) {
      _controller.text = q;
      _query = q;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _loadRecentQueries() {
    try {
      final raw = ref.read(localStorageProvider).getString(_kRecentQueriesKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _recentQueries = decoded
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .take(_maxRecentQueries)
            .toList(growable: false);
      }
    } catch (_) {
      // 存储不可用或旧数据时忽略
    }
  }

  void _saveRecentQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final next = [
      trimmed,
      ..._recentQueries.where((e) => e != trimmed),
    ].take(_maxRecentQueries).toList(growable: false);
    setState(() => _recentQueries = next);
    _persistRecentQueries(next);
  }

  void _removeRecentQuery(String query) {
    final next = _recentQueries.where((e) => e != query).toList(growable: false);
    setState(() => _recentQueries = next);
    _persistRecentQueries(next);
  }

  void _clearRecentQueries() {
    setState(() => _recentQueries = const []);
    _persistRecentQueries(const []);
  }

  void _persistRecentQueries(List<String> queries) {
    try {
      ref
          .read(localStorageProvider)
          .setString(_kRecentQueriesKey, jsonEncode(queries));
    } catch (_) {
      // 忽略写失败
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      final q = value.trim();
      if (q != _query) {
        setState(() {
          _query = q;
          _category = SearchResultCategory.all;
        });
      }
    });
  }

  void _submitSearch([String? value]) {
    _debounce?.cancel();
    final q = (value ?? _controller.text).trim();
    if (q.isNotEmpty) {
      _saveRecentQuery(q);
    }
    if (q != _query || _category != SearchResultCategory.all) {
      setState(() {
        _query = q;
        _category = SearchResultCategory.all;
      });
    }
  }

  void _applyRecentQuery(String query) {
    _controller
      ..text = query
      ..selection = TextSelection.collapsed(offset: query.length);
    _submitSearch(query);
  }

  void _clearSearch() {
    _debounce?.cancel();
    _controller.clear();
    if (_query.isEmpty && _category == SearchResultCategory.all) return;
    setState(() {
      _query = '';
      _category = SearchResultCategory.all;
    });
  }

  void _openItem(EmbyMediaItem item) {
    if (_query.isNotEmpty) {
      _saveRecentQuery(_query);
    }
    openSearchMediaItem(context, item);
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(embySearchProvider(_query));
    final emby = ref.watch(embyServiceProvider);

    if (context.isTvUi) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: TvAmbientBackdrop(
                item: _tvFocusedItem,
                emby: emby,
              ),
            ),
          ),
          TvScreenShell(
            title: '搜索',
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TvSearchInputRow(
                  controller: _controller,
                  onSubmit: _submitSearch,
                ),
                const SizedBox(height: AppSpacing.lg),
                Expanded(
                  child: _buildResultsBody(context, results, emby, tv: true),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return _buildDefaultSearch(context, results, emby);
  }

  Widget _buildDefaultSearch(
    BuildContext context,
    AsyncValue<List<EmbySearchHint>> results,
    EmbyService emby,
  ) {
    final cs = Theme.of(context).colorScheme;
    final isDesktop = context.isDesktopUi;
    final hPad = isDesktop ? HomeLayout.horizontalMargin : kMobileHorizontalPadding;

    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isDesktop ? HomeLayout.pcContentMaxWidth : double.infinity,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    hPad - 8,
                    isDesktop ? AppSpacing.lg : AppSpacing.sm,
                    hPad,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回',
                        onPressed: () {
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go('/home');
                          }
                        },
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: MediaSearchField(
                          controller: _controller,
                          autofocus: _query.isEmpty,
                          hintText: '搜索电影、剧集',
                          onChanged: _onSearchChanged,
                          onSubmitted: _submitSearch,
                          onClear: _clearSearch,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.3),
                ),
                Expanded(
                  child: _buildResultsBody(context, results, emby, tv: false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResultsBody(
    BuildContext context,
    AsyncValue<List<EmbySearchHint>> results,
    EmbyService emby, {
    required bool tv,
  }) {
    if (_query.isEmpty) {
      return _buildIdleStage(context, emby, tv: tv);
    }

    return results.when(
      data: (hints) {
        if (hints.isEmpty) {
          return EmptyStateView(
            icon: Icons.search_off_rounded,
            title: '未找到「$_query」',
            subtitle: '换个关键词试试',
            actionLabel: '清空搜索',
            autofocusAction: tv,
            onAction: _clearSearch,
          );
        }

        final categories = summarizeSearchCategories(hints);
        final effectiveCategory = categories.any((c) => c.category == _category)
            ? _category
            : SearchResultCategory.all;
        final filtered = filterSearchHintsByCategory(hints, effectiveCategory);
        final showTabs = categories.length > 2;

        if (tv) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showTabs) ...[
                _SearchCategoryBar(
                  categories: categories,
                  selected: effectiveCategory,
                  tv: true,
                  onSelected: (cat) => setState(() => _category = cat),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (context, i) {
                    final m = filtered[i].item;
                    final url = emby.posterUrlForItem(
                      m,
                      maxHeight: AppConfig.posterMaxHeight,
                    );
                    return _TvSearchResultTile(
                      item: m,
                      imageUrl: url,
                      httpHeaders: emby.imageAuthHeaders,
                      traversalOrder: 10 + i,
                      onFocused: () {
                        if (_tvFocusedItem?.id != m.id) {
                          setState(() => _tvFocusedItem = m);
                        }
                      },
                      onActivate: () => _openItem(m),
                    );
                  },
                ),
              ),
            ],
          );
        }

        final isDesktop = context.isDesktopUi;
        final hPad =
            isDesktop ? HomeLayout.horizontalMargin : kMobileHorizontalPadding;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, AppSpacing.md, hPad, AppSpacing.sm),
              child: showTabs
                  ? _SearchCategoryBar(
                      categories: categories,
                      selected: effectiveCategory,
                      tv: false,
                      onSelected: (cat) => setState(() => _category = cat),
                    )
                  : Text(
                      '共 ${hints.length} 条结果',
                      style: HomeTypography.cjkLabel(
                        fontSize: 13,
                        height: 18 / 13,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final useTwoColumns =
                      isDesktop && constraints.maxWidth >= 780;
                  if (useTwoColumns) {
                    return _DesktopSearchResultGrid(
                      hints: filtered,
                      emby: emby,
                      horizontalPadding: hPad,
                      onTapItem: _openItem,
                    );
                  }
                  return ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      hPad,
                      AppSpacing.xs,
                      hPad,
                      AppSpacing.xxl,
                    ),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (context, i) {
                      final m = filtered[i].item;
                      return _SearchResultCard(
                        item: m,
                        emby: emby,
                        onTap: () => _openItem(m),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
      loading: () => const LoadingIndicator.list(),
      error: (e, _) {
        if (tv) {
          final cs = Theme.of(context).colorScheme;
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 48, color: cs.error),
                const SizedBox(height: AppSpacing.md),
                Text(
                  userFacingMessage(e),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: AppSpacing.lg),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(10),
                  child: TvFocusActionButton(
                    label: '重试',
                    icon: Icons.refresh_rounded,
                    autofocus: true,
                    onActivate: () => ref.invalidate(embySearchProvider(_query)),
                  ),
                ),
              ],
            ),
          );
        }
        return ErrorView(
          error: e,
          onRetry: () => ref.invalidate(embySearchProvider(_query)),
        );
      },
    );
  }

  Widget _buildIdleStage(
    BuildContext context,
    EmbyService emby, {
    required bool tv,
  }) {
    final cs = Theme.of(context).colorScheme;
    final latestItems = ref.watch(embyLatestProvider).value ?? const <EmbyMediaItem>[];
    final latestPicks = latestItems
        .where((m) => m.type == 'Series' || m.type == 'Movie')
        .take(tv ? 6 : (context.isDesktopUi ? 10 : 6))
        .toList(growable: false);

    if (_recentQueries.isEmpty && (tv || latestPicks.isEmpty)) {
      return const EmptyStateView(
        icon: Icons.search_rounded,
        title: '搜索片库',
        subtitle: '输入电影或剧集名称',
      );
    }

    if (tv) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_recentQueries.isNotEmpty) ...[
              Text(
                '最近搜索',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (var i = 0; i < _recentQueries.length; i++)
                    FocusTraversalOrder(
                      order: NumericFocusOrder(10.0 + i),
                      child: TvFocusRing(
                        borderRadius: AppRadius.pill,
                        scaleFocused: false,
                        borderWidth: 2,
                        onActivate: () => _applyRecentQuery(_recentQueries[i]),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: AppRadius.pillR,
                          ),
                          child: Text(
                            _recentQueries[i],
                            style: HomeTypography.cjkLabel(
                              fontSize: 15,
                              height: 20 / 15,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    final isDesktop = context.isDesktopUi;
    final hPad =
        isDesktop ? HomeLayout.horizontalMargin : kMobileHorizontalPadding;
    final cols = isDesktop ? HomeLayout.pcRecommendColumns : 3;
    final gap = isDesktop ? 16.0 : 12.0;

    return ListView(
      padding: EdgeInsets.fromLTRB(hPad, AppSpacing.lg, hPad, AppSpacing.xxl),
      children: [
        if (_recentQueries.isNotEmpty) ...[
          Row(
            children: [
              Text(
                '最近搜索',
                style: HomeTypography.cjkLabel(
                  fontSize: 14,
                  height: 20 / 14,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: _clearRecentQueries,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 34),
                  visualDensity: VisualDensity.compact,
                  foregroundColor: cs.onSurfaceVariant,
                ),
                child: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final q in _recentQueries)
                _RecentQueryChip(
                  query: q,
                  onTap: () => _applyRecentQuery(q),
                  onDelete: () => _removeRecentQuery(q),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        if (latestPicks.isNotEmpty) ...[
          Text(
            '最近入库',
            style: HomeTypography.cjkLabel(
              fontSize: 14,
              height: 20 / 14,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final tileW =
                  (constraints.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: isDesktop ? 22 : 16,
                children: [
                  for (final item in latestPicks)
                    SizedBox(
                      width: tileW,
                      child: LibraryBrowseRecommendCard(
                        item: item,
                        usePcRecommendStyle: isDesktop,
                        onBrowseIntoFolder: null,
                        emby: emby,
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _RecentQueryChip extends StatelessWidget {
  const _RecentQueryChip({
    required this.query,
    required this.onTap,
    required this.onDelete,
  });

  final String query;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: AppRadius.pillR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.pillR,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history_rounded,
                  size: 15, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  query,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HomeTypography.cjkLabel(
                    fontSize: 13,
                    height: 18 / 13,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              InkWell(
                onTap: onDelete,
                borderRadius: AppRadius.pillR,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: cs.onSurfaceVariant,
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

class _SearchCategoryBar extends StatelessWidget {
  const _SearchCategoryBar({
    required this.categories,
    required this.selected,
    required this.tv,
    required this.onSelected,
  });

  final List<({SearchResultCategory category, int count})> categories;
  final SearchResultCategory selected;
  final bool tv;
  final ValueChanged<SearchResultCategory> onSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final height = tv ? AppSpacing.minTouchTarget : 38.0;

    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: categories.length,
        separatorBuilder: (_, __) => SizedBox(width: tv ? 10 : 6),
        itemBuilder: (context, index) {
          final entry = categories[index];
          final isSelected = entry.category == selected;
          final bg = isSelected
              ? cs.primaryContainer.withValues(alpha: isDark ? 0.48 : 0.88)
              : cs.surfaceContainerLow;
          final fg = isSelected
              ? (isDark ? cs.primary : cs.onPrimaryContainer)
              : cs.onSurfaceVariant;
          final label = '${entry.category.label} ${entry.count}';

          final pill = Material(
            color: bg,
            borderRadius: AppRadius.pillR,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onSelected(entry.category),
              borderRadius: AppRadius.pillR,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tv ? 16 : 13,
                  vertical: tv ? 9 : 7,
                ),
                child: Text(
                  label,
                  style: HomeTypography.cjkLabel(
                    fontSize: tv ? 15 : 13,
                    height: tv ? 20 / 15 : 18 / 13,
                    fontWeight:
                        isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          );

          if (tv) {
            return Center(
              child: TvFocusRing(
                borderRadius: AppRadius.pill,
                scaleFocused: false,
                borderWidth: 2,
                onActivate: () => onSelected(entry.category),
                child: pill,
              ),
            );
          }
          return Center(child: pill);
        },
      ),
    );
  }
}

class _DesktopSearchResultGrid extends StatelessWidget {
  const _DesktopSearchResultGrid({
    required this.hints,
    required this.emby,
    required this.horizontalPadding,
    required this.onTapItem,
  });

  final List<EmbySearchHint> hints;
  final EmbyService emby;
  final double horizontalPadding;
  final ValueChanged<EmbyMediaItem> onTapItem;

  @override
  Widget build(BuildContext context) {
    const gap = 14.0;
    final rowCount = (hints.length / 2).ceil();
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        AppSpacing.xs,
        horizontalPadding,
        AppSpacing.xxl,
      ),
      itemCount: rowCount,
      separatorBuilder: (_, __) => const SizedBox(height: gap),
      itemBuilder: (context, row) {
        final left = hints[row * 2].item;
        final rightIndex = row * 2 + 1;
        final right = rightIndex < hints.length ? hints[rightIndex].item : null;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _SearchResultCard(
                item: left,
                emby: emby,
                desktop: true,
                onTap: () => onTapItem(left),
              ),
            ),
            const SizedBox(width: gap),
            Expanded(
              child: right != null
                  ? _SearchResultCard(
                      item: right,
                      emby: emby,
                      desktop: true,
                      onTap: () => onTapItem(right),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        );
      },
    );
  }
}

class _SearchResultCard extends StatefulWidget {
  const _SearchResultCard({
    required this.item,
    required this.emby,
    required this.onTap,
    this.desktop = false,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final VoidCallback onTap;
  final bool desktop;

  @override
  State<_SearchResultCard> createState() => _SearchResultCardState();
}

class _SearchResultCardState extends State<_SearchResultCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    final posterW = widget.desktop ? 64.0 : 56.0;
    final posterH = widget.desktop ? 96.0 : 84.0;
    final url =
        widget.emby.posterUrlForItem(item, maxHeight: AppConfig.posterMaxHeight);
    final thumbCacheH =
        (posterH * MediaQuery.devicePixelRatioOf(context)).round().clamp(84, 320);

    final title = item.mediaCardSeriesSeasonLine;
    final episodeLine = item.mediaCardEpisodeLine;
    final secondary = item.mediaListSecondaryLine();
    final typeLabel = searchCategoryOfItem(item).label;
    final rating = item.mediaCardRatingText;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: _hovered
            ? cs.surfaceContainerHigh
            : cs.surfaceContainerLow,
        borderRadius: AppRadius.mdR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: AppRadius.mdR,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.smR,
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: AppRadius.smR,
                    child: SizedBox(
                      width: posterW,
                      height: posterH,
                      child: url != null && url.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: url,
                              httpHeaders: widget.emby.imageAuthHeaders,
                              memCacheHeight: thumbCacheH,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => _posterFallback(cs),
                            )
                          : _posterFallback(cs),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: episodeLine != null ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTypography.cjkLabel(
                          fontSize: widget.desktop ? 15 : 15,
                          height: 21 / 15,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      if (episodeLine != null && episodeLine.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          episodeLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HomeTypography.cjkLabel(
                            fontSize: 13,
                            height: 18 / 13,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: AppRadius.xsR,
                            ),
                            child: Text(
                              typeLabel,
                              style: HomeTypography.cjkLabel(
                                fontSize: 11,
                                height: 15 / 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (rating != null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.star_rounded,
                                    size: 14, color: cs.primary),
                                const SizedBox(width: 2),
                                Text(
                                  rating,
                                  style: HomeTypography.cjkLabel(
                                    fontSize: 12,
                                    height: 16 / 12,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurfaceVariant,
                                  ).copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          if (secondary.trim().isNotEmpty)
                            Text(
                              secondary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HomeTypography.cjkLabel(
                                fontSize: 12,
                                height: 16 / 12,
                                fontWeight: FontWeight.w400,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _posterFallback(ColorScheme cs) {
    return ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Icon(Icons.movie_outlined, color: cs.onSurfaceVariant, size: 22),
    );
  }
}

class _TvSearchInputRow extends StatelessWidget {
  const _TvSearchInputRow({
    required this.controller,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final void Function([String? value]) onSubmit;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TvTextField(
            controller: controller,
            autofocus: true,
            traversalOrder: 1,
            labelText: '关键词',
            hintText: '搜索电影、剧集…',
            textInputAction: TextInputAction.search,
            onSubmitted: onSubmit,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        FocusTraversalOrder(
          order: const NumericFocusOrder(2),
          child: TvFocusIconButton(
            icon: Icons.search_rounded,
            size: 48,
            iconSize: 24,
            onActivate: () => onSubmit(controller.text),
          ),
        ),
      ],
    );
  }
}

class _TvSearchResultTile extends StatefulWidget {
  const _TvSearchResultTile({
    required this.item,
    this.imageUrl,
    this.httpHeaders,
    required this.onActivate,
    this.onFocused,
    this.traversalOrder,
  });

  final EmbyMediaItem item;
  final String? imageUrl;
  final Map<String, String>? httpHeaders;
  final VoidCallback onActivate;
  final VoidCallback? onFocused;
  final int? traversalOrder;

  @override
  State<_TvSearchResultTile> createState() => _TvSearchResultTileState();
}

class _TvSearchResultTileState extends State<_TvSearchResultTile> {
  void _onFocusChange(bool focused) {
    if (!focused) return;
    widget.onFocused?.call();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.35,
        duration: AppMotion.base,
        curve: AppMotion.decelerate,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    final title = item.mediaCardSeriesSeasonLine;
    final episodeLine = item.mediaCardEpisodeLine;
    final hasBlock2 = episodeLine != null && episodeLine.trim().isNotEmpty;
    final secondary = item.mediaListSecondaryLine();
    final typeLabel = searchCategoryOfItem(item).label;

    Widget tile = TvFocusRing(
      onActivate: widget.onActivate,
      onFocusChange: _onFocusChange,
      borderRadius: TvHomeLayout.cardRadius,
      scaleFocused: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh.withValues(alpha: 0.84),
          borderRadius: BorderRadius.circular(TvHomeLayout.cardRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: AppRadius.smR,
                child: SizedBox(
                  width: 64,
                  height: 96,
                  child: widget.imageUrl != null && widget.imageUrl!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: widget.imageUrl!,
                          httpHeaders: widget.httpHeaders,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => ColoredBox(
                            color: cs.surfaceContainerHighest,
                            child: Icon(Icons.movie_outlined,
                                color: cs.onSurfaceVariant),
                          ),
                        )
                      : ColoredBox(
                          color: cs.surfaceContainerHighest,
                          child: Icon(Icons.movie_outlined,
                              color: cs.onSurfaceVariant),
                        ),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: hasBlock2 ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: HomeTypography.cjkLabel(
                        fontSize: 18,
                        height: 24 / 18,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if (hasBlock2) ...[
                      const SizedBox(height: 2),
                      Text(
                        episodeLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTypography.cjkLabel(
                          fontSize: 16,
                          height: 22 / 16,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface.withValues(alpha: 0.88),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      [
                        typeLabel,
                        if (secondary.trim().isNotEmpty)
                          secondary,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HomeTypography.cjkLabel(
                        fontSize: 14,
                        height: 20 / 14,
                        fontWeight: FontWeight.w400,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );

    if (widget.traversalOrder != null) {
      tile = FocusTraversalOrder(
        order: NumericFocusOrder(widget.traversalOrder!.toDouble()),
        child: tile,
      );
    }
    return tile;
  }
}
