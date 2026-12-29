import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/platform_layout.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import '../../models/emby/emby_library.dart';
import '../../models/emby/emby_media_item.dart';
import '../../providers/emby_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/tv/tv_focus_ring.dart';
import '../home/home_layout.dart';
import '../home/home_typography.dart';
import '../search/media_search_field.dart';
import 'paginated_media_browse.dart';

/// 影视页的内容类型。
enum MediaBrowseKind { series, movie }

extension MediaBrowseKindX on MediaBrowseKind {
  String get label => this == MediaBrowseKind.series ? '剧集' : '电影';
  String get itemTypes => this == MediaBrowseKind.series ? 'Series' : 'Movie';
  String get collectionType =>
      this == MediaBrowseKind.series ? 'tvshows' : 'movies';
}

/// 影视页排序方式。
enum MediaBrowseSort { recent, name, rating, added }

extension MediaBrowseSortX on MediaBrowseSort {
  /// 菜单里的标签自带方向：只写「最近更新 / 添加时间」时用户分不清两者差别。
  String get label {
    switch (this) {
      case MediaBrowseSort.recent:
        return '最近更新';
      case MediaBrowseSort.name:
        return '名称 A→Z';
      case MediaBrowseSort.rating:
        return '评分 高→低';
      case MediaBrowseSort.added:
        return '入库时间 新→旧';
    }
  }

  String get sortBy {
    switch (this) {
      case MediaBrowseSort.recent:
        return 'DateLastContentAdded';
      case MediaBrowseSort.name:
        return 'SortName';
      case MediaBrowseSort.rating:
        return 'CommunityRating';
      case MediaBrowseSort.added:
        return 'DateCreated';
    }
  }

  String get sortOrder =>
      this == MediaBrowseSort.name ? 'Ascending' : 'Descending';
}

/// 影视页筛选类型维度：全部 / 剧集 / 电影 / 系列合集（BoxSet）。
enum MediaTypeFilter { all, series, movie, boxSet }

extension MediaTypeFilterX on MediaTypeFilter {
  String get label => switch (this) {
        MediaTypeFilter.all => '全部',
        MediaTypeFilter.series => '剧集',
        MediaTypeFilter.movie => '电影',
        MediaTypeFilter.boxSet => '合集',
      };

  String get itemTypes => switch (this) {
        MediaTypeFilter.all => 'Series,Movie',
        MediaTypeFilter.series => 'Series',
        MediaTypeFilter.movie => 'Movie',
        MediaTypeFilter.boxSet => 'BoxSet',
      };

  /// mixed / 未标注类型的库在对应类型下可见，保证单库部署也能用。
  bool matches(String? collectionType) {
    final type = (collectionType ?? '').trim().toLowerCase();
    if (this == MediaTypeFilter.boxSet) {
      return type == 'boxsets';
    }
    if (type.isEmpty || type == 'mixed') return true;
    return switch (this) {
      MediaTypeFilter.all => type == 'tvshows' || type == 'movies',
      MediaTypeFilter.series => type == 'tvshows',
      MediaTypeFilter.movie => type == 'movies',
      MediaTypeFilter.boxSet => type == 'boxsets',
    };
  }
}

List<EmbyLibrary> _mediaLibrariesForType(
  List<EmbyLibrary> libraries,
  MediaTypeFilter type,
) {
  return libraries
      .where((lib) => type.matches(lib.collectionType))
      .toList(growable: false);
}

typedef _DesktopFilterValue = ({MediaTypeFilter? type, MediaBrowseSort? sort});

/// 「影视」页：标题 + 计数 + 类型切换 + 分类筛选 + 排序 + 分页卡片网格。
///
/// 三端共用：手机底部 tab、桌面/电视侧栏入口。分类 chips 由 Emby 媒体库
/// （即二级分类目录）自动生成，不硬编码；「全部」走不带 ParentId 的跨库查询。
///
/// 布局约定：页头与网格共用同一个水平内边距与内容列宽（桌面 1200 居中），
/// 否则宽屏上控件条会贴在左边而海报居中。
class MediaBrowseView extends ConsumerStatefulWidget {
  const MediaBrowseView({
    super.key,
    this.initialKind = MediaBrowseKind.series,
    this.tv = false,
    this.showSearch = true,
    this.padding,
    this.searchOpenNotifier,
    this.allTypes = false,
    this.refreshToken = 0,
    this.onItemFocused,
  });

  final MediaBrowseKind initialKind;
  final bool tv;
  final bool showSearch;
  final EdgeInsetsGeometry? padding;

  /// 手机端由 Shell 顶栏统一控制搜索开合；桌面 / TV 为空，使用页内按钮。
  final ValueNotifier<bool>? searchOpenNotifier;

  /// 手机影视页不再区分剧集/电影，直接按媒体库分类筛选；桌面 / TV 保持原行为。
  final bool allTypes;

  /// 递增时强制内嵌 [PaginatedMediaBrowse] 重拉第一页。
  final int refreshToken;

  /// TV 浏览网格焦点变更回调（用于驱动动态剧照氛围背景）。
  final ValueChanged<EmbyMediaItem>? onItemFocused;

  @override
  ConsumerState<MediaBrowseView> createState() => _MediaBrowseViewState();
}

class _MediaBrowseViewState extends ConsumerState<MediaBrowseView> {
  static const _kKindKey = 'browse.kind';
  static const _kSortKey = 'browse.sort';
  static const _kTypeFilterKey = 'browse.typeFilter';
  static const _kCategorySeriesKey = 'browse.category.series';
  static const _kCategoryMovieKey = 'browse.category.movie';
  static const _kCategoryAllKey = 'browse.category.all';
  static const _searchDebounce = Duration(milliseconds: 300);

  final _browseKey = GlobalKey<PaginatedMediaBrowseState>();
  final _searchController = TextEditingController();
  final _kindNodes = {
    for (final kind in MediaBrowseKind.values) kind: FocusNode(),
  };
  final _tvSortAnchorKey = GlobalKey();

  late MediaBrowseKind _kind;
  MediaBrowseSort _sort = MediaBrowseSort.recent;
  MediaTypeFilter _typeFilter = MediaTypeFilter.all;
  bool _favoritesOnly = false;
  String? _categoryId;
  bool _searching = false;
  String _searchTerm = '';
  Timer? _debounce;
  MediaBrowseCounts _counts = (visible: 0, total: 0);

  /// 用户在页头动过手之后，不再把焦点自动交给第一张海报（TV）。
  bool _userTouchedHeader = false;

  String get _categoryKey => _allTypes
      ? _kCategoryAllKey
      : (_kind == MediaBrowseKind.series
          ? _kCategorySeriesKey
          : _kCategoryMovieKey);

  /// 手机影视页：不再按剧集/电影分叉，分类来自全部媒体库。
  bool get _allTypes => widget.allTypes && !widget.tv;

  String? get _includeItemTypes =>
      _allTypes ? _typeFilter.itemTypes : _kind.itemTypes;

  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind;
    _searching = widget.searchOpenNotifier?.value ?? false;
    widget.searchOpenNotifier?.addListener(_onExternalSearchChanged);
    _restorePreferences();
  }

  @override
  void didUpdateWidget(covariant MediaBrowseView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchOpenNotifier != widget.searchOpenNotifier) {
      oldWidget.searchOpenNotifier?.removeListener(_onExternalSearchChanged);
      widget.searchOpenNotifier?.addListener(_onExternalSearchChanged);
      _searching = widget.searchOpenNotifier?.value ?? false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.searchOpenNotifier?.removeListener(_onExternalSearchChanged);
    _searchController.dispose();
    for (final node in _kindNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _onExternalSearchChanged() {
    if (!mounted) return;
    final open = widget.searchOpenNotifier?.value ?? false;
    if (open == _searching) return;
    setState(() {
      _searching = open;
      _userTouchedHeader = true;
      if (!open) {
        _searchTerm = '';
        _searchController.clear();
        _debounce?.cancel();
      }
    });
  }

  void _restorePreferences() {
    try {
      final ls = ref.read(localStorageProvider);
      final kind = ls.getString(_kKindKey);
      if (kind == 'movie') {
        _kind = MediaBrowseKind.movie;
      } else if (kind == 'series') {
        _kind = MediaBrowseKind.series;
      }
      final sort = ls.getString(_kSortKey);
      _sort = MediaBrowseSort.values.firstWhere(
        (s) => s.name == sort,
        orElse: () => MediaBrowseSort.recent,
      );
      if (_allTypes) {
        final rawType = ls.getString(_kTypeFilterKey);
        _typeFilter = switch (rawType) {
          'series' => MediaTypeFilter.series,
          'movie' => MediaTypeFilter.movie,
          'boxSet' => MediaTypeFilter.boxSet,
          _ => MediaTypeFilter.all,
        };
      }
      _categoryId = ls.getString(_categoryKey);
    } catch (_) {
      // 存储不可用时使用默认值
    }
  }

  void _persist(String key, String? value) {
    try {
      ref.read(localStorageProvider).setString(key, value);
    } catch (_) {
      // 忽略写失败
    }
  }

  void _onKindChanged(MediaBrowseKind kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _userTouchedHeader = true;
      // 电影/剧集分类不通用，切换时回落到「全部」
      _categoryId = null;
    });
    _persist(_kKindKey, kind.name);
    _restoreCategoryFromStorage(kind);
    if (widget.tv) {
      // 焦点留在刚按下的 chip 上，而不是被网格重新抢走。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _kindNodes[kind]?.requestFocus();
      });
    }
  }

  void _restoreCategoryFromStorage(MediaBrowseKind kind) {
    try {
      final ls = ref.read(localStorageProvider);
      final key = kind == MediaBrowseKind.series
          ? _kCategorySeriesKey
          : _kCategoryMovieKey;
      final saved = ls.getString(key);
      if (saved != null && mounted) {
        setState(() => _categoryId = saved);
      }
    } catch (_) {
      // 忽略
    }
  }

  void _onCategorySelected(String? categoryId) {
    setState(() {
      _categoryId = categoryId;
      _userTouchedHeader = true;
    });
    _persist(_categoryKey, categoryId);
  }

  void _onSortSelected(MediaBrowseSort sort) {
    if (sort == _sort) return;
    setState(() {
      _sort = sort;
      _userTouchedHeader = true;
    });
    _persist(_kSortKey, sort.name);
  }

  void _onTypeSelected(MediaTypeFilter type) {
    if (type == _typeFilter) return;
    setState(() {
      _typeFilter = type;
      _categoryId = null;
      _userTouchedHeader = true;
    });
    _persist(_kTypeFilterKey, type.name);
    _persist(_categoryKey, null);
  }

  /// 手机端筛选抽屉：类型 / 分类 / 排序一次改完，主页面只留分类 chips。
  Future<void> _openFilterSheet(List<EmbyLibrary> libraries) async {
    final result = await showModalBottomSheet<_BrowseFilterResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      builder: (context) => _BrowseFilterSheet(
        typeFilter: _typeFilter,
        sort: _sort,
        selectedCategoryId: _categoryId,
        libraries: libraries,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _typeFilter = result.typeFilter;
      _sort = result.sort;
      _categoryId = result.categoryId;
      _userTouchedHeader = true;
    });
    _persist(_kTypeFilterKey, result.typeFilter.name);
    _persist(_kSortKey, result.sort.name);
    _persist(_categoryKey, result.categoryId);
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(_searchDebounce, () => _applySearch(value));
  }

  void _applySearch(String value) {
    final term = value.trim();
    if (term == _searchTerm) return;
    setState(() => _searchTerm = term);
  }

  void _toggleSearch() {
    final notifier = widget.searchOpenNotifier;
    if (notifier != null) {
      notifier.value = !notifier.value;
      return;
    }
    setState(() {
      _searching = !_searching;
      _userTouchedHeader = true;
      if (!_searching) {
        _searchTerm = '';
        _searchController.clear();
        _debounce?.cancel();
      }
    });
  }

  void _resetFilters() {
    setState(() {
      _typeFilter = MediaTypeFilter.all;
      _sort = MediaBrowseSort.recent;
      _favoritesOnly = false;
      _categoryId = null;
      _userTouchedHeader = true;
    });
    _persist(_kTypeFilterKey, MediaTypeFilter.all.name);
    _persist(_kSortKey, MediaBrowseSort.recent.name);
    _persist(_categoryKey, null);
  }

  bool get _hasActiveSecondaryFilter =>
      _favoritesOnly ||
      (_allTypes && _typeFilter != MediaTypeFilter.all) ||
      _sort != MediaBrowseSort.recent;

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    if (_searchTerm.isEmpty) {
      _toggleSearch();
      return;
    }
    setState(() => _searchTerm = '');
  }

  List<EmbyLibrary> _visibleLibraries(List<EmbyLibrary> libraries) {
    if (_allTypes) {
      return _mediaLibrariesForType(libraries, _typeFilter);
    }
    return libraries.where((lib) {
      final type = (lib.collectionType ?? '').trim().toLowerCase();
      // mixed 库在两种类型下都可见，保证单库部署也能用
      return type.isEmpty ||
          type == 'mixed' ||
          type == _kind.collectionType;
    }).toList(growable: false);
  }

  /// 页头与网格共用的水平内边距。
  ///
  /// TV 由 `tv_home_shell` 提供 48dp 安全区，这里不再叠加；
  /// 桌面沿用首页的 20，避免页头与海报各算一套。
  double _horizontalInset(BuildContext context) {
    if (widget.tv) return 0;
    if (context.isDesktopUi) return HomeLayout.horizontalMargin;
    return horizontalPaddingOf(context);
  }

  @override
  Widget build(BuildContext context) {
    final librariesAsync = ref.watch(embyLibrariesProvider);
    final libraries = librariesAsync.value ?? const <EmbyLibrary>[];
    final visible = _visibleLibraries(libraries);

    // 保存的分类不在当前类型下时回落到「全部」
    final effectiveCategory =
        _categoryId != null && visible.any((lib) => lib.id == _categoryId)
            ? _categoryId
            : null;
    final isPhone = context.isPhoneUi && !widget.tv;

    return Padding(
      padding: widget.padding ?? EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, visible, effectiveCategory, libraries),
          Expanded(
            child: PaginatedMediaBrowse(
              key: _browseKey,
              parentId: effectiveCategory,
              includeItemTypes: _includeItemTypes,
              searchTerm: _searchTerm.isEmpty ? null : _searchTerm,
              sortBy: _sort.sortBy,
              sortOrder: _sort.sortOrder,
              filters: _favoritesOnly ? 'IsFavorite' : null,
              crossAxisCount: isPhone ? 3 : null,
              gridSpacing: isPhone ? 10 : null,
              paddingTop: isPhone ? 8 : null,
              onCountsChanged: (counts) {
                if (counts == _counts || !mounted) return;
                setState(() => _counts = counts);
              },
              onClearSearch: _clearSearch,
              onItemFocused: widget.onItemFocused,
              tv: widget.tv,
              horizontalPadding: _horizontalInset(context),
              tvAutofocusFirst: !_userTouchedHeader,
              refreshToken: widget.refreshToken,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    List<EmbyLibrary> visible,
    String? effectiveCategory,
    List<EmbyLibrary> allLibraries,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tv = widget.tv;
    final inset = _horizontalInset(context);
    final isPhone = context.isPhoneUi && !tv;
    final showTitle = !context.isPhoneUi;
    // 指针设备（桌面）鼠标命中更紧凑；触控与遥控守住 48dp。
    final controlHeight = tv
        ? AppSpacing.minTouchTarget
        : (context.isDesktopUi ? 36.0 : AppSpacing.minTouchTarget);
    // 分段控件轨道留 2px 内缩。
    final switchHeight = controlHeight + AppSpacing.xs;

    final countLine = _CountLine(
      counts: _counts,
      style: HomeTypography.cjkLabel(
        fontSize: tv ? 14 : 13,
        height: tv ? 20 / 14 : 18 / 13,
        fontWeight: FontWeight.w500,
        color: cs.onSurfaceVariant,
      ),
    );

    final searchField = _searching && !tv
        ? Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _toggleSearch,
              },
              child: MediaSearchField(
                controller: _searchController,
                autofocus: true,
                hintText: '搜索片名',
                onChanged: _onSearchChanged,
                onSubmitted: _applySearch,
                onClear: _clearSearch,
              ),
            ),
          )
        : null;

    final mobileFilterSummary = isPhone && _hasActiveSecondaryFilter
        ? _ActiveFilterSummaryStrip(
            typeFilter: _allTypes ? _typeFilter : MediaTypeFilter.all,
            sort: _sort,
            favoritesOnly: _favoritesOnly,
            onReset: _resetFilters,
          )
        : null;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: context.isDesktopUi && !tv
              ? HomeLayout.pcContentMaxWidth
              : double.infinity,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            inset,
            tv || isPhone ? AppSpacing.xs : AppSpacing.lg,
            inset,
            isPhone ? AppSpacing.xxs : AppSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isPhone)
                Row(
                  children: [
                    Expanded(
                      child: Stack(
                        alignment: Alignment.centerRight,
                        children: [
                          _CategoryChips(
                            categories: visible,
                            selectedId: effectiveCategory,
                            height: controlHeight,
                            tv: false,
                            trailingFadePadding: 28,
                            onSelected: _onCategorySelected,
                          ),
                          // 右侧渐隐：提示分类 chips 还能横向滚动；ListView 尾部留足 28px，末项不会被遮挡。
                          IgnorePointer(
                            child: Container(
                              width: 24,
                              height: controlHeight,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    cs.surface.withValues(alpha: 0),
                                    cs.surface,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _FavoriteFilterToggle(
                      active: _favoritesOnly,
                      compact: true,
                      onTap: () => setState(() {
                        _favoritesOnly = !_favoritesOnly;
                        _userTouchedHeader = true;
                      }),
                    ),
                    _FilterIconButton(
                      active: _typeFilter != MediaTypeFilter.all ||
                          _sort != MediaBrowseSort.recent,
                      onPressed: () => _openFilterSheet(allLibraries),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    if (showTitle)
                      Expanded(
                        child: Row(
                          children: [
                            Text(
                              '影视',
                              style: HomeTypography.headlineLg(cs.onSurface)
                                  .copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Flexible(child: countLine),
                            const SizedBox(width: AppSpacing.md),
                          ],
                        ),
                      )
                    else
                      const Spacer(),
                    if (!tv) ...[
                      if (_hasActiveSecondaryFilter || effectiveCategory != null)
                        Padding(
                          padding: const EdgeInsets.only(right: AppSpacing.xs),
                          child: TextButton(
                            onPressed: _resetFilters,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              foregroundColor: cs.onSurfaceVariant,
                            ),
                            child: const Text('重置'),
                          ),
                        ),
                      _FavoriteFilterToggle(
                        active: _favoritesOnly,
                        onTap: () => setState(() {
                          _favoritesOnly = !_favoritesOnly;
                          _userTouchedHeader = true;
                        }),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      if (widget.allTypes)
                        _DesktopFilterButton(
                          typeFilter: _typeFilter,
                          sort: _sort,
                          onTypeSelected: _onTypeSelected,
                          onSortSelected: _onSortSelected,
                        )
                      else
                        _SortControl(
                          sort: _sort,
                          height: controlHeight,
                          onSelected: _onSortSelected,
                        ),
                      const SizedBox(width: AppSpacing.xs),
                      IconButton(
                        tooltip: '刷新',
                        onPressed: () => _browseKey.currentState?.refresh(),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                    ],
                    if (widget.showSearch && !tv)
                      IconButton(
                        tooltip: _searching ? '收起搜索' : '搜索',
                        onPressed: _toggleSearch,
                        icon: Icon(
                          _searching
                              ? Icons.close_rounded
                              : Icons.search_rounded,
                          size: 20,
                        ),
                      ),
                    if (tv) ...[
                      _TvActionChip(
                        label: '收藏',
                        icon: _favoritesOnly
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        selected: _favoritesOnly,
                        onTap: () => setState(() {
                          _favoritesOnly = !_favoritesOnly;
                          _userTouchedHeader = true;
                        }),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      KeyedSubtree(
                        key: _tvSortAnchorKey,
                        child: _TvActionChip(
                          label: _sort.label,
                          icon: Icons.swap_vert_rounded,
                          onTap: () => _openSortMenu(context),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      _TvActionChip(
                        label: '搜索',
                        icon: Icons.search_rounded,
                        onTap: () {
                          setState(() => _userTouchedHeader = true);
                          context.push('/search');
                        },
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      _TvActionChip(
                        label: '刷新',
                        icon: Icons.refresh_rounded,
                        onTap: () => _browseKey.currentState?.refresh(),
                      ),
                    ],
                  ],
                ),
              if (mobileFilterSummary != null) mobileFilterSummary,
              if (searchField != null) searchField,
              if (!isPhone) ...[
                SizedBox(height: tv ? AppSpacing.md : AppSpacing.md),
                if (widget.allTypes && !tv)
                  Stack(
                    alignment: Alignment.centerRight,
                    children: [
                      _CategoryChips(
                        categories: visible,
                        selectedId: effectiveCategory,
                        height: controlHeight,
                        tv: false,
                        trailingFadePadding: 28,
                        onSelected: _onCategorySelected,
                      ),
                      IgnorePointer(
                        child: Container(
                          width: 24,
                          height: controlHeight,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                cs.surface.withValues(alpha: 0),
                                cs.surface,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      _BrowseKindSwitch(
                        value: _kind,
                        height: switchHeight,
                        tv: tv,
                        focusNodes: _kindNodes,
                        onChanged: _onKindChanged,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: _CategoryChips(
                          categories: visible,
                          selectedId: effectiveCategory,
                          height: controlHeight,
                          tv: tv,
                          trailingFadePadding: tv ? 0 : 28,
                          onSelected: _onCategorySelected,
                        ),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// TV 没有 hover：用菜单路由承载排序，焦点由焦点环持有，菜单自身可由 D-Pad 导航。
  Future<void> _openSortMenu(BuildContext context) async {
    final anchor = _tvSortAnchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (anchor == null || overlay == null) return;
    final topLeft = anchor.localToGlobal(Offset.zero, ancestor: overlay);
    setState(() => _userTouchedHeader = true);
    final selected = await showMenu<MediaBrowseSort>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(
          topLeft.dx,
          topLeft.dy,
          anchor.size.width,
          anchor.size.height,
        ),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final sort in MediaBrowseSort.values)
          CheckedPopupMenuItem(
            value: sort,
            checked: sort == _sort,
            child: Text(sort.label),
          ),
      ],
    );
    if (!mounted || selected == null) return;
    _onSortSelected(selected);
  }
}

/// 「共 N 部 · 已加载 M」——数字用等宽数字，避免计数变化时抖动。
class _CountLine extends StatelessWidget {
  const _CountLine({required this.counts, required this.style});

  final MediaBrowseCounts counts;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    if (counts.total <= 0 && counts.visible <= 0) {
      return const SizedBox.shrink();
    }
    final total = _format(counts.total);
    final text = counts.visible < counts.total
        ? '共 $total 部 · 已加载 ${_format(counts.visible)}'
        : '共 $total 部';
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }

  static String _format(int value) {
    final digits = value.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }
}

/// 剧集 / 电影：两态分段控件。
///
/// 不用 M3 `SegmentedButton`：它的选中段比未选中更暗（`secondaryContainer`
/// 承托 `onSecondaryContainer`），状态被读反，也不带品牌强调色。这里用
/// `primaryContainer` + `onPrimaryContainer`（默认琥珀下 4.58:1）并补上
/// `Semantics(selected:)`。
class _BrowseKindSwitch extends StatelessWidget {
  const _BrowseKindSwitch({
    required this.value,
    required this.height,
    required this.tv,
    required this.focusNodes,
    required this.onChanged,
  });

  final MediaBrowseKind value;
  final double height;
  final bool tv;
  final Map<MediaBrowseKind, FocusNode> focusNodes;
  final ValueChanged<MediaBrowseKind> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: AppRadius.smR,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final kind in MediaBrowseKind.values)
              _segment(context, kind, cs),
          ],
        ),
      ),
    );
  }

  Widget _segment(BuildContext context, MediaBrowseKind kind, ColorScheme cs) {
    final selected = kind == value;
    final isDark = cs.brightness == Brightness.dark;
    final activeBg =
        cs.primaryContainer.withValues(alpha: isDark ? 0.55 : 0.90);
    final activeFg = isDark ? cs.primary : cs.onPrimaryContainer;
    final innerHeight = (height - AppSpacing.xxs * 2).clamp(28.0, 64.0);
    final label = ConstrainedBox(
      constraints: BoxConstraints(minHeight: innerHeight),
      child: Center(
        widthFactor: 1,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tv ? AppSpacing.lg : AppSpacing.md,
            vertical: 4,
          ),
          child: ExcludeSemantics(
            child: Text(
              kind.label,
              style: HomeTypography.cjkLabel(
                fontSize: tv ? 15 : 13,
                height: tv ? 20 / 15 : 18 / 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? activeFg : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );

    final content = Semantics(
      button: true,
      selected: selected,
      label: kind.label,
      child: Material(
        color: selected ? activeBg : Colors.transparent,
        borderRadius: AppRadius.smR,
        child: InkWell(
          onTap: () => onChanged(kind),
          canRequestFocus: !tv,
          borderRadius: AppRadius.smR,
          child: label,
        ),
      ),
    );

    if (!tv) return content;
    return TvFocusRing(
      focusNode: focusNodes[kind],
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      borderWidth: 2,
      onActivate: () => onChanged(kind),
      child: content,
    );
  }
}

class _SelectionChip extends StatelessWidget {
  const _SelectionChip({
    required this.label,
    required this.selected,
    required this.outlined,
    required this.height,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool outlined;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: Center(
            // Wrap 会给有限最大宽度；不加 widthFactor 时 Center 会撑满整行，
            // 每个 chip 都独占一行。这里强制按内容收窄。
            widthFactor: 1,
            heightFactor: 1,
            child: _ChipPill(
              label: label,
              selected: selected,
              outlinedSelected: outlined,
            ),
          ),
        ),
      ),
    );
  }
}

/// 桌面端筛选 popover：类型 + 排序，分类仍留在主页面 chips。
class _DesktopFilterButton extends StatelessWidget {
  const _DesktopFilterButton({
    required this.typeFilter,
    required this.sort,
    required this.onTypeSelected,
    required this.onSortSelected,
  });

  final MediaTypeFilter typeFilter;
  final MediaBrowseSort sort;
  final ValueChanged<MediaTypeFilter> onTypeSelected;
  final ValueChanged<MediaBrowseSort> onSortSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final active =
        typeFilter != MediaTypeFilter.all || sort != MediaBrowseSort.recent;
    final activeFg = isDark ? cs.primary : cs.onPrimaryContainer;
    final summaryParts = <String>[
      if (typeFilter != MediaTypeFilter.all) typeFilter.label,
      if (sort != MediaBrowseSort.recent) sort.label,
    ];
    final label = summaryParts.isEmpty ? '筛选' : summaryParts.join(' · ');

    return PopupMenuButton<_DesktopFilterValue>(
      tooltip: '筛选与排序',
      onSelected: (value) {
        if (value.type != null) onTypeSelected(value.type!);
        if (value.sort != null) onSortSelected(value.sort!);
      },
      itemBuilder: (context) => [
        const PopupMenuItem<_DesktopFilterValue>(
          enabled: false,
          height: 30,
          child: Text('类型'),
        ),
        for (final type in MediaTypeFilter.values)
          CheckedPopupMenuItem<_DesktopFilterValue>(
            value: (type: type, sort: null),
            checked: typeFilter == type,
            child: Text(type.label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<_DesktopFilterValue>(
          enabled: false,
          height: 30,
          child: Text('排序'),
        ),
        for (final item in MediaBrowseSort.values)
          CheckedPopupMenuItem<_DesktopFilterValue>(
            value: (type: null, sort: item),
            checked: sort == item,
            child: Text(item.label),
          ),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? cs.primaryContainer.withValues(alpha: isDark ? 0.42 : 0.85)
              : cs.surfaceContainerHigh.withValues(alpha: 0.72),
          borderRadius: AppRadius.pillR,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.tune_rounded,
              size: 16,
              color: active ? activeFg : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: HomeTypography.cjkLabel(
                fontSize: 12,
                height: 16 / 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? activeFg : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 手机端筛选入口：类型、分类、排序都收进底部抽屉，主页面只留分类 chips。
class _FilterIconButton extends StatelessWidget {
  const _FilterIconButton({
    required this.active,
    required this.onPressed,
  });

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: '筛选',
      onPressed: onPressed,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            Icons.tune_rounded,
            size: 20,
            color: active ? cs.primary : cs.onSurfaceVariant,
          ),
          if (active)
            Positioned(
              right: -2,
              top: -1,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 分类 chips：pill 形态，与 R1.5/R6 统一轻盈材质，无冗余描边与末端遮挡。
class _CategoryChips extends StatelessWidget {
  const _CategoryChips({
    required this.categories,
    required this.selectedId,
    required this.height,
    required this.tv,
    required this.onSelected,
    this.trailingFadePadding = 0,
  });

  final List<EmbyLibrary> categories;
  final String? selectedId;
  final double height;
  final bool tv;
  final double trailingFadePadding;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        padding: EdgeInsets.only(right: trailingFadePadding),
        children: [
          _chip(context, label: '全部', value: null),
          for (final lib in categories)
            _chip(context, label: lib.name, value: lib.id),
        ],
      ),
    );
  }

  Widget _chip(
    BuildContext context, {
    required String label,
    required String? value,
  }) {
    final selected = value == selectedId;
    final interactive = Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: () => onSelected(value),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onSelected(value),
        child: SizedBox(
          height: height,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: _ChipPill(
                label: label,
                selected: selected,
                outlinedSelected: false,
                tv: tv,
              ),
            ),
          ),
        ),
      ),
    );

    final child = tv
        ? TvFocusRing(
            borderRadius: AppRadius.pill,
            scaleFocused: false,
            borderWidth: 2,
            onActivate: () => onSelected(value),
            child: interactive,
          )
        : interactive;

    return Padding(
      padding: EdgeInsets.only(right: tv ? AppSpacing.sm : 6),
      child: child,
    );
  }
}

/// chip 的视觉本体：与首页/发现页统一的柔和暖金胶囊。
class _ChipPill extends StatefulWidget {
  const _ChipPill({
    required this.label,
    required this.selected,
    required this.outlinedSelected,
    this.tv = false,
  });

  final String label;
  final bool selected;
  final bool outlinedSelected;
  final bool tv;

  @override
  State<_ChipPill> createState() => _ChipPillState();
}

class _ChipPillState extends State<_ChipPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final selected = widget.selected;
    final outlined = widget.outlinedSelected && selected;
    final fill = selected
        ? (outlined
            ? cs.primary.withValues(alpha: 0.12)
            : cs.primaryContainer.withValues(alpha: isDark ? 0.48 : 0.88))
        : (_hovered
            ? cs.surfaceContainerHighest.withValues(alpha: 0.85)
            : (widget.tv
                ? cs.surfaceContainerHigh.withValues(alpha: 0.72)
                : cs.surfaceContainerLow));
    final ink = selected
        ? (outlined
            ? cs.primary
            : (isDark ? cs.primary : cs.onPrimaryContainer))
        : cs.onSurfaceVariant;
    final fontSize = widget.tv ? 15.0 : 13.0;
    final lineHeight = widget.tv ? 20 / 15 : 18 / 13;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.emphasized,
        padding: EdgeInsets.symmetric(
          horizontal: widget.tv ? 16 : 13,
          vertical: widget.tv ? 8 : 6,
        ),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: AppRadius.pillR,
          border: outlined
              ? Border.all(color: cs.primary.withValues(alpha: 0.55))
              : null,
        ),
        child: ExcludeSemantics(
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HomeTypography.cjkLabel(
              fontSize: fontSize,
              height: lineHeight,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: ink,
            ),
          ),
        ),
      ),
    );
  }
}

/// 桌面 / 平板排序控件：当前值可见 + 菜单勾选态 + 明确方向。
class _SortControl extends StatelessWidget {
  const _SortControl({
    required this.sort,
    required this.height,
    required this.onSelected,
  });

  final MediaBrowseSort sort;
  final double height;
  final ValueChanged<MediaBrowseSort> onSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<MediaBrowseSort>(
      tooltip: '排序',
      initialValue: sort,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final item in MediaBrowseSort.values)
          CheckedPopupMenuItem(
            value: item,
            checked: item == sort,
            child: Text(item.label),
          ),
      ],
      child: _HoverSurface(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.swap_vert_rounded, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: AppSpacing.xs),
              Text(
                sort.label,
                style: HomeTypography.cjkLabel(
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 桌面排序控件的 hover 反馈（PopupMenuButton 自己只管点击）。
class _HoverSurface extends StatefulWidget {
  const _HoverSurface({required this.child, required this.height});

  final Widget child;
  final double height;

  @override
  State<_HoverSurface> createState() => _HoverSurfaceState();
}

class _HoverSurfaceState extends State<_HoverSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.emphasized,
        height: widget.height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _hovered ? cs.surfaceContainerHigh : Colors.transparent,
          borderRadius: AppRadius.smR,
        ),
        child: widget.child,
      ),
    );
  }
}

/// TV 页头的动作 chip：10ft 清晰字号 + 焦点环 + 48dp 命中区。
class _TvActionChip extends StatelessWidget {
  const _TvActionChip({
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final bg = selected
        ? cs.primaryContainer.withValues(alpha: isDark ? 0.55 : 0.90)
        : cs.surfaceContainerHigh.withValues(alpha: 0.78);
    final fg = selected
        ? (isDark ? cs.primary : cs.onPrimaryContainer)
        : cs.onSurfaceVariant;
    final chip = Material(
      color: bg,
      borderRadius: AppRadius.pillR,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 8,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: HomeTypography.cjkLabel(
                fontSize: 15,
                height: 20 / 15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );

    return TvFocusRing(
      borderRadius: AppRadius.pill,
      scaleFocused: false,
      borderWidth: 2,
      onActivate: onTap,
      child: SizedBox(
        height: AppSpacing.minTouchTarget,
        child: Center(child: chip),
      ),
    );
  }
}

/// 手机端存在非默认筛选条件时的极简提示条（默认态不占用任何垂直空间）。
class _ActiveFilterSummaryStrip extends StatelessWidget {
  const _ActiveFilterSummaryStrip({
    required this.typeFilter,
    required this.sort,
    required this.favoritesOnly,
    required this.onReset,
  });

  final MediaTypeFilter typeFilter;
  final MediaBrowseSort sort;
  final bool favoritesOnly;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final parts = <String>[
      if (favoritesOnly) '仅看收藏',
      if (typeFilter != MediaTypeFilter.all) typeFilter.label,
      if (sort != MediaBrowseSort.recent) sort.label,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Row(
        children: [
          Icon(Icons.filter_list_rounded, size: 14, color: cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HomeTypography.cjkLabel(
                fontSize: 12,
                height: 16 / 12,
                fontWeight: FontWeight.w500,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(
            onPressed: onReset,
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('重置'),
          ),
        ],
      ),
    );
  }
}

class _BrowseFilterResult {
  const _BrowseFilterResult({
    required this.typeFilter,
    required this.sort,
    required this.categoryId,
  });

  final MediaTypeFilter typeFilter;
  final MediaBrowseSort sort;
  final String? categoryId;
}

/// 手机端筛选抽屉：类型 / 分类 / 排序一次改完，主页面只留最低级分类 chips。
class _BrowseFilterSheet extends StatefulWidget {
  const _BrowseFilterSheet({
    required this.typeFilter,
    required this.sort,
    required this.selectedCategoryId,
    required this.libraries,
  });

  final MediaTypeFilter typeFilter;
  final MediaBrowseSort sort;
  final String? selectedCategoryId;
  final List<EmbyLibrary> libraries;

  @override
  State<_BrowseFilterSheet> createState() => _BrowseFilterSheetState();
}

class _BrowseFilterSheetState extends State<_BrowseFilterSheet> {
  late MediaTypeFilter _type;
  late MediaBrowseSort _sort;
  String? _categoryId;

  @override
  void initState() {
    super.initState();
    _type = widget.typeFilter;
    _sort = widget.sort;
    _categoryId = _validCategory(widget.selectedCategoryId, _type);
  }

  String? _validCategory(String? id, MediaTypeFilter type) {
    if (id == null) return null;
    final categories = _mediaLibrariesForType(widget.libraries, type);
    return categories.any((lib) => lib.id == id) ? id : null;
  }

  void _reset() {
    setState(() {
      _type = MediaTypeFilter.all;
      _sort = MediaBrowseSort.recent;
      _categoryId = null;
    });
  }

  void _apply() {
    Navigator.of(context).pop(
      _BrowseFilterResult(
        typeFilter: _type,
        sort: _sort,
        categoryId: _categoryId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final categories = _mediaLibrariesForType(widget.libraries, _type);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
            child: Row(
              children: [
                Text(
                  '筛选',
                  style: HomeTypography.headlineLg(cs.onSurface),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _reset,
                  child: const Text('重置'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              children: [
                _sectionTitle(context, '类型'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in MediaTypeFilter.values)
                      _SelectionChip(
                        label: type.label,
                        selected: _type == type,
                        outlined: false,
                        height: AppSpacing.minTouchTarget,
                        onTap: () => setState(() {
                          _type = type;
                          _categoryId = _validCategory(_categoryId, type);
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                _sectionTitle(context, '分类'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _SelectionChip(
                      label: '全部',
                      selected: _categoryId == null,
                      outlined: true,
                      height: AppSpacing.minTouchTarget,
                      onTap: () => setState(() => _categoryId = null),
                    ),
                    for (final lib in categories)
                      _SelectionChip(
                        label: lib.name,
                        selected: _categoryId == lib.id,
                        outlined: true,
                        height: AppSpacing.minTouchTarget,
                        onTap: () => setState(() => _categoryId = lib.id),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                _sectionTitle(context, '排序'),
                const SizedBox(height: 4),
                RadioGroup<MediaBrowseSort>(
                  groupValue: _sort,
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _sort = value);
                  },
                  child: Column(
                    children: [
                      for (final sort in MediaBrowseSort.values)
                        RadioListTile<MediaBrowseSort>(
                          value: sort,
                          title: Text(sort.label),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: cs.primary,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _apply,
                child: const Text('应用筛选'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Text(
      text,
      style: HomeTypography.cjkLabel(
        fontSize: 12,
        height: 16 / 12,
        fontWeight: FontWeight.w600,
        color: cs.onSurfaceVariant,
      ),
    );
  }
}

/// 影视页「仅看收藏」轻量开关按钮。
class _FavoriteFilterToggle extends StatelessWidget {
  const _FavoriteFilterToggle({
    required this.active,
    required this.onTap,
    this.compact = false,
  });

  final bool active;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = active ? cs.primary : cs.onSurfaceVariant;
    if (compact) {
      return IconButton(
        tooltip: active ? '显示全部' : '仅看收藏',
        onPressed: onTap,
        icon: Icon(
          active ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          size: 20,
          color: accent,
        ),
      );
    }
    final isDark = cs.brightness == Brightness.dark;
    final activeFg = isDark ? cs.primary : cs.onPrimaryContainer;
    return Material(
      color: active
          ? cs.primaryContainer.withValues(alpha: isDark ? 0.42 : 0.85)
          : cs.surfaceContainerHigh.withValues(alpha: 0.72),
      borderRadius: AppRadius.pillR,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.pillR,
        child: SizedBox(
          height: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  active
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 16,
                  color: active ? activeFg : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Text(
                  '收藏',
                  style: HomeTypography.cjkLabel(
                    fontSize: 12,
                    height: 16 / 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? activeFg : cs.onSurfaceVariant,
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
