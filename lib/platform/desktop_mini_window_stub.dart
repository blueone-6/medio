import 'dart:ui' show Rect, Size;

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

bool desktopMiniWindowSupported() => false;

Future<DesktopWindowSnapshot?> desktopEnterMiniWindow(Size miniSize) async =>
    null;

Future<void> desktopExitMiniWindow(DesktopWindowSnapshot? snapshot) async {}

Future<void> desktopStartWindowDrag() async {}
