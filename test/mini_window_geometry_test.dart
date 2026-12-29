import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/mini_window_geometry.dart';
import 'package:media_client/widgets/player/mini_window_overlay.dart';

void main() {
  group('Mini window & Android PiP geometry', () {
    test('computeMiniWindowSize respects video aspect and clamps bounds', () {
      final standard = computeMiniWindowSize(videoWidth: 1920, videoHeight: 1080);
      expect(standard.width, 480);
      expect(standard.height, 270);

      final ultrawide = computeMiniWindowSize(videoWidth: 3840, videoHeight: 1600);
      expect(ultrawide.width, 480);
      expect(ultrawide.height, 200);

      final fallback = computeMiniWindowSize();
      expect(fallback.width, 480);
      expect(fallback.height, 270);

      final oversized = computeMiniWindowSize(targetWidth: 999);
      expect(oversized.width, 540);
    });

    test('computeAndroidPipAspectRatio clamps extreme ratios to Android PiP bounds', () {
      final std = computeAndroidPipAspectRatio(videoWidth: 1920, videoHeight: 1080);
      expect(std.width / std.height, closeTo(16 / 9, 0.01));

      final ultraWide =
          computeAndroidPipAspectRatio(videoWidth: 3840, videoHeight: 800);
      expect(ultraWide.width / ultraWide.height, lessThanOrEqualTo(androidPipMaxAspect));

      final tall =
          computeAndroidPipAspectRatio(videoWidth: 400, videoHeight: 1920);
      expect(tall.width / tall.height, greaterThanOrEqualTo(androidPipMinAspect));

      final fallback = computeAndroidPipAspectRatio(videoWidth: 0, videoHeight: 0);
      expect(fallback.width, 16);
      expect(fallback.height, 9);
    });
  });

  group('MiniWindowOverlay widget', () {
    testWidgets('triggers double-tap exit and renders progress hairline',
        (tester) async {
      var exited = false;
      var toggled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              height: 270,
              child: MiniWindowOverlay(
                title: '凡人修仙传 第124集',
                isPlaying: true,
                progressFraction: 0.42,
                onStartDrag: () {},
                onTogglePlayPause: () => toggled = true,
                onExitMiniWindow: () => exited = true,
                onClosePlayer: () {},
              ),
            ),
          ),
        ),
      );

      // Double-tap restores the normal window.
      await tester.tap(find.byType(MiniWindowOverlay));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byType(MiniWindowOverlay));
      await tester.pumpAndSettle();

      expect(exited, isTrue);
      expect(toggled, isFalse);
    });
  });
}
