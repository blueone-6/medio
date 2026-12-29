import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/skip_intro_outro.dart';
import 'package:media_client/models/emby/emby_chapter.dart';

void main() {
  group('SeriesSkipConfig & LRU memory', () {
    test('round-trips JSON and ignores malformed entries', () {
      final map = <String, SeriesSkipConfig>{
        's1': const SeriesSkipConfig(
          introSkipSeconds: 90,
          outroLeadSeconds: 45,
          autoSkipIntro: true,
        ),
        's2': const SeriesSkipConfig(introSkipSeconds: 60),
      };
      final raw = encodeSeriesSkipMemory(map);
      final decoded = decodeSeriesSkipMemory(raw);

      expect(decoded, map);
      expect(decodeSeriesSkipMemory('not json'), isEmpty);
      expect(
        decodeSeriesSkipMemory('{"bad": "value", "empty": {}, "ok": {"intro": 85}}'),
        {'ok': const SeriesSkipConfig(introSkipSeconds: 85)},
      );
    });

    test('evicts oldest entry when exceeding maxEntries and removes empty config',
        () {
      var mem = <String, SeriesSkipConfig>{};
      mem = seriesSkipMemoryWith(
        mem,
        'a',
        const SeriesSkipConfig(introSkipSeconds: 30),
        maxEntries: 2,
      );
      mem = seriesSkipMemoryWith(
        mem,
        'b',
        const SeriesSkipConfig(introSkipSeconds: 40),
        maxEntries: 2,
      );
      // Touch 'a' so 'b' becomes oldest.
      mem = seriesSkipMemoryWith(
        mem,
        'a',
        const SeriesSkipConfig(introSkipSeconds: 35),
        maxEntries: 2,
      );
      mem = seriesSkipMemoryWith(
        mem,
        'c',
        const SeriesSkipConfig(introSkipSeconds: 50),
        maxEntries: 2,
      );

      expect(mem.keys.toList(), ['a', 'c']);

      // Empty config removes entry.
      mem = seriesSkipMemoryWith(
        mem,
        'a',
        const SeriesSkipConfig(),
        maxEntries: 2,
      );
      expect(mem.keys.toList(), ['c']);
    });
  });

  group('resolveIntroWindow', () {
    const dur24m = Duration(minutes: 24);
    final markerChapters = [
      const EmbyChapter(startPositionTicks: 0, markerType: 'IntroStart'),
      const EmbyChapter(
        startPositionTicks: 90 * 10000000,
        markerType: 'IntroEnd',
      ),
    ];

    test('prefers manual seriesConfig over Emby markers', () {
      final win = resolveIntroWindow(
        chapters: markerChapters,
        seriesConfig: const SeriesSkipConfig(introSkipSeconds: 110),
        duration: dur24m,
      );
      expect(
        win,
        const SkipIntroWindow(
          start: Duration.zero,
          end: Duration(seconds: 110),
          fromMarker: false,
        ),
      );
    });

    test('uses Emby IntroStart/IntroEnd markers when manual config is 0', () {
      final win = resolveIntroWindow(
        chapters: markerChapters,
        seriesConfig: const SeriesSkipConfig(),
        duration: dur24m,
      );
      expect(
        win,
        const SkipIntroWindow(
          start: Duration.zero,
          end: Duration(seconds: 90),
          fromMarker: true,
        ),
      );
    });

    test('pairs named intro chapter with next chapter if IntroEnd missing', () {
      final win = resolveIntroWindow(
        chapters: const [
          EmbyChapter(startPositionTicks: 10 * 10000000, name: '片头'),
          EmbyChapter(startPositionTicks: 95 * 10000000, name: '正片'),
        ],
        duration: dur24m,
      );
      expect(
        win,
        const SkipIntroWindow(
          start: Duration(seconds: 10),
          end: Duration(seconds: 95),
          fromMarker: true,
        ),
      );
    });

    test('returns null on short clips (<60s) and clamps overly long manual intro',
        () {
      expect(
        resolveIntroWindow(
          seriesConfig: const SeriesSkipConfig(introSkipSeconds: 30),
          duration: const Duration(seconds: 45),
        ),
        isNull,
      );

      final clamped = resolveIntroWindow(
        seriesConfig: const SeriesSkipConfig(introSkipSeconds: 120),
        duration: const Duration(seconds: 90),
      );
      expect(clamped?.end, const Duration(seconds: 60));
    });
  });

  group('resolveOutroTrigger', () {
    const dur24m = Duration(minutes: 24);
    final chapters = [
      const EmbyChapter(
        startPositionTicks: 1320 * 10000000, // 22:00
        markerType: 'CreditsStart',
      ),
    ];

    test('returns null when there is no next episode', () {
      expect(
        resolveOutroTrigger(
          chapters: chapters,
          seriesConfig: const SeriesSkipConfig(outroLeadSeconds: 90),
          duration: dur24m,
          hasNextEpisode: false,
          autoPlayNext: true,
        ),
        isNull,
      );
    });

    test('priority: manual outroLead > Emby CreditsStart > default 15s', () {
      final manual = resolveOutroTrigger(
        chapters: chapters,
        seriesConfig: const SeriesSkipConfig(outroLeadSeconds: 90),
        duration: dur24m,
        hasNextEpisode: true,
        autoPlayNext: true,
      );
      expect(manual?.isEarlyOutro, isTrue);
      expect(manual?.triggerAt, const Duration(minutes: 22, seconds: 30));

      final marker = resolveOutroTrigger(
        chapters: chapters,
        seriesConfig: const SeriesSkipConfig(),
        duration: dur24m,
        hasNextEpisode: true,
        autoPlayNext: false,
      );
      expect(marker?.isEarlyOutro, isTrue);
      expect(marker?.triggerAt, const Duration(seconds: 1320));

      final tail = resolveOutroTrigger(
        chapters: const [],
        seriesConfig: const SeriesSkipConfig(),
        duration: dur24m,
        hasNextEpisode: true,
        autoPlayNext: true,
      );
      expect(tail?.isEarlyOutro, isFalse);
      expect(tail?.triggerAt, dur24m - defaultNextEpisodeCardLead);
    });
  });

  group('visibility & auto-skip predicates', () {
    const win = SkipIntroWindow(
      start: Duration.zero,
      end: Duration(seconds: 90),
      fromMarker: true,
    );

    test('shouldShowSkipIntroPill respects window, margin, dismissed, skipped',
        () {
      expect(
        shouldShowSkipIntroPill(
          position: const Duration(seconds: 10),
          window: win,
          dismissed: false,
          alreadySkipped: false,
        ),
        isTrue,
      );
      expect(
        shouldShowSkipIntroPill(
          position: const Duration(seconds: 89),
          window: win,
          dismissed: false,
          alreadySkipped: false,
        ),
        isFalse,
      );
      expect(
        shouldShowSkipIntroPill(
          position: const Duration(seconds: 10),
          window: win,
          dismissed: true,
          alreadySkipped: false,
        ),
        isFalse,
      );
    });

    test('shouldAutoSkipIntro blocks mid-episode resume and respects flags', () {
      expect(
        shouldAutoSkipIntro(
          position: const Duration(seconds: 2),
          window: win,
          autoSkipEnabled: true,
          alreadyAutoSkipped: false,
          isResumingMidEpisode: false,
        ),
        isTrue,
      );
      expect(
        shouldAutoSkipIntro(
          position: const Duration(seconds: 2),
          window: win,
          autoSkipEnabled: true,
          alreadyAutoSkipped: false,
          isResumingMidEpisode: true,
        ),
        isFalse,
      );
    });

    test('formatSkipSeconds & formatSkipClock format cleanly', () {
      expect(formatSkipSeconds(0), '关闭');
      expect(formatSkipSeconds(45), '45秒');
      expect(formatSkipSeconds(60), '1分');
      expect(formatSkipSeconds(95), '1分35秒');
      expect(formatSkipClock(const Duration(seconds: 95)), '01:35');
    });
  });
}
