import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/exo/subtitle_text_parse.dart';
import 'package:media_client/core/player/subtitle_style_config.dart';
import 'package:media_client/widgets/player/exo_subtitle_overlay.dart';
import 'package:media_client/widgets/player/player_subtitle_style.dart';
import 'package:media_client/widgets/player/subtitle_style_sheet.dart';

void main() {
  group('SubtitleStyleConfig', () {
    test('encodes and decodes round-trip with clamping and corrupt fallback', () {
      const defaults = SubtitleStyleConfig();
      expect(defaults.hasOutline, isTrue);
      expect(defaults.hasShadow, isTrue);
      expect(defaults.hasBackgroundBar, isFalse);
      expect(defaults.backgroundColor, Colors.transparent);

      final custom = defaults.copyWith(
        outlineWidth: 3.0,
        shadowBlur: 4.5,
        shadowOpacity: 0.9,
        backgroundOpacity: 0.55,
        bottomOffset: 40.0,
        bold: true,
      );
      expect(SubtitleStyleConfig.decode(custom.encode()), custom);

      final clamped = SubtitleStyleConfig.fromJson({
        'outlineWidth': 99,
        'shadowBlur': -5,
        'shadowOpacity': 3.5,
        'backgroundOpacity': 1.5,
        'bottomOffset': 999,
        'bold': true,
      });
      expect(clamped.outlineWidth, SubtitleStyleConfig.maxOutlineWidth);
      expect(clamped.shadowBlur, SubtitleStyleConfig.minShadowBlur);
      expect(clamped.shadowOpacity, SubtitleStyleConfig.maxShadowOpacity);
      expect(clamped.backgroundOpacity, SubtitleStyleConfig.maxBackgroundOpacity);
      expect(clamped.bottomOffset, SubtitleStyleConfig.maxBottomOffset);
      expect(clamped.bold, isTrue);

      expect(
        SubtitleStyleConfig.decode('{broken json'),
        const SubtitleStyleConfig(),
      );
    });

    test('builds shadows and backend property maps accurately', () {
      const none = SubtitleStyleConfig(
        outlineWidth: 0,
        shadowOpacity: 0,
        backgroundOpacity: 0.5,
        bottomOffset: 70,
        bold: true,
      );
      expect(none.buildTextShadows(), isEmpty);
      final mpv = none.toMpvProperties();
      expect(mpv['sub-border-size'], '0.00');
      expect(mpv['sub-shadow-offset'], '0.00');
      expect(mpv['sub-bold'], 'yes');
      expect(double.parse(mpv['sub-pos']!), lessThan(95.0));

      final native = none.toNativeAndroidArgs(fontScale: 1.2);
      expect(native['backgroundOpacity'], 0.5);
      expect(native['bottomOffset'], 70.0);
      expect(native['bold'], isTrue);
      expect(native['fontScale'], closeTo(1.2, 0.001));

      const full = SubtitleStyleConfig(outlineWidth: 2.0, shadowOpacity: 0.8);
      expect(full.buildTextShadows().length, 13);
    });

    test('PlayerSubtitleStyle updates viewKey and configuration on style change', () {
      const base = SubtitleStyleConfig();
      const raised = SubtitleStyleConfig(
        backgroundOpacity: 0.6,
        bottomOffset: 30,
        bold: true,
      );

      expect(
        PlayerSubtitleStyle.viewKey(76, styleConfig: base),
        isNot(PlayerSubtitleStyle.viewKey(76, styleConfig: raised)),
      );

      final cfg = PlayerSubtitleStyle.configuration(
        fontSize: 52,
        bottomPadding: 76,
        styleConfig: raised,
      );
      expect(cfg.style.fontWeight, FontWeight.w600);
      expect(cfg.style.backgroundColor, isNot(Colors.transparent));
      expect(cfg.padding.bottom, 106);
    });
  });

  group('ExoSubtitleOverlay & SubtitleStyleSheet widgets', () {
    testWidgets('ExoSubtitleOverlay applies background bar and vertical offset',
        (tester) async {
      const cues = [
        ParsedSubtitleCue(
          startMs: 1000,
          endMs: 5000,
          lines: ['测试字幕'],
        ),
      ];
      const styled = SubtitleStyleConfig(
        backgroundOpacity: 0.6,
        bottomOffset: 50,
        bold: true,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 800,
            height: 450,
            child: ExoSubtitleOverlay(
              cues: cues,
              position: Duration(seconds: 2),
              delayMs: 0,
              fontSizeSetting: 42,
              styleConfig: styled,
              viewportWidth: 800,
              viewportHeight: 450,
              videoWidth: 1920,
              videoHeight: 1080,
            ),
          ),
        ),
      );

      expect(find.text('测试字幕'), findsOneWidget);
      final positioned = tester.widget<Positioned>(find.byType(Positioned));
      expect(positioned.bottom, 74.0);
    });

    testWidgets('showSubtitleStyleSheet emits live updates on reset/bold toggle',
        (tester) async {
      double? latestFont;
      SubtitleStyleConfig? latestStyle;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showSubtitleStyleSheet(
                  context,
                  initialFontSize: 50,
                  initialStyle: const SubtitleStyleConfig(outlineWidth: 3.0),
                  defaultFontSize: 48,
                  onChanged: (f, s) {
                    latestFont = f;
                    latestStyle = s;
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('字幕外观'), findsOneWidget);
      expect(find.textContaining('中文字幕预览效果'), findsOneWidget);

      await tester.ensureVisible(find.text('字幕适度加粗'));
      await tester.tap(find.text('字幕适度加粗'));
      await tester.pump();
      expect(latestFont, 50);
      expect(latestStyle?.bold, isTrue);

      await tester.ensureVisible(find.text('恢复默认'));
      await tester.tap(find.text('恢复默认'));
      await tester.pump();
      expect(latestFont, 48);
      expect(latestStyle, const SubtitleStyleConfig());
    });
  });
}
