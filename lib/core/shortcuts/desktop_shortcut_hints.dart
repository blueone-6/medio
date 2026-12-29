import 'package:flutter/material.dart';

import '../../config/app_features.dart';

/// 桌面端 [AppShortcuts] 文案（设置页与 Tooltip 共用）。
class DesktopShortcutHint {
  const DesktopShortcutHint({
    required this.icon,
    required this.action,
    required this.keys,
    this.detail,
  });

  final IconData icon;
  final String action;
  final String keys;
  final String? detail;
}

const _kSearchShortcut = DesktopShortcutHint(
  icon: Icons.search_rounded,
  action: '打开搜索',
  keys: 'Ctrl+F',
  detail: '搜索电影、剧集',
);

const _kDiscoverShortcut = DesktopShortcutHint(
  icon: Icons.explore_outlined,
  action: '打开发现',
  keys: 'Ctrl+E',
  detail: '切换到「发现」',
);

const _kSettingsShortcut = DesktopShortcutHint(
  icon: Icons.settings_outlined,
  action: '打开设置',
  keys: 'Ctrl+,',
  detail: '切换到「设置」',
);

const _kRefreshShortcut = DesktopShortcutHint(
  icon: Icons.refresh_rounded,
  action: '刷新首页',
  keys: 'F5',
  detail: '刷新首页内容',
);

/// 当前变种实际启用的桌面快捷键列表。
///
/// community 变种不带「发现」入口，因此 `Ctrl+E` 也不会出现在设置页。
List<DesktopShortcutHint> get kDesktopHomeShortcuts => <DesktopShortcutHint>[
      _kSearchShortcut,
      if (AppFeatures.moviePilotEnabled) _kDiscoverShortcut,
      _kSettingsShortcut,
      _kRefreshShortcut,
    ];
