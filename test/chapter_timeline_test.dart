import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/chapter_timeline.dart';
import 'package:media_client/core/player/skip_intro_outro.dart';
import 'package:media_client/models/emby/emby_chapter.dart';
import 'package:media_client/widgets/player/player_gesture_hud.dart';
import 'package:media_client/widgets/player/timeline_chapter_preview.dart';

void main() {
  const dur20m = Duration(minutes: 20);
  const chapters = <EmbyChapter>[
    EmbyChapter(
      startPositionTicks: 0,
      name: '片头',
      markerType: 'IntroStart',
      chapterIndex: 0,
    ),
    EmbyChapter(
      startPositionTicks: 90 * 10000000, // 01:30
      name: '第一幕：山门风起',
      markerType: 'IntroEnd',
      imageTag: 'tag1',
      chapterIndex: 1,
    ),
    EmbyChapter(
      startPositionTicks: 600 * 10000000, // 10:00
      name: '第二幕：秘境试炼',
      imageTag: 'tag2',
      chapterIndex: 2,
    ),
    EmbyChapter(
      startPositionTicks: 1110 * 10000000, // 18:30
      name: '片尾',
      markerType: 'CreditsStart',
      chapterIndex: 3,
    ),
  ];

  group('computeChapterTicks & highlight ranges', () {
    test('skips edge ticks and deduplicates close ticks preferring markers', () {
      final raw = <EmbyChapter>[
        const EmbyChapter(startPositionTicks: 0, name: 'Start'),
        const EmbyChapter(startPositionTicks: 90 * 10000000, name: 'Ch 2'),
        const EmbyChapter(
          startPositionTicks: 91 * 10000000,
          markerType: 'IntroEnd',
        ),
        const EmbyChapter(startPositionTicks: 600 * 10000000, name: 'Mid'),
        const EmbyChapter(startPositionTicks: 1199 * 10000000, name: 'End'),
      ];

      final ticks = computeChapterTicks(chapters: raw, duration: dur20m);
      expect(ticks.length, 2);
      expect(ticks[0].isMarker, isTrue);
      expect(ticks[0].fraction, closeTo(91 / 1200, 0.001));
      expect(ticks[1].isMarker, isFalse);
      expect(ticks[1].fraction, closeTo(0.5, 0.001));
    });

    test('computes intro and early-outro highlight ranges', () {
      const intro = SkipIntroWindow(
        start: Duration.zero,
        end: Duration(seconds: 90),
        fromMarker: false,
      );
      final ranges = computeTimelineHighlightRanges(
        introWindow: intro,
        outroTrigger: (
          triggerAt: const Duration(minutes: 18, seconds: 30),
          isEarlyOutro: true,
        ),
        duration: dur20m,
      );

      expect(ranges.length, 2);
      expect(ranges[0].kind, TimelineRangeKind.intro);
      expect(ranges[0].startFraction, 0.0);
      expect(ranges[0].endFraction, closeTo(90 / 1200, 0.001));
      expect(ranges[1].kind, TimelineRangeKind.outro);
      expect(ranges[1].startFraction, closeTo(1110 / 1200, 0.001));
      expect(ranges[1].endFraction, 1.0);
    });
  });

  group('chapterAtPosition & previewLabelForPosition', () {
    test('resolves active chapter and manual intro/outro fallback labels', () {
      const intro = SkipIntroWindow(
        start: Duration.zero,
        end: Duration(seconds: 90),
        fromMarker: true,
      );
      const outro = (
        triggerAt: Duration(minutes: 18, seconds: 30),
        isEarlyOutro: true,
      );

      expect(
        previewLabelForPosition(
          chapters: chapters,
          introWindow: intro,
          outroTrigger: outro,
          position: const Duration(seconds: 30),
        ),
        '片头',
      );
      expect(
        previewLabelForPosition(
          chapters: chapters,
          introWindow: intro,
          outroTrigger: outro,
          position: const Duration(minutes: 5),
        ),
        '第一幕：山门风起',
      );
      expect(
        previewLabelForPosition(
          chapters: chapters,
          introWindow: intro,
          outroTrigger: outro,
          position: const Duration(minutes: 12),
        ),
        '第二幕：秘境试炼',
      );
      expect(
        previewLabelForPosition(
          chapters: chapters,
          introWindow: intro,
          outroTrigger: outro,
          position: const Duration(minutes: 19),
        ),
        '片尾',
      );

      // Manual intro/outro without chapter metadata still labels 片头 / 片尾.
      expect(
        previewLabelForPosition(
          chapters: const [],
          introWindow: intro,
          outroTrigger: outro,
          position: const Duration(seconds: 20),
        ),
        '片头',
      );
      expect(
        previewLabelForPosition(
          chapters: const [],
          introWindow: intro,
          outroTrigger: outro,
          position: const Duration(minutes: 19),
        ),
        '片尾',
      );
    });

    test('computeTooltipLeft clamps cleanly to both track edges', () {
      expect(
        computeTooltipLeft(fraction: 0.0, trackWidth: 400, tooltipWidth: 168),
        4.0,
      );
      expect(
        computeTooltipLeft(fraction: 1.0, trackWidth: 400, tooltipWidth: 168),
        228.0,
      );
      expect(
        computeTooltipLeft(fraction: 0.5, trackWidth: 400, tooltipWidth: 168),
        116.0,
      );
    });
  });

  group('TimelineChapterTrackOverlay & TimelinePreviewTooltip widgets', () {
    testWidgets('renders ticks and tooltip with chapter title', (tester) async {
      final ticks = computeChapterTicks(chapters: chapters, duration: dur20m);
      final ranges = computeTimelineHighlightRanges(
        introWindow: const SkipIntroWindow(
          start: Duration.zero,
          end: Duration(seconds: 90),
          fromMarker: true,
        ),
        duration: dur20m,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 320,
                  height: 24,
                  child: TimelineChapterTrackOverlay(
                    ticks: ticks,
                    highlightRanges: ranges,
                    playedFraction: 0.3,
                  ),
                ),
                const SizedBox(height: 16),
                const TimelinePreviewTooltip(
                  formattedTime: '10:00',
                  formattedDuration: '20:00',
                  dragging: true,
                  chapterTitle: '第二幕：秘境试炼',
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(TimelineChapterTrackOverlay), findsOneWidget);
      expect(find.text('第二幕：秘境试炼'), findsOneWidget);
      expect(find.text('10:00 / 20:00'), findsOneWidget);
    });

    testWidgets('PlayerGestureHud displays seek chapter title', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              children: [
                PlayerGestureHud(
                  visible: true,
                  kind: PlayerGestureHudKind.seek,
                  seekSeconds: 30,
                  seekTarget: Duration(minutes: 10),
                  seekDuration: dur20m,
                  seekChapterTitle: '第二幕：秘境试炼',
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('+30s'), findsOneWidget);
      expect(find.text('第二幕：秘境试炼'), findsOneWidget);
      expect(find.text('00:10:00 / 00:20:00'), findsOneWidget);
    });
  });
}
