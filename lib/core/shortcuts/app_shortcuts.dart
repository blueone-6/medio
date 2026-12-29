import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/app_features.dart';

/// 全局快捷键意图。
class OpenSearchIntent extends Intent {
  const OpenSearchIntent();
}

class OpenSettingsIntent extends Intent {
  const OpenSettingsIntent();
}

class RefreshIntent extends Intent {
  const RefreshIntent();
}

class OpenDiscoverIntent extends Intent {
  const OpenDiscoverIntent();
}

/// 桌面端全局快捷键包裹层。
///
/// - Ctrl+F / Cmd+F：搜索
/// - Ctrl+, / Cmd+,：设置
/// - Ctrl+E / Cmd+E：发现（仅在启用了发现/订阅集成的变种中注册）
/// - F5：刷新
///
/// 仅在桌面使用（调用方按 `isDesktopUi` 决定是否包裹）。
class AppShortcuts extends StatelessWidget {
  const AppShortcuts({
    super.key,
    required this.child,
    this.onSearch,
    this.onSettings,
    this.onRefresh,
    this.onDiscover,
  });

  final Widget child;
  final VoidCallback? onSearch;
  final VoidCallback? onSettings;
  final VoidCallback? onRefresh;
  final VoidCallback? onDiscover;

  @override
  Widget build(BuildContext context) {
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final shortcuts = <ShortcutActivator, Intent>{
      if (onSearch != null)
        SingleActivator(
          LogicalKeyboardKey.keyF,
          control: !isMac,
          meta: isMac,
        ): const OpenSearchIntent(),
      if (onSettings != null)
        SingleActivator(
          LogicalKeyboardKey.comma,
          control: !isMac,
          meta: isMac,
        ): const OpenSettingsIntent(),
      if (onRefresh != null)
        const SingleActivator(LogicalKeyboardKey.f5): const RefreshIntent(),
      if (AppFeatures.moviePilotEnabled && onDiscover != null)
        SingleActivator(
          LogicalKeyboardKey.keyE,
          control: !isMac,
          meta: isMac,
        ): const OpenDiscoverIntent(),
    };

    if (shortcuts.isEmpty) return child;

    return Shortcuts(
      shortcuts: shortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          if (onSearch != null)
            OpenSearchIntent: CallbackAction<OpenSearchIntent>(
              onInvoke: (_) {
                onSearch!.call();
                return null;
              },
            ),
          if (onSettings != null)
            OpenSettingsIntent: CallbackAction<OpenSettingsIntent>(
              onInvoke: (_) {
                onSettings!.call();
                return null;
              },
            ),
          if (AppFeatures.moviePilotEnabled && onDiscover != null)
            OpenDiscoverIntent: CallbackAction<OpenDiscoverIntent>(
              onInvoke: (_) {
                onDiscover!.call();
                return null;
              },
            ),
          if (onRefresh != null)
            RefreshIntent: CallbackAction<RefreshIntent>(
              onInvoke: (_) {
                onRefresh!.call();
                return null;
              },
            ),
        },
        child: Focus(autofocus: true, skipTraversal: true, child: child),
      ),
    );
  }
}
