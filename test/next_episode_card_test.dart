import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/widgets/player/next_episode_card.dart';
import 'package:media_client/widgets/player/skip_intro_pill.dart';

void main() {
  const sampleEpisode = EmbyMediaItem(
    id: 'ep2',
    name: '初入秘境',
    type: 'Episode',
    parentIndexNumber: 1,
    indexNumber: 2,
  );

  group('NextEpisodeCard', () {
    testWidgets('renders title, badge, countdown and invokes callbacks',
        (tester) async {
      var played = false;
      var cancelled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: NextEpisodeCard(
                nextEpisode: sampleEpisode,
                countdownSeconds: 8,
                totalCountdownSeconds: 15,
                onPlayNow: () => played = true,
                onCancel: () => cancelled = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('下一集'), findsOneWidget);
      expect(find.text('S1E2'), findsOneWidget);
      expect(find.text('第2集 · 初入秘境'), findsOneWidget);
      expect(find.text('8s'), findsOneWidget);

      await tester.tap(find.text('立即播放'));
      await tester.pump();
      expect(played, isTrue);

      await tester.tap(find.text('取消'));
      await tester.pump();
      expect(cancelled, isTrue);
    });

    testWidgets('renders compact and TV modes with reduced motion enabled',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NextEpisodeCard(
                    nextEpisode: sampleEpisode,
                    countdownSeconds: 5,
                    totalCountdownSeconds: 10,
                    onPlayNow: () {},
                    onCancel: () {},
                    compact: true,
                  ),
                  const SizedBox(height: 12),
                  NextEpisodeCard(
                    nextEpisode: sampleEpisode,
                    countdownSeconds: 5,
                    totalCountdownSeconds: 10,
                    onPlayNow: () {},
                    onCancel: () {},
                    isTv: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('立即播放'), findsNWidgets(2));
      expect(find.text('S1E2'), findsNWidgets(2));
    });
  });

  group('SkipIntroPill', () {
    testWidgets('renders target clock and triggers skip / dismiss',
        (tester) async {
      var skipped = false;
      var dismissed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: SkipIntroPill(
                targetEnd: const Duration(seconds: 90),
                onSkip: () => skipped = true,
                onDismiss: () => dismissed = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('跳过片头'), findsOneWidget);
      expect(find.text('01:30'), findsOneWidget);

      await tester.tap(find.text('跳过片头'));
      await tester.pump();
      expect(skipped, isTrue);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      expect(dismissed, isTrue);
    });

    testWidgets('renders OK hint in TV mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: SkipIntroPill(
                targetEnd: const Duration(seconds: 90),
                onSkip: () {},
                isTv: true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('OK'), findsOneWidget);
    });
  });
}
