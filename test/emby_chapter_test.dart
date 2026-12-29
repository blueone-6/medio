import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/models/emby/emby_chapter.dart';
import 'package:media_client/models/emby/emby_media_item.dart';

void main() {
  group('EmbyChapter', () {
    test('parses Emby MarkerType IntroStart/IntroEnd/CreditsStart', () {
      final introStart = EmbyChapter.fromJson({
        'StartPositionTicks': 0,
        'Name': 'Opening',
        'MarkerType': 'IntroStart',
      });
      final introEnd = EmbyChapter.fromJson({
        'StartPositionTicks': 900000000, // 90s
        'Name': 'Chapter 2',
        'MarkerType': 'IntroEnd',
      });
      final credits = EmbyChapter.fromJson({
        'StartPositionTicks': 12000000000, // 1200s
        'Name': 'End',
        'MarkerType': 'CreditsStart',
      });

      expect(introStart.isIntroStart, isTrue);
      expect(introStart.startPosition, Duration.zero);
      expect(introEnd.isIntroEnd, isTrue);
      expect(introEnd.startPosition, const Duration(seconds: 90));
      expect(credits.isCreditsStart, isTrue);
      expect(credits.startPosition, const Duration(seconds: 1200));
    });

    test('falls back to Chinese/English chapter names when MarkerType omitted',
        () {
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 0, 'Name': '片头'})
            .isIntroStart,
        isTrue,
      );
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 0, 'Name': 'OP'})
            .isIntroStart,
        isTrue,
      );
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 100, 'Name': 'Opening Theme'})
            .isIntroStart,
        isTrue,
      );
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 100, 'Name': '片尾曲'})
            .isCreditsStart,
        isTrue,
      );
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 100, 'Name': 'Credits'})
            .isCreditsStart,
        isTrue,
      );
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 100, 'Name': 'ED'})
            .isCreditsStart,
        isTrue,
      );
      expect(
        EmbyChapter.fromJson({'StartPositionTicks': 100, 'Name': '正片'})
            .isIntroStart,
        isFalse,
      );
    });

    test('tolerates malformed ticks and missing fields', () {
      final c1 = EmbyChapter.fromJson({'StartPositionTicks': -500});
      final c2 = EmbyChapter.fromJson({'startPositionTicks': '600000000'});
      final c3 = EmbyChapter.fromJson({});

      expect(c1.startPositionTicks, 0);
      expect(c2.startPosition, const Duration(seconds: 60));
      expect(c3.startPositionTicks, 0);
      expect(c3.name, isNull);
      expect(c3.markerType, isNull);
    });

    test('EmbyMediaItem parses and sorts Chapters ascending', () {
      final item = EmbyMediaItem.fromJson({
        'Id': 'ep1',
        'Name': '第1集',
        'Type': 'Episode',
        'Chapters': [
          {'StartPositionTicks': 12000000000, 'Name': 'Credits'},
          {'StartPositionTicks': 0, 'Name': 'Intro'},
          {'StartPositionTicks': 900000000, 'MarkerType': 'IntroEnd'},
        ],
      });

      expect(item.chapters, isNotNull);
      expect(item.chapters!.length, 3);
      expect(item.chapters!.map((c) => c.startPositionTicks).toList(), [
        0,
        900000000,
        12000000000,
      ]);
      // Preserves original Emby JSON array index after sorting.
      expect(item.chapters!.map((c) => c.chapterIndex).toList(), [1, 2, 0]);
    });

    test('displayTitle filters bare timestamps and falls back to marker labels',
        () {
      expect(
        const EmbyChapter(startPositionTicks: 0, name: '00:05:00').displayTitle,
        isNull,
      );
      expect(
        const EmbyChapter(
          startPositionTicks: 0,
          name: '00:00:00',
          markerType: 'IntroStart',
        ).displayTitle,
        '片头',
      );
      expect(
        const EmbyChapter(
          startPositionTicks: 0,
          name: '序章',
          imageTag: 'abc',
          chapterIndex: 0,
        ).hasImage,
        isTrue,
      );
    });
  });
}
