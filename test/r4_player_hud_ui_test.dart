import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/danmaku/danmaku_models.dart';
import 'package:media_client/core/player/exo/exo_track_selection.dart';
import 'package:media_client/core/player/exo/video_fit_mode.dart';
import 'package:media_client/core/player/skip_intro_outro.dart';
import 'package:media_client/core/player/subtitle_style_config.dart';
import 'package:media_client/core/player/tv_exo/tv_exo_player.dart';
import 'package:media_client/core/theme/app_colors.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_chapter.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/widgets/loading_indicator.dart';
import 'package:media_client/widgets/player/danmaku_settings_sheet.dart';
import 'package:media_client/widgets/player/exo_player_controls.dart';
import 'package:media_client/widgets/player/next_episode_card.dart';
import 'package:media_client/widgets/player/player_gesture_hud.dart';
import 'package:media_client/widgets/player/player_hud_surface.dart';
import 'package:media_client/widgets/player/player_top_info.dart';
import 'package:media_client/widgets/player/skip_intro_pill.dart';
import 'package:media_client/widgets/player/skip_settings_sheet.dart';
import 'package:media_client/widgets/player/subtitle_style_sheet.dart';
import 'package:media_client/widgets/player/timeline_chapter_preview.dart';
import 'package:media_client/widgets/player/tv_exo_player_controls.dart';

void main() {
  const sampleChapters = <EmbyChapter>[
    EmbyChapter(
      name: '片头',
      startPositionTicks: 0,
      chapterIndex: 0,
      markerType: 'IntroStart',
    ),
    EmbyChapter(
      name: '序幕：星海启航',
      startPositionTicks: 900000000,
      chapterIndex: 1,
      markerType: 'IntroEnd',
    ),
    EmbyChapter(
      name: '尾声',
      startPositionTicks: 24000000000,
      chapterIndex: 2,
      markerType: 'CreditsStart',
    ),
  ];

  const sampleEpisode = EmbyMediaItem(
    id: 'ep-2',
    name: '星尘之路',
    type: 'Episode',
    seriesName: '银河旅人',
    parentIndexNumber: 1,
    indexNumber: 2,
  );

  group('R4 Player HUD & Overlays', () {
    testWidgets('TV HUD enforces 48dp safe margin, 10ft legibility & labeled pills even under light theme',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                PlayerTopInfo(
                  title: '银河旅人 · 第 2 集',
                  subtitle: '第一季',
                  onBack: () {},
                  isTv: true,
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: TvExoPlayerControls(
                    state: const TvExoPlayerState(
                      position: Duration(minutes: 12, seconds: 34),
                      duration: Duration(minutes: 45, seconds: 0),
                      isPlaying: true,
                    ),
                    onPlayPause: () {},
                    onSeek: (_) {},
                    showEpisodeControls: true,
                    hasPreviousEpisode: true,
                    hasNextEpisode: true,
                    onPreviousEpisode: () {},
                    onNextEpisode: () {},
                    onToggleEpisodeList: () {},
                    hasSkipConfig: true,
                    onOpenSkipSettings: () {},
                    danmakuEnabled: true,
                    onOpenDanmakuSettings: () {},
                    onOpenSubtitleStyle: () {},
                    chapters: sampleChapters,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      // 10ft TV labeled tool pills present & readable
      expect(find.text('选集'), findsOneWidget);
      expect(find.text('片头片尾'), findsOneWidget);
      expect(find.text('弹幕 开'), findsOneWidget);
      expect(find.text('字幕'), findsOneWidget);
      // Chapter badge pill shown
      expect(find.text('序幕：星海启航'), findsOneWidget);

      // Verify 48dp TV left safe padding on timestamp
      final posText = tester.widget<Text>(find.text('12:34'));
      expect(posText.style?.fontSize, greaterThanOrEqualTo(16));
      final posRect = tester.getRect(find.text('12:34'));
      expect(posRect.left, greaterThanOrEqualTo(48));

      // Verify TV top title is 10ft legible (>= 20sp)
      final titleText = tester.widget<Text>(find.text('银河旅人 · 第 2 集'));
      expect(titleText.style?.fontSize, greaterThanOrEqualTo(20));
    });

    testWidgets(
        'TV HUD survives 960x540 (1080p@320dpi) and timeline handles D-Pad left/right seek',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final primaryFocus = FocusNode();
      addTearDown(primaryFocus.dispose);
      Duration? soughtTo;
      var playPauseCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.bottomCenter,
              child: TvExoPlayerControls(
                primaryControlFocusNode: primaryFocus,
                state: const TvExoPlayerState(
                  position: Duration(minutes: 5, seconds: 0),
                  duration: Duration(minutes: 20, seconds: 0),
                  isPlaying: true,
                ),
                onPlayPause: () => playPauseCount++,
                onSeek: (pos) => soughtTo = pos,
                showEpisodeControls: true,
                hasPreviousEpisode: true,
                hasNextEpisode: true,
                onPreviousEpisode: () {},
                onNextEpisode: () {},
                onToggleEpisodeList: () {},
                hasSkipConfig: true,
                onOpenSkipSettings: () {},
                danmakuEnabled: true,
                onOpenDanmakuSettings: () {},
                onOpenSubtitleStyle: () {},
                chapters: sampleChapters,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Focus primary Play/Pause button and activate with Select.
      primaryFocus.requestFocus();
      await tester.pump();
      expect(primaryFocus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(playPauseCount, 1);

      // Move Up from Play/Pause to the seek timeline and press Right (+10s).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(soughtTo, const Duration(minutes: 5, seconds: 10));

      // Press Left (-10s from current state position 5:00 -> 4:50).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(soughtTo, const Duration(minutes: 4, seconds: 50));
    });

    testWidgets('Mobile ExoPlayerControls renders cleanly in portrait & landscape at 1.3x text scale',
        (tester) async {
      // Portrait 360x800 with 1.3x text scaling
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Widget buildControls({required bool landscape}) {
        return MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ExoPlayerControls(
                  state: const ExoPlayerControlsStateSnapshot(
                    position: Duration(minutes: 10, seconds: 5),
                    duration: Duration(minutes: 42, seconds: 0),
                    isPlaying: true,
                    volume: 80,
                  ),
                  onPlayPause: () {},
                  onSeekTo: (_) async {},
                  onVolumeChanged: (_) {},
                  muted: false,
                  embySubtitles: const [],
                  nativeTextTracks: const [],
                  audioTracks: const [],
                  currentSubtitle: const ExoSubtitleOff(),
                  onSubtitlePicked: (_) {},
                  currentAudio: null,
                  onAudioPicked: (_) {},
                  speed: 1.25,
                  onRatePicked: (_) {},
                  videoFitMode: VideoFitMode.fit,
                  onVideoFitModePicked: (_) {},
                  readSubtitleOffsetMs: () => 0,
                  onAdjustSubtitleDelay: (_) {},
                  onResetSubtitleDelay: () {},
                  readAudioDelayMs: () => 0,
                  onAdjustAudioDelay: (_) {},
                  onResetAudioDelay: () {},
                  isFullScreen: landscape,
                  onToggleFullScreen: () {},
                  showEpisodeControls: true,
                  hasPreviousEpisode: true,
                  hasNextEpisode: true,
                  onPreviousEpisode: () {},
                  onNextEpisode: () {},
                  onToggleEpisodeList: () {},
                  hasSkipConfig: true,
                  onOpenSkipSettings: () {},
                  danmakuEnabled: true,
                  onOpenDanmakuSettings: () {},
                  onOpenSubtitleStyle: () {},
                  onEnterPip: () {},
                  chapters: sampleChapters,
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildControls(landscape: false));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Landscape 844x390
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpWidget(buildControls(landscape: true));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('1.25x'), findsOneWidget);
    });

    testWidgets('TV PlayerGestureHud scales up for 10ft seek OSD & shows chapter title',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: const Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              children: [
                PlayerGestureHud(
                  visible: true,
                  kind: PlayerGestureHudKind.seek,
                  seekSeconds: 30,
                  seekTarget: Duration(minutes: 15),
                  seekDuration: Duration(minutes: 45),
                  seekChapterTitle: '序幕：星海启航',
                  isTv: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final deltaText = tester.widget<Text>(find.text('+30s'));
      expect(deltaText.style?.fontSize, greaterThanOrEqualTo(20));
      expect(find.text('序幕：星海启航'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('TimelinePreviewTooltip, NextEpisodeCard & SkipIntroPill survive 1.3x scaling without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const TimelinePreviewTooltip(
                    formattedTime: '00:12:30',
                    formattedDuration: '00:45:00',
                    dragging: true,
                    chapterTitle: '序幕：星海启航',
                  ),
                  const SizedBox(height: 16),
                  SkipIntroPill(
                    targetEnd: const Duration(seconds: 90),
                    onSkip: () {},
                    onDismiss: () {},
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: NextEpisodeCard(
                      nextEpisode: sampleEpisode,
                      countdownSeconds: 10,
                      totalCountdownSeconds: 15,
                      onPlayNow: () {},
                      onCancel: () {},
                      compact: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Danmaku, SubtitleStyle, and SeriesSkip sheets open with frosted chrome & zero overflow',
        (tester) async {
      tester.view.physicalSize = const Size(420, 933);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => showDanmakuSettingsSheet(
                      context,
                      initialConfig: const DanmakuConfig(enabled: true),
                      onConfigChanged: (_) {},
                      initialOffsetSeconds: 0,
                      onOffsetChanged: (_) {},
                      matchedTarget: null,
                      commentCount: 0,
                      loading: false,
                      errorMessage: null,
                      initialCandidates: const [],
                      defaultSearchKeyword: '银河旅人',
                      onSearch: (_) async => (
                        animes: const <DanmakuAnimeMatch>[],
                        error: null,
                        requiresAuth: false,
                      ),
                      onSelectEpisode: (_) async {},
                    ),
                    child: const Text('OpenDanmaku'),
                  ),
                  TextButton(
                    onPressed: () => showSubtitleStyleSheet(
                      context,
                      initialFontSize: 48,
                      initialStyle: const SubtitleStyleConfig(),
                      defaultFontSize: 48,
                      onChanged: (_, __) {},
                    ),
                    child: const Text('OpenSubtitle'),
                  ),
                  TextButton(
                    onPressed: () => showSeriesSkipSheet(
                      context,
                      seriesName: '银河旅人',
                      initial: const SeriesSkipConfig(introSkipSeconds: 85),
                      currentPosition: const Duration(seconds: 60),
                      duration: const Duration(minutes: 45),
                    ),
                    child: const Text('OpenSkip'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      for (final trigger in ['OpenDanmaku', 'OpenSubtitle', 'OpenSkip']) {
        await tester.tap(find.text(trigger));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byIcon(Icons.close_rounded).first);
        await tester.pumpAndSettle();
      }
    });

    testWidgets(
        'Cinema player loading overlay & dark theme maintain high contrast under all themes',
        (tester) async {
      double contrastRatio(Color fg, Color bg) {
        final l1 = fg.computeLuminance();
        final l2 = bg.computeLuminance();
        final hi = l1 > l2 ? l1 : l2;
        final lo = l1 > l2 ? l2 : l1;
        return (hi + 0.05) / (lo + 0.05);
      }

      for (final preset in AppThemePreset.values) {
        late ThemeData capturedCinemaTheme;
        late Color capturedDefaultTextColor;
        late Color capturedSpinnerColor;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.fromPreset(preset),
            home: Builder(
              builder: (context) {
                final palette = context.playerColors;
                return Theme(
                  data: playerCinemaTheme(context),
                  child: Scaffold(
                    backgroundColor: Colors.black,
                    body: Builder(
                      builder: (innerCtx) {
                        capturedCinemaTheme = Theme.of(innerCtx);
                        capturedDefaultTextColor =
                            DefaultTextStyle.of(innerCtx).style.color!;
                        capturedSpinnerColor =
                            Theme.of(innerCtx).progressIndicatorTheme.color!;
                        return LoadingIndicator(
                          message: '正在准备播放…',
                          foregroundColor: palette.foreground,
                          indicatorColor: palette.accent,
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pump();

        expect(capturedCinemaTheme.brightness, Brightness.dark,
            reason: 'preset=$preset must lock player to dark brightness');
        expect(
          contrastRatio(capturedDefaultTextColor, Colors.black),
          greaterThanOrEqualTo(10.0),
          reason: 'preset=$preset default text contrast on black',
        );
        expect(
          contrastRatio(capturedSpinnerColor, Colors.black),
          greaterThanOrEqualTo(7.0),
          reason: 'preset=$preset spinner contrast on black',
        );

        final msgWidget = tester.widget<Text>(find.text('正在准备播放…'));
        expect(
          contrastRatio(msgWidget.style!.color!, Colors.black),
          greaterThanOrEqualTo(10.0),
          reason: 'preset=$preset 正在准备播放… text contrast on black',
        );
      }
    });
  });
}
