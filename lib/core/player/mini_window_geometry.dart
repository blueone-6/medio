/// Pure-Dart geometry helpers for Windows always-on-top mini-window sizing
/// and Android Picture-in-Picture (PiP) aspect-ratio clamping.
library;

import 'dart:ui' show Size;

/// Default logical width of the desktop floating mini-window.
const double defaultMiniWindowWidth = 480.0;

/// Minimum logical size allowed while in desktop mini-window mode.
const Size desktopMiniWindowMinSize = Size(320.0, 180.0);

/// Android's `PictureInPictureParams.Builder.setAspectRatio` throws
/// `IllegalArgumentException` outside `[0.418410, 2.39]`.
const double androidPipMinAspect = 0.42;
const double androidPipMaxAspect = 2.39;

/// Computes an aspect-matched desktop mini-window size clamped to sensible
/// floating proportions (`360–540` width, `200–340` height).
Size computeMiniWindowSize({
  int? videoWidth,
  int? videoHeight,
  double targetWidth = defaultMiniWindowWidth,
}) {
  final clampedW = targetWidth.clamp(360.0, 540.0).toDouble();
  final double aspect;
  if (videoWidth != null &&
      videoHeight != null &&
      videoWidth > 0 &&
      videoHeight > 0) {
    aspect = (videoWidth / videoHeight).clamp(1.2, 2.4).toDouble();
  } else {
    aspect = 16.0 / 9.0;
  }
  final rawH = clampedW / aspect;
  final clampedH = rawH.clamp(200.0, 340.0).toDouble();
  return Size(clampedW.roundToDouble(), clampedH.roundToDouble());
}

/// Returns a safe `(numerator, denominator)` aspect-ratio pair guaranteed to
/// satisfy Android's PiP bounds (`[0.42, 2.39]`).
({int width, int height}) computeAndroidPipAspectRatio({
  int? videoWidth,
  int? videoHeight,
}) {
  if (videoWidth == null ||
      videoHeight == null ||
      videoWidth <= 0 ||
      videoHeight <= 0) {
    return (width: 16, height: 9);
  }
  final aspect = (videoWidth / videoHeight)
      .clamp(androidPipMinAspect, androidPipMaxAspect)
      .toDouble();
  const base = 1000;
  return (width: (aspect * base).round(), height: base);
}
