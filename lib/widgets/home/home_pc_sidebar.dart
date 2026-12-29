import 'package:flutter/material.dart';

import '../../config/app_features.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import 'home_layout.dart';
import 'home_typography.dart';

enum HomePcNavItem {
  home,
  titles,
  photos,
  discover,
  library,
  subscriptions,
  notifications,
  settings,
}

class HomePcSidebar extends StatelessWidget {
  const HomePcSidebar({
    super.key,
    required this.selected,
    required this.onHome,
    required this.onTitles,
    this.onPhotos,
    required this.onDiscover,
    required this.onLibrary,
    required this.onSubscriptions,
    required this.onSettings,
    this.onNotifications,
    this.notificationsBadge,
    this.headerAccessory,
  });

  final HomePcNavItem selected;
  final VoidCallback onHome;
  final VoidCallback onTitles;
  final VoidCallback? onPhotos;
  final VoidCallback? onDiscover;
  final VoidCallback onLibrary;
  final VoidCallback? onSubscriptions;
  final VoidCallback onSettings;

  /// Full builds only: notification-center entry. `null` hides the entry.
  final VoidCallback? onNotifications;

  /// Unread badge rendered at the end of the notifications link.
  final Widget? notificationsBadge;

  /// Optional active family member switcher rendered under the brand header.
  final Widget? headerAccessory;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return SizedBox(
      width: HomeLayout.pcSidebarWidth,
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
            padding: const EdgeInsets.fromLTRB(
              HomeLayout.pcSidebarNavInset,
              HomeLayout.pcSidebarPaddingTop,
              HomeLayout.pcSidebarNavInset,
              HomeLayout.pcSidebarPaddingTop,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    HomeLayout.pcSidebarBrandInset - HomeLayout.pcSidebarNavInset,
                    0,
                    HomeLayout.pcSidebarBrandInset - HomeLayout.pcSidebarNavInset,
                    HomeLayout.pcSidebarBrandGap,
                  ),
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
                  const SizedBox(height: HomeLayout.pcSidebarNavGap),
                ],
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _NavLink(
                          icon: Icons.home_outlined,
                          selectedIcon: Icons.home,
                          label: '首页',
                          selected: selected == HomePcNavItem.home,
                          onPressed: onHome,
                        ),
                        _NavLink(
                          icon: Icons.local_movies_outlined,
                          selectedIcon: Icons.local_movies,
                          label: '影视',
                          selected: selected == HomePcNavItem.titles,
                          onPressed: onTitles,
                        ),
                        _NavLink(
                          icon: Icons.video_library_outlined,
                          selectedIcon: Icons.video_library,
                          label: '媒体库',
                          selected: selected == HomePcNavItem.library,
                          onPressed: onLibrary,
                        ),
                        if (onPhotos != null)
                          _NavLink(
                            icon: Icons.photo_library_outlined,
                            selectedIcon: Icons.photo_library,
                            label: '相册',
                            selected: selected == HomePcNavItem.photos,
                            onPressed: onPhotos!,
                          ),
                        if (onDiscover != null)
                          _NavLink(
                            icon: Icons.explore_outlined,
                            selectedIcon: Icons.explore,
                            label: '发现',
                            selected: selected == HomePcNavItem.discover,
                            onPressed: onDiscover!,
                          ),
                        if (onSubscriptions != null)
                          _NavLink(
                            icon: Icons.card_membership_outlined,
                            selectedIcon: Icons.card_membership,
                            label: '订阅',
                            selected: selected == HomePcNavItem.subscriptions,
                            onPressed: onSubscriptions!,
                          ),
                        if (onNotifications != null)
                          _NavLink(
                            icon: Icons.notifications_outlined,
                            selectedIcon: Icons.notifications,
                            label: '通知',
                            selected: selected == HomePcNavItem.notifications,
                            onPressed: onNotifications!,
                            trailing: notificationsBadge,
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: HomeLayout.pcSidebarNavGap),
                _NavLink(
                  icon: Icons.settings_outlined,
                  selectedIcon: Icons.settings,
                  label: '设置',
                  selected: selected == HomePcNavItem.settings,
                  onPressed: onSettings,
                  rotateOnHover: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavLink extends StatefulWidget {
  const _NavLink({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.rotateOnHover = false,
    this.trailing,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  final bool rotateOnHover;
  final Widget? trailing;

  @override
  State<_NavLink> createState() => _NavLinkState();
}

class _NavLinkState extends State<_NavLink> {
  var _hovered = false;
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = widget.selected;

    final isDark = cs.brightness == Brightness.dark;
    final activeFg = isDark ? cs.primary : cs.onPrimaryContainer;
    final iconColor = active
        ? activeFg
        : (_hovered || _focused ? cs.onSurface : cs.onSurfaceVariant);
    final labelStyle = HomeTypography.navLabel(iconColor).copyWith(
      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: HomeLayout.pcSidebarNavGap),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          borderRadius: AppRadius.smR,
          child: InkWell(
            onTap: widget.onPressed,
            onFocusChange: (f) => setState(() => _focused = f),
            borderRadius: AppRadius.smR,
            hoverColor: cs.onSurface.withValues(alpha: 0.04),
            focusColor: cs.primary.withValues(alpha: 0.08),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: active
                      ? cs.primaryContainer.withValues(alpha: isDark ? 0.36 : 0.85)
                      : (_hovered ? cs.onSurface.withValues(alpha: 0.045) : null),
                  borderRadius: AppRadius.smR,
                  border: _focused
                      ? Border.all(color: cs.primary.withValues(alpha: 0.65), width: 1.5)
                      : null,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    10,
                    HomeLayout.pcSidebarNavPaddingV,
                    HomeLayout.pcSidebarNavPaddingH,
                    HomeLayout.pcSidebarNavPaddingV,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: AppMotion.effectiveDuration(context, AppMotion.fast),
                        width: 3,
                        height: active ? 16 : 0,
                        margin: const EdgeInsets.only(right: 9),
                        decoration: BoxDecoration(
                          color: active ? cs.primary : Colors.transparent,
                          borderRadius: AppRadius.pillR,
                        ),
                      ),
                      SizedBox(
                        width: HomeLayout.pcSidebarIconSize,
                        height: HomeLayout.pcSidebarIconSize,
                        child: Center(
                          child: widget.rotateOnHover
                              ? AnimatedRotation(
                                  turns: _hovered ? 0.25 : 0.0,
                                  duration: AppMotion.effectiveDuration(context, AppMotion.base),
                                  curve: AppMotion.decelerate,
                                  child: Icon(
                                    active ? widget.selectedIcon : widget.icon,
                                    size: HomeLayout.pcSidebarIconSize,
                                    color: iconColor,
                                  ),
                                )
                              : Icon(
                                  active ? widget.selectedIcon : widget.icon,
                                  size: HomeLayout.pcSidebarIconSize,
                                  color: iconColor,
                                ),
                        ),
                      ),
                      const SizedBox(width: HomeLayout.pcSidebarIconGap),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: labelStyle,
                        ),
                      ),
                      if (widget.trailing != null) ...[
                        const SizedBox(width: 6),
                        widget.trailing!,
                      ],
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
