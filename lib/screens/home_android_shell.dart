import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_features.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_text.dart';
import '../integrations/mp_facade.dart';
import '../providers/settings_provider.dart';
import '../widgets/mobile_page_header.dart';

/// Android home shell: bottom [NavigationBar] + end drawer for secondary destinations.
class HomeAndroidShell extends ConsumerStatefulWidget {
  const HomeAndroidShell({
    super.key,
    required this.homeTab,
    required this.titlesTab,
    this.initialTabIndex = 0,
    this.titlesSearchOpen,
  });

  final Widget homeTab;
  final Widget titlesTab;
  final int initialTabIndex;

  /// 影视页搜索开合由首页 Shell 的顶栏按钮控制；为空时不显示搜索按钮。
  final ValueNotifier<bool>? titlesSearchOpen;

  @override
  ConsumerState<HomeAndroidShell> createState() => _HomeAndroidShellState();
}

enum _MobileTabKind { home, titles, photos, discover }

class _HomeAndroidShellState extends ConsumerState<HomeAndroidShell> {
  late int _tabIndex;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _discoverSearchOpen = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex.clamp(0, 3);
  }

  @override
  void dispose() {
    _discoverSearchOpen.dispose();
    super.dispose();
  }

  String _titleFor(_MobileTabKind kind) => switch (kind) {
        _MobileTabKind.home => '首页',
        _MobileTabKind.titles => '影视',
        _MobileTabKind.photos => '相册',
        _MobileTabKind.discover => '发现',
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final settings = ref.watch(settingsServiceProvider);
    final canPhotos = MpFacade.instance.canAccessPhotos(settings);
    final canDiscover = MpFacade.instance.canAccessDiscover(settings);
    final canSubscriptions = MpFacade.instance.canAccessSubscriptions(settings);
    final notificationButton = (canDiscover || canSubscriptions)
        ? MpFacade.instance.buildNotificationButton(context)
        : null;

    final tabKinds = <_MobileTabKind>[
      _MobileTabKind.home,
      _MobileTabKind.titles,
    ];
    final stackChildren = <Widget>[
      widget.homeTab,
      widget.titlesTab,
    ];
    final destinations = <NavigationDestination>[
      const NavigationDestination(
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home_rounded),
        label: '首页',
      ),
      const NavigationDestination(
        icon: Icon(Icons.local_movies_outlined),
        selectedIcon: Icon(Icons.local_movies),
        label: '影视',
      ),
    ];

    if (canPhotos) {
      final photosPane = MpFacade.instance.buildPhotosPane();
      if (photosPane != null) {
        tabKinds.add(_MobileTabKind.photos);
        stackChildren.add(photosPane);
        destinations.add(const NavigationDestination(
          icon: Icon(Icons.photo_library_outlined),
          selectedIcon: Icon(Icons.photo_library_rounded),
          label: '相册',
        ));
      }
    }

    if (canDiscover) {
      final discoverPane = MpFacade.instance.buildDiscoverPane(
        searchExpanded: _discoverSearchOpen,
      );
      if (discoverPane != null) {
        tabKinds.add(_MobileTabKind.discover);
        stackChildren.add(discoverPane);
        destinations.add(const NavigationDestination(
          icon: Icon(Icons.explore_outlined),
          selectedIcon: Icon(Icons.explore_rounded),
          label: '发现',
        ));
      }
    }

    final moreTabIndex = destinations.length;
    destinations.add(const NavigationDestination(
      icon: Icon(Icons.menu_rounded),
      selectedIcon: Icon(Icons.menu_rounded),
      label: '更多',
    ));

    final safeIndex = _tabIndex.clamp(0, tabKinds.length - 1);
    final activeKind = tabKinds[safeIndex];
    final isImmersiveHome = activeKind == _MobileTabKind.home;
    final isDark = cs.brightness == Brightness.dark;
    final topInset = MediaQuery.paddingOf(context).top;
    final overlayStyle = (isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark)
        .copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
      key: _scaffoldKey,
      extendBody: isImmersiveHome,
      endDrawer: _HomeMoreDrawer(
        onClose: () => Navigator.of(context).pop(),
        canSubscriptions: canSubscriptions,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              if (!isImmersiveHome)
                SafeArea(
                  bottom: false,
                  child: MobilePageHeader(
                    title: _titleFor(activeKind),
                    actions: [
                      if (activeKind == _MobileTabKind.titles &&
                          widget.titlesSearchOpen != null)
                        ValueListenableBuilder<bool>(
                          valueListenable: widget.titlesSearchOpen!,
                          builder: (context, open, _) => IconButton(
                            tooltip: open ? '收起搜索' : '搜索',
                            icon: Icon(
                              open ? Icons.close_rounded : Icons.search_rounded,
                            ),
                            onPressed: () =>
                                widget.titlesSearchOpen!.value = !open,
                          ),
                        ),
                      if (activeKind == _MobileTabKind.discover)
                        ValueListenableBuilder<bool>(
                          valueListenable: _discoverSearchOpen,
                          builder: (context, open, _) => IconButton(
                            tooltip: open ? '收起搜索' : '搜索',
                            icon: Icon(
                              open ? Icons.close_rounded : Icons.search_rounded,
                            ),
                            onPressed: () =>
                                _discoverSearchOpen.value = !open,
                          ),
                        ),
                      if (activeKind == _MobileTabKind.photos)
                        if (MpFacade.instance.buildPhotosHeaderAction(context)
                            case final photosAction?)
                          photosAction,
                      if (notificationButton != null) notificationButton,
                    ],
                  ),
                ),
              Expanded(
                child: IndexedStack(
                  index: safeIndex,
                  children: stackChildren,
                ),
              ),
            ],
          ),
          // 首页顶部悬浮品牌栏 + 主题适配磨砂搜索/通知钮，让大片剧照自然穿透状态栏。
          if (isImmersiveHome)
            Positioned(
              top: topInset + 8,
              left: 16,
              right: 14,
              child: Row(
                children: [
                  _FloatingBrandWordmark(isDark: isDark),
                  const Spacer(),
                  _FloatingGlassIconButton(
                    tooltip: '搜索',
                    icon: Icons.search_rounded,
                    onPressed: () => context.push('/search'),
                  ),
                  if (notificationButton != null) ...[
                    const SizedBox(width: 8),
                    _FloatingGlassNotificationWrap(child: notificationButton),
                  ],
                ],
              ),
            ),
        ],
      ),
      bottomNavigationBar: _FloatingPillBottomNav(
        destinations: destinations,
        selectedIndex: safeIndex,
        onSelected: (index) {
          if (index == moreTabIndex) {
            _scaffoldKey.currentState?.openEndDrawer();
            return;
          }
          setState(() => _tabIndex = index);
          if (index >= 0 &&
              index < tabKinds.length &&
              tabKinds[index] == _MobileTabKind.photos) {
            MpFacade.instance.onPhotosTabSelected(ref);
          }
        },
      ),
    ),
    );
  }
}

class _HomeMoreDrawer extends ConsumerWidget {
  const _HomeMoreDrawer({
    required this.onClose,
    required this.canSubscriptions,
  });

  final VoidCallback onClose;
  final bool canSubscriptions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final memberChip = MpFacade.instance.buildFamilyMemberHeaderChip(context);

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  kMobileHorizontalPadding, AppSpacing.xl, kMobileHorizontalPadding, AppSpacing.md),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(alpha: 0.6),
                      borderRadius: AppRadius.smR,
                    ),
                    child: Icon(Icons.play_circle_filled_rounded, size: 24, color: cs.primary),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      AppFeatures.appName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.sectionTitle(context).copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            if (memberChip != null) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: memberChip,
              ),
            ],
            const Divider(height: 1),
            _DrawerTile(
              icon: Icons.folder_outlined,
              label: '媒体库',
              onTap: () {
                onClose();
                context.push('/library');
              },
            ),
            _DrawerTile(
              icon: Icons.history_rounded,
              label: '播放历史',
              onTap: () {
                onClose();
                context.push('/recent-play');
              },
            ),
            if (canSubscriptions)
              _DrawerTile(
                icon: Icons.subscriptions_outlined,
                label: '订阅',
                onTap: () {
                  onClose();
                  context.push('/subscriptions');
                },
              ),
            _DrawerTile(
              icon: Icons.settings_outlined,
              label: '设置',
              onTap: () {
                onClose();
                context.push('/settings');
              },
            ),
            _DrawerTile(
              icon: Icons.info_outline_rounded,
              label: '关于',
              onTap: () {
                onClose();
                context.push('/about');
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerTile extends StatelessWidget {
  const _DrawerTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      onTap: onTap,
      minVerticalPadding: 12,
    );
  }
}

/// Shared hub tab bar for home (recent sub-tabs).
class HomeHubTabBar extends StatelessWidget {
  const HomeHubTabBar({
    super.key,
    required this.selectedIndex,
    required this.labels,
    required this.onChanged,
  });

  final int selectedIndex;
  final List<String> labels;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            _PillTab(
              label: labels[i],
              selected: i == selectedIndex,
              onTap: () => onChanged(i),
            ),
          ],
        ],
      ),
    );
  }
}

class _PillTab extends StatelessWidget {
  const _PillTab({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: AppRadius.pillR,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.effectiveDuration(context, AppMotion.base),
          curve: AppMotion.emphasized,
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: selected
                ? cs.primary.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: AppRadius.pillR,
            border: selected
                ? Border.all(color: cs.primary.withValues(alpha: 0.35), width: 1)
                : null,
          ),
          child: Text(
            label,
            style: AppTextStyles.navLabel(context, selected: selected).copyWith(
              color: selected ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// 首页左上角品牌标识：暗色主题下轻盈悬浮在暗角上，浅色主题下采用匹配画布的柔和磨砂胶囊，
/// 避免浅色画面或无轮播图时出现白字隐身或暗黑割裂感。
class _FloatingBrandWordmark extends StatelessWidget {
  const _FloatingBrandWordmark({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final brandRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            AppFeatures.appName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: isDark ? 21 : 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              color: isDark ? Colors.white : cs.onSurface,
              shadows: isDark
                  ? const [
                      Shadow(
                        color: Color(0x88000000),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
          ),
        ),
        const SizedBox(width: 3),
        Container(
          width: 6,
          height: 6,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: cs.primary,
            shape: BoxShape.circle,
          ),
        ),
      ],
    );

    if (isDark) return brandRow;

    return ClipRRect(
      borderRadius: AppRadius.pillR,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surfaceContainerLowest.withValues(alpha: 0.82),
            borderRadius: AppRadius.pillR,
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.55),
              width: 0.7,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            child: brandRow,
          ),
        ),
      ),
    );
  }
}

/// 首页全幅大图上悬浮的磨砂圆角图标按钮（搜索），随深浅主题自适应底色与图标色。
class _FloatingGlassIconButton extends StatelessWidget {
  const _FloatingGlassIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final fill = isDark
        ? const Color(0x78141418)
        : cs.surfaceContainerLowest.withValues(alpha: 0.84);
    final rim = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : cs.outlineVariant.withValues(alpha: 0.60);
    final fg = isDark ? Colors.white : cs.onSurface;

    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Material(
          color: fill,
          shape: CircleBorder(
            side: BorderSide(color: rim, width: 0.7),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            customBorder: const CircleBorder(),
            child: Tooltip(
              message: tooltip,
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(icon, color: fg, size: 21),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 包裹通知角标按钮，使其在全幅大图上保持同等主题适配磨砂圆形质感。
class _FloatingGlassNotificationWrap extends StatelessWidget {
  const _FloatingGlassNotificationWrap({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final fill = isDark
        ? const Color(0x78141418)
        : cs.surfaceContainerLowest.withValues(alpha: 0.84);
    final rim = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : cs.outlineVariant.withValues(alpha: 0.60);
    final fg = isDark ? Colors.white : cs.onSurface;

    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: Border.all(color: rim, width: 0.7),
          ),
          child: SizedBox(
            width: 40,
            height: 40,
            child: IconTheme.merge(
              data: IconThemeData(color: fg, size: 21),
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// 方案 A：2026 旗舰机悬浮磨砂胶囊底栏（清晰留白 + 柔和毛玻璃 + 暖金选中态）。
class _FloatingPillBottomNav extends StatelessWidget {
  const _FloatingPillBottomNav({
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<NavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final dur = AppMotion.effectiveDuration(context, AppMotion.fast);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AppRadius.pillR,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.12),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: AppRadius.pillR,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: (isDark
                        ? cs.surfaceContainer
                        : cs.surfaceContainerLowest)
                    .withValues(alpha: isDark ? 0.84 : 0.90),
                borderRadius: AppRadius.pillR,
                border: Border.all(
                  color: (isDark ? Colors.white : cs.outlineVariant)
                      .withValues(alpha: isDark ? 0.12 : 0.55),
                  width: 0.7,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  children: [
                    for (var i = 0; i < destinations.length; i++)
                      Expanded(
                        child: _FloatingNavTab(
                          destination: destinations[i],
                          selected: i == selectedIndex,
                          duration: dur,
                          onTap: () => onSelected(i),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingNavTab extends StatelessWidget {
  const _FloatingNavTab({
    required this.destination,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final NavigationDestination destination;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final activeFg = isDark ? cs.primary : cs.onPrimaryContainer;
    final fg = selected ? activeFg : cs.onSurfaceVariant;

    return Material(
      color: Colors.transparent,
      borderRadius: AppRadius.pillR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.pillR,
        child: AnimatedContainer(
          duration: duration,
          curve: AppMotion.standard,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: isDark ? 0.45 : 0.85)
                : Colors.transparent,
            borderRadius: AppRadius.pillR,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconTheme(
                data: IconThemeData(size: 21, color: fg),
                child: selected
                    ? (destination.selectedIcon ?? destination.icon)
                    : destination.icon,
              ),
              const SizedBox(height: 2),
              Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.navLabel(context, selected: selected)
                    .copyWith(
                  fontSize: 11,
                  height: 14 / 11,
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
