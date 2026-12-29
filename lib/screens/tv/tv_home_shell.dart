import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../integrations/mp_facade.dart';
import '../../models/emby/emby_library.dart';
import '../../models/emby/emby_media_item.dart';
import '../../providers/emby_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/emby_service.dart';
import '../../utils/library_selection.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/library/library_root_picker.dart';
import '../../widgets/library/media_browse_view.dart';
import '../../widgets/tv/tv_ambient_backdrop.dart';
import '../../widgets/tv/tv_error_panel.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/tv/tv_continue_section.dart';
import '../../widgets/tv/tv_keyboard_handler.dart';
import '../../widgets/tv/tv_home_layout.dart';
import '../../widgets/tv/tv_latest_updates_rail.dart';
import '../../widgets/tv/tv_sidebar_nav.dart';
import '../library_screen.dart';

class TvHomeShell extends ConsumerStatefulWidget {
  const TvHomeShell({
    super.key,
    required this.libraries,
    this.librariesLoading = false,
    this.librariesError,
    required this.resume,
    this.resumeError,
    this.resumeLoading = false,
    required this.emby,
    required this.onRefresh,
    this.onRetryLibraries,
    this.onRetryResume,
  });

  final List<EmbyLibrary> libraries;
  final bool librariesLoading;
  final Object? librariesError;
  final List<EmbyMediaItem> resume;
  final Object? resumeError;
  final bool resumeLoading;
  final EmbyService emby;
  final Future<void> Function() onRefresh;
  final VoidCallback? onRetryLibraries;
  final VoidCallback? onRetryResume;

  @override
  ConsumerState<TvHomeShell> createState() => _TvHomeShellState();
}

class _TvHomeShellState extends ConsumerState<TvHomeShell> {
  TvNavItem _nav = TvNavItem.home;
  final Set<TvNavItem> _visitedTabs = {TvNavItem.home};

  final _browseTabKeys = <TvNavItem, GlobalKey<_TvBrowseTabPaneState>>{
    TvNavItem.titles: GlobalKey<_TvBrowseTabPaneState>(),
    TvNavItem.library: GlobalKey<_TvBrowseTabPaneState>(),
  };

  void _selectNav(TvNavItem item) => setState(() {
        _nav = item;
        _visitedTabs.add(item);
      });

  void _onBack() {
    if (_nav != TvNavItem.home) {
      final popped = _browseTabKeys[_nav]?.currentState?.popStack() ?? false;
      if (popped) return;
      setState(() => _nav = TvNavItem.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsServiceProvider);
    final canPhotos = MpFacade.instance.canAccessPhotos(settings);
    final canDiscover = MpFacade.instance.canAccessDiscover(settings);
    final canSubscriptions = MpFacade.instance.canAccessSubscriptions(settings);
    final canNotifications = canDiscover || canSubscriptions;

    final availableNavs = <TvNavItem>[
      TvNavItem.home,
      TvNavItem.titles,
      TvNavItem.library,
      if (canPhotos) TvNavItem.photos,
      if (canDiscover) TvNavItem.discover,
      if (canSubscriptions) TvNavItem.subscriptions,
    ];
    final activeIndex =
        availableNavs.indexOf(_nav).clamp(0, availableNavs.length - 1);

    return PopScope(
      canPop: _nav == TvNavItem.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvSidebarNav(
              selected: _nav,
              headerAccessory: MpFacade.instance.buildFamilyMemberHeaderChip(
                context,
                compact: true,
              ),
              onHome: () => _selectNav(TvNavItem.home),
              onTitles: () => _selectNav(TvNavItem.titles),
              onLibrary: () => _selectNav(TvNavItem.library),
              onPhotos: canPhotos ? () => _selectNav(TvNavItem.photos) : null,
              onDiscover:
                  canDiscover ? () => _selectNav(TvNavItem.discover) : null,
              onSubscriptions: canSubscriptions
                  ? () => _selectNav(TvNavItem.subscriptions)
                  : null,
              onSearch: () => context.push('/search'),
              onSettings: () => context.push('/settings'),
              onNotifications: canNotifications
                  ? () => context.push('/notifications')
                  : null,
              notificationsBadge: canNotifications
                  ? MpFacade.instance.buildNotificationBadge()
                  : null,
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final showContent = constraints.maxWidth >= 200;
                  return Visibility(
                    visible: showContent,
                    maintainState: true,
                    maintainAnimation: true,
                    child: TvKeyboardHandler(
                      child: IndexedStack(
                        index: activeIndex,
                        sizing: StackFit.expand,
                        children: [
                          _TvShellKeepAliveTab(
                            child: _TvHomeTabPane(
                              resume: widget.resume,
                              emby: widget.emby,
                              resumeError: widget.resumeError,
                              resumeLoading: widget.resumeLoading,
                              onRetryResume: widget.onRetryResume,
                            ),
                          ),
                          _TvShellKeepAliveTab(
                            child: _TvBrowseTabPane(
                              key: _browseTabKeys[TvNavItem.titles],
                              nav: TvNavItem.titles,
                              emby: widget.emby,
                              libraries: widget.libraries,
                              librariesLoading: widget.librariesLoading,
                              librariesError: widget.librariesError,
                              onRetryLibraries: widget.onRetryLibraries,
                            ),
                          ),
                          _TvShellKeepAliveTab(
                            child: _TvBrowseTabPane(
                              key: _browseTabKeys[TvNavItem.library],
                              nav: TvNavItem.library,
                              emby: widget.emby,
                              libraries: widget.libraries,
                              librariesLoading: widget.librariesLoading,
                              librariesError: widget.librariesError,
                              onRetryLibraries: widget.onRetryLibraries,
                            ),
                          ),
                          if (canPhotos)
                            _TvShellKeepAliveTab(
                              child: _visitedTabs.contains(TvNavItem.photos)
                                  ? (MpFacade.instance.buildTvPhotosPane() ??
                                      const SizedBox.shrink())
                                  : const SizedBox.shrink(),
                            ),
                          if (canDiscover)
                            _TvShellKeepAliveTab(
                              child: _visitedTabs.contains(TvNavItem.discover)
                                  ? (MpFacade.instance.buildTvDiscoverPane() ??
                                      const SizedBox.shrink())
                                  : const SizedBox.shrink(),
                            ),
                          if (canSubscriptions)
                            _TvShellKeepAliveTab(
                              child: _visitedTabs
                                      .contains(TvNavItem.subscriptions)
                                  ? (MpFacade.instance
                                          .buildTvSubscriptionsPane() ??
                                      const SizedBox.shrink())
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps off-screen TV tabs alive (scroll position, paginated cache, images).
class _TvShellKeepAliveTab extends StatefulWidget {
  const _TvShellKeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_TvShellKeepAliveTab> createState() => _TvShellKeepAliveTabState();
}

class _TvShellKeepAliveTabState extends State<_TvShellKeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _TvHomeTabPane extends ConsumerStatefulWidget {
  const _TvHomeTabPane({
    required this.resume,
    required this.emby,
    this.resumeError,
    this.resumeLoading = false,
    this.onRetryResume,
  });

  final List<EmbyMediaItem> resume;
  final EmbyService emby;
  final Object? resumeError;
  final bool resumeLoading;
  final VoidCallback? onRetryResume;

  @override
  ConsumerState<_TvHomeTabPane> createState() => _TvHomeTabPaneState();
}

class _TvHomeTabPaneState extends ConsumerState<_TvHomeTabPane> {
  EmbyMediaItem? _focusedItem;

  void _onItemFocused(EmbyMediaItem item) {
    if (_focusedItem?.id == item.id) return;
    setState(() => _focusedItem = item);
  }

  @override
  Widget build(BuildContext context) {
    final viewportW = TvHomeLayout.viewportWidthOf(context);
    final gap = TvHomeLayout.sectionGapFor(viewportW);

    // resume 加载中且无缓存 -> 首页 tab 内显示加载指示器（侧边栏仍可用）。
    if (widget.resumeLoading) {
      return const Center(child: LoadingIndicator(message: '加载首页…'));
    }

    // resume 加载失败且无缓存 -> 首页 tab 内显示错误面板 + 去设置按钮。
    if (widget.resumeError != null) {
      return TvErrorPanel(
        error: widget.resumeError,
        onRetry: widget.onRetryResume,
        onOpenSettings: () => context.push('/settings'),
      );
    }

    final latestItems = ref.watch(embyLatestProvider).value;
    final ambientItem = _focusedItem ??
        (widget.resume.isNotEmpty
            ? widget.resume.first
            : (latestItems != null && latestItems.isNotEmpty
                ? latestItems.first
                : null));

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: TvAmbientBackdrop(
              item: ambientItem,
              emby: widget.emby,
            ),
          ),
        ),
        FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              TvHomeLayout.contentPaddingLeft(context),
              TvHomeLayout.contentPaddingTop(context),
              TvHomeLayout.contentPaddingRight(context),
              TvHomeLayout.contentPaddingBottom(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TvContinueSection(
                  items: widget.resume,
                  emby: widget.emby,
                  autofocusHero: true,
                  onViewAll: () => context.push('/recent-play'),
                  onItemFocused: _onItemFocused,
                ),
                SizedBox(height: gap),
                Expanded(
                  child: TvLatestUpdatesRail(
                    emby: widget.emby,
                    onItemFocused: _onItemFocused,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Self-contained movies / series / library browse tab — isolates rebuild scope.
class _TvBrowseTabPane extends StatefulWidget {
  const _TvBrowseTabPane({
    super.key,
    required this.nav,
    required this.emby,
    required this.libraries,
    this.librariesLoading = false,
    this.librariesError,
    this.onRetryLibraries,
  });

  final TvNavItem nav;
  final EmbyService emby;
  final List<EmbyLibrary> libraries;
  final bool librariesLoading;
  final Object? librariesError;
  final VoidCallback? onRetryLibraries;

  @override
  State<_TvBrowseTabPane> createState() => _TvBrowseTabPaneState();
}

class _TvBrowseTabPaneState extends State<_TvBrowseTabPane> {
  String? _selectedLibraryId;
  final _browseStack = <({String id, String name})>[];
  EmbyMediaItem? _focusedItem;

  bool popStack() {
    if (_browseStack.isEmpty) return false;
    setState(() => _browseStack.removeLast());
    return true;
  }

  void _onLibrarySelected(String libraryId) {
    setState(() {
      _selectedLibraryId = libraryId;
      _browseStack.clear();
    });
  }

  void _onItemFocused(EmbyMediaItem item) {
    if (_focusedItem?.id == item.id) return;
    setState(() => _focusedItem = item);
  }

  LibraryScope _libraryScope() {
    return buildLibraryScope(
      libraries: widget.libraries,
      selectedLibraryId: _selectedLibraryId,
      allLabel: '全部媒体库',
      includeAll: true,
    );
  }

  void _onBrowseIntoFolder(EmbyMediaItem folder) {
    setState(() => _browseStack.add((id: folder.id, name: folder.name)));
  }

  @override
  Widget build(BuildContext context) {
    final padding = EdgeInsets.fromLTRB(
      TvHomeLayout.contentPaddingLeft(context),
      TvHomeLayout.contentPaddingTop(context),
      TvHomeLayout.contentPaddingRight(context),
      TvHomeLayout.contentPaddingBottom(context),
    );

    if (widget.librariesLoading) {
      return Padding(
        padding: padding,
        child: const Center(child: LoadingIndicator(message: '加载媒体库…')),
      );
    }
    if (widget.librariesError != null) {
      return Padding(
        padding: padding,
        child: TvErrorPanel(
          error: widget.librariesError,
          onRetry: widget.onRetryLibraries,
          onOpenSettings: () => context.push('/settings/servers'),
        ),
      );
    }
    if (widget.libraries.isEmpty) {
      return Padding(
        padding: padding,
        child: EmptyStateView(
          icon: Icons.video_library_outlined,
          title: '没有可用媒体库',
          subtitle: '请检查服务器配置或稍后重试',
          actionLabel: '重试',
          autofocusAction: true,
          onAction: widget.onRetryLibraries,
        ),
      );
    }

    final scope = _libraryScope();
    final browseParentId = _browseStack.isEmpty
        ? (scope.selectedParentId ?? '')
        : _browseStack.last.id;

    final Widget content;
    // 影视页：卡片 + 分类筛选（内部自带类型切换），不再走文件夹层级
    if (widget.nav == TvNavItem.titles) {
      content = Padding(
        padding: padding,
        child: FocusTraversalGroup(
          child: MediaBrowseView(
            tv: true,
            showSearch: false,
            onItemFocused: _onItemFocused,
          ),
        ),
      );
    } else {
      final cs = Theme.of(context).colorScheme;
      content = Padding(
        padding: padding,
        child: FocusTraversalGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    _browseStack.isEmpty ? '媒体库' : _browseStack.last.name,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                  ),
                  if (_browseStack.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    Text(
                      '按返回键回到上一级',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              LibraryRootPicker(
                libraries: scope.pickerLibraries,
                selectedId: scope.selectedId,
                onSelected: _onLibrarySelected,
                tv: true,
              ),
              Expanded(
                child: LibraryBrowseBody(
                  key: ValueKey(
                      'tv-browse-${widget.nav}-$browseParentId-${scope.selectedId}'),
                  parentId: browseParentId,
                  allItems: _browseStack.isEmpty ? scope.allItems : null,
                  tv: true,
                  onBrowseIntoFolder: _onBrowseIntoFolder,
                  onItemFocused: _onItemFocused,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: TvAmbientBackdrop(
              item: _focusedItem,
              emby: widget.emby,
            ),
          ),
        ),
        content,
      ],
    );
  }
}
