import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api/provider_retry.dart';
import '../core/layout/platform_layout.dart';
import '../core/logging/perf.dart';
import '../core/shortcuts/app_shortcuts.dart';
import '../integrations/mp_facade.dart';
import '../models/emby/emby_library.dart';
import '../models/emby/emby_media_item.dart';
import '../providers/emby_provider.dart';
import '../providers/home_recommendation_provider.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../utils/library_selection.dart';
import '../utils/user_facing_error.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_view.dart';
import '../widgets/library/library_root_picker.dart';
import '../widgets/library/media_browse_view.dart';
import '../widgets/home/continue_watching_pc_section.dart';
import '../widgets/home/continue_watching_section.dart';
import '../widgets/home/home_layout.dart';
import '../widgets/home/home_pc_sidebar.dart';
import '../widgets/home/latest_updates_section.dart';
import '../widgets/loading_indicator.dart';
import 'home_android_shell.dart';
import 'library_screen.dart';
import 'settings_screen.dart';
import 'tv/tv_home_shell.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  HomePcNavItem _desktopNav = HomePcNavItem.home;
  String? _desktopAllLibraryId;
  final List<({String id, String name})> _libraryBrowseStack = [];
  Timer? _autoRefreshTimer;
  Timer? _autoRetryTimer;
  int _autoRetryAttempt = 0;
  static const _maxAutoRetryAttempts = 8;
  bool _appStartupPerfFinished = false;
  bool _isRefreshing = false;
  late final ValueNotifier<bool> _titlesSearchOpen;

  /// 桌面「影视」页内嵌分页网格的刷新信号。
  int _browseRefreshToken = 0;

  @override
  void initState() {
    super.initState();
    _titlesSearchOpen = ValueNotifier<bool>(false);
    _autoRefreshTimer =
        Timer.periodic(const Duration(minutes: 10), (_) => _onAutoRefresh());
    // Auto-retry library loading when the server is temporarily unreachable
    // (e.g. Emby server still starting up). Exponential backoff: 5s, 10s, 15s,
    // 30s, 30s, ... up to 8 attempts. Cancels automatically on success or when
    // the user manually retries.
    ref.listenManual(embyLibrariesProvider, (prev, next) {
      if (next.hasError && !next.isLoading) {
        final err = next.error;
        if (err != null && isNonRetryableProviderError(err)) {
          _cancelAutoRetry();
        } else {
          _scheduleAutoRetry();
        }
      } else if (next.hasValue) {
        _cancelAutoRetry();
      }
    });
    _restoreLibrarySelection();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _finishAppStartupPerf());
  }

  // 记住上次选中的媒体库：分类库拆分后（国漫/日番/欧美剧…）重启回到第一个库体验很差
  static const _kDesktopAllLibraryKey = 'home.desktopAllLibraryId';

  void _restoreLibrarySelection() {
    try {
      final ls = ref.read(localStorageProvider);
      _desktopAllLibraryId = ls.getString(_kDesktopAllLibraryKey);
    } catch (_) {
      // 存储不可用时忽略，回退到默认库
    }
  }

  void _persistLibraryId(String key, String libraryId) {
    try {
      ref.read(localStorageProvider).setString(key, libraryId);
    } catch (_) {
      // 忽略写失败
    }
  }

  void _scheduleAutoRetry() {
    if (_autoRetryAttempt >= _maxAutoRetryAttempts) return;
    _autoRetryTimer?.cancel();
    _autoRetryAttempt++;
    final delaySeconds = (_autoRetryAttempt <= 3)
        ? 5 * _autoRetryAttempt // 5s, 10s, 15s
        : 30; // 30s thereafter
    _autoRetryTimer = Timer(
      Duration(seconds: delaySeconds),
      () {
        if (!mounted) return;
        ref.invalidate(embyLibrariesProvider);
        ref.invalidate(embyResumeProvider);
      },
    );
  }

  void _cancelAutoRetry() {
    _autoRetryTimer?.cancel();
    _autoRetryTimer = null;
    _autoRetryAttempt = 0;
  }

  void _finishAppStartupPerf() {
    if (_appStartupPerfFinished) return;
    _appStartupPerfFinished = true;
    PerfTracer.finishAppStartupAtHome();
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    _autoRetryTimer?.cancel();
    _titlesSearchOpen.dispose();
    super.dispose();
  }

  void _onAutoRefresh() {
    final settings = ref.read(settingsServiceProvider);
    final hasEmbyCred = (settings.embyAccessToken?.isNotEmpty ?? false) ||
        (settings.embyApiKey?.isNotEmpty ?? false);
    if (!hasEmbyCred) return;
    ref.invalidate(embyResumeProvider);
    ref.invalidate(embyLatestProvider);
    ref.invalidate(homeRecommendationProvider);
    MpFacade.instance.refreshNotifications(ref);
  }

  Future<void> _onPullRefresh() async {
    _cancelAutoRetry();
    if (_isRefreshing) return;
    if (mounted) setState(() => _isRefreshing = true);
    try {
      MpFacade.instance.refreshNotifications(ref, force: true);
      ref.invalidate(embyLibrariesProvider);
      ref.invalidate(embyResumeProvider);
      ref.invalidate(embyLatestProvider);
      ref.invalidate(homeRecommendationProvider);
      ref.invalidate(embyLibraryCategoryCoverProvider);
      ref.invalidate(embyItemProvider);
      ref.invalidate(embySeasonsProvider);
      ref.invalidate(embyEpisodesProvider);
      ref.invalidate(embyNextUpForSeriesProvider);
      ref.invalidate(embySeriesWatchStateProvider);
      ref.invalidate(embyItemPeopleProvider);
      ref.invalidate(embySimilarItemsProvider);
      final libs = await ref.read(embyLibrariesProvider.future);
      if (!mounted) return;
      if (_desktopNav == HomePcNavItem.home) {
        await Future.wait([
          ref.read(embyResumeProvider.future),
          ref.read(homeRecommendationProvider.future),
        ]);
      } else if (_desktopNav == HomePcNavItem.titles && libs.isNotEmpty) {
        // 影视页自行分页：递增 token 让内嵌分页网格重拉第一页，
        // 而不是 invalidate 一个已被分页取代的 provider。
        if (mounted) setState(() => _browseRefreshToken++);
      } else if (libs.isNotEmpty) {
        final scope = _desktopLibraryScope(libs);
        if (scope.selectedParentId != null || _libraryBrowseStack.isNotEmpty) {
          // 媒体库面板同样走分页网格：用同一个 token 触发重拉。
          if (mounted) setState(() => _browseRefreshToken++);
        }
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _desktopNav == HomePcNavItem.home ? '首页内容已更新' : '媒体库已更新',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final info = userFacingErrorInfo(e);
      final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(info.message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          action: info.suggestsSettings
              ? SnackBarAction(
                  label: '去设置',
                  onPressed: () {
                    if (!mounted) return;
                    if (context.isDesktopUi) {
                      _openDesktopSettings();
                    } else {
                      context.push('/settings/servers');
                    }
                  },
                )
              : SnackBarAction(
                  label: '重试',
                  onPressed: () => unawaited(_onPullRefresh()),
                ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  void _openDesktopSettings() => _selectDesktopNav(HomePcNavItem.settings);

  Widget _buildDesktopMainArea({
    required BuildContext context,
    required AsyncValue<List<EmbyLibrary>> libraries,
    required AsyncValue<List<EmbyMediaItem>> resumeAsync,
    required EmbyService emby,
  }) {
    final libs = libraries.value;

    // 首页、发现、订阅、设置页与通知中心不依赖 Emby libraries 数据：
    // 即使媒体库加载失败也直接渲染，确保用户始终能访问设置与 MoviePilot 功能。
    if (_desktopNav == HomePcNavItem.home ||
        _desktopNav == HomePcNavItem.photos ||
        _desktopNav == HomePcNavItem.discover ||
        _desktopNav == HomePcNavItem.subscriptions ||
        _desktopNav == HomePcNavItem.settings ||
        _desktopNav == HomePcNavItem.notifications) {
      final resume = resumeAsync.value ?? const <EmbyMediaItem>[];
      return _buildDesktopMainPane(
        context,
        libs ?? const <EmbyLibrary>[],
        emby,
        resume,
        resumeAsync,
      );
    }

    if (libraries.hasError && libs == null) {
      return ErrorView.forHomeSection(
        error: libraries.error!,
        section: HomeLoadSection.libraries,
        onRetry: () => ref.invalidate(embyLibrariesProvider),
        onOpenSettings: _openDesktopSettings,
      );
    }
    if (libraries.isLoading && libs == null) {
      // 首页和设置页不依赖 libraries，直接渲染以避免骨架屏跳变。
      final resume = resumeAsync.value ?? const <EmbyMediaItem>[];
      switch (_desktopNav) {
        case HomePcNavItem.home:
          return _buildDesktopHomeMain(context, emby, resume, resumeAsync);
        case HomePcNavItem.photos:
          return _buildDesktopPhotosPane();
        case HomePcNavItem.discover:
          return _buildDesktopDiscoverPane();
        case HomePcNavItem.subscriptions:
          return _buildDesktopSubscriptionsPane();
        case HomePcNavItem.notifications:
          return _buildDesktopNotificationsPane();
        case HomePcNavItem.settings:
          return _buildDesktopSettingsPane();
        case HomePcNavItem.titles:
        case HomePcNavItem.library:
          return const LoadingIndicator.homeFeed();
      }
    }

    final resume = resumeAsync.value ?? const <EmbyMediaItem>[];
    return _buildDesktopMainPane(
      context,
      libs ?? const <EmbyLibrary>[],
      emby,
      resume,
      resumeAsync,
    );
  }

  Widget _buildMobileHomeTab(
    BuildContext context,
    EmbyService emby,
    AsyncValue<List<EmbyMediaItem>> resumeAsync,
  ) {
    final resume = resumeAsync.value ?? const <EmbyMediaItem>[];
    final resumeLoading = resumeAsync.value == null && resumeAsync.isLoading;
    final resumeError = resumeAsync.value == null && resumeAsync.hasError
        ? resumeAsync.error
        : null;

    return RefreshIndicator(
      onRefresh: _onPullRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: resumeError != null
                ? Padding(
                    padding: EdgeInsets.fromLTRB(
                      HomeLayout.horizontalMargin,
                      MediaQuery.paddingOf(context).top + 64,
                      HomeLayout.horizontalMargin,
                      0,
                    ),
                    child: ErrorView.forHomeSection(
                      error: resumeError,
                      section: HomeLoadSection.resume,
                      onRetry: () => ref.invalidate(embyResumeProvider),
                      onOpenSettings: () => context.push('/settings/servers'),
                      compact: true,
                    ),
                  )
                : ContinueWatchingSection(
                    items: resume,
                    emby: emby,
                    isLoading: resumeLoading,
                  ),
          ),
          const SliverToBoxAdapter(
            child: LatestUpdatesSection(paddingTop: 18),
          ),
          const SliverPadding(
            padding: EdgeInsets.only(bottom: 104),
          ),
        ],
      ),
    );
  }

  void _onDesktopLibrarySelected(String libraryId) {
    setState(() {
      if (_desktopNav == HomePcNavItem.library) {
        _desktopAllLibraryId = libraryId;
      }
      _libraryBrowseStack.clear();
    });
    if (_desktopNav == HomePcNavItem.library) {
      _persistLibraryId(_kDesktopAllLibraryKey, libraryId);
    }
  }

  Widget _buildAndroidMediaTab(BuildContext context) {
    return MediaBrowseView(
      allTypes: true,
      searchOpenNotifier: _titlesSearchOpen,
    );
  }

  void _onLibraryBack() {
    setState(() {
      if (_libraryBrowseStack.isNotEmpty) {
        _libraryBrowseStack.removeLast();
      } else if (_desktopNav == HomePcNavItem.library) {
        _desktopNav = HomePcNavItem.home;
      }
    });
  }

  void _selectDesktopNav(HomePcNavItem nav) {
    setState(() {
      _desktopNav = nav;
      _libraryBrowseStack.clear();
    });
  }

  LibraryScope _desktopLibraryScope(List<EmbyLibrary> libraries) {
    switch (_desktopNav) {
      case HomePcNavItem.library:
        return buildLibraryScope(
          libraries: libraries,
          selectedLibraryId: _desktopAllLibraryId,
          allLabel: '全部媒体库',
          includeAll: true,
        );
      case HomePcNavItem.home:
      case HomePcNavItem.titles:
      case HomePcNavItem.photos:
      case HomePcNavItem.discover:
      case HomePcNavItem.subscriptions:
      case HomePcNavItem.notifications:
      case HomePcNavItem.settings:
        return buildLibraryScope(
          libraries: libraries,
          selectedLibraryId: null,
          allLabel: '全部媒体库',
          includeAll: true,
        );
    }
  }

  Widget _buildDesktopPhotosPane() {
    final pane = MpFacade.instance.buildPhotosPane(
          maxContentWidth: HomeLayout.pcContentMaxWidth,
        ) ??
        const SizedBox.shrink();
    return pane;
  }

  Widget _buildDesktopDiscoverPane() {
    final pane = MpFacade.instance.buildDiscoverPane(
          maxContentWidth: HomeLayout.pcContentMaxWidth,
        ) ??
        const SizedBox.shrink();
    return pane;
  }

  Widget _buildDesktopSubscriptionsPane() {
    final pane = MpFacade.instance.buildSubscriptionsPane(
          maxContentWidth: HomeLayout.pcContentMaxWidth,
        ) ??
        const SizedBox.shrink();
    return pane;
  }

  Widget _buildDesktopNotificationsPane() {
    final pane = MpFacade.instance.buildNotificationsPane(
          maxContentWidth: HomeLayout.pcContentMaxWidth,
        ) ??
        const SizedBox.shrink();
    return pane;
  }

  Widget _buildDesktopSettingsPane() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        HomeLayout.horizontalMargin,
        HomeLayout.pcSectionGap,
        HomeLayout.horizontalMargin,
        0,
      ),
      child: _buildDesktopFillPane(
        child: const SettingsScreen(embedded: true),
      ),
    );
  }

  Widget _buildDesktopFillPane({required Widget child}) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints:
            const BoxConstraints(maxWidth: HomeLayout.pcContentMaxWidth),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: child,
        ),
      ),
    );
  }

  Widget _buildDesktopMainPane(
    BuildContext context,
    List<EmbyLibrary> libraries,
    EmbyService emby,
    List<EmbyMediaItem> resume,
    AsyncValue<List<EmbyMediaItem>> resumeAsync,
  ) {
    switch (_desktopNav) {
      case HomePcNavItem.home:
        return _buildDesktopHomeMain(context, emby, resume, resumeAsync);
      case HomePcNavItem.photos:
        return _buildDesktopPhotosPane();
      case HomePcNavItem.discover:
        return _buildDesktopDiscoverPane();
      case HomePcNavItem.subscriptions:
        return _buildDesktopSubscriptionsPane();
      case HomePcNavItem.notifications:
        return _buildDesktopNotificationsPane();
      case HomePcNavItem.settings:
        return _buildDesktopSettingsPane();
      case HomePcNavItem.titles:
        return _buildDesktopFillPane(
          child: MediaBrowseView(
            allTypes: true,
            refreshToken: _browseRefreshToken,
          ),
        );
      case HomePcNavItem.library:
        final scope = _desktopLibraryScope(libraries);
        final browseParentId = _libraryBrowseStack.isEmpty
            ? (scope.selectedParentId ?? '')
            : _libraryBrowseStack.last.id;
        return _buildDesktopBrowsePane(
          scope: scope,
          browseParentId: browseParentId,
        );
    }
  }

  Widget _buildDesktopHomeMain(
    BuildContext context,
    EmbyService emby,
    List<EmbyMediaItem> resume,
    AsyncValue<List<EmbyMediaItem>> resumeAsync,
  ) {
    return RefreshIndicator(
      onRefresh: _onPullRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // 方案 A：全幅无边框影院舞台（顶/右全出血，自带右上角悬浮磨砂搜索与刷新）
          SliverToBoxAdapter(
            child: ContinueWatchingPcSection(
              items: resume,
              emby: emby,
              onViewAll: () => context.push('/recent-play'),
              isLoading: resumeAsync.isLoading && resumeAsync.value == null,
              loadError: resumeAsync.hasError && resumeAsync.value == null
                  ? resumeAsync.error
                  : null,
              onRetry: () => ref.invalidate(embyResumeProvider),
              onOpenSettings: _openDesktopSettings,
              onSearchTap: () => context.push('/search'),
              onRefresh: _onPullRefresh,
              isRefreshing: _isRefreshing,
            ),
          ),
          // 紧随主舞台底部羽化融接的 5 列纯净「最近更新」
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(36, 4, 32, 40),
              child: LatestUpdatesSection(
                columns: HomeLayout.pcRecommendColumns,
                pcStyle: true,
                horizontalPadding: 0,
                paddingTop: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopBrowsePane({
    required LibraryScope scope,
    required String browseParentId,
  }) {
    final libraries = scope.pickerLibraries;
    if (libraries.isEmpty) {
      return Center(
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: HomeLayout.pcContentMaxWidth),
          child: Padding(
            padding: const EdgeInsets.all(HomeLayout.horizontalMargin),
            child: EmptyStateView(
              icon: Icons.video_library_outlined,
              title: '没有可用媒体库',
              subtitle: '请检查服务器配置或稍后重试',
              actionLabel: '重试',
              onAction: () => ref.invalidate(embyLibrariesProvider),
            ),
          ),
        ),
      );
    }

    final showLibraryBack = _libraryBrowseStack.isNotEmpty;
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: HomeLayout.pcContentMaxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                HomeLayout.horizontalMargin,
                16,
                HomeLayout.horizontalMargin,
                4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (showLibraryBack) ...[
                        _LibraryBackButton(onPressed: _onLibraryBack),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text(
                          showLibraryBack
                              ? _libraryBrowseStack.last.name
                              : '媒体库',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                        ),
                      ),
                    ],
                  ),
                  if (!showLibraryBack)
                    LibraryRootPicker(
                      libraries: libraries,
                      selectedId: scope.selectedId,
                      onSelected: _onDesktopLibrarySelected,
                      padding: const EdgeInsets.only(top: 12),
                    ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: LibraryBrowseBody(
            parentId: browseParentId,
            allItems: _libraryBrowseStack.isEmpty ? scope.allItems : null,
            refreshToken: _browseRefreshToken,
            onBrowseIntoFolder: (folder) {
              setState(() {
                _libraryBrowseStack.add((id: folder.id, name: folder.name));
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTvHome(
    AsyncValue<List<EmbyLibrary>> libraries,
    AsyncValue<List<EmbyMediaItem>> resumeAsync,
    EmbyService emby,
  ) {
    final resume = resumeAsync.value;
    final resumeError =
        resume == null && resumeAsync.hasError ? resumeAsync.error : null;
    final resumeLoading = resume == null && resumeAsync.isLoading;
    final libs = libraries.value;

    // 始终使用 TvHomeShell（含侧边栏设置入口），不再用 TvScreenShell 替换
    // 整个屏幕。resume 加载失败时在首页 tab 内展示错误 + 去设置按钮，
    // 用户仍可通过侧边栏进入设置修改服务器配置。
    return TvHomeShell(
      libraries: libs ?? const [],
      librariesLoading: libs == null && libraries.isLoading,
      librariesError:
          libs == null && libraries.hasError ? libraries.error : null,
      resume: resume ?? const [],
      resumeError: resumeError,
      resumeLoading: resumeLoading,
      emby: emby,
      onRefresh: _onPullRefresh,
      onRetryLibraries: () => ref.invalidate(embyLibrariesProvider),
      onRetryResume: () => ref.invalidate(embyResumeProvider),
    );
  }

  @override
  Widget build(BuildContext context) {
    final libraries = ref.watch(embyLibrariesProvider);
    final emby = ref.watch(embyServiceProvider);
    final resumeAsync = ref.watch(embyResumeProvider);

    if (context.isTvUi) {
      return _buildTvHome(libraries, resumeAsync, emby);
    }

    if (isAndroidMobileUi && !context.isTvUi) {
      // 首页不依赖 libraries，直接渲染以避免骨架屏跳变。
      final libs = libraries.value;

      // 首页始终渲染 Shell：最近播放/最近更新各自处理加载与错误，
      // 任何一个区块失败都不会把整页替换成错误视图。
      return HomeAndroidShell(
        titlesSearchOpen: _titlesSearchOpen,
        homeTab: _buildMobileHomeTab(context, emby, resumeAsync),
        titlesTab: libraries.hasError && libs == null
            ? ErrorView.forHomeSection(
                error: libraries.error!,
                section: HomeLoadSection.libraries,
                onRetry: () => ref.invalidate(embyLibrariesProvider),
                onOpenSettings: () => context.push('/settings/servers'),
              )
            : _buildAndroidMediaTab(context),
      );
    }

    final settings = ref.watch(settingsServiceProvider);
    final canPhotos = MpFacade.instance.canAccessPhotos(settings);
    final canDiscover = MpFacade.instance.canAccessDiscover(settings);
    final canSubscriptions = MpFacade.instance.canAccessSubscriptions(settings);
    final canNotifications = canDiscover || canSubscriptions;

    return AppShortcuts(
      onSearch: () => context.push('/search'),
      onSettings: () => _selectDesktopNav(HomePcNavItem.settings),
      onDiscover: canDiscover
          ? () => _selectDesktopNav(HomePcNavItem.discover)
          : null,
      onRefresh: _onPullRefresh,
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HomePcSidebar(
              selected: _desktopNav,
              headerAccessory: MpFacade.instance.buildFamilyMemberHeaderChip(
                context,
              ),
              onHome: () => _selectDesktopNav(HomePcNavItem.home),
              onTitles: () => _selectDesktopNav(HomePcNavItem.titles),
              onPhotos:
                  canPhotos ? () => _selectDesktopNav(HomePcNavItem.photos) : null,
              onDiscover: canDiscover
                  ? () => _selectDesktopNav(HomePcNavItem.discover)
                  : null,
              onLibrary: () => _selectDesktopNav(HomePcNavItem.library),
              onSubscriptions: canSubscriptions
                  ? () => _selectDesktopNav(HomePcNavItem.subscriptions)
                  : null,
              onNotifications: canNotifications
                  ? () => _selectDesktopNav(HomePcNavItem.notifications)
                  : null,
              notificationsBadge: canNotifications
                  ? MpFacade.instance.buildNotificationBadge()
                  : null,
              onSettings: () => _selectDesktopNav(HomePcNavItem.settings),
            ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _buildDesktopMainArea(
                      context: context,
                      libraries: libraries,
                      resumeAsync: resumeAsync,
                      emby: emby,
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        opacity: _isRefreshing ? 1 : 0,
                        child: const LinearProgressIndicator(minHeight: 2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryBackButton extends StatelessWidget {
  const _LibraryBackButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: '返回',
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        backgroundColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon:
          Icon(Icons.arrow_back_rounded, size: 22, color: cs.onSurfaceVariant),
    );
  }
}
