import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../core/tv/tv_remote_actions.dart';
import '../core/logging/app_log.dart';
import '../core/logging/perf.dart';
import '../core/player/apply_emby_subtitle.dart';
import '../core/player/bogus_position_guard.dart';
import '../core/player/chapter_timeline.dart';
import '../core/player/cold_start_gate.dart';
import '../core/player/danmaku/danmaku_session_controller.dart';
import '../core/player/mini_window_geometry.dart';
import '../core/player/seek_step.dart';
import '../core/player/seek_verification.dart';
import '../core/player/skip_intro_outro.dart';
import '../core/player/stall_classification.dart';
import '../core/player/subtitle_style_config.dart';
import '../core/player/player_subtitle_visibility.dart';
import '../core/player/select_embedded_subtitle.dart';
import '../core/player/subtitle_switch_queue.dart';
import '../core/player/subtitle_render_mode.dart';
import '../core/player/subtitle_mpv_probe.dart';
import '../core/player/player_subtitle_position.dart';
import '../core/player/episode_navigation.dart';
import '../core/player/playback_resume.dart';
import '../core/player/playback_prewarm.dart';
import '../core/player/reopen_backoff.dart';
import '../core/player/player_codec_error.dart';
import '../core/player/player_av_sync.dart';
import '../core/player/player_network_error.dart';
import '../core/player/player_http_headers.dart';
import '../core/player/android_video_output_ready.dart';
import '../core/player/player_home_refresh.dart';
import '../core/player/player_video_controller_config.dart';
import '../core/player/player_audio_speed.dart';
import '../core/player/dolby_playback.dart';
import '../core/player/player_volume_memory.dart';
import '../core/player/prefetch_suspend.dart';
import '../core/player/player_subtitle_delay.dart';
import '../core/player/player_mpv_properties.dart';
import '../core/player/external_cdn_headers.dart';
import '../core/player/netdisk_transport.dart';
import '../core/player/netdisk_types.dart';
import '../integrations/mp_facade.dart';
import '../models/emby/emby_media_item.dart';
import '../models/emby/emby_playback_info.dart';
import '../models/emby/emby_subtitle_option.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_colors.dart';
import '../platform/desktop_fullscreen.dart';
import '../platform/desktop_mini_window.dart';
import '../providers/settings_provider.dart';
import '../providers/emby_provider.dart';
import '../services/emby_service.dart';
import '../services/playback_preferences_service.dart';
import '../utils/player_route.dart';
import '../widgets/error_view.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/player/buffering_indicator.dart';
import '../widgets/player/danmaku_overlay.dart';
import '../widgets/player/mini_window_overlay.dart';
import '../widgets/player/subtitle_style_sheet.dart';
import '../widgets/player/next_episode_card.dart';
import '../widgets/player/player_controls.dart';
import '../widgets/player/player_episode_panel.dart';
import '../widgets/player/player_hud_surface.dart';
import '../widgets/player/player_top_info.dart';
import '../widgets/player/player_gesture.dart';
import '../widgets/player/player_subtitle_style.dart';
import '../widgets/player/skip_intro_pill.dart';
import '../widgets/player/skip_settings_sheet.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.itemId,
    this.hintPositionTicks,
    this.hintPlayedPercentage,
  });

  final String itemId;
  final int? hintPositionTicks;

  /// Route resume hint (0–100) from item UserData; used with [hintPositionTicks]
  /// to decide whether a resume position is still worth seeking to.
  final double? hintPlayedPercentage;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver, BufferingFeedbackMixin<PlayerScreen> {
  static const _chromeHideDelay = Duration(seconds: 4);

  /// Carries landscape preference across [context.replace] when switching episodes.
  static bool _preserveAndroidLandscapeOnNextOpen = false;

  late Player _player;
  EmbyService? _emby;
  VideoController? _controller;
  EmbyPlaybackInfo? _info;
  bool _loading = true;
  String? _error;
  bool _showChrome = true;
  bool _desktopFullscreen = false;
  bool _androidLandscape = false;
  bool _orientationChangeInProgress = false;
  Timer? _progressTimer;
  Timer? _chromeIdleTimer;
  StreamSubscription<dynamic>? _playerErrorSub;
  StreamSubscription<dynamic>? _completedSub;
  VoidCallback? _cancelAndroidResumeGuard;

  /// Prevents _bootstrap from running more than once per State.
  bool _bootstrapped = false;

  /// True after playback completed and we reported PlaybackStopped to Emby.
  /// If the user seeks back and plays again, we need to re-report PlaybackStarted.
  bool _playbackReportedStopped = false;

  /// Tracks an in-flight Progress HTTP call so exit can await it before Stopped.
  Future<void>? _progressReportInFlight;

  /// Last position sent to Emby; fallback when the player is torn down before exit.
  int? _lastReportedPositionTicks;

  /// Current media item info (fetched during bootstrap for episode navigation).
  EmbyMediaItem? _currentItem;

  /// Auto-play next episode state.
  bool _showNextEp = false;
  EmbyMediaItem? _nextEpisode;
  Timer? _nextEpCountdownTimer;
  int _nextEpCountdown = 5;
  int _nextEpCountdownTotal = 5;
  bool _nextEpIsEarlyOutro = false;
  bool _nextEpCardDismissed = false;
  bool _nextEpWarmRequested = false;

  /// Intro / outro skip state.
  SeriesSkipConfig _seriesSkipConfig = const SeriesSkipConfig();
  SkipIntroWindow? _introWindow;
  ({Duration triggerAt, bool isEarlyOutro})? _outroTrigger;
  Duration? _lastSkipResolvedDuration;
  bool _introPillVisible = false;
  bool _introPillDismissed = false;
  bool _introAutoSkipped = false;
  bool _skipToastVisible = false;
  Duration? _skipToastUndoTarget;
  Timer? _skipToastTimer;
  bool _resumingMidEpisode = false;

  /// Danmaku session coordinator (DandanPlay auto-match + restrained overlay).
  late final DanmakuSessionController _danmaku;

  /// WYSIWYG subtitle appearance state.
  late double _subtitleFontSize;
  late SubtitleStyleConfig _subtitleStyleConfig;

  /// Windows / desktop always-on-top mini-window state.
  bool _isMiniWindow = false;
  bool _miniWindowBusy = false;
  DesktopWindowSnapshot? _miniWindowSnapshot;

  /// Episode navigation state.
  final ValueNotifier<bool> _episodeListOpenNotifier =
      ValueNotifier<bool>(false);
  List<EmbyMediaItem>? _episodes;
  bool _hasPrevEpisode = false;
  bool _hasNextEpisode = false;

  /// Tracks the last seek time to suppress auto-play-next false positives
  /// triggered by mpv spurious "completed" events during seeks.
  DateTime _lastSeekAt = DateTime.now();

  /// Last user-requested seek target. mpv can briefly report the SeekHead EOF
  /// position before settling at the requested target, so progress reporting
  /// needs the intended target to reject that transient jump.
  Duration? _lastUserSeekTarget;
  DateTime? _lastUserSeekAt;

  /// Active desktop seek perf span (`player_seek`) and the first position
  /// observed near the seek target, used to confirm keyframe-seek advancement
  /// and dismiss the buffering pill as soon as playback resumes.
  PerfSpan? _seekPerfSpan;
  Duration? _seekLandedAnchor;
  bool _seekKeyframeAdvanced = false;
  static const _shortExactSeekThreshold = Duration(seconds: 15);

  /// Deadline until which a near-end "completion" is treated as the spurious
  /// EOF that follows a subtitle switch on a strm-over-CDN MKV, while the
  /// verified recovery is still running. Null when playback is healthy.
  DateTime? _subtitleEofRecoveryUntil;

  /// Monotonic token: bumped every time a subtitle-switch EOF recovery starts,
  /// so a stale in-flight recovery loop never clears a newer one's window.
  int _subtitleEofRecoveryToken = 0;

  /// Most recent plausible mid-file position and when it was observed.
  ///
  /// Used by [_onPlaybackCompleted] to tell a spurious "position ≈ duration"
  /// EOF (CDN byte-range failure during resume/open) from a genuine end-of-
  /// media completion — a genuine end plays through the whole distance, a
  /// spurious one jumps to the end almost instantly.
  Duration? _lastConfirmedPosition;
  DateTime? _lastConfirmedPositionAt;

  /// Prevents exiting fullscreen in dispose() when switching episodes.
  bool _episodeSwitching = false;

  double? _preMuteVolume;
  final ValueNotifier<int> _volumeShowToken = ValueNotifier<int>(0);
  final ValueNotifier<int> _gestureSeekPreview = ValueNotifier<int>(0);

  /// Precise volume target between async setVolume calls (absorbed from
  /// Kazumi's `preciseVolume`): rapid keyboard autorepeat / gesture deltas
  /// must not read-modify-write through the asynchronously-updating
  /// [Player.state.volume] or steps get lost. Re-synced by the volume stream.
  double? _volumeAdjustAnchor;

  /// Persists volume changes (debounced) so the next session/episode restores
  /// the last level instead of mpv's default 100.
  StreamSubscription<double>? _volumePersistSub;
  Timer? _volumePersistTimer;
  static const _volumePersistDelay = Duration(seconds: 1);

  /// Latest requested prefetch-suspension state; a queued write applies this
  /// value when it runs, so rapid lifecycle flips cannot reorder.
  bool _prefetchSuspendWanted = false;

  /// Serializes prefetch property writes (same idiom as [_fullscreenOpChain]).
  Future<void> _prefetchWriteChain = Future<void>.value();

  /// 长按方向键快进/快退的状态。
  DateTime? _arrowHoldStart;
  int _arrowHoldDirection = 0; // 0=无, -1=左, 1=右
  int _arrowAccumulatedSeconds = 0; // 累计偏移秒数
  Duration? _arrowSeekBasePos; // 按键按下时的播放位置
  bool _arrowIsLongPress = false; // 是否触发了 KeyRepeatEvent
  Timer? _arrowSeekDelayTimer; // 短按延迟提交定时器
  bool get _arrowSeekActive =>
      _arrowHoldStart != null || _arrowAccumulatedSeconds != 0;

  /// Overlapping `window_manager.setFullScreen` calls can freeze the Flutter view on Windows
  /// while media_kit keeps decoding — run all fullscreen mutations strictly one-after-another.
  Future<void> _fullscreenOpChain = Future<void>.value();

  /// Active bootstrap span. Closed when the first non-zero playback position
  /// is observed (= true "first frame" indication from mpv).
  PerfSpan? _bootstrapSpan;
  StreamSubscription<Duration>? _firstFrameWatch;
  bool _firstFrameReported = false;

  /// Separate first-frame trace for F-A1 baseline (`player_first_frame`).
  PerfSpan? _firstFramePerfSpan;
  StreamSubscription<VideoParams>? _videoParamsFirstFrameSub;
  bool _firstFramePerfDone = false;

  /// Invoked by resume guard / video-params when bootstrap can drop the overlay.
  VoidCallback? _trySettleFirstFrame;

  /// True once the Android Surface is attached **and** media_kit_video's
  /// widListener seek(state.position) has settled (~120 ms wait). Drives the
  /// loading-mask gate so the overlay doesn't drop while the screen is still
  /// black or about to re-seek. Non-Android sets this to true right after
  /// `_ensureVideoOutputReady` since there is no late-attach race.
  bool _surfaceAttachSettled = false;

  /// Captured while [context] is still mounted — safe for [dispose].
  ProviderContainer? _riverpodContainer;

  /// True once mpv reports a position that crosses the resume target (or
  /// crosses 50 ms for fresh playback). Drives the loading-mask gate.
  bool _positionFirstFrameReady = false;

  Timer? _bootstrapTimeoutTimer;

  /// Stall detector: fires after the loading mask drops. If the position
  /// hasn't advanced past [_stallThreshold] within [_stallDelay], the stream
  /// is stuck (e.g. CDN stalled after first frame) and we trigger recovery.
  Timer? _stallCheckTimer;
  static const _stallDelay = Duration(seconds: 5);
  static const _stallThreshold = Duration(milliseconds: 100);

  /// Progress past the first-frame position that proves decoding continued.
  static const _startupAdvance = Duration(seconds: 1);

  /// How long a fresh open may sit at its first-frame position (cold CDN /
  /// first byte-range fetch) before the stall detector is allowed to re-open.
  static const _coldStartGrace = Duration(seconds: 20);

  /// Position and wall-clock time of the first frame on a fresh (non-resume)
  /// open. Until the position advances past it by [_startupAdvance], the 5 s
  /// stall check must not re-open: mpv echoes its first `time-pos` (~1.4 s)
  /// while the demuxer is still resolving the first byte range. Cleared once
  /// playback advances, a user seeks, or the grace expires.
  ({Duration pos, DateTime at})? _coldStartGate;

  /// Stall recovery retry counter. Limits how many times we re-bootstrap
  /// after a CDN stall before giving up and surfacing an error. Each recovery
  /// re-resolves the CDN URL, so a transient stall is fixed by attempt 1-2;
  /// a persistently bad CDN edge should not loop forever.
  static const _maxStallRecoveryAttempts = 2;
  int _stallRecoveryAttempts = 0;

  /// True while [_runStallRecovery] is re-opening the stream. Guards against a
  /// second concurrent recovery (e.g. two user seeks in a row each tripping the
  /// seek verification / stall detector) racing the in-flight stop→open cycle.
  bool _stallRecoveryInProgress = false;

  /// True while playback is paused because the app paused it on the user's
  /// behalf (play/pause toggle, app backgrounding). The stall detector uses it
  /// to tell a deliberate pause apart from a silent CDN stall, which also
  /// leaves mpv in a paused-like (not playing, not buffering) state.
  bool _userPaused = false;

  /// Player-state subscriptions driving the in-player buffering pill.
  ///
  /// mpv's own `buffering` flag only covers cache underruns. A seek resolving
  /// on a cold CDN can pin `time-pos` at the target with the cache flag already
  /// healthy (production: 6 s pinned, `buffering=false`), which looks frozen to
  /// the viewer — so the pill also listens to the position stream and treats a
  /// seek that has not advanced past its target as "waiting".
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<Duration>? _positionFeedbackSub;
  bool _bufferingFeedbackWaiting = false;

  /// Consecutive failed recovery re-opens. Drives the backoff between
  /// `stop()` and the next open: rapid re-opens against the same CDN URL
  /// trip its per-URL connection management (production logs: seven opens
  /// in ~12s, all fast-refused, success only ~13s after the first failure).
  /// Reset when a first frame confirms a re-open actually worked.
  int _consecutiveReopenFailures = 0;
  int _reopenBackoffGeneration = 0;

  /// Verifies that a user-requested seek actually landed in mpv. Remote MKV
  /// sources can silently reject byte-range seeks, after which the UI briefly
  /// shows the requested target before mpv falls back to the old position.
  Timer? _userSeekVerificationTimer;
  static const _userSeekVerificationDelay = Duration(seconds: 5);
  static const _userSeekVerificationTolerance = Duration(seconds: 2);

  /// Set when retry/error aborts an in-flight bootstrap.
  bool _bootstrapCancelled = false;

  EmbyPlaybackInfo? _pendingSubtitlePb;

  /// Cancels the deferred subtitle re-fetch (see [_refetchSubtitlesIfNeeded]).
  bool _subtitleRefetchCancelled = false;

  /// Resume position for manual retry / recovery (ticks); overrides [hintPositionTicks].
  int? _resumeTicksOverride;

  /// Localhost bounded-range proxy URL currently handed to mpv, when the
  /// resolved CDN is a throttled netdisk CDN (Quark). Unregistered on the next
  /// open / dispose so the signed upstream URL doesn't linger.
  String? _activeProxyUrl;

  static const _maxNetworkRecoveryAttempts = 3;

  int _networkRecoveryAttempts = 0;
  bool _networkRecoveryInProgress = false;
  int _networkRecoveryGeneration = 0;
  bool _reconnecting = false;
  bool _leavingPlayer = false;
  bool _codecFallbackAttempted = false;
  bool _codecFallbackInProgress = false;

  /// Wall-clock time when mpv started playback. Used by the position guard to
  /// detect the bogus "position ≈ duration" state mpv reports when opening MKV
  /// strm streams on a cold CDN cache: mpv reads the SeekHead at EOF to learn
  /// the duration but cannot seek back to 0, so it reports a position near the
  /// end while nothing has actually played.
  DateTime? _playbackStartedAt;

  /// Non-null when the current session is a **resume** - mpv legitimately
  /// jumps here via `--start`, so a position near the end is expected and not
  /// treated as bogus. Null means fresh playback, where position ≈ duration
  /// shortly after start is the MKV SeekHead artifact we guard against.
  Duration? _resumeTargetForGuard;

  /// True once the position guard has force-corrected a bogus position via
  /// seek(0). Prevents repeated seek(0) attempts within one session. Only
  /// gates the guard's seek - does NOT affect [_isFreshPlaybackPositionBogus].
  bool _bogusPositionCorrected = false;

  /// Wall-clock time of the last bogus-position corrective seek. mpv queues
  /// seeks until its initial load completes, so the position can stay bogus
  /// for a few seconds after the seek before it applies — the stall detector
  /// waits out [_bogusSeekGrace] instead of re-bootstrapping a stream that is
  /// still loading (that re-bootstrap itself is what triggered the CDN
  /// re-open failure storm; see [_consecutiveReopenFailures]).
  DateTime? _bogusPositionCorrectedAt;
  static const _bogusSeekGrace = Duration(seconds: 4);

  /// True once mpv has reported a position that is clearly legitimate (non-
  /// trivial, within the playable range, and consistent with elapsed wall-clock
  /// time). Until this latch fires, suspicious positions near the end of the
  /// file are treated as the MKV SeekHead artifact and suppressed from
  /// progress/completion reporting. This replaces the old behavior where
  /// [_bogusPositionCorrected] disabled all future detection after a single
  /// seek(0), allowing persistent bogus positions through on cold CDN streams.
  bool _legitimatePositionSeen = false;

  /// Previous position sample from the guard's stream subscription. Used to
  /// require real advancement before a resume-session position latches
  /// [_legitimatePositionSeen]: mpv echoes the `--start` target in its
  /// position property before any data flows, and that echo must not count
  /// as confirmed playback (observed: "legitimate position observed
  /// (pos=141s)" right after a recovery re-open that never rendered a frame).
  Duration? _prevGuardSample;

  /// Watches the position stream during early playback and force-seeks to 0
  /// when mpv reports the bogus "position ≈ duration" state on fresh strm
  /// playback. Cancels itself once the bogus state is corrected.
  StreamSubscription<Duration>? _positionGuardSub;

  /// Auto-retry counter for "Failed to open" errors during bootstrap. The
  /// go-emby2openlist plugin resolves MediaSource lazily: the first
  /// PlaybackInfo may return before the strm is resolved (subs=0/1), so mpv
  /// can't open the stream. A single auto-retry gives the plugin time to
  /// finish resolving, and the second attempt succeeds (subs=2+).
  int _openRetryAttempts = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _riverpodContainer ??= ProviderScope.containerOf(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final playerSvc = ref.read(playerServiceProvider);
    playerSvc.disposePlayer();
    _player = playerSvc.player;
    final initialSettings = ref.read(settingsServiceProvider);
    // On desktop, create VideoController immediately so ANGLE/D3D GPU texture
    // initialization (~300ms) overlaps with PlaybackInfo + 307 CDN resolution
    // instead of running serially after PlaybackInfo lands.
    if (!isAndroidMobileUi) {
      _controller = VideoController(
        _player,
        configuration: videoControllerConfiguration(
          hardwareDecoding: initialSettings.hardwareDecoding,
          onEmulator: false,
        ),
      );
    }
    _subtitleFontSize = initialSettings.subtitleFontSize;
    _subtitleStyleConfig = initialSettings.subtitleStyleConfig;
    _danmaku = DanmakuSessionController(
      settings: initialSettings,
      service: ref.read(danmakuServiceProvider),
    );
    unawaited(_applyMpvSubtitleStyle());
    _bindPlayerErrorListener();
    _bindBufferingFeedback();
    unawaited(_bootstrap());
    if (isAndroidMobileUi) {
      unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
      if (_preserveAndroidLandscapeOnNextOpen) {
        _preserveAndroidLandscapeOnNextOpen = false;
        _androidLandscape = true;
        unawaited(SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]));
      } else {
        unawaited(SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]));
      }
    }
  }

  bool get _canDesktopFullscreen =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  void _cancelNetworkRecovery() {
    _networkRecoveryGeneration++;
    _networkRecoveryInProgress = false;
    _reconnecting = false;
  }

  // ── Android background prefetch suspension (absorbed from Kazumi) ──
  //
  // Android blocks network access for backgrounded apps; a prefetching mpv
  // demuxer then burns through ffmpeg's reconnect/segment retries and marks
  // the stream EOF, leaving playback permanently stuck once foregrounded.
  // Suspending the prefetch window before the freeze keeps buffered data
  // intact; restoring it after resume lets playback continue cleanly.

  /// Serializes prefetch writes; a queued write applies the latest wanted
  /// state, so rapid lifecycle flips cannot reorder.
  Future<void> _setPrefetchSuspended(bool suspended) {
    _prefetchSuspendWanted = suspended;
    final done = Completer<void>();
    _prefetchWriteChain = _prefetchWriteChain.then((_) async {
      try {
        await _player.applyPrefetchSuspend(_prefetchSuspendWanted);
      } catch (e) {
        // The player may already be disposing (episode switch / exit); the
        // next lifecycle flip re-applies on the live player.
        AppLog.instance.d('Player', 'prefetch suspend write skipped: $e');
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (!isAndroidMobileUi) return;
    if (state == AppLifecycleState.paused) {
      // Queue the suspend first so a rapid pause→resume cannot order the
      // restore before the suspend (Kazumi's ordering).
      unawaited(_setPrefetchSuspended(true));
      if (_player.state.playing) {
        unawaited(_pauseForBackground());
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_setPrefetchSuspended(false));
    }
  }

  /// Pause and flush the Emby progress before the process is frozen, so the
  /// server holds an accurate resume point for the frozen period.
  Future<void> _pauseForBackground() async {
    _userPaused = true;
    try {
      await _player.pause();
    } catch (_) {}
    try {
      await _reportProgress(flushing: true);
    } catch (_) {}
  }

  Duration? _effectivePlaybackPosition() {
    try {
      final pos = _player.state.position;
      if (pos <= Duration.zero) return _collapsedPositionTarget(pos);
      // Suppress the bogus "position ≈ duration" state mpv reports on fresh
      // strm playback with a cold CDN cache - reporting it would mark the
      // episode as watched at 100% even though nothing actually played.
      if (_isFreshPlaybackPositionBogus(pos)) return null;
      // A spurious "position ≈ duration" EOF (CDN byte-range failure) would
      // otherwise be reported as 100% watched on exit / progress. Fall back to
      // the last confirmed mid-file position.
      final recoverTo = _implausibleEndJumpTarget(pos, _player.state.duration);
      if (recoverTo != null) return recoverTo;
      // A collapsed position (mpv reset time-pos to ~0 while the CDN hangs
      // after a seek/stall recovery) must not wipe the user's real place in
      // the file either — fall back to the last confirmed position.
      return _collapsedPositionTarget(pos) ?? pos;
    } catch (_) {
      return null;
    }
  }

  /// Last confirmed mid-file position when mpv's position has implausibly
  /// collapsed relative to it (see [collapsedPositionRecoveryTarget]).
  /// Null when the live position is plausible.
  Duration? _collapsedPositionTarget(Duration pos) {
    final target = collapsedPositionRecoveryTarget(
      pos: pos,
      confirmedPos: _lastConfirmedPosition,
      confirmedAge: _lastConfirmedPositionAt == null
          ? null
          : DateTime.now().difference(_lastConfirmedPositionAt!),
      userSeekTarget: _lastUserSeekTarget,
      userSeekAge: _lastUserSeekAt == null
          ? null
          : DateTime.now().difference(_lastUserSeekAt!),
    );
    if (target != null) {
      AppLog.instance.w(
        'Player',
        'position collapsed (pos=${pos.inMilliseconds}ms) - '
            'using last confirmed ${target.inSeconds}s instead',
      );
    }
    return target;
  }

  int? _capturePlaybackPositionTicks() {
    final pos = _effectivePlaybackPosition();
    if (pos == null) return null;
    return (pos.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
  }

  /// If [pos] is an implausible jump to ≈duration — i.e. the last confirmed
  /// mid-file position was not near the end, yet [pos] is at/near the end far
  /// faster than the current playback rate could have covered that content
  /// distance — returns that confirmed position as the recovery target.
  /// Returns null when the position is a plausible result of actual playback.
  ///
  /// The rate matters: the confirmed position stops refreshing inside the
  /// near-end window (it must not latch a bogus EOF), so a 1x assumption would
  /// mistake the last ~8% of every 1.25x+ session for a spurious jump and pin
  /// the progress bar (and Emby progress) there until the end.
  ///
  /// A spurious EOF (CDN byte-range failure during resume/open) still has
  /// wall-time << content-time even at the fastest offered rate, so passing the
  /// live rate keeps that detection intact.
  Duration? _implausibleEndJumpTarget(Duration pos, Duration dur) {
    final userSeekTarget = _lastUserSeekTarget;
    final userSeekAt = _lastUserSeekAt;
    return implausibleEndJumpTarget(
      pos: pos,
      duration: dur,
      confirmedPos: _lastConfirmedPosition,
      confirmedAge: _lastConfirmedPositionAt == null
          ? null
          : DateTime.now().difference(_lastConfirmedPositionAt!),
      userSeekTarget: userSeekTarget,
      userSeekAge: userSeekAt == null
          ? null
          : DateTime.now().difference(userSeekAt),
      playbackRate: _player.state.rate,
    );
  }

  /// Detects the bogus "position ≈ duration" state on fresh **and** resume
  /// playback.
  ///
  /// Root cause: mpv's MKV demuxer reads the SeekHead/Duration at EOF to
  /// determine the file structure. On a cold CDN cache the byte-range seek
  /// back to 0 (or to the resume target) may fail, leaving mpv reporting
  /// position ≈ duration while no real playback happens. The user exits after
  /// a few seconds, but the reported position makes Emby think the episode
  /// was fully watched.
  ///
  /// Returns false after a legitimate position has been observed (latched via
  /// [_legitimatePositionSeen]).
  ///
  /// Until a legitimate position is seen, positions near the end of the file
  /// are treated as bogus:
  /// 1. Duration known (> 30s): position >= 90% of duration is bogus, unless
  ///    it's a resume session and the position is near the resume target.
  /// 2. Duration unknown: a position beyond what could plausibly have been
  ///    played in the elapsed wall-clock time (at ~2x speed) is bogus.
  /// Thin wrapper over [classifyFreshPlaybackPosition]: keeps the
  /// `_legitimatePositionSeen` latch and its logging as side effects here so
  /// the decision core stays a pure function (see bogus_position_guard.dart).
  ///
  /// [sustained] marks a position sample that advanced from the previous
  /// stream sample (see [_prevGuardSample]). For resume sessions, a position
  /// matching `--start` may just be mpv echoing the start target before any
  /// data flows; only a sustained sample — or a landed user seek — may latch
  /// the guard.
  bool _isFreshPlaybackPositionBogus(Duration pos, {bool sustained = false}) {
    if (_legitimatePositionSeen) return false;
    final started = _playbackStartedAt;
    if (started == null) return false;

    final now = DateTime.now();
    final userSeekTarget = _lastUserSeekTarget;
    final userSeekAge = _lastUserSeekAt == null
        ? null
        : now.difference(_lastUserSeekAt!);
    final verdict = classifyFreshPlaybackPosition(
      pos: pos,
      duration: _player.state.duration,
      elapsed: now.difference(started),
      resumeTarget: _resumeTargetForGuard,
      userSeekTarget: userSeekTarget,
      userSeekAge: userSeekAge,
    );
    if (verdict == FreshPositionVerdict.legitimate) {
      // Only positions *near the resume target* can be `--start` echoes
      // (mpv publishes the target in its position property before any data
      // flows). A legitimate position far past the window means real
      // playback covered the distance — always honest.
      final resumeEcho = _resumeTargetForGuard != null &&
          (pos - _resumeTargetForGuard!).abs() <= const Duration(seconds: 60);
      final seekLanded = userSeekTarget != null &&
          userSeekAge != null &&
          userSeekAge <= const Duration(seconds: 15) &&
          (pos - userSeekTarget).abs() <= const Duration(seconds: 5);
      if (resumeEcho && !sustained && !seekLanded) {
        // Resume-target echo without advancement: not bogus, but not
        // confirmed playback either.
        return false;
      }
      _legitimatePositionSeen = true;
      AppLog.instance.d(
        'Player',
        'legitimate position observed (pos=${pos.inSeconds}s) '
            '- bogus guard disarmed',
      );
      return false;
    }
    return verdict == FreshPositionVerdict.bogus;
  }

  /// Installs a one-shot watcher that force-seeks to the resume target (or 0
  /// for fresh playback) when mpv reports the bogus "position ≈ duration"
  /// state, recovering playback instead of leaving the user stuck at the end
  /// of the file.
  void _installPositionGuard() {
    _positionGuardSub?.cancel();
    _prevGuardSample = null;
    AppLog.instance.d(
      'Player',
      'position guard armed: fresh=${_resumeTargetForGuard == null} '
          'startedAt=${_playbackStartedAt?.toIso8601String()}',
    );
    _positionGuardSub = _player.stream.position.listen((pos) {
      if (!mounted) return;
      final sustained = _prevGuardSample != null && pos > _prevGuardSample!;
      _prevGuardSample = pos;
      if (_isFreshPlaybackPositionBogus(pos, sustained: sustained)) {
        if (_bogusPositionCorrected) return;
        _bogusPositionCorrected = true;
        _bogusPositionCorrectedAt = DateTime.now();
        final seekTarget = _resumeTargetForGuard ?? Duration.zero;
        AppLog.instance.w(
          'Player',
          'bogus position detected (pos=${pos.inSeconds}s '
              'dur=${_player.state.duration.inSeconds}s '
              'resume=${_resumeTargetForGuard?.inSeconds}s) - '
              'seeking to ${seekTarget.inSeconds}s to recover',
        );
        _lastSeekAt = DateTime.now();
        unawaited(_player.seek(seekTarget));
        return;
      }
      // Track the latest plausible mid-file position (skipping near-end /
      // bogus values) so a later spurious EOF can be distinguished from a
      // genuine completion by _onPlaybackCompleted, and so a collapsed
      // position can be clamped back to it (see _collapsedPositionTarget).
      if (pos > const Duration(seconds: 5) &&
          !isPlaybackNearEnd(pos, _player.state.duration)) {
        _lastConfirmedPosition = pos;
        _lastConfirmedPositionAt = DateTime.now();
      }
    });
  }

  /// Detects playback stalls where position stops advancing (e.g. CDN stream
  /// stalled after initial buffer, or a seek target that cannot be reached).
  /// Runs as a continuous monitor: every [_stallDelay], checks if position has
  /// advanced from the base. A delivered pause (play/pause, backgrounding) is
  /// authoritative; a pending seek/resume that is still resolving on a cold
  /// byte range (see [_pendingSeekContext]) is given its resolution grace
  /// before recovery. Anything else that froze is treated as a CDN stall.
  void _installStallDetector() {
    _stallCheckTimer?.cancel();
    var basePos = _player.state.position;
    // Guard against bogus basePos (mpv SeekHead artifact): if the position
    // is impossible given the elapsed wall-clock time, treat it as 0 so the
    // detector doesn't mistake "stuck at bogus position" for "user paused
    // at a real position".
    if (_isFreshPlaybackPositionBogus(basePos)) {
      AppLog.instance.w(
        'Player',
        'stall detector: suppressing bogus basePos=${basePos.inMilliseconds}ms, '
            'using 0 instead',
      );
      basePos = Duration.zero;
    }
    AppLog.instance.d(
      'Player',
      'stall detector armed: delay=${_stallDelay.inSeconds}s '
          'attempts=$_stallRecoveryAttempts/$_maxStallRecoveryAttempts '
          'basePos=${basePos.inMilliseconds}ms',
    );
    _stallCheckTimer = Timer(_stallDelay, () {
      if (!mounted || _leavingPlayer || _error != null) return;
      final pos = _player.state.position;
      // If the current position is bogus (mpv SeekHead artifact), the
      // position guard may not have fired because mpv paused and stopped
      // emitting position stream events. Force-seek to 0/resume target here
      // to recover playback — this is the fallback when the position guard
      // can't trigger on its own.
      if (_isFreshPlaybackPositionBogus(pos)) {
        if (!_bogusPositionCorrected) {
          _bogusPositionCorrected = true;
          _bogusPositionCorrectedAt = DateTime.now();
          final seekTarget = _resumeTargetForGuard ?? Duration.zero;
          AppLog.instance.w(
            'Player',
            'stall detector: bogus pos=${pos.inSeconds}s detected during '
                'stall check - force seeking to ${seekTarget.inSeconds}s '
                '(position guard may have missed it due to paused stream)',
          );
          _lastSeekAt = DateTime.now();
          unawaited(_player.seek(seekTarget));
          _rearmStallDetectorAfterSeek();
          return;
        }
        // The corrective seek may still be queued: mpv applies seeks only
        // after its initial load completes, and the position can stay bogus
        // for a few seconds in the meantime. Re-bootstrapping this early
        // throws away a stream that is still loading, and the re-open itself
        // trips the CDN's per-URL connection management (observed in
        // production: seek(0) → re-bootstrap 1.5s later → "Failed to open"
        // storm for ~13s). Wait out the grace window first.
        final correctedAt = _bogusPositionCorrectedAt;
        final sinceCorrectedSeek = correctedAt == null
            ? null
            : DateTime.now().difference(correctedAt);
        if (sinceCorrectedSeek != null &&
            sinceCorrectedSeek < _bogusSeekGrace) {
          AppLog.instance.w(
            'Player',
            'stall detector: bogus pos=${pos.inSeconds}s persists '
                '${sinceCorrectedSeek.inSeconds}s after corrective seek '
                '(grace=${_bogusSeekGrace.inSeconds}s) - re-checking '
                'before re-bootstrap',
          );
          _installStallDetector();
          return;
        }
        // seek(0) was already attempted but position is still bogus — mpv
        // rejected the seek because it's still loading the file (media_kit's
        // open() returns before mpv finishes loading). Trigger a full
        // re-bootstrap which re-resolves the CDN URL and re-opens the stream,
        // giving go-emby2openlist time to finish resolving the strm.
        AppLog.instance.w(
          'Player',
          'stall detector: bogus pos=${pos.inSeconds}s persists after '
              'seek(0) - mpv likely rejected seek during load, '
              'triggering re-bootstrap',
        );
        unawaited(_handlePlaybackStall());
        return;
      }
      // A fresh open can sit at its first-frame position while the demuxer
      // resolves the first byte range (netdisk strm redirect chains routinely
      // take longer than the 5 s stall window). mpv already published that
      // position, so the loading mask is gone and the detector would re-open a
      // stream that is merely warming up — the production "起播后马上重连".
      // Wait for real advancement, bounded by the cold-start grace.
      final coldStart = _coldStartGate;
      if (coldStart != null) {
        final sinceFirstFrame = DateTime.now().difference(coldStart.at);
        final verdict = inspectColdStartGate(
          pos: pos,
          firstFramePos: coldStart.pos,
          elapsedSinceFirstFrame: sinceFirstFrame,
          startupAdvance: _startupAdvance,
          grace: _coldStartGrace,
        );
        if (verdict == ColdStartVerdict.warmingUp) {
          AppLog.instance.d(
            'Player',
            'stall detector: playback has not advanced past its first frame '
                '(pos=${pos.inMilliseconds}ms '
                'firstFrame=${coldStart.pos.inMilliseconds}ms '
                'elapsed=${sinceFirstFrame.inSeconds}s '
                'buffering=${_player.state.buffering}) - deferring recovery',
          );
          _installStallDetector();
          return;
        }
        _coldStartGate = null;
      }

      final advance = pos - basePos;

      final kind = classifyStalledPlayback(
        position: pos,
        basePosition: basePos,
        playing: _player.state.playing,
        buffering: _player.state.buffering,
        userPaused: _userPaused,
        advanceThreshold: _stallThreshold,
      );

      // Position has advanced enough — playback is healthy. Re-arm with
      // the new base so we keep monitoring (catches stalls that develop
      // mid-playback or after a seek). Genuine advancement also refills the
      // recovery retry budget, so a transient stall that recovered and then
      // played on doesn't count against a later one.
      if (kind == StalledPlaybackKind.advancing) {
        if (_stallRecoveryAttempts != 0) {
          _stallRecoveryAttempts = 0;
        }
        _installStallDetector();
        return;
      }

      // A pause the user actually asked for (or that app backgrounding caused)
      // legitimately holds the position still — re-arm without recovering.
      // Anything else is a silent stall (e.g. the CDN dropped the connection
      // and mpv ended up not playing and not buffering) and must be recovered.
      if (kind == StalledPlaybackKind.userPaused) {
        _installStallDetector();
        return;
      }

      // A seek — the user's slider/arrow seek, or the resume seek applied by
      // the last open/re-open — may still be resolving on a cold CDN byte
      // range. mpv echoes the seek target as `time-pos` immediately, so a
      // position pinned at the target with no advance is indistinguishable
      // from a stall unless the pending seek context is consulted. Defer to
      // the seek-resolution verdict while it is still resolving; a freeze
      // after the position already advanced past the target still recovers.
      final pendingSeek = _pendingSeekContext();
      if (pendingSeek != null) {
        final sinceSeek = DateTime.now().difference(pendingSeek.at);
        final seekVerdict = verifySeekResolution(
          pos: pos,
          target: pendingSeek.target,
          elapsedSinceSeek: sinceSeek,
          buffering: _player.state.buffering,
          tolerance: _userSeekVerificationTolerance,
        );
        if (seekVerdict == SeekResolutionVerdict.keepWaiting) {
          AppLog.instance.d(
            'Player',
            'stall detector: seek still resolving '
            '(pos=${pos.inSeconds}s target=${pendingSeek.target.inSeconds}s '
            'elapsed=${sinceSeek.inSeconds}s '
            'buffering=${_player.state.buffering}) - deferring recovery',
          );
          _installStallDetector();
          return;
        }
      }

      AppLog.instance.w(
        'Player',
        'stall detected: pos=${pos.inMilliseconds}ms '
            'advance=${advance.inMilliseconds}ms '
            'buffering=${_player.state.buffering} '
            'playing=${_player.state.playing} '
            'userPaused=$_userPaused '
            'after ${_stallDelay.inSeconds}s - attempting recovery',
      );
      _handlePlaybackStall();
    });
  }

  void _cancelStallDetector() {
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
  }

  /// Records the first-frame position of a fresh open so the stall detector can
  /// tell a cold-start buffer apart from a genuine freeze.
  ///
  /// Resume opens (and opens whose first frame only arrived via the safety
  /// timeout) are skipped: the former is covered by [_pendingSeekContext], the
  /// latter has no confirmed frame to compare against.
  void _captureColdStartGate({Duration? resumeAt, required String reason}) {
    if (reason == 'timeout' ||
        (resumeAt != null && resumeAt > Duration.zero)) {
      _coldStartGate = null;
      return;
    }
    _coldStartGate = (pos: _player.state.position, at: DateTime.now());
  }

  void _cancelUserSeekVerification() {
    _userSeekVerificationTimer?.cancel();
    _userSeekVerificationTimer = null;
  }

  void _scheduleUserSeekVerification(Duration target) {
    _cancelUserSeekVerification();
    _userSeekVerificationTimer = Timer(_userSeekVerificationDelay, () {
      _verifyUserSeek(target);
    });
  }

  /// Re-checks a user seek until it lands or is declared stuck.
  ///
  /// While the seek is plausibly still resolving on a cold CDN
  /// ([SeekResolutionVerdict.keepWaiting]) we simply re-arm and wait — re-opening
  /// the stream here is what made every slow-but-successful seek look like a
  /// "reconnect". Only a genuinely stuck seek ([SeekResolutionVerdict.recover])
  /// triggers the disruptive re-open.
  void _verifyUserSeek(Duration target) {
    if (!mounted || _leavingPlayer || _error != null) return;
    // A newer user seek (e.g. keyboard arrows right after a slider drag)
    // supersedes the one that armed this verification: the live position
    // reflects the newer target, and comparing it against the stale one
    // would falsely trigger a disruptive re-open. The newer seek arms its
    // own verification; a stale one must simply be dropped.
    if (isStaleSeekVerification(
      target: target,
      latestUserSeekTarget: _lastUserSeekTarget,
    )) {
      return;
    }
    // Keyframe seek already landed near `target` and confirmed real playback
    // advancement (even if the nearest keyframe was a few seconds before
    // `target`), so there is nothing left to recover.
    if (_seekKeyframeAdvanced) return;
    // A deliberate pause holds the position still — never "recover" a paused
    // stream out from under the user.
    if (_userPaused) return;

    final pos = _effectivePlaybackPosition() ?? _player.state.position;
    final seekAt = _lastUserSeekAt;
    final elapsedSinceSeek =
        seekAt == null ? Duration.zero : DateTime.now().difference(seekAt);
    final verdict = verifySeekResolution(
      pos: pos,
      target: target,
      elapsedSinceSeek: elapsedSinceSeek,
      buffering: _player.state.buffering,
      tolerance: _userSeekVerificationTolerance,
    );
    switch (verdict) {
      case SeekResolutionVerdict.landed:
        return;
      case SeekResolutionVerdict.keepWaiting:
        _userSeekVerificationTimer = Timer(_userSeekVerificationDelay, () {
          _verifyUserSeek(target);
        });
        return;
      case SeekResolutionVerdict.recover:
        AppLog.instance.w(
          'Player',
          'user seek did not land (pos=${pos.inSeconds}s '
              'target=${target.inSeconds}s '
              'elapsed=${elapsedSinceSeek.inSeconds}s '
              'buffering=${_player.state.buffering}) - re-opening at target',
        );
        unawaited(_handlePlaybackStall(resumeAt: target));
        return;
    }
  }

  /// Re-arm the stall detector after a seek. A short delay gives mpv time
  /// to buffer the new position before we start checking for stalls —
  /// otherwise the brief post-seek buffering (buffering=true, position
  /// not yet advancing) would be mistaken for a CDN stall.
  void _rearmStallDetectorAfterSeek() {
    _stallCheckTimer?.cancel();
    _stallCheckTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _leavingPlayer || _error != null) return;
      _installStallDetector();
    });
  }

  void _markUserSeek(Duration target) {
    final now = DateTime.now();
    _lastSeekAt = now;
    _lastUserSeekTarget = target;
    _lastUserSeekAt = now;
    _seekLandedAnchor = null;
    _seekKeyframeAdvanced = false;
    _seekPerfSpan?.end(extraContext: {'outcome': 'superseded'});
    _seekPerfSpan = PerfTracer.start(
      'player_seek',
      context: {
        'itemId': widget.itemId,
        'targetMs': target.inMilliseconds,
      },
    );
    // A user seek supersedes the fresh-open warm-up gate: the next freeze is
    // judged by the seek verifier, not by the first-frame position.
    _coldStartGate = null;
    // A deliberate user seek is fresh intent, not a stall the app failed to
    // recover from — refill the stall-recovery budget so repeated seeks never
    // accumulate toward the give-up / _failPlayback limit.
    _stallRecoveryAttempts = 0;
    // Any new user seek invalidates a pending landing verification: its
    // target and elapsed reference no longer describe THIS seek.
    _cancelUserSeekVerification();
  }

  void _observeSeekProgress(Duration pos) {
    final target = _lastUserSeekTarget;
    if (target == null || _seekKeyframeAdvanced) return;
    // Keyframe seeks (`hr-seek=no`) may land a few seconds before or after
    // `target`. mpv often echoes `target` immediately before snapping to the
    // earlier keyframe, so reset the anchor downward when `pos < anchor`
    // instead of waiting for playback to crawl back up past the echoed target.
    if ((pos - target).abs() > const Duration(seconds: 12)) return;
    final anchor = _seekLandedAnchor;
    if (anchor == null || pos < anchor) {
      _seekLandedAnchor = pos;
      return;
    }
    if (pos - anchor >= const Duration(milliseconds: 300) &&
        !_player.state.buffering) {
      _seekKeyframeAdvanced = true;
      _seekPerfSpan?.end(extraContext: {'landedMs': pos.inMilliseconds});
      _seekPerfSpan = null;
    }
  }

  /// Target and wall-clock time of the most recent seek the player must not
  /// mistake for a stall: the latest user seek, or the resume seek applied by
  /// the last open/re-open (`mpv --start`), whichever is newer.
  ///
  /// The resume branch matters: a re-open clears the user-seek fields while its
  /// own resume seek is still resolving against a cold byte range. Without it
  /// the re-open's pinned position (mpv echoes the start target immediately)
  /// looks like a brand-new stall and triggers another re-open — the
  /// production "one seek → two or three re-opens" cascade.
  ({Duration target, DateTime at})? _pendingSeekContext() {
    final userTarget = _lastUserSeekTarget;
    final userAt = _lastUserSeekAt;
    final startedAt = _playbackStartedAt;
    if (userTarget != null &&
        userAt != null &&
        (startedAt == null || userAt.isAfter(startedAt))) {
      return (target: userTarget, at: userAt);
    }
    final resumeTarget = _resumeTargetForGuard;
    if (resumeTarget != null && startedAt != null) {
      return (target: resumeTarget, at: startedAt);
    }
    return null;
  }

  /// Toggles play/pause on the user's behalf, tracking [_userPaused] so the
  /// stall detector can distinguish this deliberate pause from a silent stall.
  void _togglePlayPause() {
    if (_player.state.playing) {
      _userPaused = true;
      unawaited(_player.pause());
    } else {
      _userPaused = false;
      unawaited(_player.play());
      // The paused detector keeps the position at which the user paused as its
      // base. If its 5 s timer happens to fire right after resuming (production:
      // Pause 22:28:58 → stall detected 22:28:59), the position has not had
      // time to move and the app re-opens a stream that is perfectly fine.
      // Start a fresh window on resume.
      _installStallDetector();
      // Likewise, a pause taken during the cold-start warm-up must not spend
      // that grace while nothing is playing: restart it from the resume point.
      final coldStart = _coldStartGate;
      if (coldStart != null) {
        _coldStartGate = (pos: _player.state.position, at: DateTime.now());
      }
    }
    _syncBufferingFeedback();
    _onUserInteraction();
  }

  Future<void> _seekTo(Duration target) async {
    final current = _sanitizedSeekBase();
    final exact = (target - current).abs() < _shortExactSeekThreshold;
    _cancelUserSeekVerification();
    _markUserSeek(target);
    _gestureSeekPreview.value = 0;
    _onSeekAfterPlaybackStopped(target);
    await _player.seekWithPrecision(target, exact: exact);
    _rearmStallDetectorAfterSeek();
    _scheduleUserSeekVerification(target);
  }

  /// Recovery for a playback stall: re-opens the stream at the current
  /// position (0 for fresh playback). Resets the bootstrap state and re-runs
  /// the full bootstrap flow, which re-resolves the CDN URL and re-opens
  /// the stream with fresh options.
  ///
  /// Single-flight: a second request while a recovery is already re-opening the
  /// stream is dropped. Two concurrent stop→open cycles race each other
  /// (interleaved bootstrap, two PlaySessionIds, torn-down timers/subs) and fail
  /// the playback — the exact "two seeks in a row" failure this guards against.
  Future<void> _handlePlaybackStall({Duration? resumeAt}) async {
    if (!mounted || _leavingPlayer) return;
    if (_stallRecoveryInProgress) {
      AppLog.instance.d(
        'Player',
        'stall recovery already in flight - ignoring '
        '(resumeAt=${resumeAt?.inSeconds}s)',
      );
      return;
    }
    _stallRecoveryInProgress = true;
    try {
      await _runStallRecovery(resumeAt: resumeAt);
    } finally {
      _stallRecoveryInProgress = false;
    }
  }

  Future<void> _runStallRecovery({Duration? resumeAt}) async {
    final pb = _info;
    if (pb == null) return;

    // Limit stall recovery retries to avoid infinite loops when the CDN edge
    // is persistently bad. Each attempt re-resolves the CDN URL; if it still
    // stalls after _maxStallRecoveryAttempts, surface an error so the user
    // can retry manually (which starts a fresh session counter).
    if (_stallRecoveryAttempts >= _maxStallRecoveryAttempts) {
      AppLog.instance.e(
        'Player',
        'stall recovery exhausted: $_stallRecoveryAttempts/$_maxStallRecoveryAttempts '
            '- giving up',
      );
      await _failPlayback('播放停滞，请重试或切换播放源');
      return;
    }
    _stallRecoveryAttempts++;
    _cancelUserSeekVerification();

    // Recovery re-opens the stream automatically — clear any stale user-pause
    // latch so a later frozen position isn't excused as a deliberate pause.
    _userPaused = false;

    final recoveryPosition = resumeAt ?? _effectivePlaybackPosition();
    _resumeTicksOverride = recoveryPosition == null
        ? null
        : (recoveryPosition.inMicroseconds * 10).clamp(0, 1 << 62).toInt();

    // Carry the recovery position into the confirmed-position tracker
    // (computed before stop(), while the duration is still valid): if the
    // re-open collapses (mpv resets time-pos to ~0 while the CDN hangs),
    // the exit/stop report and any further recovery fall back to it instead
    // of wiping the user's real place in the file (observed in production:
    // seek to 141s → recovery re-open → Stopped reported at 0.04s). Fresh
    // recoveries keep the old reset so early positions aren't compared
    // against a stale value.
    if (recoveryPosition != null &&
        recoveryPosition > const Duration(seconds: 5) &&
        !isPlaybackNearEnd(recoveryPosition, _player.state.duration)) {
      _lastConfirmedPosition = recoveryPosition;
      _lastConfirmedPositionAt = DateTime.now();
    } else {
      _lastConfirmedPosition = null;
      _lastConfirmedPositionAt = null;
    }

    _cancelStallDetector();
    _cancelProgressReporting();
    _cancelNetworkRecovery();
    _completedSub?.cancel();
    _completedSub = null;
    _firstFrameWatch?.cancel();
    _firstFrameWatch = null;
    _positionGuardSub?.cancel();
    _positionGuardSub = null;
    _videoParamsFirstFrameSub?.cancel();
    _videoParamsFirstFrameSub = null;

    AppLog.instance.w(
      'Player',
      'stall recovery: re-running bootstrap '
          '(attempt=$_stallRecoveryAttempts/$_maxStallRecoveryAttempts)',
    );

    try {
      await _player.stop();
    } catch (_) {}

    if (!mounted) return;

    setState(() {
      _error = null;
      _reconnecting = true;
      _loading = true;
    });

    // Space the re-open away from the stop(): rapid stop→open cycles against
    // the same CDN URL trip its per-URL connection management and every open
    // fails fast until the stale connection expires (~10s in production
    // logs) — see reopen_backoff.dart.
    if (!await _waitReopenBackoff('stall recovery')) return;

    // Reset bootstrap state to allow a fresh run.
    _bootstrapped = false;
    _bootstrapCancelled = false;
    _surfaceAttachSettled = false;
    _positionFirstFrameReady = false;
    _firstFrameReported = false;
    _firstFramePerfDone = false;
    _playbackReportedStopped = false;
    _bogusPositionCorrected = false;
    _bogusPositionCorrectedAt = null;
    _legitimatePositionSeen = false;
    _lastUserSeekTarget = null;
    _lastUserSeekAt = null;
    _resumeTargetForGuard = null;
    _coldStartGate = null;
    _networkRecoveryAttempts = 0;
    // Invalidate any in-flight subtitle-switch EOF recovery (re-bootstrap is
    // the escalation path for it, so its retries must stop).
    _subtitleEofRecoveryToken++;
    _subtitleEofRecoveryUntil = null;
    // Reset "Failed to open" auto-retry counter so the new bootstrap can use
    // its full retry budget if the go-emby2openlist plugin is still resolving.
    _openRetryAttempts = 0;

    await _bootstrap();

    if (!mounted) return;
    setState(() {
      _reconnecting = false;
    });
  }

  /// Increments the consecutive re-open counter and waits
  /// [reopenBackoffDelay] before the next open, giving the CDN time to
  /// expire the stale connection from the previous stream. Returns false
  /// when the wait was superseded (widget unmounted, player leaving,
  /// bootstrap cancelled, or a newer wait started) and the recovery must
  /// abort.
  Future<bool> _waitReopenBackoff(String reason) async {
    final priorFailures = _consecutiveReopenFailures;
    _consecutiveReopenFailures = priorFailures + 1;
    final delay = reopenBackoffDelay(priorFailures);
    final gen = ++_reopenBackoffGeneration;
    AppLog.instance.w(
      'Player',
      '$reason: waiting ${delay.inSeconds}s before re-open '
          '(failed re-opens=$_consecutiveReopenFailures)',
    );
    await Future<void>.delayed(delay);
    return mounted &&
        !_leavingPlayer &&
        !_bootstrapCancelled &&
        gen == _reopenBackoffGeneration;
  }

  Duration _clampResumePosition(Duration at, int? runTimeTicks) {
    if (runTimeTicks == null || runTimeTicks <= 0) return at;
    final runtime = Duration(microseconds: runTimeTicks ~/ 10);
    if (runtime <= const Duration(seconds: 30)) return at;
    final maxStart = runtime - const Duration(seconds: 30);
    if (at > maxStart) return maxStart;
    return at;
  }

  Future<void> _failPlayback(String message) async {
    _cancelNetworkRecovery();
    _cancelBootstrapInProgress(firstFrameVia: 'playback_error');
    try {
      await _player.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _error = isRecoverablePlayerCodecError(message)
          ? playerCodecErrorFinalMessage(message)
          : message;
      _loading = false;
      _bootstrapped = false;
      _reconnecting = false;
    });
  }

  /// Wires the in-player buffering pill to the player's cache flag and to the
  /// position stream (a seek pinned at its target counts as waiting even while
  /// the cache flag reads healthy — see [_bufferingSub]).
  void _bindBufferingFeedback() {
    _bufferingSub?.cancel();
    _bufferingSub = _player.stream.buffering.listen((buffering) {
      if (!mounted) return;
      _syncBufferingFeedback(buffering: buffering);
    });
    _positionFeedbackSub?.cancel();
    _positionFeedbackSub = _player.stream.position.listen((pos) {
      if (!mounted) return;
      _observeSeekProgress(pos);
      _syncBufferingFeedback();
      _evaluateSkipAndNextEpisode(pos, _player.state.duration);
    });
  }

  /// Whether a pending seek/resume has not yet carried the position past its
  /// target, i.e. mpv is still resolving the target byte range while it
  /// already echoes the target as `time-pos`.
  bool _isAwaitingSeekResolution(Duration pos) {
    if (_seekKeyframeAdvanced) return false;
    final pending = _pendingSeekContext();
    if (pending == null) return false;
    return isSeekResolutionPending(pos: pos, target: pending.target);
  }

  /// Whether a fresh open is still inside its first-frame warm-up gate, i.e.
  /// the demuxer has not produced a frame past the echoed first position yet.
  bool _isAwaitingColdStart(Duration pos) {
    final gate = _coldStartGate;
    if (gate == null) return false;
    return inspectColdStartGate(
          pos: pos,
          firstFramePos: gate.pos,
          elapsedSinceFirstFrame: DateTime.now().difference(gate.at),
          startupAdvance: _startupAdvance,
          grace: _coldStartGrace,
        ) ==
        ColdStartVerdict.warmingUp;
  }

  /// Feeds [BufferingFeedbackMixin] with the "the player is waiting" state.
  /// Only called when the derived value changes, so the mixin's 700 ms / 8 s
  /// escalation timers are armed once per wait.
  void _syncBufferingFeedback({bool? buffering}) {
    final waiting = !_loading &&
        _error == null &&
        !_userPaused &&
        ((buffering ?? _player.state.buffering) ||
            _isAwaitingSeekResolution(_player.state.position) ||
            _isAwaitingColdStart(_player.state.position));
    if (waiting == _bufferingFeedbackWaiting) return;
    _bufferingFeedbackWaiting = waiting;
    syncBufferingFeedback(waiting: waiting);
  }

  void _bindPlayerErrorListener() {
    _playerErrorSub?.cancel();
    _playerErrorSub = _player.stream.error.listen((message) {
      if (!mounted) return;
      final text = message.toString().trim();
      if (text.isEmpty) return;
      if (isNonFatalPlayerSubtitleError(text)) {
        AppLog.instance.w('Player', 'non-fatal subtitle error: $text');
        return;
      }
      if (isNonFatalHwdecProbeError(text)) {
        AppLog.instance.w(
          'Player',
          'non-fatal hwdec probe error (letting mpv fall back): $text',
        );
        return;
      }
      if (isRecoverablePlayerNetworkError(text) &&
          _bootstrapped &&
          _info != null &&
          !_bootstrapCancelled) {
        AppLog.instance.w('Player', 'recoverable network error: $text');
        unawaited(_handleRecoverableNetworkError(text));
        return;
      }
      if (isRecoverablePlayerCodecError(text) &&
          _info != null &&
          !_bootstrapCancelled &&
          !_codecFallbackAttempted) {
        AppLog.instance.w('Player', 'recoverable codec error: $text');
        unawaited(_handleRecoverableCodecError(text));
        return;
      }
      // Auto-retry "Failed to open" during bootstrap - common with
      // go-emby2openlist lazy MediaSource resolution: the first PlaybackInfo
      // returns before the plugin resolves the strm, so mpv can't open the
      // stream. A single auto-retry (which re-fetches PlaybackInfo) lets the
      // plugin finish and the second open succeeds.
      if (text.toLowerCase().contains('failed to open') &&
          _info != null &&
          !_bootstrapCancelled &&
          _openRetryAttempts < 2) {
        _openRetryAttempts++;
        AppLog.instance.w(
          'Player',
          'auto-retry after "Failed to open" (attempt=$_openRetryAttempts)',
        );
        unawaited(_autoRetryAfterOpenFailure());
        return;
      }
      AppLog.instance.e('Player', 'playback error: $text');
      unawaited(_failPlayback(text));
    });
  }

  Future<void> _handleRecoverableCodecError(String raw) async {
    if (_codecFallbackInProgress || _codecFallbackAttempted) {
      await _failPlayback(raw);
      return;
    }
    final emby = _emby;
    if (emby == null) {
      await _failPlayback(raw);
      return;
    }

    _codecFallbackAttempted = true;
    _codecFallbackInProgress = true;

    try {
      if (!mounted) return;

      AppLog.instance.w(
        'Player',
        'codec fallback: re-fetching PlaybackInfo for transcode',
      );

      setState(() {
        _error = null;
        _loading = true;
        _reconnecting = true;
      });

      final ticks = _capturePlaybackPositionTicks() ??
          widget.hintPositionTicks ??
          0;

      final pb = await emby.getPlaybackInfo(
        widget.itemId,
        startTimeTicks: ticks,
      );
      if (!mounted) return;

      final fallback = pb.fallbackStreamUrl;
      final sameDirectUrl = pb.streamUrl == _info?.streamUrl;
      if (pb.supportsDirectPlay != false &&
          (fallback == null || fallback == pb.streamUrl) &&
          sameDirectUrl) {
        await _failPlayback(raw);
        return;
      }

      await _preparePlaybackRetry(resetCodecFallback: false);
      if (!mounted) return;

      setState(() {
        _info = pb;
        _error = null;
        _loading = true;
        _reconnecting = false;
      });
      await _bootstrap();
    } catch (e, st) {
      AppLog.instance.e(
        'Player',
        'codec fallback failed',
        error: e,
        stackTrace: st,
      );
      await _failPlayback(raw);
    } finally {
      _codecFallbackInProgress = false;
    }
  }

  Future<void> _handleRecoverableNetworkError(String raw) async {
    if (_networkRecoveryInProgress) return;
    if (!_bootstrapped || _info == null) {
      await _failPlayback(raw);
      return;
    }

    _networkRecoveryInProgress = true;
    final gen = ++_networkRecoveryGeneration;

    try {
      while (_networkRecoveryAttempts < _maxNetworkRecoveryAttempts) {
        if (!mounted || gen != _networkRecoveryGeneration) return;

        _networkRecoveryAttempts++;
        final attempt = _networkRecoveryAttempts;

        final ticks = _capturePlaybackPositionTicks();
        var resumeAt = ticks != null && ticks > 0
            ? Duration(microseconds: ticks ~/ 10)
            : _player.state.position;
        resumeAt = _clampResumePosition(resumeAt, _effectiveRunTimeTicks);
        if (resumeAt <= Duration.zero) {
          await _failPlayback(raw);
          return;
        }

        AppLog.instance.w(
          'Player',
          'network recovery attempt=$attempt/$_maxNetworkRecoveryAttempts '
              'pos=${resumeAt.inSeconds}s: $raw',
        );

        try {
          await _player.stop();
        } catch (_) {}

        if (!mounted || gen != _networkRecoveryGeneration) return;

        _progressTimer?.cancel();
        _progressTimer = null;
        _completedSub?.cancel();
        _completedSub = null;
        _firstFrameWatch?.cancel();
        _firstFrameWatch = null;
        _positionGuardSub?.cancel();
        _positionGuardSub = null;
        _stallCheckTimer?.cancel();
        _stallCheckTimer = null;

        setState(() {
          _error = null;
          _reconnecting = true;
          _loading = true;
        });

        final delayMs = 400 * (1 << (attempt - 1));
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (!mounted || gen != _networkRecoveryGeneration) return;

        try {
          await _reopenPlaybackAt(
            resumeAt,
            attempt: attempt,
            generation: gen,
          );
          await _waitPlaybackResumed(resumeAt);
          if (!mounted || gen != _networkRecoveryGeneration) return;

          _networkRecoveryAttempts = 0;
          _progressTimer = Timer.periodic(
            const Duration(seconds: 10),
            (_) => unawaited(_reportProgress()),
          );
          _completedSub = _player.stream.completed.listen((completed) {
            if (!mounted || !completed) return;
            unawaited(_onPlaybackCompleted());
          });
          _installPositionGuard();
          _installStallDetector();

          AppLog.instance.i(
            'Player',
            'network recovery ok attempt=$attempt pos=${resumeAt.inSeconds}s',
          );
          setState(() {
            _reconnecting = false;
            _loading = false;
          });
          _syncBufferingFeedback();
          return;
        } catch (e, st) {
          AppLog.instance.e(
            'Player',
            'network recovery attempt=$attempt failed',
            error: e,
            stackTrace: st,
          );
        }
      }

      await _failPlayback(
        playerNetworkErrorFinalMessage(_maxNetworkRecoveryAttempts),
      );
    } finally {
      if (gen == _networkRecoveryGeneration) {
        _networkRecoveryInProgress = false;
        _reconnecting = false;
      }
    }
  }

  Future<void> _reopenPlaybackAt(
    Duration resumeAt, {
    required int attempt,
    required int generation,
  }) async {
    final pb = _info;
    final emby = _emby;
    if (pb == null || emby == null) {
      throw StateError('playback info not ready');
    }
    if (generation != _networkRecoveryGeneration) {
      throw StateError('recovery cancelled');
    }

    final startSecsStr = (resumeAt.inMilliseconds / 1000).toStringAsFixed(3);
    await _player.setMpvProperty('start', startSecsStr);

    if (pb.strmViaEmbyStream) {
      if (attempt >= 2) {
        await MpFacade.instance
            .clearStrmRedirectCache(ref.read(settingsServiceProvider));
      }
      final cdnFuture = PerfTracer.measure(
        'emby.resolveExternalCdnUrl',
        () => emby.resolveExternalCdnUrl(pb.streamUrl),
        context: {'mode': 'network_recovery'},
      );
      await _openStrmPlayback(pb.streamUrl, cdnUrlFuture: cdnFuture);
    } else {
      final headers = emby.playbackStreamHttpHeaders(pb.streamUrl);
      final serverBase =
          ref.read(settingsServiceProvider).embyServerUrl?.trim() ?? '';
      final normalizedBase = serverBase.endsWith('/')
          ? serverBase.substring(0, serverBase.length - 1)
          : serverBase;
      final tuneProbe = !isAndroidMobileUi &&
          normalizedBase.isNotEmpty &&
          isEmbyHostedStreamUrl(pb.streamUrl, normalizedBase);
      _unregisterActiveProxy();
      var openUrl = pb.streamUrl;
      Map<String, String>? openHeaders = headers;
      var externalCdn = isExternalCdnPlaybackUrl(pb.streamUrl);
      if (externalCdn) {
        final local = await _registerTransport(
          upstreamUrl: pb.streamUrl,
          headers: externalCdnPlaybackHttpHeadersForUrl(pb.streamUrl),
        );
        if (local != null) {
          openUrl = local;
          openHeaders = null;
          externalCdn = false;
        }
      }
      await _openStream(
        openUrl,
        headers: openHeaders,
        externalCdn: externalCdn,
        tuneProbe: tuneProbe,
      );
    }

    if (!mounted || generation != _networkRecoveryGeneration) {
      throw StateError('recovery cancelled');
    }

    // Treat recovery as a resume session so the bogus-position guard does not
    // fire (the CDN is already warm by this point).
    _resumeTargetForGuard = resumeAt;
    await _applyResumeAndStart();
  }

  Future<void> _waitPlaybackResumed(
    Duration target, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (target <= Duration.zero) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return;
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!mounted) return;
      final pos = _player.state.position;
      if (isResumePositionSettled(pos, target)) return;
      if (_player.state.playing &&
          pos.inMilliseconds >= target.inMilliseconds - 3000) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Stops first-frame watchers, timers, and incomplete bootstrap spans.
  void _cancelBootstrapInProgress({String? firstFrameVia}) {
    _bootstrapCancelled = true;
    _subtitleRefetchCancelled = true;
    _bootstrapTimeoutTimer?.cancel();
    _bootstrapTimeoutTimer = null;
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
    _firstFrameWatch?.cancel();
    _firstFrameWatch = null;
    _positionGuardSub?.cancel();
    _positionGuardSub = null;
    _trySettleFirstFrame = null;
    _surfaceAttachSettled = false;
    _positionFirstFrameReady = false;
    _completedSub?.cancel();
    _completedSub = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    if (!_firstFrameReported) {
      _firstFrameReported = true;
      final span = _bootstrapSpan;
      if (span != null) {
        span.end(
            extraContext: {'first_frame_via': firstFrameVia ?? 'cancelled'});
        _bootstrapSpan = null;
      }
    }
    _seekPerfSpan?.end(extraContext: {'outcome': 'disposed'});
    _seekPerfSpan = null;
    if (!_firstFramePerfDone) {
      _cancelFirstFramePerfTrace();
    }
  }

  Future<void> _preparePlaybackRetry({bool resetCodecFallback = true}) async {
    _cancelNetworkRecovery();
    if (resetCodecFallback) {
      _codecFallbackAttempted = false;
    }
    final ticks = _capturePlaybackPositionTicks();
    if (ticks != null && ticks > 0) {
      _resumeTicksOverride = ticks;
    }
    _cancelBootstrapInProgress(firstFrameVia: 'retry');
    _cancelAndroidResumeGuard?.call();
    _cancelAndroidResumeGuard = null;
    _bootstrapped = false;
    _playbackReportedStopped = false;
    _bootstrapCancelled = false;
    _networkRecoveryAttempts = 0;
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> _retryPlayback() async {
    _openRetryAttempts = 0;
    _stallRecoveryAttempts = 0;
    await _preparePlaybackRetry();
    if (!mounted) return;
    setState(() {
      _error = null;
      _loading = true;
      _reconnecting = false;
    });
    await _bootstrap();
  }

  /// Auto-retry bootstrap after "Failed to open" - distinct from
  /// [_retryPlayback] so the [_openRetryAttempts] counter isn't reset,
  /// preventing infinite loops.
  Future<void> _autoRetryAfterOpenFailure() async {
    await _preparePlaybackRetry();
    if (!mounted) return;
    // Space the re-open away from the stop() the retry just performed —
    // rapid re-opens trip the CDN's per-URL connection management and turn
    // a transient refusal into a rapid-fire failure storm (observed: three
    // "Failed to open" rounds within ~8s, success only ~13s in). See
    // reopen_backoff.dart.
    if (!await _waitReopenBackoff('open-failure auto-retry')) return;
    if (!mounted) return;
    setState(() {
      _error = null;
      _loading = true;
      _reconnecting = false;
    });
    await _bootstrap();
  }

  int? _consumeResumeTicksOverride() {
    final v = _resumeTicksOverride;
    _resumeTicksOverride = null;
    return v;
  }

  Future<void> _bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapCancelled = false;
    _firstFrameReported = false;
    _startFirstFramePerfTrace();
    final span = PerfTracer.start(
      'player.bootstrap',
      context: {
        'itemId': widget.itemId,
        'hintTicks': widget.hintPositionTicks,
      },
    );
    _bootstrapSpan = span;
    await AppLog.bindTrace(span.traceId, () => _bootstrapWithSpan(span));
  }

  void _startFirstFramePerfTrace() {
    _videoParamsFirstFrameSub?.cancel();
    _firstFramePerfDone = false;
    final span = PerfTracer.start(
      'player_first_frame',
      context: {'itemId': widget.itemId},
    );
    _firstFramePerfSpan = span;
    _videoParamsFirstFrameSub = _player.stream.videoParams.listen((params) {
      if (_firstFramePerfDone) return;
      if (!_hasDecodedVideoParams(params)) return;
      _firstFramePerfDone = true;
      span.end(extraContext: {'w': params.w, 'h': params.h});
      _firstFramePerfSpan = null;
      _videoParamsFirstFrameSub?.cancel();
      _videoParamsFirstFrameSub = null;
      _trySettleFirstFrame?.call();
    });
  }

  bool _hasDecodedVideoParams(VideoParams params) {
    final w = params.w;
    final h = params.h;
    return w != null && h != null && w > 0 && h > 0;
  }

  void _cancelFirstFramePerfTrace({Object? error, StackTrace? stackTrace}) {
    _videoParamsFirstFrameSub?.cancel();
    _videoParamsFirstFrameSub = null;
    final span = _firstFramePerfSpan;
    if (span == null || _firstFramePerfDone) return;
    _firstFramePerfDone = true;
    if (error != null) {
      span.endError(error, stackTrace);
    } else {
      span.end(extraContext: {'first_frame_via': 'cancelled'});
    }
    _firstFramePerfSpan = null;
  }

  Future<void> _bootstrapWithSpan(PerfSpan span) async {
    try {
      _lastSeekAt = DateTime.now();
      _subtitleRefetchCancelled = false;
      final emby = ref.read(embyServiceProvider);
      _emby = emby;
      final startTimeTicks =
          _consumeResumeTicksOverride() ?? widget.hintPositionTicks ?? 0;
      final settings = ref.read(settingsServiceProvider);
      final seed = await PlaybackPrewarm.resolve(
        emby: emby,
        itemId: widget.itemId,
        startTimeTicks: startTimeTicks,
        reason: 'desktop',
      );
      final pb = seed.info;
      final item = seed.item;
      span.stage('playback_info');
      if (!mounted || _bootstrapCancelled) return;

      _currentItem = item;
      _danmaku.attachItem(item);

      // Dolby: Windows audio passthrough + DV metadata-strip compat. Must run
      // before Player.open so mpv starts the audio output with these options.
      await _applyDolbyPlaybackOptions(item);
      if (!mounted || _bootstrapCancelled) return;

      // Resolve external CDN in parallel with surface setup; consumed synchronously at
      // mpv_open so the URL stays fresh (unlike early parallel + late open).
      Future<String>? strmCdnFuture;
      if (pb.strmViaEmbyStream) {
        // Prewarmed on the detail page when the user came from there.
        strmCdnFuture = seed.cdnUrlFuture ??
            PerfTracer.measure(
              'emby.resolveExternalCdnUrl',
              () => emby.resolveExternalCdnUrl(pb.streamUrl),
              context: {'mode': 'parallel_surface'},
            );
      }

      final hwDecoding = settings.hardwareDecoding;
      final onEmulator = await isMediaKitAndroidEmulator();
      if (!mounted || _bootstrapCancelled) return;
      if (onEmulator) {
        AppLog.instance.i(
          'Player',
          'Android emulator: vo=mediacodec_embed hwdec=mediacodec',
        );
      }
      final existingController = _controller;
      final vc = (!isAndroidMobileUi && existingController != null)
          ? existingController
          : VideoController(
              _player,
              configuration: videoControllerConfiguration(
                hardwareDecoding: hwDecoding,
                onEmulator: onEmulator,
              ),
            );
      span.stage('controller_created');
      setState(() {
        _controller = vc;
        _info = pb;
      });
      // [Video] is created on the next frame; waiting avoids a false 10s surface
      // timeout while wid is still null (then open runs and wid attach resets --start).
      await waitForVideoWidgetMounted();
      if (!mounted || _bootstrapCancelled) return;
      span.stage('widget_mounted');
      AppLog.instance
          .d('Player', 'Video widget mounted, checking Android surface');
      await _ensureVideoOutputReady(
        vc,
        allowOpenWithoutSurface: onEmulator,
      );
      if (!mounted || _bootstrapCancelled) return;
      span.stage('surface_ready');
      // Non-Android has no late-attach race — open the loading-mask gate now.
      if (!isAndroidMobileUi) {
        _surfaceAttachSettled = true;
      }
      final serverBase =
          ref.read(settingsServiceProvider).embyServerUrl?.trim() ?? '';
      final normalizedBase = serverBase.endsWith('/')
          ? serverBase.substring(0, serverBase.length - 1)
          : serverBase;
      final strm = pb.strmViaEmbyStream;
      // Cold strm MediaSources resolve lazily server-side: the first
      // PlaybackInfo may carry no RunTimeTicks while the item metadata does.
      // Fall back so resume filters (watched %, <30s tail) still apply.
      final effectiveRunTimeTicks = pb.runTimeTicks ?? item.runTimeTicks;
      final resumeAt = resumePlaybackPosition(
        playbackPositionTicks:
            startTimeTicks > 0 ? startTimeTicks : widget.hintPositionTicks,
        runTimeTicks: effectiveRunTimeTicks,
        playedPercentage: widget.hintPlayedPercentage,
      );
      // Track whether this is a resume session so the position guard only
      // fires for fresh playback (where position ≈ duration is bogus).
      _resumeTargetForGuard = resumeAt;
      _resumingMidEpisode =
          resumeAt != null && resumeAt > const Duration(seconds: 5);
      AppLog.instance.i(
        'Player',
        'open itemId=${widget.itemId} strm=$strm url=${AppLog.redactUrl(pb.streamUrl)} '
            'subs=${pb.subtitles.length} resumeTicks=$startTimeTicks '
            'resumeAt=${resumeAt != null ? "${resumeAt.inSeconds}s" : "none"}',
      );

      // Set mpv start position BEFORE opening so playback begins at the resume
      // point. This is more reliable than post-open seek on Android where the
      // decoder may not accept seek commands until fully initialized.
      _cancelAndroidResumeGuard?.call();
      _cancelAndroidResumeGuard = null;
      // Install the Android surface guard for both resume and fresh playback —
      // we need the "wid attached + widListener seek settled" signal in both
      // cases to gate the loading mask. The guard internally skips re-seek
      // when resumeAt is zero.
      if (isAndroidMobileUi) {
        _cancelAndroidResumeGuard = installAndroidResumeSurfaceGuard(
          controller: vc,
          player: _player,
          resumeAt: resumeAt ?? Duration.zero,
          onSurfaceSettled: () {
            _surfaceAttachSettled = true;
            if (onEmulator) {
              unawaited(_nudgeEmulatorSurfaceOutput());
            }
            _trySettleFirstFrame?.call();
          },
        );
      }
      if (resumeAt != null) {
        // mpv --start accepts fractional seconds — use ms precision so resume
        // lands within the actual saved position instead of rounding down up
        // to a full second.
        final startSecsStr =
            (resumeAt.inMilliseconds / 1000).toStringAsFixed(3);
        await _player.setMpvProperty('start', startSecsStr);
        AppLog.instance.i('Player', 'mpv start set to ${startSecsStr}s');
        logPlayerPlaybackPosition(
          _player,
          'After mpv --start property',
          expectedResumeAt: resumeAt,
        );
      }
      if (strm) {
        await _openStrmPlayback(pb.streamUrl, cdnUrlFuture: strmCdnFuture);
      } else {
        final headers = emby.playbackStreamHttpHeaders(pb.streamUrl);
        final tuneProbe = !isAndroidMobileUi &&
            normalizedBase.isNotEmpty &&
            isEmbyHostedStreamUrl(pb.streamUrl, normalizedBase);
        _unregisterActiveProxy();
        var openUrl = pb.streamUrl;
        Map<String, String>? openHeaders = headers;
        var externalCdn = isExternalCdnPlaybackUrl(pb.streamUrl);
        if (externalCdn) {
          final local = await _registerTransport(
            upstreamUrl: pb.streamUrl,
            headers: externalCdnPlaybackHttpHeadersForUrl(pb.streamUrl),
          );
          if (local != null) {
            openUrl = local;
            openHeaders = null;
            externalCdn = false;
          }
        }
        await _openStream(
          openUrl,
          headers: openHeaders,
          externalCdn: externalCdn,
          tuneProbe: tuneProbe,
        );
      }
      if (!mounted || _bootstrapCancelled || _error != null) return;
      span.stage('mpv_open');
      logPlayerPlaybackPosition(
        _player,
        'After _openStream, before play',
        expectedResumeAt: resumeAt,
      );
      await _applyResumeAndStart();
      // Mark playback start and arm the bogus-position guard. mpv may report
      // position ≈ duration immediately after opening a strm on a cold CDN;
      // the guard force-seeks to 0 to recover playback.
      _playbackStartedAt = DateTime.now();
      _bogusPositionCorrected = false;
      _bogusPositionCorrectedAt = null;
      _legitimatePositionSeen = false;
      _lastUserSeekTarget = null;
      _lastUserSeekAt = null;
      _installPositionGuard();
      _pendingSubtitlePb = pb;
      span.stage('play_called');
      logPlayerPlaybackPosition(
        _player,
        'After play()',
        expectedResumeAt: resumeAt,
      );
      _installStallDetector();
      if (!mounted || _bootstrapCancelled) return;
      _bootstrapped = true;
      // Loading overlay stays visible until the **first frame at the expected
      // position** is observed — this hides the brief seek(0) → resume bounce
      // caused by media_kit_video's Android widListener on lazy-surface
      // devices (see _installFirstFrameWatcher).
      _installFirstFrameWatcher(span, resumeAt: resumeAt);
      _lastSeekAt = DateTime.now();
      _progressTimer = Timer.periodic(
          const Duration(seconds: 10), (_) => unawaited(_reportProgress()));
      _completedSub = _player.stream.completed.listen((completed) {
        if (!mounted || !completed) return;
        unawaited(_onPlaybackCompleted());
      });
      unawaited(emby.reportPlaybackStarted(
        itemId: widget.itemId,
        mediaSourceId: pb.mediaSourceId,
        playSessionId: pb.playSessionId,
        positionTicks: startTimeTicks,
      ));
      recordLocalSeriesWatchAnchor(
        _riverpodContainer,
        item: _currentItem,
        positionTicks: startTimeTicks,
        runTimeTicks: _effectiveRunTimeTicks,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_canDesktopFullscreen) {
          unawaited(_syncDesktopFullscreenFlag());
        }
        _scheduleChromeHide();
      });
    } catch (e, st) {
      _cancelFirstFramePerfTrace(error: e, stackTrace: st);
      if (!mounted) {
        span.endError(e, st);
        _bootstrapSpan = null;
        return;
      }
      _bootstrapped = false; // Allow retry.
      AppLog.instance.e(
        'Player',
        'bootstrap failed itemId=${widget.itemId}',
        error: e,
        stackTrace: st,
      );
      span.endError(e, st);
      _bootstrapSpan = null;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Closes the bootstrap span when mpv reports playback at or past the
  /// expected start position (= the real, correct frame is on screen) and
  /// hides the loading overlay at the same time.
  ///
  /// On Android, `media_kit_video`'s widListener does `seek(Duration.zero)`
  /// when `wid` flips 0 → non-zero, which momentarily resets the position to
  /// 0 even when we requested resume via `mpv --start`. Keeping the loading
  /// overlay until we see a position > resumeAt hides that bounce — the user
  /// sees `正在准备播放…` straight through to the correct frame.
  ///
  /// Two settle paths:
  /// - `position` — pos crossed `resumeAt + 50 ms`, the normal resume case.
  /// - `playing_off_target` — pos has advanced ≥ 1 s continuously since the
  ///   first non-zero reading, but never reached the resume target. This
  ///   covers the failure mode where the resume guard mis-fires and mpv plays
  ///   from 0 (or some other wrong position): UI should drop the loading
  ///   overlay so the user can see what's happening instead of waiting for
  ///   the 12 s safety timeout.
  /// - `timeout` — 12 s hard safety so the overlay never sticks forever.
  void _installFirstFrameWatcher(PerfSpan span, {Duration? resumeAt}) {
    _firstFrameWatch?.cancel();
    _firstFrameReported = false;
    _positionFirstFrameReady = false;
    _trySettleFirstFrame = null;
    final resumeTarget = resumeAt ?? Duration.zero;

    void settle(String reason) {
      if (_firstFrameReported) return;
      _firstFrameReported = true;
      // A rendered frame confirms the open worked — give the next recovery
      // re-open a fresh backoff budget. The 12s safety timeout settle is not
      // playback confirmation.
      if (reason != 'timeout') {
        _consecutiveReopenFailures = 0;
      }
      _trySettleFirstFrame = null;
      _bootstrapTimeoutTimer?.cancel();
      _bootstrapTimeoutTimer = null;
      _firstFrameWatch?.cancel();
      _firstFrameWatch = null;
      span.stage(reason == 'timeout' ? 'first_frame_timeout' : 'first_frame');
      span.end(extraContext: {'first_frame_via': reason});
      _bootstrapSpan = null;
      if (mounted && _loading) {
        setState(() => _loading = false);
      }
      _captureColdStartGate(resumeAt: resumeAt, reason: reason);
      _syncBufferingFeedback();
      _installStallDetector();
      _runPostFirstFrameTasks();
    }

    // Drops the mask only after **both** signals are in:
    //   1) mpv has reached the expected playback position
    //   2) on Android, the Surface attached and media_kit_video's widListener
    //      seek(state.position) has settled (the 120 ms guard wait).
    // Without (2) the overlay vanishes while the screen is still black and
    // the user sees a visible "seek bounce" once the surface finally attaches.
    void settleIfGatesOpen(String reason) {
      if (_firstFrameReported) return;
      if (!_positionFirstFrameReady) return;
      if (isAndroidMobileUi && !_surfaceAttachSettled) return;
      settle(reason);
    }

    void trySettle(String reason) {
      if (_firstFrameReported) return;
      final pos = _player.state.position;
      // Ignore bogus "position ≈ duration" on fresh strm playback - the
      // position guard will seek to 0 and the real first frame will follow.
      if (_isFreshPlaybackPositionBogus(pos)) return;
      if (isResumePositionSettled(pos, resumeTarget)) {
        _positionFirstFrameReady = true;
        settleIfGatesOpen(reason);
        return;
      }
      // Fresh playback: decoded video + playing is enough once position moves.
      if (resumeTarget <= Duration.zero &&
          _firstFramePerfDone &&
          _player.state.playing &&
          pos.inMilliseconds > 50) {
        _positionFirstFrameReady = true;
        settleIfGatesOpen(reason);
        return;
      }
      // Resume: decoded frames while position is still catching up to --start.
      if (resumeTarget > Duration.zero &&
          _firstFramePerfDone &&
          _player.state.playing &&
          pos.inMilliseconds >= 100) {
        _positionFirstFrameReady = true;
        settleIfGatesOpen('video_playing');
      }
    }

    _trySettleFirstFrame = () => trySettle('bootstrap_settle');

    // Track the first significant non-zero reading so we can recognise
    // "playing, just not where we expected" as a valid first-frame signal.
    Duration? firstAdvancePos;
    DateTime? firstAdvanceAt;

    _firstFrameWatch = _player.stream.position.listen((pos) {
      // Ignore bogus "position ≈ duration" on fresh strm playback - the
      // position guard will seek to 0 and the real first frame will follow.
      if (_isFreshPlaybackPositionBogus(pos)) return;
      if (isResumePositionSettled(pos, resumeTarget)) {
        _positionFirstFrameReady = true;
        settleIfGatesOpen('position');
        return;
      }

      // Fallback path — resume guard mis-fired but playback is happening.
      // Require: pos > 200 ms (skip 0/initial noise), and 1 s of continuous
      // advancement of at least 500 ms (so we don't fire on a single stray
      // position event from the seek(0) bounce). This path bypasses the
      // surface gate intentionally: if mpv has played 500 ms of content the
      // surface is definitely attached, even if the guard callback missed.
      final posMs = pos.inMilliseconds;
      if (posMs < 200) return;
      if (firstAdvancePos == null) {
        firstAdvancePos = pos;
        firstAdvanceAt = DateTime.now();
        return;
      }
      final advanceMs = posMs - firstAdvancePos!.inMilliseconds;
      final elapsed = DateTime.now().difference(firstAdvanceAt!);
      if (elapsed >= const Duration(seconds: 1) && advanceMs >= 500) {
        settle('playing_off_target');
      }
    });

    _bootstrapTimeoutTimer?.cancel();
    _bootstrapTimeoutTimer =
        Timer(const Duration(seconds: 12), () => settle('timeout'));
  }

  EmbySubtitleOption? _embySubtitleBySelection(
    String selection,
    List<EmbySubtitleOption> subtitles,
  ) {
    if (!selection.startsWith(PlaybackPreferencesService.subtitleEmbyPrefix)) {
      return null;
    }
    final index = int.tryParse(
      selection.substring(PlaybackPreferencesService.subtitleEmbyPrefix.length),
    );
    if (index == null) return null;
    for (final o in subtitles) {
      if (o.index == index) return o;
    }
    return null;
  }

  Future<bool> _applySavedEmbeddedSubtitle(
    String trackId, {
    int? expectedMuxedTracks,
  }) async {
    // Fast path mirrors applyEmbySubtitle — no muxed track will ever appear.
    if (expectedMuxedTracks != null && expectedMuxedTracks <= 0) {
      AppLog.instance.w(
        'Subtitle',
        'saved embedded skipped — file has no muxed subtitles trackId=$trackId',
      );
      return false;
    }
    // Aligned with applyEmbySubtitle's 12 × 80 ms = ~1 s retry budget.
    for (var attempt = 0; attempt < 12; attempt++) {
      for (final t in _player.state.tracks.subtitle) {
        if (t.id == trackId) {
          await SubtitleSwitchQueue.withMpv(
            () =>
                _player.activateMuxedSubtitle(t, reason: 'pref_track_$trackId'),
          );
          await _applySubtitleOffset();
          return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    return false;
  }

  void _logActiveSubtitleTracks(String reason) {
    final cur = _player.state.track.subtitle;
    final tracks = _player.state.tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    AppLog.instance.i(
      'Subtitle',
      '$reason current sid=${cur.id} title=${cur.title} lang=${cur.language} '
          'available=${tracks.map((t) => "sid=${t.id}:${t.title ?? t.language ?? "?"}").join(", ")}',
    );
  }

  Future<void> _applySubtitleOffset() async {
    final container = _riverpodContainer;
    final settings = container != null
        ? container.read(settingsServiceProvider)
        : (mounted ? ref.read(settingsServiceProvider) : null);
    if (settings == null) return;
    final offsetMs = settings.subtitleOffsetMs;
    AppLog.instance.d('Subtitle', 'setSubtitleDelay offsetMs=$offsetMs');
    try {
      await _player.setSubtitleDelay(Duration(milliseconds: offsetMs));
    } catch (e, st) {
      AppLog.instance.w('Subtitle', 'setSubtitleDelay failed', e);
      AppLog.instance.e('Subtitle', 'delay error', error: e, stackTrace: st);
    }
  }

  /// Windows 杜比播放选项：音频源码直通 + DV 元数据剥离。
  ///
  /// 必须在 `Player.open` 之前调用：`audio-spdif` / `ao` 需要音频输出初始化
  /// 时生效；`vf` 需要文件打开前挂到滤镜链上。失败只记日志，不阻断播放。
  Future<void> _applyDolbyPlaybackOptions(EmbyMediaItem item) async {
    final settings = ref.read(settingsServiceProvider);
    final audioProps = dolbyAudioPassthroughProperties(
      windows: isWindowsPlatform,
      enabled: settings.audioPassthrough,
    );
    for (final entry in audioProps.entries) {
      try {
        await _player.setMpvProperty(entry.key, entry.value);
      } catch (e) {
        AppLog.instance.w('Player', 'dolby audio ${entry.key} failed: $e');
      }
    }
    if (audioProps.isNotEmpty) {
      AppLog.instance.i(
        'Player',
        'audio passthrough enabled: ${audioProps['audio-spdif']}',
      );
    }

    final vf = dolbyVisionVideoFilter(
      windows: isWindowsPlatform,
      isDolbyVision: item.isDolbyVision,
      useLibplacebo: settings.dolbyVisionLibplacebo,
    );
    if (vf != null) {
      try {
        await _player.setMpvProperty('vf', vf);
        AppLog.instance.i('Player', 'DV compat filter: $vf');
      } catch (e) {
        AppLog.instance.w('Player', 'DV compat filter failed: $e');
      }
    }
  }

  /// 音画同步（mpv `audio-delay`）：**按片源记忆**（见 player_av_sync.dart）。
  ///
  /// 打开新片源时应用这个片源自己存的值（未记录过的片源为 0），所以只有真正需要
  /// 补偿的片源会被移动，其它片源一律不动。
  Future<void> _applyAudioDelay() async {
    final ms = ref.read(settingsServiceProvider).audioDelayMsFor(widget.itemId);
    try {
      await _player.setMpvProperty('audio-delay', mpvAudioDelaySeconds(ms));
      if (ms != 0) {
        AppLog.instance.d('Player', 'audio-delay applied: ${ms}ms');
      }
    } catch (e) {
      AppLog.instance.w('Player', 'audio-delay failed: $e');
    }
  }

  Future<void> _applySubtitlePreference(EmbyPlaybackInfo pb) async {
    final emby = _emby;
    if (emby == null) return;

    // Count of muxed (non-external) subtitle tracks Emby reports for this
    // file. When this is 0 we can skip every muxed retry path immediately —
    // mpv won't ever surface tracks that aren't in the file.
    final expectedMuxedTracks = pb.subtitles.where((s) => !s.isExternal).length;

    final prefs = ref.read(playbackPreferencesServiceProvider);
    final saved = prefs.getSubtitleSelection(widget.itemId);
    SubtitleSwitchQueue.runDetached((gen) async {
      try {
        if (saved == PlaybackPreferencesService.subtitleOff) {
          await SubtitleSwitchQueue.withMpv(
            () => _player.activateSubtitleTrack(
              SubtitleTrack.no(),
              reason: 'pref_off',
            ),
          );
          return;
        }
        if (saved == PlaybackPreferencesService.subtitleAuto) {
          await selectEmbeddedSubtitle(
            player: _player,
            embyOptions: pb.subtitles,
            prefer: pb.preferredSubtitle,
            emby: emby,
            generation: gen,
          );
          _logActiveSubtitleTracks('auto');
          if (SubtitleSwitchQueue.isCurrent(gen)) {
            await _applySubtitleOffset();
          }
          return;
        }
        if (saved != null) {
          final option = _embySubtitleBySelection(saved, pb.subtitles);
          if (option != null) {
            await applyEmbySubtitle(
              player: _player,
              option: option,
              emby: emby,
              generation: gen,
              expectedMuxedTracks: expectedMuxedTracks,
            );
            if (SubtitleSwitchQueue.isCurrent(gen)) {
              await _applySubtitleOffset();
            }
            return;
          }
          if (saved
              .startsWith(PlaybackPreferencesService.subtitleTrackPrefix)) {
            final trackId = saved.substring(
              PlaybackPreferencesService.subtitleTrackPrefix.length,
            );
            if (await _applySavedEmbeddedSubtitle(
              trackId,
              expectedMuxedTracks: expectedMuxedTracks,
            )) {
              return;
            }
          }
        }

        final preferredSub = pb.preferredSubtitle;
        if (preferredSub != null) {
          await applyEmbySubtitle(
            player: _player,
            option: preferredSub,
            emby: emby,
            generation: gen,
            expectedMuxedTracks: expectedMuxedTracks,
          );
        }
        if (SubtitleSwitchQueue.isCurrent(gen)) {
          await _applySubtitleOffset();
        }
      } catch (e, st) {
        if (isSubtitleSwitchCancelled(e)) return;
        AppLog.instance.e(
          'Subtitle',
          'applySubtitlePreference failed itemId=${widget.itemId}',
          error: e,
          stackTrace: st,
        );
      }
    });
  }

  /// Re-fetches PlaybackInfo to pick up subtitles that were unavailable on
  /// the first call (go-emby2openlist lazy MediaSource resolution). Retries
  /// up to 3 times with a 2 s interval, then re-applies the subtitle
  /// preference with the fresh track list.
  Future<void> _refetchSubtitlesIfNeeded(EmbyPlaybackInfo originalPb) async {
    final emby = _emby;
    if (emby == null) return;
    for (var attempt = 0; attempt < 3; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || _leavingPlayer || _subtitleRefetchCancelled) return;
      try {
        final freshPb = await emby.getPlaybackInfo(widget.itemId);
        if (!mounted || _subtitleRefetchCancelled) return;
        if (freshPb.subtitles.isNotEmpty) {
          AppLog.instance.i(
            'Subtitle',
            'refetched subtitles: ${freshPb.subtitles.length} tracks '
                '(attempt ${attempt + 1}) itemId=${widget.itemId}',
          );
          final merged = originalPb.copyWithSubtitles(freshPb.subtitles);
          await _applySubtitlePreference(merged);
          return;
        }
      } catch (e) {
        AppLog.instance.w(
          'Subtitle',
          'refetch subtitles failed (attempt ${attempt + 1}): $e',
        );
      }
    }
    AppLog.instance.w(
      'Subtitle',
      'refetch subtitles exhausted (subs still 0) itemId=${widget.itemId}',
    );
  }

  /// Episode metadata, subtitles, and ep list — after loading overlay drops.
  void _runPostFirstFrameTasks() {
    unawaited(logMpvSubtitleDecoderSupport(_player));
    final pb = _pendingSubtitlePb ?? _info;
    _pendingSubtitlePb = null;
    if (pb != null) {
      unawaited(_player.configureMpvSubtitlesOnce());
      unawaited(_applySubtitlePreference(pb));
      // go-emby2openlist resolves MediaSource lazily for unprobed strm items:
      // the first PlaybackInfo may return empty MediaStreams (no video/audio/
      // subtitle tracks yet). Only re-fetch when MediaStreams are still empty
      // so probed subtitle-free videos (e.g. hardcoded-sub anime) do not waste
      // 3 extra PlaybackInfo requests.
      if (pb.strmViaEmbyStream &&
          pb.subtitles.isEmpty &&
          !pb.hasResolvedMediaStreams) {
        unawaited(_refetchSubtitlesIfNeeded(pb));
      }
    }
    unawaited(_loadPlayerItemMetadata());
  }

  Future<void> _loadPlayerItemMetadata() async {
    final emby = _emby;
    if (emby == null) return;
    try {
      if (_currentItem == null) {
        final item = await emby.getItemForPlayer(widget.itemId);
        if (!mounted) return;
        setState(() => _currentItem = item);
        _danmaku.attachItem(item);
      }
      _recomputeSkipWindows(_player.state.duration);
      await _fetchEpisodes();
    } catch (e) {
      AppLog.instance.w('Player',
          'loadPlayerItemMetadata failed itemId=${widget.itemId}: $e');
    }
  }

  Future<void> _applyResumeAndStart() async {
    // Resume is handled via mpv --start property set before _player.open().
    // The Android Surface is guaranteed to be attached before open thanks to
    // waitForAndroidVideoSurface's wid-listener approach, so media_kit_video's
    // widListener won't reset the position with seek(Duration.zero).
    AppLog.instance
        .i('Player', 'Resume: starting playback (resume via mpv --start)');
    final settings = ref.read(settingsServiceProvider);
    final speed = settings.defaultPlaybackSpeed;

    // Restore the volume remembered from the last session (mpv always starts
    // at its default 100). Also subsumes the old Android guard that forced
    // volume 100 when state reported <= 0 on some OEM audio outputs: with no
    // saved value, [restorePlayerVolume] yields the same 100.
    final restoredVolume = restorePlayerVolume(settings.playerVolume);
    if (_player.state.volume != restoredVolume) {
      try {
        await _player.setVolume(restoredVolume);
      } catch (_) {}
    }
    _volumeAdjustAnchor = restoredVolume;
    _startVolumePersistence();

    _userPaused = false;
    await _player.play();
    await _player.setRate(speed);
    await _applyAudioDelay();
  }

  /// Persists volume changes (debounced) once the restored level has been
  /// applied — subscribing earlier would echo mpv's default 100 over the
  /// saved value before the restore lands.
  void _startVolumePersistence() {
    _volumePersistSub ??= _player.stream.volume.listen((v) {
      // Ground truth once a write lands; keeps delta anchoring honest.
      _volumeAdjustAnchor = v;
      _volumePersistTimer?.cancel();
      _volumePersistTimer = Timer(_volumePersistDelay, () {
        final persistable = volumeToPersist(v);
        if (persistable == null || !mounted) return;
        final settings = ref.read(settingsServiceProvider);
        if (settings.playerVolume == persistable) return;
        unawaited(settings.setPlayerVolume(persistable));
      });
    });
  }

  /// After mediacodec_embed surface attach on AVD, nudge mpv to repaint without
  /// recreating the [Video] widget (which would detach the Surface again).
  Future<void> _nudgeEmulatorSurfaceOutput() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    final pos = _player.state.position;
    if (pos <= Duration.zero) return;
    try {
      await _player.seek(pos);
    } catch (_) {}
  }

  /// [Video] 必须在 [Player.open] 前挂载；Android 还需非零 `--wid`（Surface 已绑定）。
  Future<void> _ensureVideoOutputReady(
    VideoController controller, {
    bool allowOpenWithoutSurface = false,
  }) async {
    if (!isAndroidMobileUi) {
      await controller.platform.future;
      await WidgetsBinding.instance.endOfFrame;
      return;
    }
    final ok = await waitForAndroidVideoSurface(controller);
    if (ok) return;
    if (allowOpenWithoutSurface) {
      AppLog.instance.w(
        'Player',
        'Android emulator: opening without surface (using mediacodec_embed renderer)',
      );
      return;
    }
    // Surface not ready but don't crash; try to continue anyway.
    AppLog.instance.w(
      'Player',
      'Android surface not ready, continuing anyway (may recover after open)',
    );
  }

  /// Strm playback: prefer the pre-resolved CDN URL (resolved in parallel with
  /// surface setup) so mpv issues every seek/range request directly against the
  /// CDN. Falls back to the Emby `/stream` URL (mpv follows the 307 on every
  /// request) when the resolve fails or yields a non-CDN target.
  ///
  /// The CDN resolve must use the same headers mpv will send
  /// ([externalCdnPlaybackHttpHeaders]) — 115 signed URLs are UA-bound.
  /// Mid-session CDN URL expiry is handled by the stall / network-error
  /// recovery paths, which re-resolve via a fresh bootstrap.
  Future<void> _openStrmPlayback(
    String embyStreamUrl, {
    Future<String>? cdnUrlFuture,
  }) async {
    final emby = _emby;
    if (emby == null) return;
    final picked = await MpFacade.instance.resolveStrmCdnOpenUrl(
      embyStreamUrl: embyStreamUrl,
      cdnUrlFuture: cdnUrlFuture,
      emby: emby,
      settings: ref.read(settingsServiceProvider),
      isCancelled: () => !mounted || _bootstrapCancelled,
    );
    if (!mounted || _bootstrapCancelled) return;

    _unregisterActiveProxy();
    final headers = picked != null
        ? externalCdnPlaybackHttpHeadersForUrl(picked)
        : externalCdnPlaybackHttpHeaders();
    final local = await _registerTransport(
      upstreamUrl: picked ?? embyStreamUrl,
      headers: headers,
      redirectUrl: embyStreamUrl,
      refresh: () => emby.reResolveCdnTarget(embyStreamUrl),
    );
    if (!mounted || _bootstrapCancelled) return;

    final openUrl = local ?? (picked ?? embyStreamUrl);
    AppLog.instance.i(
      'Player',
      'strm playback: mode=${local != null ? 'transport' : 'direct'} '
      'openUrl=${AppLog.redactUrl(openUrl)}',
    );
    await _openStream(
      openUrl,
      // The transport owns headers/ranges; a failed registration falls back to
      // a direct CDN open with its own headers.
      headers: local != null ? null : headers,
      externalCdn: local == null,
      // The relay (or the CDN) is still a network read: keep the probe window
      // short so the first frame is not gated by a multi-megabyte probe.
      tuneProbe: true,
    );
  }

  /// Registers a netdisk/strm upstream with [NetdiskTransport] and returns the
  /// localhost URL, or null when registration fails (callers then fall back to
  /// a direct open). The transport owns per-CDN headers, bounded ranges, disk
  /// caching, and transparent re-resolution of expired signed URLs.
  Future<String?> _registerTransport({
    required String upstreamUrl,
    required Map<String, String> headers,
    String? redirectUrl,
    Future<ResolvedStreamTarget> Function()? refresh,
  }) async {
    if (!mounted || _bootstrapCancelled) return null;
    try {
      final local = await NetdiskTransport.instance.register(
        upstreamUrl: upstreamUrl,
        headers: headers,
        cacheKey: _cacheKey,
        redirectUrl: redirectUrl,
        refresh: refresh,
      );
      if (!mounted || _bootstrapCancelled) {
        NetdiskTransport.instance.unregister(local);
        return null;
      }
      _activeProxyUrl = local;
      AppLog.instance.i(
        'Player',
        'netdisk transport route ${AppLog.redactUrl(local)}',
      );
      return local;
    } catch (e) {
      AppLog.instance.w('Player', 'transport registration failed: $e');
      return null;
    }
  }

  /// Stable per-media cache key; survives signed-URL re-resolution. The
  /// play-session id is deliberately excluded (it changes every session).
  String get _cacheKey => '${widget.itemId}/${_info?.mediaSourceId ?? '0'}';

  void _unregisterActiveProxy() {
    final url = _activeProxyUrl;
    if (url == null) return;
    NetdiskTransport.instance.unregister(url);
    _activeProxyUrl = null;
  }

  Future<void> _openStream(
    String url, {
    Map<String, String>? headers,
    bool externalCdn = false,
    bool tuneProbe = false,
  }) async {
    AppLog.instance.i(
      'Player',
      '_openStream: url=${AppLog.redactUrl(url)} externalCdn=$externalCdn headers=${headers?.keys.toList()}',
    );
    if (externalCdn) {
      await _player.applyExternalCdnPlaybackOptions(headers: headers);
    } else {
      await _player.applyExternalCdnPlaybackOptions(headers: null);
    }
    await _player.applyAndroidPlaybackOutput();
    await _player.applyStreamProbeTuning(enabled: tuneProbe);
    if (!externalCdn) {
      await _player.applyPlaybackHttpHeaders(headers);
    }
    await _player.applyStreamCacheOptions(enabled: true);
    // Pitch-corrected audio up to 8x (mpv's auto scaletempo tops out at 2.0,
    // exactly our max rate). Idempotent across recovery re-opens.
    await _player.applyPitchCorrectedAudioFilter();
    await _player.open(Media(url, httpHeaders: headers));
  }

  Future<void> _syncDesktopFullscreenFlag() {
    if (!_canDesktopFullscreen) return Future<void>.value();
    return _enqueueFullscreenWork(() async {
      final v = await desktopIsFullScreen();
      if (mounted) setState(() => _desktopFullscreen = v);
    });
  }

  /// Let Material ink / overlay finish before native window mode changes (reduces Windows stalls).
  Future<void> _beforeNativeFullscreen() async {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
  }

  /// After `setFullScreen`, give the compositor + Flutter a couple of frames before `setState`.
  Future<void> _afterFullscreenNativeTransition() async {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      // DWM / ANGLE occasionally need a beat after exclusive-style resize; keeps UI responsive.
      await Future<void>.delayed(const Duration(milliseconds: 32));
    }
  }

  /// Runs [work] after any prior fullscreen operation; keeps the chain alive on errors.
  Future<void> _enqueueFullscreenWork(Future<void> Function() work) {
    final done = Completer<void>();
    _fullscreenOpChain = _fullscreenOpChain.then((_) async {
      try {
        await work();
      } catch (_) {
        // Swallow so the queue never stalls; UI state is re-synced from the system when needed.
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  void _scheduleChromeHide() {
    _chromeIdleTimer?.cancel();
    if (!_showChrome) return;
    _chromeIdleTimer = Timer(_chromeHideDelay, () {
      if (mounted) setState(() => _showChrome = false);
    });
  }

  /// Mouse move / control use: show bar and reset idle timer.
  void _onUserInteraction() {
    if (!mounted) return;
    if (!_showChrome) {
      setState(() => _showChrome = true);
    }
    _scheduleChromeHide();
  }

  void _onVideoTap() {
    setState(() {
      _showChrome = !_showChrome;
    });
    if (_showChrome) {
      _scheduleChromeHide();
    } else {
      _chromeIdleTimer?.cancel();
    }
  }

  /// Position used as the base for relative seeks (keyboard arrows, double
  /// tap, mobile shortcut buttons). Raw [Player.state.position] can briefly
  /// report the bogus "position ≈ duration" state on cold strm playback —
  /// using it as a seek base would jump the user to the end of the file.
  Duration _sanitizedSeekBase() {
    final pos = _player.state.position;
    if (!_isFreshPlaybackPositionBogus(pos)) return pos;
    return _resumeTargetForGuard ?? Duration.zero;
  }

  /// 方向键按下：累加偏移，不启动定时器（由 KeyUpEvent 决定是否延迟提交）。
  void _onArrowDown(int direction, int step) {
    _arrowSeekDelayTimer?.cancel();
    _arrowHoldStart = DateTime.now();
    _arrowHoldDirection = direction;
    _arrowSeekBasePos ??= _sanitizedSeekBase();
    _arrowAccumulatedSeconds += step * direction;
    _onUserInteraction();
    setState(() {});
  }

  /// 仅更新快进/快退预览偏移（不 seek），由 [KeyRepeatEvent] 调用。
  void _updateSeekPreview() {
    final start = _arrowHoldStart;
    if (start == null || _arrowHoldDirection == 0) return;
    final held = DateTime.now().difference(start);
    _arrowAccumulatedSeconds +=
        _seekStepForDuration(held) * _arrowHoldDirection;
    _onUserInteraction();
    setState(() {});
  }

  /// 提交实际 seek 并复位所有状态。
  void _commitSeek() {
    _arrowSeekDelayTimer?.cancel();
    final base = _arrowSeekBasePos;
    final dur = _player.state.duration;
    if (base != null && _arrowAccumulatedSeconds != 0 && dur > Duration.zero) {
      var target = base + Duration(seconds: _arrowAccumulatedSeconds);
      if (target < Duration.zero) target = Duration.zero;
      if (target > dur) target = dur;
      final exact = (target - base).abs() < _shortExactSeekThreshold;
      _markUserSeek(target);
      _onSeekAfterPlaybackStopped(target);
      unawaited(_player.seekWithPrecision(target, exact: exact));
      _rearmStallDetectorAfterSeek();
      // Supersedes any verification armed by a previous user seek (e.g. a
      // slider drag right before these arrows) and verifies this seek's own
      // target instead.
      _scheduleUserSeekVerification(target);
    }
    _arrowHoldStart = null;
    _arrowHoldDirection = 0;
    _arrowAccumulatedSeconds = 0;
    _arrowSeekBasePos = null;
    _onUserInteraction();
    setState(() {});
  }

  static int _seekStepForDuration(Duration held) =>
      keyboardSeekStepForHold(held);

  /// 键盘/手势调节音量（delta 为百分比增量，范围 0-100）。
  void _changeVolume(double delta) {
    final anchor = _volumeAdjustAnchor ?? _player.state.volume;
    final next = (anchor + delta).clamp(0.0, 100.0);
    _volumeAdjustAnchor = next;
    _player.setVolume(next);
    _volumeShowToken.value++;
  }

  /// 键盘切换静音（通过将音量设为 0 / 恢复来实现）。
  void _toggleMute() {
    final vol = _player.state.volume;
    if (vol <= 0.001) {
      _volumeAdjustAnchor = (_preMuteVolume ?? 50).clamp(1, 100);
      _player.setVolume(_volumeAdjustAnchor!);
      _preMuteVolume = null;
    } else {
      _preMuteVolume = vol;
      _player.setVolume(0);
    }
    _volumeShowToken.value++;
  }

  Future<void> _toggleFullscreen() {
    if (!_canDesktopFullscreen) return Future<void>.value();
    return _enqueueFullscreenWork(() async {
      await _beforeNativeFullscreen();
      final cur = await desktopIsFullScreen();
      await desktopSetFullScreen(!cur);
      await _afterFullscreenNativeTransition();
      if (!mounted) return;
      final actual = await desktopIsFullScreen();
      if (mounted) setState(() => _desktopFullscreen = actual);
      _onUserInteraction();
    });
  }

  Future<void> _handleEscape() {
    if (!_canDesktopFullscreen) {
      _leavePlayer();
      return Future<void>.value();
    }
    return _enqueueFullscreenWork(() async {
      final fs = await desktopIsFullScreen();
      if (fs) {
        await _beforeNativeFullscreen();
        await desktopSetFullScreen(false);
        await _afterFullscreenNativeTransition();
        if (!mounted) return;
        final actual = await desktopIsFullScreen();
        if (mounted) setState(() => _desktopFullscreen = actual);
        _onUserInteraction();
        return;
      }
      _leavePlayer();
    });
  }

  Future<void> _reportProgress({bool flushing = false}) async {
    final i = _info;
    final emby = _emby;
    if (i == null || emby == null || _playbackReportedStopped) return;
    if (!flushing && !mounted) return;

    final task = _reportProgressOnce(i, emby);
    _progressReportInFlight = task;
    try {
      await task;
    } finally {
      if (identical(_progressReportInFlight, task)) {
        _progressReportInFlight = null;
      }
    }
  }

  Future<void> _reportProgressOnce(EmbyPlaybackInfo i, EmbyService emby) async {
    if (_playbackReportedStopped) return;
    // Do NOT cancel the stall detector here. It is a continuous monitor that
    // re-arms itself (see _installStallDetector), but this path runs every 10s
    // with pos > 0, so cancelling it disabled stall recovery for the rest of
    // the session. Production: a 4K strm froze at 169s for ~47s with the
    // detector already cancelled and attempts still 0/2.
    final pos = _effectivePlaybackPosition();
    final ticks = pos == null
        ? (_lastReportedPositionTicks ?? 0)
        : (pos.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
    if (_playbackReportedStopped) return;
    await emby.reportProgress(
      itemId: widget.itemId,
      mediaSourceId: i.mediaSourceId,
      playSessionId: i.playSessionId,
      positionTicks: ticks,
      isPaused: !_player.state.playing,
    );
    _lastReportedPositionTicks = ticks;
    _maybeRecordPlayHistory(ticks, i.runTimeTicks);
    recordLocalSeriesWatchAnchor(
      _riverpodContainer,
      item: _currentItem,
      positionTicks: ticks,
      runTimeTicks: i.runTimeTicks ?? _effectiveRunTimeTicks,
    );
  }

  void _cancelProgressReporting() {
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  int? _playbackExitPositionTicks() =>
      _capturePlaybackPositionTicks() ?? _lastReportedPositionTicks;

  /// Waits for any in-flight Progress, then reports Stopped (Progress must not
  /// arrive at Emby after Stopped).
  Future<void> _reportStoppedIfNeeded({
    int? positionTicks,
    bool forceCompleted = false,
  }) async {
    if (_playbackReportedStopped) return;
    _cancelProgressReporting();

    final inFlight = _progressReportInFlight;
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {}
    }
    if (_playbackReportedStopped) return;

    final i = _info;
    final emby = _emby;
    if (i == null || emby == null) return;

    final ticks = positionTicks ?? _playbackExitPositionTicks() ?? 0;
    _playbackReportedStopped = true;
    recordLocalSeriesWatchAnchor(
      _riverpodContainer,
      item: _currentItem,
      positionTicks: ticks,
      runTimeTicks: i.runTimeTicks ?? _effectiveRunTimeTicks,
      forceCompleted: forceCompleted,
    );
    await emby.reportPlaybackStopped(
      itemId: widget.itemId,
      mediaSourceId: i.mediaSourceId,
      playSessionId: i.playSessionId,
      positionTicks: ticks,
    );
  }

  /// PlaybackInfo RunTimeTicks with item-metadata fallback: cold strm
  /// MediaSources resolve lazily and may omit RunTimeTicks on first fetch.
  int? get _effectiveRunTimeTicks =>
      _info?.runTimeTicks ?? _currentItem?.runTimeTicks;

  void _maybeRecordPlayHistory(int positionTicks, int? runTimeTicks) {
    final runtime = runTimeTicks ?? _effectiveRunTimeTicks;
    if (runtime == null || runtime <= 0) return;
    if (positionTicks < runtime * 0.05) return;
    final item = _currentItem;
    if (item == null) return;
    try {
      final history = ref.read(playHistoryServiceProvider);
      unawaited(history.recordPlay(
        itemId: item.id,
        type: item.type,
        seriesId: item.seriesId,
      ));
    } catch (_) {}
  }

  /// 当视频播放完毕后用户回看（seek back），需要重新上报 PlaybackStarted
  /// 并重启进度定时器，以便 Emby 服务器跟踪新的播放会话。
  void _onSeekAfterPlaybackStopped(Duration target) {
    if (!_playbackReportedStopped) return;
    final i = _info;
    final emby = _emby;
    if (i == null || emby == null) return;
    _playbackReportedStopped = false;
    final ticks = (target.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
    unawaited(emby.reportPlaybackStarted(
      itemId: widget.itemId,
      mediaSourceId: i.mediaSourceId,
      playSessionId: i.playSessionId,
      positionTicks: ticks,
    ));
    _progressTimer ??= Timer.periodic(
        const Duration(seconds: 10), (_) => unawaited(_reportProgress()));
  }

  Future<void> _stopPlayerForExit() async {
    try {
      await _player.pause();
    } catch (_) {}
    try {
      await _player.stop();
    } catch (_) {}
  }

  /// Leave the player immediately; await in-flight Progress before Stopped.
  void _leavePlayer() {
    if (_leavingPlayer) return;
    _leavingPlayer = true;
    _cancelUserSeekVerification();
    _cancelNetworkRecovery();
    _cancelBootstrapInProgress(firstFrameVia: 'leave_player');
    _nextEpCountdownTimer?.cancel();
    final exitTicks = _playbackExitPositionTicks();
    if (_isMiniWindow) {
      final snap = _miniWindowSnapshot;
      _miniWindowSnapshot = null;
      _isMiniWindow = false;
      unawaited(desktopExitMiniWindow(snap));
    }
    final stopFuture = () async {
      await _reportStoppedIfNeeded(positionTicks: exitTicks);
      await _stopPlayerForExit();
    }();
    unawaited(stopFuture);
    final container = _riverpodContainer;
    if (container != null) {
      schedulePlayerHomeDataRefresh(
        container,
        seriesId: _currentItem?.seriesId,
        seasonId: _currentItem?.seasonId,
        waitFor: stopFuture,
      );
    }
    if (mounted && context.canPop()) context.pop();
  }

  /// Fetch episode list for episode navigation controls (上一集/下一集/选集).
  Future<void> _fetchEpisodes() async {
    final item = _currentItem;
    if (item == null) return;
    final seasonId = item.seasonId;
    if (seasonId == null) return;
    final emby = _emby;
    if (emby == null) return;

    try {
      // Read through Riverpod so opening from a detail page reuses the cached
      // episode list with zero network calls, and cold opens populate the
      // episode panel in one request instead of two.
      final episodes = await ref.read(embyEpisodesProvider(seasonId).future);
      if (!mounted) return;
      final sorted = sortEpisodesByIndex(episodes);
      final adj = adjacentEpisodesInSeason(sorted, widget.itemId);
      setState(() {
        _episodes = sorted;
        _nextEpisode = adj.next;
        _hasPrevEpisode = adj.previous != null;
        _hasNextEpisode = adj.next != null;
      });
      _recomputeSkipWindows(_player.state.duration);
      // Pre-warm season selector for the episode panel.
      final seriesId = item.seriesId;
      if (seriesId != null && mounted) {
        unawaited(ref.read(embySeasonsProvider(seriesId).future));
      }
    } catch (_) {
      // Best-effort — leave buttons hidden.
    }
  }

  void _toggleEpisodeList() {
    final opening = !_episodeListOpenNotifier.value;
    _episodeListOpenNotifier.value = opening;
    if (opening) {
      _chromeIdleTimer?.cancel();
      if (mounted && _showChrome) {
        setState(() => _showChrome = false);
      }
    }
  }

  void _closeEpisodeList() {
    if (_episodeListOpenNotifier.value) {
      _episodeListOpenNotifier.value = false;
    }
  }

  void _markAndroidLandscapePreserveForEpisodeSwitch() {
    if (isAndroidMobileUi && _androidLandscape) {
      _preserveAndroidLandscapeOnNextOpen = true;
    }
  }

  Widget _buildEpisodeListOverlay() {
    final item = _currentItem;
    if (item?.seasonId == null) return const SizedBox.shrink();

    return ValueListenableBuilder<bool>(
      valueListenable: _episodeListOpenNotifier,
      builder: (context, episodeListOpen, _) {
        void selectEpisode(String id) {
          _closeEpisodeList();
          _onSelectEpisode(id);
        }

        if (isAndroidMobileUi) {
          return _buildAndroidEpisodeSheet(
            item: item!,
            open: episodeListOpen,
            onSelectEpisode: selectEpisode,
          );
        }

        if (!episodeListOpen) return const SizedBox.shrink();

        return Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: 100,
          child: PlayerEpisodePanel(
            episode: item!,
            playingEpisodeId: widget.itemId,
            onClose: _toggleEpisodeList,
            onSelectEpisode: selectEpisode,
          ),
        );
      },
    );
  }

  /// Centered large sheet on Android (portrait + landscape).
  /// Panel stays mounted while closed ([Offstage]) so providers stay warm.
  Widget _buildAndroidEpisodeSheet({
    required EmbyMediaItem item,
    required bool open,
    required void Function(String id) onSelectEpisode,
  }) {
    final padding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final panelW = (size.width * 0.72).clamp(300.0, 400.0);
    // Use nearly full viewport height in landscape — vertical space is precious.
    final panelH = size.height - padding.top - padding.bottom - 24;

    final panel = RepaintBoundary(
      child: PlayerEpisodePanel(
        episode: item,
        playingEpisodeId: widget.itemId,
        mobileLayout: true,
        centeredSheet: true,
        onClose: _toggleEpisodeList,
        onSelectEpisode: onSelectEpisode,
      ),
    );

    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !open,
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: open ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleEpisodeList,
                  child: const ColoredBox(color: Color(0x66000000)),
                ),
              ),
            ),
            Offstage(
              offstage: !open,
              child: Center(
                child: SizedBox(
                  width: panelW,
                  height: panelH,
                  child: panel,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _seekRelative(int seconds) {
    _gestureSeekPreview.value = 0;
    final cur = _sanitizedSeekBase();
    final dur = _player.state.duration;
    var next = cur + Duration(seconds: seconds);
    if (next < Duration.zero) next = Duration.zero;
    if (next > dur) next = dur;
    final exact = seconds.abs() < _shortExactSeekThreshold.inSeconds;
    _markUserSeek(next);
    _onSeekAfterPlaybackStopped(next);
    unawaited(_player.seekWithPrecision(next, exact: exact));
    _rearmStallDetectorAfterSeek();
    // Supersedes any verification armed by a previous user seek and verifies
    // this seek's own target instead.
    _scheduleUserSeekVerification(next);
  }

  /// Toggle between portrait and landscape on Android.
  /// Landscape: auto-rotate enabled (sensorLandscape), bars hidden.
  /// Portrait: locked to portraitUp.
  Future<void> _toggleAndroidOrientation() async {
    if (_orientationChangeInProgress) return;
    _orientationChangeInProgress = true;
    final targetLandscape = !_androidLandscape;
    setState(() => _androidLandscape = targetLandscape);
    if (targetLandscape) {
      // Enter landscape: enable auto-rotation for smooth sensor-based transition
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      // Return to portrait
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    // Allow the orientation animation to settle
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (mounted) {
      _orientationChangeInProgress = false;
      _onUserInteraction();
    }
  }

  /// Handle system back button: close overlays, exit landscape, then leave player.
  Future<bool> _onAndroidPopInvoked() async {
    if (_episodeListOpenNotifier.value) {
      _closeEpisodeList();
      return false;
    }
    if (_androidLandscape) {
      await _toggleAndroidOrientation();
      return false;
    }
    _leavePlayer();
    return true;
  }

  VoidCallback? get _fullScreenToggle => _canDesktopFullscreen
      ? () => unawaited(_toggleFullscreen())
      : (isAndroidMobileUi
          ? () => unawaited(_toggleAndroidOrientation())
          : null);

  bool get _isFullScreenUi =>
      _canDesktopFullscreen ? _desktopFullscreen : _androidLandscape;

  BoxFit _videoFitForViewport(BuildContext context) => BoxFit.contain;

  void _onSelectEpisode(String episodeId) {
    _markAndroidLandscapePreserveForEpisodeSwitch();
    _closeEpisodeList();
    final exitTicks = _playbackExitPositionTicks();
    unawaited(_reportStoppedIfNeeded(positionTicks: exitTicks));
    _episodeSwitching = true;
    final route = playerRouteForItem(episodeId);
    if (mounted) context.replace(route);
  }

  void _goToAdjacentEpisode({bool next = true}) {
    final item = _currentItem;
    final episodes = _episodes;
    if (item == null || episodes == null || episodes.isEmpty) return;
    final sorted = episodes;
    final adj = adjacentEpisodesInSeason(sorted, widget.itemId);
    final target = next ? adj.next : adj.previous;
    if (target == null) return;
    _onSelectEpisode(target.id);
  }

  /// Recovers from a spurious mpv EOF that follows a subtitle switch on a
  /// strm-over-CDN MKV. Returns true when this was handled (playback resumed);
  /// false when the completion should be treated as genuine.
  bool _recoverFromSubtitleSwitchEof() {
    final switchAt = SubtitleSwitchQueue.lastSwitchStartedAt;
    if (switchAt == null) return false;
    // Widen the window beyond the original 3 s: the spurious EOF can fire a
    // few seconds after the switch, and its recovery seek can take several
    // seconds to fail and re-surface as another "completed" event. 10 s keeps
    // genuine near-end switches safe via the isPlaybackNearEnd(before) guard.
    if (DateTime.now().difference(switchAt).inSeconds > 10) return false;
    final before = SubtitleSwitchQueue.positionBeforeSwitch;
    if (before == null || before <= Duration.zero) return false;
    final dur = _player.state.duration;
    // Only recover when we were genuinely mid-file before the switch — a real
    // end-of-media completion near the switch is still a real completion.
    if (isPlaybackNearEnd(before, dur)) return false;

    // Keep suppressing near-end "completed" events until the verified recovery
    // has actually escaped the EOF state (or exhausted its retries). Without
    // this, the recovery seek's own re-EOF (CDN byte-range fail) is reported
    // as a genuine completion a few seconds later.
    _subtitleEofRecoveryToken++;
    _subtitleEofRecoveryUntil =
        DateTime.now().add(const Duration(seconds: 12));

    AppLog.instance.w(
      'Player',
      'spurious EOF right after subtitle switch — recovering to '
          '${before.inSeconds}s (dur=${dur.inSeconds}s)',
    );
    _lastSeekAt = DateTime.now();
    unawaited(_runSubtitleSwitchEofRecovery(before, _subtitleEofRecoveryToken));
    _rearmStallDetectorAfterSeek();
    return true;
  }

  /// Verified + retried recovery for the post-subtitle-switch spurious EOF.
  ///
  /// A single seek is not reliable on a strm-over-CDN MKV: the sid change
  /// broke the demuxer's byte-range state, so the first seek can fail and mpv
  /// stays at EOF. Try a couple of quick seeks; if it never escapes, escalate
  /// to the stall recovery (full re-bootstrap, re-resolves the CDN URL) and
  /// resume at the actual pre-switch position — not the original resume hint.
  Future<void> _runSubtitleSwitchEofRecovery(
    Duration before,
    int token,
  ) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        // Seek first: media_kit's seek() resets state.completed (→ false), so
        // the play() below won't hit its "completed → seek(0)" branch.
        await _player.seek(before);
        _userPaused = false;
        await _player.play();
      } catch (e, st) {
        AppLog.instance.e(
          'Player',
          'subtitle-switch EOF recovery seek failed (attempt=$attempt)',
          error: e,
          stackTrace: st,
        );
      }
      // Give mpv time to actually leave the EOF state (a CDN byte-range
      // request may be in flight) before deciding whether the recovery worked.
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      if (!mounted || _leavingPlayer || token != _subtitleEofRecoveryToken) {
        return;
      }
      final pos = _player.state.position;
      if (!isPlaybackNearEnd(pos, _player.state.duration)) {
        AppLog.instance.w(
          'Player',
          'subtitle-switch EOF recovery verified: pos=${pos.inSeconds}s',
        );
        _subtitleEofRecoveryUntil = null;
        return;
      }
      AppLog.instance.w(
        'Player',
        'subtitle-switch EOF recovery attempt=$attempt still at '
            'pos=${pos.inSeconds}s — retrying',
      );
    }

    AppLog.instance.w(
      'Player',
      'subtitle-switch EOF recovery exhausted — re-bootstrapping to escape EOF '
          '(resuming at ${before.inSeconds}s)',
    );
    _subtitleEofRecoveryUntil = null;
    if (mounted && !_leavingPlayer) {
      // Resume at the actual pre-switch position, not the original resume
      // hint — otherwise the re-bootstrap jumps back to where the session
      // started, which feels like the playback rewound.
      _resumeTicksOverride = (before.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
      unawaited(_handlePlaybackStall());
    }
  }

  /// Auto-play next episode when current playback reaches the end.
  Future<void> _onPlaybackCompleted() async {
    if (!_bootstrapped || _loading) return;
    // Guard: suppress false positives — mpv may fire "completed" spuriously
    // during seek operations. Require a 3 s cooldown after the last seek.
    if (DateTime.now().difference(_lastSeekAt).inSeconds < 3) return;

    final pos = _player.state.position;
    final dur = _player.state.duration;
    // Suppress false completion from the bogus early-playback position (mpv
    // MKV SeekHead artifact): position ≈ duration would otherwise trigger
    // auto-play-next a few seconds into a fresh episode.
    if (_isFreshPlaybackPositionBogus(pos)) return;
    if (!isPlaybackNearEnd(pos, dur)) return;

    // A genuine end-of-media completion means the position actually played
    // through to the end. If mpv jumped from a confirmed mid-file position to
    // ≈duration far faster than the current playback rate could cover that
    // distance, this is a spurious EOF from a CDN byte-range failure (e.g. right
    // after a resume-open when the saved-subtitle apply also failed) — recover
    // by re-seeking to the last confirmed position instead of reporting the item
    // as watched at 100%. Passing the live rate is what keeps a sped-up session's
    // genuine finale from matching that pattern.
    final recoverTo = _implausibleEndJumpTarget(pos, dur);
    if (recoverTo != null) {
      AppLog.instance.w(
        'Player',
        'implausible jump to end: confirmed=${recoverTo.inSeconds}s '
            'now=${pos.inSeconds}s — recovering',
      );
      _subtitleEofRecoveryToken++;
      _subtitleEofRecoveryUntil =
          DateTime.now().add(const Duration(seconds: 12));
      _lastSeekAt = DateTime.now();
      unawaited(
        _runSubtitleSwitchEofRecovery(recoverTo, _subtitleEofRecoveryToken),
      );
      _rearmStallDetectorAfterSeek();
      return;
    }

    // A subtitle switch on a strm-over-CDN MKV can spuriously trip mpv into
    // `eof-reached` (the `sid` change + `time-pos` re-seek does a demuxer
    // byte-range request that fails on a cold CDN cache). Playback is still
    // genuinely mid-file, so re-seek back to the pre-switch position and
    // resume instead of treating this as a real completion (which would report
    // the item as watched and leave playback dead at the end of the file).
    //
    // While the verified recovery is still running (the recovery seek can take
    // a few seconds and re-trip EOF on the same CDN), a re-emitted "completed"
    // event must not be treated as genuine — otherwise the switch would still
    // report the item as completed.
    if (_subtitleEofRecoveryUntil != null &&
        DateTime.now().isBefore(_subtitleEofRecoveryUntil!)) {
      AppLog.instance.w(
        'Player',
        'suppressing completion during subtitle-switch EOF recovery',
      );
      return;
    }

    if (_recoverFromSubtitleSwitchEof()) return;

    final item = _currentItem;
    if (item == null) return;

    // Playback is genuinely complete — stop the stall monitor so it doesn't
    // fire during the transition to the next episode.
    _cancelStallDetector();

    // 视频播放完毕，等待在途 Progress 后上报 PlaybackStopped。
    final completedTicks = (pos.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
    if (!_playbackReportedStopped) {
      await _reportStoppedIfNeeded(
        positionTicks: completedTicks,
        forceCompleted: true,
      );
    } else {
      recordLocalSeriesWatchAnchor(
        _riverpodContainer,
        item: _currentItem,
        positionTicks: completedTicks,
        runTimeTicks: _effectiveRunTimeTicks,
        forceCompleted: true,
      );
    }
    if (!mounted) return;

    final settings = ref.read(settingsServiceProvider);
    if (_nextEpCardDismissed) return;
    if (!settings.autoPlayNext && !(_outroTrigger?.isEarlyOutro ?? false)) {
      return;
    }

    final seasonId = item.seasonId;
    final seriesId = item.seriesId;
    if (seasonId == null || seriesId == null) return;

    if (!mounted) return;

    // Use cached episode list if available, otherwise fetch.
    List<EmbyMediaItem> episodes = _episodes ?? [];
    if (episodes.isEmpty) {
      try {
        episodes = await ref.read(embyEpisodesProvider(seasonId).future);
      } catch (_) {
        return;
      }
    }
    final sorted = sortEpisodesByIndex(episodes);
    final adj = adjacentEpisodesInSeason(sorted, widget.itemId);
    if (adj.next == null) return;

    if (!mounted) return;
    if (_showNextEp && !_nextEpIsEarlyOutro) {
      _playNextEpisodeNow(fromCompletion: true);
      return;
    }
    setState(() {
      _nextEpisode = adj.next;
      _showNextEp = true;
      _nextEpIsEarlyOutro = false;
      _nextEpCountdownTotal = 5;
      _nextEpCountdown = 5;
    });
    _startNextEpCountdown();
  }

  void _startNextEpCountdown() {
    _nextEpCountdownTimer?.cancel();
    _nextEpCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_nextEpCountdown <= 1) {
        _playNextEpisodeNow(fromCompletion: !_nextEpIsEarlyOutro);
        return;
      }
      setState(() => _nextEpCountdown--);
    });
  }

  void _cancelNextEp({bool userDismissed = true}) {
    _nextEpCountdownTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _showNextEp = false;
      if (userDismissed) _nextEpCardDismissed = true;
    });
  }

  /// Warms the next episode (PlaybackInfo + 307 CDN URL + block #0 bytes) once
  /// the current episode is within ~3 minutes of ending or ~2 minutes of the
  /// configured outro skip point so switching episodes opens from local cache.
  void _maybeWarmNextEpisode(
    Duration pos,
    Duration dur, {
    Duration? outroTriggerAt,
  }) {
    if (_nextEpWarmRequested) return;
    final next = _nextEpisode;
    if (next == null || dur <= Duration.zero) return;
    final nearEnd = (dur - pos) <= const Duration(minutes: 3);
    final nearOutro = outroTriggerAt != null &&
        (outroTriggerAt - pos) <= const Duration(minutes: 2);
    if (!nearEnd && !nearOutro) return;
    final emby = _emby;
    if (emby == null) return;
    _nextEpWarmRequested = true;
    PlaybackPrewarm.warm(
      emby: emby,
      itemId: next.id,
      startTimeTicks: playerStartTimeTicks(next),
      reason: 'next-episode-desktop',
      prefetchHead: true,
    );
  }

  void _playNextEpisodeNow({bool fromCompletion = false}) {
    _nextEpCountdownTimer?.cancel();
    if (_episodeSwitching || _nextEpisode == null) return;
    final dur = _player.state.duration;
    final ticksSource =
        (!fromCompletion && dur > Duration.zero) ? dur : _player.state.position;
    final ticks =
        (ticksSource.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
    if (!_playbackReportedStopped) {
      unawaited(_reportStoppedIfNeeded(positionTicks: ticks));
    }
    if (mounted) {
      setState(() => _showNextEp = false);
    }
    _navigateToNextEpisode();
  }

  void _navigateToNextEpisode() {
    if (_episodeSwitching) return;
    final next = _nextEpisode;
    if (next == null) return;
    _markAndroidLandscapePreserveForEpisodeSwitch();
    _episodeSwitching = true;
    final route = playerRouteForItem(next.id);
    // GoRouter handles the old screen disposal automatically.
    if (mounted) {
      // 使用 replace 而非 go，避免在路由栈中累积多个播放器页面。
      context.replace(route);
    }
  }

  void _recomputeSkipWindows(Duration dur) {
    final item = _currentItem;
    if (item == null || dur < const Duration(seconds: 60)) return;
    _lastSkipResolvedDuration = dur;
    final settings = ref.read(settingsServiceProvider);
    final seriesId = item.seriesId?.trim() ?? '';
    if (seriesId.isNotEmpty) {
      _seriesSkipConfig = settings.seriesSkipFor(seriesId);
    }
    _introWindow = resolveIntroWindow(
      chapters: item.chapters,
      seriesConfig: _seriesSkipConfig,
      duration: dur,
    );
    _outroTrigger = resolveOutroTrigger(
      chapters: item.chapters,
      seriesConfig: _seriesSkipConfig,
      duration: dur,
      hasNextEpisode: _nextEpisode != null,
      autoPlayNext: settings.autoPlayNext,
    );
  }

  void _evaluateSkipAndNextEpisode(Duration pos, Duration dur) {
    if (!_bootstrapped || _loading || _episodeSwitching) return;
    if (dur < const Duration(seconds: 60)) return;
    if (_isFreshPlaybackPositionBogus(pos)) return;
    if (DateTime.now().difference(_lastSeekAt).inSeconds < 2) return;

    if (_lastSkipResolvedDuration == null ||
        (_lastSkipResolvedDuration! - dur).abs() > const Duration(seconds: 1)) {
      _recomputeSkipWindows(dur);
    }

    final settings = ref.read(settingsServiceProvider);
    final effectiveAutoSkip = resolveEffectiveAutoSkipIntro(
      seriesConfig: _seriesSkipConfig,
      globalDefault: settings.autoSkipIntroDefault,
    );

    if (shouldAutoSkipIntro(
      position: pos,
      window: _introWindow,
      autoSkipEnabled: effectiveAutoSkip,
      alreadyAutoSkipped: _introAutoSkipped,
      isResumingMidEpisode: _resumingMidEpisode,
    )) {
      final target = _introWindow!.end;
      _introAutoSkipped = true;
      _skipToastUndoTarget = _introWindow!.start;
      unawaited(_seekTo(target));
      _showSkipIntroToast();
      if (_introPillVisible) {
        setState(() => _introPillVisible = false);
      }
      return;
    }

    final nextShowPill = shouldShowSkipIntroPill(
      position: pos,
      window: _introWindow,
      dismissed: _introPillDismissed,
      alreadySkipped: _introAutoSkipped,
    );

    var nextShowEp = _showNextEp;
    var nextCountdown = _nextEpCountdown;
    var nextCountdownTotal = _nextEpCountdownTotal;
    var nextIsEarly = _nextEpIsEarlyOutro;
    var startTimer = false;
    var stopTimer = false;

    final trigger = _outroTrigger;
    _maybeWarmNextEpisode(pos, dur, outroTriggerAt: trigger?.triggerAt);
    if (trigger != null && _nextEpisode != null) {
      if (pos < trigger.triggerAt - const Duration(seconds: 5)) {
        if (_showNextEp) {
          nextShowEp = false;
          stopTimer = true;
        }
        _nextEpCardDismissed = false;
      } else if (pos >= trigger.triggerAt &&
          !_nextEpCardDismissed &&
          !_showNextEp) {
        nextShowEp = true;
        nextIsEarly = trigger.isEarlyOutro;
        if (trigger.isEarlyOutro) {
          final rem = (dur - pos).inSeconds;
          final init = rem.clamp(1, earlyOutroAutoNextCountdownSeconds);
          nextCountdownTotal = init;
          nextCountdown = init;
          startTimer = true;
        } else {
          final rem = (dur - pos)
              .inSeconds
              .clamp(1, defaultNextEpisodeCardLead.inSeconds);
          nextCountdownTotal = defaultNextEpisodeCardLead.inSeconds;
          nextCountdown = rem;
        }
      } else if (_showNextEp && !_nextEpIsEarlyOutro) {
        nextCountdown = (dur - pos)
            .inSeconds
            .clamp(1, defaultNextEpisodeCardLead.inSeconds);
      }
    }

    if (stopTimer) _nextEpCountdownTimer?.cancel();

    final changed = nextShowPill != _introPillVisible ||
        nextShowEp != _showNextEp ||
        nextCountdown != _nextEpCountdown ||
        nextCountdownTotal != _nextEpCountdownTotal ||
        nextIsEarly != _nextEpIsEarlyOutro;
    if (changed) {
      setState(() {
        _introPillVisible = nextShowPill;
        _showNextEp = nextShowEp;
        _nextEpCountdown = nextCountdown;
        _nextEpCountdownTotal = nextCountdownTotal;
        _nextEpIsEarlyOutro = nextIsEarly;
      });
    }
    if (startTimer) _startNextEpCountdown();
  }

  void _skipIntroNow() {
    final win = _introWindow;
    if (win == null) return;
    setState(() {
      _introPillVisible = false;
      _introAutoSkipped = true;
    });
    unawaited(_seekTo(win.end));
  }

  void _dismissIntroPill() {
    setState(() {
      _introPillVisible = false;
      _introPillDismissed = true;
    });
  }

  void _showSkipIntroToast() {
    _skipToastTimer?.cancel();
    if (mounted) {
      setState(() => _skipToastVisible = true);
    }
    _skipToastTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _skipToastVisible = false);
    });
  }

  void _undoSkipIntro() {
    _skipToastTimer?.cancel();
    final undoTo = _skipToastUndoTarget ?? Duration.zero;
    if (mounted) {
      setState(() {
        _skipToastVisible = false;
        _introPillDismissed = true;
      });
    }
    unawaited(_seekTo(undoTo));
  }

  Future<void> _openSkipSettingsSheet() async {
    final item = _currentItem;
    if (item == null) return;
    _chromeIdleTimer?.cancel();
    final dur = _player.state.duration;
    final pos = _player.state.position;
    final markerIntro = resolveMarkerIntroWindow(
      chapters: item.chapters,
      duration: dur,
    );
    final markerCredits = resolveMarkerCreditsStart(
      chapters: item.chapters,
      duration: dur,
    );
    final updated = await showSeriesSkipSheet(
      context,
      seriesName: item.seriesName ?? item.name,
      initial: _seriesSkipConfig,
      currentPosition: pos,
      duration: dur,
      detectedMarkerIntro: markerIntro,
      detectedMarkerCredits: markerCredits,
      isTv: context.inputModality == InputModality.dpad,
    );
    if (!mounted) return;
    _scheduleChromeHide();
    if (updated == null) return;
    final seriesId = item.seriesId?.trim() ?? '';
    if (seriesId.isNotEmpty) {
      await ref.read(settingsServiceProvider).setSeriesSkipFor(seriesId, updated);
    }
    if (!mounted) return;
    setState(() {
      _seriesSkipConfig = updated;
      _introPillDismissed = false;
      _introAutoSkipped = false;
      _nextEpCardDismissed = false;
      _lastSkipResolvedDuration = null;
    });
    _recomputeSkipWindows(_player.state.duration);
    _evaluateSkipAndNextEpisode(_player.state.position, _player.state.duration);
  }

  Future<void> _openDanmakuSettingsSheet() async {
    _chromeIdleTimer?.cancel();
    await _danmaku.openSettingsSheet(
      context,
      isTv: context.inputModality == InputModality.dpad,
    );
    if (!mounted) return;
    _scheduleChromeHide();
  }

  Future<void> _applyMpvSubtitleStyle() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty(
        'sub-font-size',
        _subtitleFontSize.round().toString(),
      );
      final props = _subtitleStyleConfig.toMpvProperties();
      for (final entry in props.entries) {
        await platform.setProperty(entry.key, entry.value);
      }
    } catch (_) {}
  }

  Future<void> _openSubtitleStyleSheet() async {
    _chromeIdleTimer?.cancel();
    final settings = ref.read(settingsServiceProvider);
    final defaultSize = isAndroidMobileUi ? 42.0 : 48.0;
    await showSubtitleStyleSheet(
      context,
      initialFontSize: _subtitleFontSize,
      initialStyle: _subtitleStyleConfig,
      defaultFontSize: defaultSize,
      isTv: context.inputModality == InputModality.dpad,
      onChanged: (fontSize, style) {
        setState(() {
          _subtitleFontSize = fontSize;
          _subtitleStyleConfig = style;
        });
        unawaited(settings.setSubtitleFontSize(fontSize));
        unawaited(settings.setSubtitleStyleConfig(style));
        unawaited(_applyMpvSubtitleStyle());
      },
    );
    if (!mounted) return;
    _scheduleChromeHide();
  }

  Future<void> _toggleMiniWindow() async {
    if (!desktopMiniWindowSupported() || _miniWindowBusy) return;
    _miniWindowBusy = true;
    try {
      if (_isMiniWindow) {
        final snap = _miniWindowSnapshot;
        _miniWindowSnapshot = null;
        await desktopExitMiniWindow(snap);
        final actualFs = await desktopIsFullScreen();
        if (mounted) {
          setState(() {
            _isMiniWindow = false;
            _desktopFullscreen = actualFs;
            _showChrome = true;
          });
          _scheduleChromeHide();
        }
      } else {
        final params = _player.state.videoParams;
        final miniSize = computeMiniWindowSize(
          videoWidth: params.dw ?? params.w ?? _currentItem?.videoWidth,
          videoHeight: params.dh ?? params.h ?? _currentItem?.videoHeight,
        );
        final snap = await desktopEnterMiniWindow(miniSize);
        if (mounted && snap != null) {
          _chromeIdleTimer?.cancel();
          setState(() {
            _miniWindowSnapshot = snap;
            _isMiniWindow = true;
            _desktopFullscreen = false;
            _showChrome = false;
          });
        }
      }
    } catch (e) {
      AppLog.instance.w('Player', 'toggleMiniWindow failed: $e');
    } finally {
      _miniWindowBusy = false;
    }
  }

  @override
  void dispose() {
    if (_isMiniWindow) {
      final snap = _miniWindowSnapshot;
      _miniWindowSnapshot = null;
      _isMiniWindow = false;
      unawaited(desktopExitMiniWindow(snap));
    }
    _danmaku.dispose();
    _cancelUserSeekVerification();
    _cancelNetworkRecovery();
    _unregisterActiveProxy();
    _cancelAndroidResumeGuard?.call();
    _cancelAndroidResumeGuard = null;
    _playerErrorSub?.cancel();
    _bufferingSub?.cancel();
    _bufferingSub = null;
    _positionFeedbackSub?.cancel();
    _positionFeedbackSub = null;
    disposeBufferingFeedback();
    _progressTimer?.cancel();
    _chromeIdleTimer?.cancel();
    _completedSub?.cancel();
    _bootstrapTimeoutTimer?.cancel();
    _bootstrapTimeoutTimer = null;
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
    _firstFrameWatch?.cancel();
    _firstFrameWatch = null;
    _positionGuardSub?.cancel();
    _positionGuardSub = null;
    _trySettleFirstFrame = null;
    _videoParamsFirstFrameSub?.cancel();
    _videoParamsFirstFrameSub = null;
    _seekPerfSpan?.end(extraContext: {'outcome': 'disposed'});
    _seekPerfSpan = null;
    if (!_firstFramePerfDone) {
      _firstFramePerfSpan?.end(extraContext: {'first_frame_via': 'disposed'});
      _firstFramePerfSpan = null;
      _firstFramePerfDone = true;
    }
    // If the player was torn down before the first frame ever fired, close the
    // span so the bootstrap isn't lost from the diagnostics ring buffer.
    if (!_firstFrameReported) {
      _bootstrapSpan?.end(extraContext: {'first_frame_via': 'disposed'});
      _bootstrapSpan = null;
      _firstFrameReported = true;
    }
    _nextEpCountdownTimer?.cancel();
    _skipToastTimer?.cancel();
    _arrowSeekDelayTimer?.cancel();
    _subtitleEofRecoveryToken++;
    _subtitleEofRecoveryUntil = null;
    final container = _riverpodContainer;
    if (!_leavingPlayer && !_episodeSwitching) {
      final stopFuture = _reportStoppedIfNeeded();
      unawaited(stopFuture);
      if (container != null) {
        schedulePlayerHomeDataRefresh(
          container,
          seriesId: _currentItem?.seriesId,
          seasonId: _currentItem?.seasonId,
          waitFor: stopFuture,
        );
      }
    }
    if (!_leavingPlayer) {
      unawaited(_stopPlayerForExit());
    }
    // Every session starts from a fresh Player (disposePlayer in initState),
    // so there is no need to clear mpv header props here — it would only race
    // the dispose below and can leak onto a disposed native player.
    _volumePersistSub?.cancel();
    _volumePersistSub = null;
    _volumePersistTimer?.cancel();
    _volumePersistTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    if (container != null) {
      try {
        container.read(playerServiceProvider).disposePlayerIfCurrent(_player);
      } catch (_) {}
    }
    _volumeShowToken.dispose();
    _gestureSeekPreview.dispose();
    _episodeListOpenNotifier.dispose();
    if (_canDesktopFullscreen && !_episodeSwitching) {
      _fullscreenOpChain = _fullscreenOpChain.then((_) async {
        try {
          await desktopSetFullScreen(false);
        } catch (_) {}
      });
    }
    if (isAndroidMobileUi && !_episodeSwitching) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(
          SystemChrome.setPreferredOrientations(DeviceOrientation.values));
      unawaited(_restoreScreenBrightness());
    }
    super.dispose();
  }

  /// Restore system brightness when leaving the player (gesture may have changed it).
  Future<void> _restoreScreenBrightness() async {
    try {
      await ScreenBrightness().resetApplicationScreenBrightness();
    } catch (_) {
      // Best-effort — some devices reject brightness reset.
    }
  }

  /// `00:00:51` 格式 (HH:MM:SS)。
  static String _fmtHms(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  /// Loading overlay dismiss button - matches PlayerTopInfo's back button style.
  /// Shown on both the pre-controller loading screen and the post-open loading
  /// mask so the user can always exit when playback is stuck on "正在准备播放…".
  Widget _buildLoadingDismissButton() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
          child: Align(
            alignment: Alignment.topLeft,
            child: Material(
              color: const Color(0x99121212),
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _leavePlayer,
                child: const SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: Icon(
                      Icons.arrow_back_rounded,
                      color: Color(0xFFE8E8E8),
                      size: 22,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  ({String? title, String? imageUrl}) _seekChapterPreviewFor(Duration target) {
    final chapters = _currentItem?.chapters;
    final title = previewLabelForPosition(
      chapters: chapters,
      introWindow: _introWindow,
      outroTrigger: _outroTrigger,
      position: target,
    );
    final ch = chapterAtPosition(chapters: chapters, position: target);
    final imageUrl =
        ch != null ? _emby?.chapterImageUrl(widget.itemId, ch) : null;
    return (title: title, imageUrl: imageUrl);
  }

  /// 键盘 seek 预览 OSD：居中显示目标位置、章节名/章节图、方向图标和进度条。
  Widget _buildSeekOsd() {
    final base = _arrowSeekBasePos ?? const Duration();
    final dur = _player.state.duration;
    if (dur <= Duration.zero) return const SizedBox.shrink();
    var target = base + Duration(seconds: _arrowAccumulatedSeconds);
    if (target < Duration.zero) target = Duration.zero;
    if (target > dur) target = dur;
    final dir = _arrowAccumulatedSeconds > 0;
    final fraction = dur.inMilliseconds > 0
        ? (target.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final preview = _seekChapterPreviewFor(target);
    final headers = _emby?.imageAuthHeaders ?? const <String, String>{};

    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
            decoration: BoxDecoration(
              color: const Color(0xE6121212),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0x18FFFFFF)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (preview.imageUrl != null &&
                    preview.imageUrl!.trim().isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 208,
                      height: 117,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0xFF202024)),
                          CachedNetworkImage(
                            imageUrl: preview.imageUrl!,
                            httpHeaders: headers.isEmpty ? null : headers,
                            fit: BoxFit.cover,
                            fadeInDuration: const Duration(milliseconds: 80),
                            errorWidget: (_, __, ___) => const Icon(
                              Icons.movie_outlined,
                              color: Color(0x61E8E8E8),
                              size: 26,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0x18FFFFFF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        dir
                            ? Icons.fast_forward_rounded
                            : Icons.fast_rewind_rounded,
                        color: const Color(0xFFE8E8E8),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      _fmtHms(target),
                      style: const TextStyle(
                        color: Color(0xFFE8E8E8),
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                if (preview.title != null &&
                    preview.title!.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      preview.title!.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFF5BE58),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  '${_fmtHms(base)} / ${_fmtHms(dur)}',
                  style: const TextStyle(
                    color: Color(0x9AE8E8E8),
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: 220,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0x26FFFFFF),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: fraction,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF64B5F6), Color(0xFF42A5F5)],
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNextEpisodeOverlay() {
    final ep = _nextEpisode!;
    final emby = _emby;
    final thumbUrl = emby?.posterUrlForItem(ep, maxHeight: 240);
    final headers = emby?.imageAuthHeaders ?? const <String, String>{};
    final isCompactMobile =
        context.inputModality == InputModality.touch && !_androidLandscape;
    final bottomOffset = _showChrome ? 108.0 : 28.0;
    return Positioned(
      left: isCompactMobile ? 16 : null,
      right: isCompactMobile ? 16 : 24,
      bottom: bottomOffset,
      child: SafeArea(
        top: false,
        left: false,
        right: !isCompactMobile,
        child: NextEpisodeCard(
          nextEpisode: ep,
          thumbnailUrl: thumbUrl,
          imageHeaders: headers,
          countdownSeconds: _nextEpCountdown,
          totalCountdownSeconds: _nextEpCountdownTotal,
          onPlayNow: () => _playNextEpisodeNow(),
          onCancel: () => _cancelNextEp(userDismissed: true),
          isTv: context.inputModality == InputModality.dpad,
          compact: isCompactMobile,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Sync landscape state with actual device orientation (phone/tablet only).
    if (isAndroidMobileUi) {
      final isLandscape =
          MediaQuery.of(context).orientation == Orientation.landscape;
      if (_androidLandscape != isLandscape && !_orientationChangeInProgress) {
        // Orientation changed externally (e.g. device physically rotated if other orientations allowed)
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _androidLandscape = isLandscape);
        });
      }
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _leavePlayer,
          ),
        ),
        body: ErrorView(
          message: _error!,
          onRetry: () => unawaited(_retryPlayback()),
        ),
      );
    }

    if (_controller == null) {
      // Pre-controller loading screen: bootstrap is still fetching
      // PlaybackInfo / creating the VideoController.  Wrap in PopScope + Focus
      // so the user can always exit (Escape / back button / system back) even
      // if the network call hangs indefinitely.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leavePlayer();
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              unawaited(_handleEscape());
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.keyF &&
                _canDesktopFullscreen) {
              unawaited(_toggleFullscreen());
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Theme(
            data: playerCinemaTheme(context),
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                children: [
                  LoadingIndicator(
                    message: _reconnecting ? '正在重连…' : '正在准备播放…',
                    foregroundColor: context.playerColors.foreground,
                    indicatorColor: context.playerColors.accent,
                  ),
                  _buildLoadingDismissButton(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return TvRemoteActions(
      onBack: isAndroidMobileUi
          ? () => unawaited(_onAndroidPopInvoked())
          : _leavePlayer,
      onPlayPause: _togglePlayPause,
      onFastForward: () {
        _onArrowDown(1, 30);
        _commitSeek();
      },
      onRewind: () {
        _onArrowDown(-1, 30);
        _commitSeek();
      },
      child: PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (isAndroidMobileUi) {
            unawaited(_onAndroidPopInvoked());
          } else {
            _leavePlayer();
          }
        }
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          // 方向键抬起
          if (event is KeyUpEvent) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _arrowHoldStart = null;
              if (_arrowIsLongPress) {
                // 长按结束 → 立即提交 seek
                _commitSeek();
              } else {
                // 短按抬起 → 启动 500ms 延迟定时器（期间再次短按会重置）
                _arrowSeekDelayTimer?.cancel();
                _arrowSeekDelayTimer =
                    Timer(const Duration(milliseconds: 500), () {
                  _commitSeek();
                });
              }
              _arrowIsLongPress = false;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          // 长按左右方向键 → 取消延迟定时器，仅更新预览
          if (event is KeyRepeatEvent) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _arrowSeekDelayTimer?.cancel();
              _arrowIsLongPress = true;
              _updateSeekPreview();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.space) {
            _togglePlayPause();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter) {
            if (_showNextEp && _nextEpisode != null && !_episodeListOpenNotifier.value) {
              _playNextEpisodeNow();
              return KeyEventResult.handled;
            }
            if (_introPillVisible &&
                _introWindow != null &&
                !_episodeListOpenNotifier.value) {
              _skipIntroNow();
              return KeyEventResult.handled;
            }
          }
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            if (_isMiniWindow) {
              unawaited(_toggleMiniWindow());
              return KeyEventResult.handled;
            }
            if (_showNextEp) {
              _cancelNextEp(userDismissed: true);
              return KeyEventResult.handled;
            }
            if (!_showChrome && _introPillVisible) {
              _dismissIntroPill();
              return KeyEventResult.handled;
            }
            unawaited(_handleEscape());
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.keyF) {
            if (_canDesktopFullscreen) {
              unawaited(_toggleFullscreen());
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _arrowIsLongPress = false;
            _onArrowDown(-1, 10);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _arrowIsLongPress = false;
            _onArrowDown(1, 10);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            _changeVolume(5);
            _onUserInteraction();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            _changeVolume(-5);
            _onUserInteraction();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.keyM) {
            _toggleMute();
            _onUserInteraction();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.keyD) {
            _danmaku.toggleEnabled();
            _onUserInteraction();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.keyP &&
              desktopMiniWindowSupported()) {
            unawaited(_toggleMiniWindow());
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Theme(
          data: playerCinemaTheme(context),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: ValueListenableBuilder<bool>(
            valueListenable: _episodeListOpenNotifier,
            builder: (context, episodeListOpen, _) {
              final hidePointerCursor =
                  context.inputModality == InputModality.pointer &&
                      !_showChrome &&
                      !episodeListOpen;
              return MouseRegion(
                cursor: hidePointerCursor
                    ? SystemMouseCursors.none
                    : MouseCursor.defer,
                onHover: (_) => _onUserInteraction(),
                child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: StreamBuilder<bool>(
                      stream: _player.stream.playing,
                      initialData: _player.state.playing,
                      builder: (context, playingSnap) => PlayerGestureLayer(
                        player: _player,
                        onTap: _onVideoTap,
                        onPlayPause: _togglePlayPause,
                        isPlaying: playingSnap.data ?? _player.state.playing,
                        onSeekRelative:
                            isAndroidMobileUi ? _seekRelative : null,
                        onSeekPreview: isAndroidMobileUi
                            ? (delta) => _gestureSeekPreview.value = delta
                            : null,
                        onVolumeDelta:
                            isAndroidMobileUi ? _changeVolume : null,
                        onUserInteraction: _onUserInteraction,
                        seekChapterPreviewBuilder: _seekChapterPreviewFor,
                        imageHeaders:
                            _emby?.imageAuthHeaders ?? const <String, String>{},
                        child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: isAndroidMobileUi ? null : _onVideoTap,
                        child: StreamBuilder<Track>(
                          stream: _player.stream.track,
                          initialData: _player.state.track,
                          builder: (context, trackSnap) {
                            final sub =
                                trackSnap.data?.subtitle ?? SubtitleTrack.no();
                            final overlay =
                                shouldUseFlutterSubtitleOverlay(sub);
                            final fit = _videoFitForViewport(context);
                            return LayoutBuilder(
                              builder: (context, constraints) {
                                final width = constraints.maxWidth;
                                final height = constraints.maxHeight;
                                // Stable key — recreating [Video] on resize breaks
                                // Android Surface attach on emulators.
                                final viewportKey = isAndroidMobileUi
                                    ? ValueKey<Object>(
                                        'android-video-${widget.itemId}',
                                      )
                                    : null;
                                // media_kit_video's `Video` gates its built-in
                                // `SubtitleView` on `!libass` (video_texture.dart).
                                // We keep `libass: true` for PGS bitmap compositing
                                // (media-kit #1371), so the built-in overlay never
                                // mounts. Mount `SubtitleView` ourselves here,
                                // controlled by `overlay`, so muxed-text subs
                                // (sub-ass=no + sub-text) actually render.
                                //
                                // Phone uses smaller bottom padding (24 vs 76)
                                // — desktop's 76 floats subs too high on a small
                                // landscape viewport.
                                final subBottom =
                                    _isMiniWindow
                                        ? 14.0
                                        : (isAndroidMobileUi ? 24.0 : 76.0);
                                final subFontSize = _subtitleFontSize;
                                final subStyle = _subtitleStyleConfig;
                                // The video is letterboxed (BoxFit.contain) on
                                // portrait / non-matching viewports, so an
                                // overlay anchored to the screen bottom drops
                                // muxed-text subs into the black bar below the
                                // video. Offset by the bottom bar to keep them
                                // just above the video frame. VideoParams is a
                                // stream — aspect arrives after first decode.
                                return ValueListenableBuilder<Rect?>(
                                  valueListenable: _controller!.rect,
                                  builder: (context, videoRect, _) {
                                    return StreamBuilder<VideoParams>(
                                      stream: _player.stream.videoParams,
                                      initialData: _player.state.videoParams,
                                      builder: (context, paramsSnap) {
                                        final params = paramsSnap.data ??
                                            _player.state.videoParams;
                                        // The controller rect is the real
                                        // display size (dw/dh after aspect
                                        // correction and rotation) — the same
                                        // size the Video FittedBox renders
                                        // with — so subtitles align with the
                                        // visible frame even when container
                                        // aspect differs from item metadata.
                                        final resolvedSubBottom = subBottom +
                                            subtitleLetterboxBottomForVideo(
                                              viewportWidth: width,
                                              viewportHeight: height,
                                              videoRect: videoRect,
                                              params: params,
                                              fallbackWidth:
                                                  _currentItem?.videoWidth,
                                              fallbackHeight:
                                                  _currentItem?.videoHeight,
                                            );
                                        return Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            Video(
                                              key: viewportKey,
                                              controller: _controller!,
                                              width: width,
                                              height: height,
                                              fit: fit,
                                              controls: NoVideoControls,
                                              subtitleViewConfiguration:
                                                  PlayerSubtitleStyle
                                                      .configuration(
                                                fontSize: subFontSize,
                                                visible: false,
                                                bottomPadding:
                                                    resolvedSubBottom,
                                                styleConfig: subStyle,
                                              ),
                                            ),
                                            Positioned.fill(
                                              child: ListenableBuilder(
                                                listenable: _danmaku,
                                                builder: (context, _) {
                                                  if (!_danmaku
                                                          .config.enabled ||
                                                      _danmaku
                                                          .comments.isEmpty) {
                                                    return const SizedBox
                                                        .shrink();
                                                  }
                                                  return StreamBuilder<
                                                      Duration>(
                                                    stream: _player
                                                        .stream.position,
                                                    initialData:
                                                        _player.state.position,
                                                    builder:
                                                        (context, posSnap) {
                                                      return StreamBuilder<
                                                          bool>(
                                                        stream: _player
                                                            .stream.playing,
                                                        initialData: _player
                                                            .state.playing,
                                                        builder: (context,
                                                            playSnap) {
                                                          return DanmakuOverlay(
                                                            comments: _danmaku
                                                                .comments,
                                                            config:
                                                                _danmaku.config,
                                                            position:
                                                                posSnap.data ??
                                                                    _player
                                                                        .state
                                                                        .position,
                                                            isPlaying:
                                                                playSnap.data ??
                                                                    _player
                                                                        .state
                                                                        .playing,
                                                            playbackRate:
                                                                _player
                                                                    .state.rate,
                                                            offsetSeconds:
                                                                _danmaku
                                                                    .offsetSeconds,
                                                          );
                                                        },
                                                      );
                                                    },
                                                  );
                                                },
                                              ),
                                            ),
                                            if (overlay)
                                              Positioned.fill(
                                                child: IgnorePointer(
                                                  child: SubtitleView(
                                                    key: PlayerSubtitleStyle
                                                        .viewKey(
                                                      resolvedSubBottom,
                                                      styleConfig: subStyle,
                                                      fontSize: subFontSize,
                                                    ),
                                                    controller: _controller!,
                                                    configuration:
                                                        PlayerSubtitleStyle
                                                            .configuration(
                                                      fontSize: subFontSize,
                                                      visible: true,
                                                      bottomPadding:
                                                          resolvedSubBottom,
                                                      styleConfig: subStyle,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        );
                                      },
                                    );
                                  },
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
                // Buffering mid-playback: keep the frame visible and show a
                // pill, so a slow CDN (or a seek still resolving the target
                // byte range) reads as "loading" instead of a frozen picture.
                // Gated here as well as in _syncBufferingFeedback: _loading can
                // flip between player-state events, and a stale stage must not
                // paint over the reconnect overlay.
                if (bufferingStage != BufferingStage.hidden &&
                    !_arrowSeekActive &&
                    !_loading &&
                    _error == null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: BufferingIndicator(
                        stage: bufferingStage,
                        bufferedPosition: _player.state.buffer,
                        duration: _player.state.duration,
                      ),
                    ),
                  ),
                if (_loading)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black87,
                      child: Stack(
                        children: [
                          LoadingIndicator(
                            message:
                                _reconnecting ? '正在重连…' : '正在准备播放…',
                            foregroundColor: context.playerColors.foreground,
                            indicatorColor: context.playerColors.accent,
                          ),
                          _buildLoadingDismissButton(),
                        ],
                      ),
                    ),
                  ),
                if (_arrowSeekActive) _buildSeekOsd(),
                if (_introPillVisible &&
                    _introWindow != null &&
                    !_loading &&
                    !_isMiniWindow &&
                    !episodeListOpen)
                  Positioned(
                    right: 24,
                    bottom: _showChrome ? 108 : 28,
                    child: SafeArea(
                      top: false,
                      left: false,
                      child: SkipIntroPill(
                        targetEnd: _introWindow!.end,
                        onSkip: _skipIntroNow,
                        onDismiss: _dismissIntroPill,
                        isTv: context.inputModality == InputModality.dpad,
                      ),
                    ),
                  ),
                if (_skipToastVisible &&
                    _introWindow != null &&
                    !_loading &&
                    !episodeListOpen)
                  Positioned(
                    left: 24,
                    bottom: _showChrome ? 108 : 28,
                    child: SafeArea(
                      top: false,
                      right: false,
                      child: SkipIntroToast(
                        targetEnd: _introWindow!.end,
                        onUndo: _undoSkipIntro,
                      ),
                    ),
                  ),
                if (_showNextEp &&
                    _nextEpisode != null &&
                    !_loading &&
                    !_isMiniWindow &&
                    !episodeListOpen)
                  _buildNextEpisodeOverlay(),
                if (_isMiniWindow && !_loading)
                  Positioned.fill(
                    child: StreamBuilder<Duration>(
                      stream: _player.stream.position,
                      initialData: _player.state.position,
                      builder: (context, posSnap) {
                        return StreamBuilder<bool>(
                          stream: _player.stream.playing,
                          initialData: _player.state.playing,
                          builder: (context, playSnap) {
                            final posMs =
                                (posSnap.data ?? _player.state.position)
                                    .inMilliseconds;
                            final durMs = _player.state.duration.inMilliseconds;
                            final frac = durMs > 0
                                ? (posMs / durMs).clamp(0.0, 1.0)
                                : 0.0;
                            return MiniWindowOverlay(
                              title: _currentItem?.name ?? '',
                              isPlaying:
                                  playSnap.data ?? _player.state.playing,
                              progressFraction: frac,
                              onStartDrag: () =>
                                  unawaited(desktopStartWindowDrag()),
                              onTogglePlayPause: _togglePlayPause,
                              onExitMiniWindow: () =>
                                  unawaited(_toggleMiniWindow()),
                              onClosePlayer: _leavePlayer,
                            );
                          },
                        );
                      },
                    ),
                  ),
                ValueListenableBuilder<bool>(
                  valueListenable: _episodeListOpenNotifier,
                  builder: (context, episodeListOpen, _) {
                    if (!_showChrome ||
                        _isMiniWindow ||
                        episodeListOpen ||
                        _loading) {
                      return const SizedBox.shrink();
                    }
                    return PlayerTopInfo(
                      title: _currentItem?.name ?? '',
                      onBack: _leavePlayer,
                    );
                  },
                ),
                // Hide bottom controls while the loading overlay is up — otherwise
                // the progress bar would render `_player.state.position` flipping
                // through 0 → seek(0) → resumeAt during the widListener bounce,
                // even though the video underneath is masked by the loading scrim.
                ValueListenableBuilder<bool>(
                  valueListenable: _episodeListOpenNotifier,
                  builder: (context, episodeListOpen, _) {
                    if (!_showChrome ||
                        _isMiniWindow ||
                        _loading ||
                        episodeListOpen) {
                      return const SizedBox.shrink();
                    }
                    return Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([
                          _episodeListOpenNotifier,
                          _danmaku,
                        ]),
                        builder: (context, _) {
                          final episodeListOpenInner =
                              _episodeListOpenNotifier.value;
                          return PlayerControls(
                            player: _player,
                            itemId: widget.itemId,
                            embySubtitles: _info?.subtitles ?? const [],
                            onUserInteraction: _onUserInteraction,
                            onPlayPause: _togglePlayPause,
                            onSeekTo: _seekTo,
                            effectivePosition: _effectivePlaybackPosition,
                            volumeShowToken: _volumeShowToken,
                            gestureSeekPreviewSeconds:
                                isAndroidMobileUi ? _gestureSeekPreview : null,
                            // 触屏（手机/平板）用紧凑布局；指针（桌面）与遥控（TV）用完整布局。
                            compact:
                                context.inputModality == InputModality.touch,
                            isFullScreen: _isFullScreenUi,
                            onToggleFullScreen: _fullScreenToggle,
                            showEpisodeControls: _currentItem?.seasonId != null,
                            hasPreviousEpisode: _hasPrevEpisode,
                            hasNextEpisode: _hasNextEpisode,
                            episodeListOpen: episodeListOpenInner,
                            onPreviousEpisode: _hasPrevEpisode
                                ? () => _goToAdjacentEpisode(next: false)
                                : null,
                            onNextEpisode: _hasNextEpisode
                                ? () => _goToAdjacentEpisode(next: true)
                                : null,
                            onToggleEpisodeList: _currentItem?.seasonId != null
                                ? _toggleEpisodeList
                                : null,
                            hasSkipConfig: !_seriesSkipConfig.isEmpty,
                            onOpenSkipSettings: _currentItem?.seriesId != null
                                ? () => unawaited(_openSkipSettingsSheet())
                                : null,
                            danmakuEnabled: _danmaku.config.enabled,
                            onOpenDanmakuSettings: () =>
                                unawaited(_openDanmakuSettingsSheet()),
                            onOpenSubtitleStyle: () =>
                                unawaited(_openSubtitleStyleSheet()),
                            isMiniWindow: _isMiniWindow,
                            onToggleMiniWindow: desktopMiniWindowSupported()
                                ? () => unawaited(_toggleMiniWindow())
                                : null,
                            chapters: _currentItem?.chapters ?? const [],
                            introWindow: _introWindow,
                            outroTrigger: _outroTrigger,
                            chapterImageUrlBuilder: (ch) =>
                                _emby?.chapterImageUrl(widget.itemId, ch),
                            imageHeaders: _emby?.imageAuthHeaders ??
                                const <String, String>{},
                          );
                        },
                      ),
                    );
                  },
                ),
                _buildEpisodeListOverlay(),
              ],
            ),
              );
            },
          ),
        ),
        ),
      ),
      ),
    );
  }
}
