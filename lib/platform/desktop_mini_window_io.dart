import 'dart:io' show Platform;
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:window_manager/window_manager.dart';

import 'desktop_fullscreen.dart';

/// Saved pre-mini-window desktop frame state so exiting mini-window restores
/// the exact position, size, and maximized/fullscreen state.
class DesktopWindowSnapshot {
  const DesktopWindowSnapshot({
    required this.bounds,
    required this.wasMaximized,
    required this.wasFullScreen,
  });

  final Rect bounds;
  final bool wasMaximized;
  final bool wasFullScreen;
}

bool desktopMiniWindowSupported() {
  if (kIsWeb) return false;
  return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}

/// Enters an always-on-top, frameless compact mini-window and returns a
/// snapshot of the previous window state to restore later.
Future<DesktopWindowSnapshot?> desktopEnterMiniWindow(Size miniSize) async {
  if (!desktopMiniWindowSupported()) return null;
  await windowManager.ensureInitialized();

  final wasFullScreen = await desktopIsFullScreen();
  if (wasFullScreen) {
    await desktopSetFullScreen(false);
    await Future<void>.delayed(const Duration(milliseconds: 24));
  }
  final wasMaximized = await windowManager.isMaximized();
  if (wasMaximized) {
    await windowManager.unmaximize();
    await Future<void>.delayed(const Duration(milliseconds: 24));
  }

  final bounds = await windowManager.getBounds();
  final snapshot = DesktopWindowSnapshot(
    bounds: bounds,
    wasMaximized: wasMaximized,
    wasFullScreen: wasFullScreen,
  );

  await windowManager.setMinimumSize(const Size(320, 180));
  if (Platform.isWindows) {
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
  }
  await windowManager.setSize(miniSize);
  await windowManager.setAlwaysOnTop(true);
  return snapshot;
}

/// Restores normal window chrome, removes always-on-top, and restores the
/// saved [snapshot] bounds/state.
Future<void> desktopExitMiniWindow(DesktopWindowSnapshot? snapshot) async {
  if (!desktopMiniWindowSupported()) return;
  await windowManager.ensureInitialized();

  await windowManager.setAlwaysOnTop(false);
  if (Platform.isWindows) {
    await windowManager.setTitleBarStyle(TitleBarStyle.normal);
  }
  await windowManager.setMinimumSize(const Size(640, 420));

  if (snapshot != null) {
    if (snapshot.bounds.width >= 320 && snapshot.bounds.height >= 240) {
      await windowManager.setBounds(snapshot.bounds);
    }
    if (snapshot.wasMaximized) {
      await windowManager.maximize();
    } else if (snapshot.wasFullScreen) {
      await desktopSetFullScreen(true);
    }
  }
}

/// Initiates native window drag (used by the frameless mini-window overlay).
Future<void> desktopStartWindowDrag() async {
  if (!desktopMiniWindowSupported()) return;
  await windowManager.ensureInitialized();
  await windowManager.startDragging();
}
