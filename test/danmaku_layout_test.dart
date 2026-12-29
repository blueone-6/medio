import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/danmaku/danmaku_layout.dart';
import 'package:media_client/core/player/danmaku/danmaku_models.dart';
import 'package:media_client/widgets/player/danmaku_overlay.dart';

DanmakuItem _comment(
  int id,
  double time,
  String text, {
  DanmakuMode mode = DanmakuMode.scroll,
}) {
  return DanmakuItem(
    id: id,
    timeSeconds: time,
    mode: mode,
    colorValue: 0xFFFFFFFF,
    text: text,
  );
}

void main() {
  group('DanmakuScheduler', () {
    test('keeps all scrolling lanes within configured topAreaFraction', () {
      final scheduler = DanmakuScheduler(
        measureWidth: (text, fontSize) => text.length * fontSize,
      );
      scheduler.setComments([
        for (var i = 0; i < 40; i++) _comment(i, 1.0, '测试弹幕$i'),
      ]);

      const config = DanmakuConfig(
        enabled: true,
        topAreaFraction: 0.40,
        fontSize: 18,
        density: 1.0,
      );
      const viewportHeight = 720.0;
      scheduler.update(
        nowSeconds: 1.05,
        viewportWidth: 1280,
        viewportHeight: viewportHeight,
        config: config,
      );

      expect(scheduler.activeItems, isNotEmpty);
      final laneHeight = config.fontSize * 1.42;
      for (final active in scheduler.activeItems) {
        expect(
          active.y + laneHeight,
          lessThanOrEqualTo(viewportHeight * config.topAreaFraction + 2.0),
        );
      }
      // Excess simultaneous burst items are dropped instead of overlapping.
      expect(scheduler.activeItems.length, lessThan(40));
    });

    test('drops lower-density overflow and suppresses bottom-fixed by default', () {
      final scheduler = DanmakuScheduler(
        measureWidth: (text, fontSize) => text.length * fontSize,
      );
      scheduler.setComments([
        _comment(1, 2.0, '底部弹幕', mode: DanmakuMode.bottom),
        for (var i = 2; i < 20; i++) _comment(i, 2.0, '滚动弹幕$i'),
      ]);

      const lowDensity = DanmakuConfig(
        enabled: true,
        topAreaFraction: 0.45,
        density: 0.35,
        allowBottomFixed: false,
      );
      scheduler.update(
        nowSeconds: 2.05,
        viewportWidth: 1280,
        viewportHeight: 720,
        config: lowDensity,
      );

      expect(
        scheduler.activeItems.where((a) => a.item.mode == DanmakuMode.bottom),
        isEmpty,
      );
      final lowCount = scheduler.activeItems.length;

      scheduler.reset();
      scheduler.update(
        nowSeconds: 2.05,
        viewportWidth: 1280,
        viewportHeight: 720,
        config: lowDensity.copyWith(density: 1.0, allowBottomFixed: true),
      );
      expect(scheduler.activeItems.length, greaterThan(lowCount));
      expect(
        scheduler.activeItems.where((a) => a.item.mode == DanmakuMode.bottom),
        isNotEmpty,
      );
    });

    test('resets cleanly on backward seek and re-emits earlier comments', () {
      final scheduler = DanmakuScheduler(
        measureWidth: (text, fontSize) => text.length * fontSize,
      );
      scheduler.setComments([
        _comment(1, 5.0, '第五秒弹幕'),
        _comment(2, 50.0, '第五十秒弹幕'),
      ]);
      const cfg = DanmakuConfig(enabled: true);

      scheduler.update(
        nowSeconds: 50.1,
        viewportWidth: 1280,
        viewportHeight: 720,
        config: cfg,
      );
      expect(scheduler.activeItems.map((a) => a.item.id), [2]);

      // Seek back to 5.0s
      scheduler.update(
        nowSeconds: 5.05,
        viewportWidth: 1280,
        viewportHeight: 720,
        config: cfg,
      );
      expect(scheduler.activeItems.map((a) => a.item.id), [1]);
    });
  });

  group('DanmakuOverlay widget', () {
    testWidgets('renders CustomPaint when enabled and shrinks when disabled',
        (tester) async {
      final comments = [_comment(1, 1.0, '你好世界')];

      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 450,
            child: DanmakuOverlay(
              comments: comments,
              config: const DanmakuConfig(enabled: false),
              position: const Duration(seconds: 1),
              isPlaying: false,
            ),
          ),
        ),
      );
      final overlayPaint = find.descendant(
        of: find.byType(DanmakuOverlay),
        matching: find.byType(CustomPaint),
      );
      expect(overlayPaint, findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 450,
            child: DanmakuOverlay(
              comments: comments,
              config: const DanmakuConfig(enabled: true),
              position: const Duration(milliseconds: 1100),
              isPlaying: false,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(overlayPaint, findsOneWidget);
    });
  });
}
