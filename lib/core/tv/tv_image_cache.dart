import 'package:flutter/widgets.dart';

/// TV image decode / Emby request sizing (display-aligned, low memory).
abstract final class TvImageCache {
  static const backdropRequestMaxWidth = 1280;
  static const backdropRequestMaxHeight = 720;

  /// Logical px → device-pixel cache size for [CachedNetworkImage].
  static int memCachePx(BuildContext context, double logicalSize) {
    if (!logicalSize.isFinite || logicalSize <= 0) return 1;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (!dpr.isFinite || dpr <= 0) return logicalSize.ceil().clamp(1, 4096);
    return (logicalSize * dpr).ceil().clamp(1, 4096);
  }

  /// Emby poster `maxHeight` aligned to on-screen card size (not 320px default).
  static int posterRequestMaxHeight(double displayHeight) {
    if (!displayHeight.isFinite || displayHeight <= 0) return 120;
    return (displayHeight * 1.25).ceil().clamp(120, 240);
  }

  static const _posterAspect = 2 / 3;

  /// Decode/cache at network-request pixel size — avoids upscaling 240px assets
  /// by DPR into 4×–16× larger bitmaps on 1080p/4K TVs.
  static int memCachePosterHeightPx(BuildContext context, double displayHeight) {
    return posterRequestMaxHeight(displayHeight);
  }

  static int memCachePosterWidthPx(BuildContext context, double displayHeight) {
    final h = posterRequestMaxHeight(displayHeight);
    return (h * _posterAspect).ceil();
  }
}
