import 'package:flutter/material.dart';

import '../../config/app_features.dart';
import '../home/home_typography.dart';
import 'tv_focus_ring.dart';
import 'tv_home_layout.dart';

enum TvNavItem { home, titles, library, photos, discover, subscriptions }

class TvSidebarNav extends StatelessWidget {
  const TvSidebarNav({
    super.key,
    required this.selected,
    required this.onHome,
    required this.onTitles,
    required this.onLibrary,
    this.onPhotos,
    required this.onSearch,
    required this.onSettings,
    this.onDiscover,
    this.onSubscriptions,
    this.onNotifications,
    this.notificationsBadge,
    this.headerAccessory,
  });

  final TvNavItem selected;
  final VoidCallback onHome;
  final VoidCallback onTitles;
  final VoidCallback onLibrary;
  final VoidCallback? onPhotos;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  /// Full builds only: Discover / Subscriptions / Notifications entries.
  /// `null` hides each entry (community builds).
  final VoidCallback? onDiscover;
  final VoidCallback? onSubscriptions;
  final VoidCallback? onNotifications;
  final Widget? notificationsBadge;
  final Widget? headerAccessory;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final viewportH = MediaQuery.sizeOf(context).height;
    final compactH = viewportH <= 600;
    final padTop = compactH ? 16.0 : TvHomeLayout.sidebarPaddingTop;
    final padBottom = compactH ? 16.0 : TvHomeLayout.sidebarPaddingBottom;
    final brandGap = compactH ? 10.0 : TvHomeLayout.sidebarBrandGap;
    final itemGap = compactH ? 4.0 : TvHomeLayout.sidebarNavGap;
    final itemPadV = compactH ? 7.0 : TvHomeLayout.navItemPaddingV;

    return SizedBox(
      width: TvHomeLayout.sidebarWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.brightness == Brightness.dark
              ? cs.surfaceContainerLowest
              : cs.surfaceContainerLow,
          border: Border(
            right: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.25)),
          ),
        ),
        child: SafeArea(
          right: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              TvHomeLayout.sidebarPaddingLeft,
              padTop,
              TvHomeLayout.sidebarPaddingRight,
              padBottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(10, 0, 10, brandGap),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          AppFeatures.appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HomeTypography.headlineMd(cs.onSurface).copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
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
                  ),
                ),
                if (headerAccessory != null) ...[
                  headerAccessory!,
                  SizedBox(height: itemGap),
                ],
                // Scrollable middle rail ensures the pinned bottom Settings
                // entry is NEVER pushed off-screen on 1080p TVs (540dp height)
                // even when all full-build modules are enabled.
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _TvNavLink(
                          icon: Icons.home_outlined,
                          selectedIcon: Icons.home,
                          label: '首页',
                          selected: selected == TvNavItem.home,
                          onActivate: onHome,
                          paddingV: itemPadV,
                          bottomGap: itemGap,
                        ),
                        _TvNavLink(
                          icon: Icons.local_movies_outlined,
                          selectedIcon: Icons.local_movies,
                          label: '影视',
                          selected: selected == TvNavItem.titles,
                          onActivate: onTitles,
                          paddingV: itemPadV,
                          bottomGap: itemGap,
                        ),
                        _TvNavLink(
                          icon: Icons.video_library_outlined,
                          selectedIcon: Icons.video_library,
                          label: '媒体库',
                          selected: selected == TvNavItem.library,
                          onActivate: onLibrary,
                          paddingV: itemPadV,
                          bottomGap: itemGap,
                        ),
                        if (onPhotos != null)
                          _TvNavLink(
                            icon: Icons.photo_library_outlined,
                            selectedIcon: Icons.photo_library,
                            label: '相册',
                            selected: selected == TvNavItem.photos,
                            onActivate: onPhotos!,
                            paddingV: itemPadV,
                            bottomGap: itemGap,
                          ),
                        if (onDiscover != null)
                          _TvNavLink(
                            icon: Icons.explore_outlined,
                            selectedIcon: Icons.explore,
                            label: '发现',
                            selected: selected == TvNavItem.discover,
                            onActivate: onDiscover!,
                            paddingV: itemPadV,
                            bottomGap: itemGap,
                          ),
                        if (onSubscriptions != null)
                          _TvNavLink(
                            icon: Icons.card_membership_outlined,
                            selectedIcon: Icons.card_membership,
                            label: '订阅',
                            selected: selected == TvNavItem.subscriptions,
                            onActivate: onSubscriptions!,
                            paddingV: itemPadV,
                            bottomGap: itemGap,
                          ),
                        _TvNavLink(
                          icon: Icons.search_outlined,
                          selectedIcon: Icons.search,
                          label: '搜索',
                          selected: false,
                          onActivate: onSearch,
                          paddingV: itemPadV,
                          bottomGap: itemGap,
                        ),
                        if (onNotifications != null)
                          _TvNavLink(
                            icon: Icons.notifications_outlined,
                            selectedIcon: Icons.notifications,
                            label: '通知',
                            selected: false,
                            onActivate: onNotifications!,
                            trailing: notificationsBadge,
                            paddingV: itemPadV,
                            bottomGap: itemGap,
                          ),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: compactH ? 12 : 16,
                  thickness: 0.75,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
                _TvNavLink(
                  icon: Icons.settings_outlined,
                  selectedIcon: Icons.settings,
                  label: '设置',
                  selected: false,
                  onActivate: onSettings,
                  paddingV: itemPadV,
                  bottomGap: 0,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TvNavLink extends StatelessWidget {
  const _TvNavLink({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onActivate,
    this.trailing,
    this.paddingV = TvHomeLayout.navItemPaddingV,
    this.bottomGap = TvHomeLayout.sidebarNavGap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onActivate;
  final Widget? trailing;
  final double paddingV;
  final double bottomGap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final active = selected;
    final activeFg = isDark ? cs.primary : cs.onPrimaryContainer;
    final iconColor = active ? activeFg : cs.onSurfaceVariant;
    final labelColor = active ? activeFg : cs.onSurfaceVariant;
    final labelStyle = HomeTypography.tvNavLabel(
      labelColor,
      fontWeight: active ? FontWeight.w700 : FontWeight.w400,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap),
      child: TvFocusRing(
        onActivate: onActivate,
        borderRadius: TvHomeLayout.cardRadius,
        scaleFocused: false,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onActivate,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: active
                  ? cs.primaryContainer.withValues(alpha: isDark ? 0.34 : 0.82)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(TvHomeLayout.cardRadius),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: TvHomeLayout.navItemPaddingH,
                vertical: paddingV,
              ),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 3,
                    height: active ? 18 : 0,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: active ? cs.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Icon(
                    active ? selectedIcon : icon,
                    size: TvHomeLayout.sidebarIconSize,
                    color: iconColor,
                  ),
                  const SizedBox(width: TvHomeLayout.sidebarIconGap),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: labelStyle,
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 6),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
