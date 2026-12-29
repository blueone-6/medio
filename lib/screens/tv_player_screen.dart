import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/logging/app_log.dart';
import '../core/logging/perf.dart';
import '../core/player/chapter_timeline.dart';
import '../core/player/danmaku/danmaku_session_controller.dart';
import '../core/player/episode_navigation.dart';
import '../core/player/exo/exo_perf_event.dart';
import '../core/player/playback_resume.dart';
import '../core/player/player_codec_error.dart';
import '../core/player/player_home_refresh.dart';
import '../core/player/seek_step.dart';
import '../core/player/skip_intro_outro.dart';
import '../core/player/subtitle_style_config.dart';
import '../core/player/tv_exo/tv_exo_player.dart';
import '../core/player/tv_exo/tv_exo_video_view.dart';
import '../core/theme/app_colors.dart';
import '../core/tv/tv_remote_actions.dart' show TvRemoteActions, TvRemoteSelectKeys;
import '../core/player/external_cdn_headers.dart';
import '../core/player/netdisk_transport.dart';
import '../core/player/netdisk_types.dart';
import '../core/player/playback_prewarm.dart';
import '../models/emby/emby_media_item.dart';
import '../models/emby/emby_playback_info.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../utils/playback_http_headers.dart';
import '../utils/player_route.dart';
import '../widgets/error_view.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/player/buffering_indicator.dart';
import '../widgets/player/danmaku_overlay.dart';
import '../widgets/player/next_episode_card.dart';
import '../widgets/player/player_episode_panel.dart';
import '../widgets/player/player_gesture_hud.dart';
import '../widgets/player/player_hud_surface.dart';
import '../widgets/player/player_top_info.dart';
import '../widgets/player/skip_intro_pill.dart';
import '../widgets/player/skip_settings_sheet.dart';
import '../widgets/player/subtitle_style_sheet.dart';
import '../widgets/player/tv_exo_player_controls.dart';

/// Android TV playback screen — ExoPlayer (Media3) + SurfaceView.
///
/// Phone / desktop keep [PlayerScreen] (media_kit / libmpv).
class TvPlayerScreen extends ConsumerStatefulWidget {
  const TvPlayerScreen({
    super.key,
    required this.itemId,
    this.hintPositionTicks,
    this.hintPlayedPercentage,
  });

  final String itemId;
  final int? hintPositionTicks;

  /// Route resume hint (0–100) from item UserData; used with
  /// [hintPositionTicks] to decide whether a resume position is worth seeking.
  final double? hintPlayedPercentage;

  @override
  ConsumerState<TvPlayerScreen> createState() => _TvPlayerScreenState();
}

class _TvPlayerScreenState extends ConsumerState<TvPlayerScreen>
    with BufferingFeedbackMixin<TvPlayerScreen> {
  static const _chromeHideDelay = Duration(seconds: 4);

  late final TvExoPlayer _player;
  final FocusNode _playerFocusNode = FocusNode(debugLabel: 'tv_player');
  final FocusNode _controlsPrimaryFocusNode =
      FocusNode(debugLabel: 'tv_player_controls_play');
  EmbyService? _emby;
  EmbyPlaybackInfo? _info;
  EmbyMediaItem? _currentItem;

  /// Localhost netdisk transport URL currently handed to ExoPlayer, when the
  /// stream is routed through [NetdiskTransport].
  String? _activeProxyUrl;

  bool _loading = true;
  bool _reconnecting = false;
  String? _error;
  bool _showChrome = true;
  bool _leavingPlayer = false;
  bool _playbackReportedStopped = false;
  bool _codecFallbackAttempted = false;
  bool _codecFallbackInProgress = false;
  bool _episodeSwitching = false;

  Future<void>? _progressReportInFlight;
  int? _lastReportedPositionTicks;

  Timer? _progressTimer;
  Timer? _chromeIdleTimer;
  Timer? _settleTimeoutTimer;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<void>? _completedSub;
  StreamSubscription<void>? _readySub;
  StreamSubscription<TvExoPlayerState>? _stateSub;

  final ValueNotifier<TvExoPlayerState> _exoStateNotifier =
      ValueNotifier<TvExoPlayerState>(const TvExoPlayerState());
  TvExoPlayerState get _exoState => _exoStateNotifier.value;
  PerfSpan? _bootstrapSpan;
  Duration _resumeTarget = Duration.zero;
  bool _playbackSettled = false;

  final ValueNotifier<bool> _episodeListOpenNotifier =
      ValueNotifier<bool>(false);
  List<EmbyMediaItem>? _episodes;
  bool _hasPrevEpisode = false;
  bool _hasNextEpisode = false;

  // Next-episode card & intro/outro skip state.
  EmbyMediaItem? _nextEpisode;
  bool _showNextEp = false;
  Timer? _nextEpCountdownTimer;
  int _nextEpCountdown = 5;
  int _nextEpCountdownTotal = 5;
  bool _nextEpIsEarlyOutro = false;
  bool _nextEpCardDismissed = false;

  SeriesSkipConfig _seriesSkipConfig = const SeriesSkipConfig();
  SkipIntroWindow? _introWindow;
  ({Duration triggerAt, bool isEarlyOutro})? _outroTrigger;
  Duration? _lastSkipResolvedDuration;
  bool _introPillVisible = false;
  bool _introPillDismissed = false;
  bool _introAutoSkipped = false;
  bool _skipToastVisible = false;
  Timer? _skipToastTimer;
  bool _resumingMidEpisode = false;

  late final DanmakuSessionController _danmaku;
  late double _subtitleFontSize;
  late SubtitleStyleConfig _subtitleStyleConfig;

  DateTime _lastSeekAt = DateTime.now();
  ProviderContainer? _riverpodContainer;
  StreamSubscription<ExoPerfEvent>? _perfSub;
  PerfSpan? _seekSpan;
  PerfSpan? _firstFrameSpan;
  bool _nextEpWarmRequested = false;

  // D-pad hold-to-seek: the remote repeats slowly, so a timer drives the
  // acceleration curve while the key is down. The seek commits on key-up,
  // matching the desktop/keyboard behaviour instead of hammering ExoPlayer
  // with a seek per repeat event.
  static const _arrowHoldTick = Duration(milliseconds: 200);
  Timer? _arrowHoldTimer;
  DateTime? _arrowHoldStart;
  Duration? _arrowHoldBasePos;
  int _arrowAccumulatedSeconds = 0;
  int _arrowHoldDirection = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _riverpodContainer ??= ProviderScope.containerOf(context);
  }

  @override
  void initState() {
    super.initState();
    _player = TvExoPlayer();
    final initSettings = ref.read(settingsServiceProvider);
    _subtitleFontSize = initSettings.subtitleFontSize;
    _subtitleStyleConfig = initSettings.subtitleStyleConfig;
    _danmaku = DanmakuSessionController(
      settings: initSettings,
      service: ref.read(danmakuServiceProvider),
    );
    _stateSub = _player.stateStream.listen((s) {
      if (!mounted) return;
      _exoStateNotifier.value = s;
      syncBufferingFeedback(
        waiting: s.isBuffering && !_loading && _error == null,
      );
      _trySettlePlayback('position');
      _maybeWarmNextEpisode();
      _evaluateSkipAndNextEpisode(s.position, s.duration);
    });
    _readySub = _player.readyStream.listen((_) {
      _trySettlePlayback('ready');
    });
    _perfSub = _player.perfStream.listen(_onPerfEvent);
    _errorSub = _player.errorStream.listen((msg) {
      unawaited(_handlePlaybackError(msg));
    });
    _completedSub = _player.completedStream.listen((_) {
      unawaited(_onPlaybackCompleted());
    });
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    unawaited(_bootstrap());
  }

  bool _onHardwareKey(KeyEvent event) {
    if (!mounted || _loading || _error != null || _episodeListOpenNotifier.value) {
      return false;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    // When chrome controls or a focusable overlay (e.g. NextEpisodeCard) has
    // focus, let Flutter's focus tree handle D-pad arrows & Select so buttons
    // remain operable; only intercept dedicated media keys globally.
    final primary = FocusManager.instance.primaryFocus;
    final overlayFocusable = _showChrome || _showNextEp || _introPillVisible;
    final controlFocused = overlayFocusable &&
        primary != null &&
        primary != _playerFocusNode &&
        primary.hasPrimaryFocus;
    if (controlFocused) {
      if (event is KeyDownEvent && _showChrome) {
        _scheduleChromeHide();
      }
      final k = event.logicalKey;
      final isMediaKey = k == LogicalKeyboardKey.mediaRewind ||
          k == LogicalKeyboardKey.mediaFastForward ||
          k == LogicalKeyboardKey.mediaPlayPause ||
          k == LogicalKeyboardKey.mediaPlay ||
          k == LogicalKeyboardKey.mediaPause;
      if (!isMediaKey) return false;
    }
    return _handlePlayerKey(_playerFocusNode, event) == KeyEventResult.handled;
  }

  @override
  void dispose() {
    _danmaku.dispose();
    _chromeIdleTimer?.cancel();
    _settleTimeoutTimer?.cancel();
    _nextEpCountdownTimer?.cancel();
    _skipToastTimer?.cancel();
    _discardArrowHold();
    disposeBufferingFeedback();
    _unregisterActiveProxy();
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _playerFocusNode.dispose();
    _controlsPrimaryFocusNode.dispose();
    _progressTimer?.cancel();
    _errorSub?.cancel();
    _completedSub?.cancel();
    _readySub?.cancel();
    _stateSub?.cancel();
    _perfSub?.cancel();
    _seekSpan?.end(extraContext: const {'status': 'dispose'});
    _firstFrameSpan?.end(extraContext: const {'status': 'dispose'});
    _bootstrapSpan?.end(extraContext: {'settle_via': 'dispose'});
    _bootstrapSpan = null;
    _episodeListOpenNotifier.dispose();
    _exoStateNotifier.dispose();
    if (!_episodeSwitching && !_leavingPlayer) {
      _cancelProgressReporting();
      final stopFuture = _reportStoppedIfNeeded();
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
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  void _resetPlaybackSettle(Duration resumeAt) {
    _settleTimeoutTimer?.cancel();
    _playbackSettled = false;
    _resumeTarget = resumeAt;
    _settleTimeoutExtensions = 0;
  }

  int _settleTimeoutExtensions = 0;

  /// One re-bootstrap attempt per screen instance — `_resetPlaybackSettle`
  /// must not clear this, otherwise a persistently dead stream loops forever.
  bool _settleRebootstrapped = false;

  void _installPlaybackSettleWatcher(PerfSpan span) {
    _bootstrapSpan?.end(extraContext: {'settle_via': 'replaced'});
    _bootstrapSpan = span;
    _settleTimeoutTimer?.cancel();
    _settleTimeoutTimer = Timer(const Duration(seconds: 15), () {
      _onSettleTimeout();
    });
    _trySettlePlayback('install');
  }

  /// 15 s passed without a settled position. A cold strm (lazy MediaSource
  /// resolution + CDN first-byte) can legitimately take that long while
  /// ExoPlayer is still buffering — keep waiting then. But when the player is
  /// neither playing nor buffering (stream dead / rejected), silently dropping
  /// the loading mask leaves the user on a black screen with controls; retry
  /// the bootstrap once instead, and surface an error if it repeats.
  void _onSettleTimeout() {
    if (_playbackSettled || !mounted) return;
    if (_exoState.isBuffering || _exoState.isPlaying) {
      if (_settleTimeoutExtensions < 3) {
        _settleTimeoutExtensions++;
        _settleTimeoutTimer = Timer(const Duration(seconds: 10), _onSettleTimeout);
        return;
      }
    }
    // A user seek may still be applying — a cold-CDN byte-range resolution
    // briefly leaves the player idle (not playing, not buffering) before the
    // new position starts. Re-bootstrapping here is exactly the premature
    // "reconnect" the desktop seek verifier suppresses (see
    // seek_verification.dart). Defer while the seek is recent; the extension
    // budget bounds the wait so a genuinely stuck seek still recovers.
    if (_settleTimeoutExtensions < 3 &&
        DateTime.now().difference(_lastSeekAt).inSeconds < 8) {
      _settleTimeoutExtensions++;
      _settleTimeoutTimer = Timer(const Duration(seconds: 4), _onSettleTimeout);
      return;
    }
    if (!_settleRebootstrapped && !_exoState.isPlaying &&
        !_exoState.isBuffering) {
      _settleRebootstrapped = true;
      AppLog.instance.w(
        'TvPlayer',
        'settle timeout: player idle (not playing/buffering) - re-bootstrapping',
      );
      unawaited(_retryPlayback());
      return;
    }
    if (_settleTimeoutExtensions >= 3 && !_exoState.isPlaying) {
      _onPlaybackSettled('timeout-error');
      setState(() => _error = '播放长时间无响应，请重试');
      return;
    }
    _onPlaybackSettled('timeout');
  }

  /// Native renderer timestamps: the first frame is the truth for "the user
  /// can see it", and the seek landing is the truth for seek latency. Both are
  /// unavailable from the position echo (up to one interval late).
  void _onPerfEvent(ExoPerfEvent event) {
    if (event.isFirstFrame) {
      _bootstrapSpan?.stage('first_frame');
      _firstFrameSpan?.end(extraContext: {
        'nativeMs': event.elapsedMs,
        'posMs': event.position.inMilliseconds,
      });
      _firstFrameSpan = null;
      if (!_playbackSettled) _onPlaybackSettled('first_frame');
      return;
    }
    if (event.isSeekLanded) {
      final span = _seekSpan;
      _seekSpan = null;
      span?.end(extraContext: {
        'nativeMs': event.elapsedMs,
        'landedMs': event.position.inMilliseconds,
        'targetMs': event.requestedPosition?.inMilliseconds,
      });
    }
  }

  /// Starts a seek-latency span; a newer seek supersedes an unresolved one.
  void _noteSeek() {
    _lastSeekAt = DateTime.now();
    _seekSpan?.end(extraContext: const {'status': 'superseded'});
    _seekSpan = PerfTracer.start('tv_seek', context: {'itemId': widget.itemId});
  }

  void _trySettlePlayback(String reason) {
    if (_playbackSettled || !_loading) return;
    final pos = _exoState.position;
    if (isResumePositionSettled(pos, _resumeTarget)) {
      _onPlaybackSettled(reason);
      return;
    }
    if (_resumeTarget <= Duration.zero &&
        _exoState.isPlaying &&
        pos.inMilliseconds > 50) {
      _onPlaybackSettled('playing');
    }
  }

  void _onPlaybackSettled(String reason) {
    if (_playbackSettled) return;
    _playbackSettled = true;
    _settleTimeoutTimer?.cancel();
    _settleTimeoutTimer = null;
    final span = _bootstrapSpan;
    if (span != null) {
      span.end(extraContext: {'settle_via': reason});
      _bootstrapSpan = null;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _reconnecting = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _playerFocusNode.requestFocus();
      _scheduleChromeHide();
    });
  }

  /// Registers a netdisk/strm upstream with [NetdiskTransport] and returns the
  /// localhost URL, or null when the stream should open directly. The transport
  /// owns per-CDN headers, bounded ranges, disk caching, and transparent
  /// re-resolution of expired signed URLs.
  Future<String?> _transportUrlFor(
    EmbyPlaybackInfo pb, {
    Future<String>? warmCdn,
  }) async {
    final emby = _emby;
    final strm = pb.strmViaEmbyStream;
    final external = isExternalCdnPlaybackUrl(pb.streamUrl);
    if (emby == null || (!strm && !external)) return null;
    try {
      var upstream = pb.streamUrl;
      Map<String, String> headers;
      Future<ResolvedStreamTarget> Function()? refresh;
      if (strm) {
        // Prewarmed on the detail page when possible; resolve here otherwise.
        String? warmed;
        if (warmCdn != null) {
          final candidate =
              await warmCdn.timeout(const Duration(seconds: 4), onTimeout: () => '');
          if (isExternalCdnPlaybackUrl(candidate)) warmed = candidate;
        }
        final resolved = warmed ?? await emby.resolveExternalCdnUrl(pb.streamUrl);
        if (isExternalCdnPlaybackUrl(resolved)) {
          upstream = resolved;
          headers = externalCdnPlaybackHttpHeadersForUrl(resolved);
        } else {
          headers = externalCdnPlaybackHttpHeaders();
        }
        refresh = () => emby.reResolveCdnTarget(pb.streamUrl);
      } else {
        headers = externalCdnPlaybackHttpHeadersForUrl(pb.streamUrl);
      }
      if (!mounted) return null;
      _unregisterActiveProxy();
      final local = await NetdiskTransport.instance.register(
        upstreamUrl: upstream,
        headers: headers,
        cacheKey: '${widget.itemId}/${pb.mediaSourceId}',
        // Pre-resolved CDN URLs expire; the Emby stream URL 307s to a fresh one
        // per request, which is the fast recovery path for a mid-session expiry.
        redirectUrl: strm ? pb.streamUrl : null,
        refresh: refresh,
      );
      if (!mounted) {
        NetdiskTransport.instance.unregister(local);
        return null;
      }
      _activeProxyUrl = local;
      AppLog.instance.i(
        'TvPlayer',
        'netdisk transport route ${AppLog.redactUrl(local)}',
      );
      return local;
    } catch (e) {
      AppLog.instance.w('TvPlayer', 'transport registration failed: $e');
      return null;
    }
  }

  void _unregisterActiveProxy() {
    final url = _activeProxyUrl;
    if (url == null) return;
    NetdiskTransport.instance.unregister(url);
    _activeProxyUrl = null;
  }

  Future<void> _bootstrap() async {
    final span = PerfTracer.start('tv_player_bootstrap');
    try {
      _lastSeekAt = DateTime.now();
      final emby = ref.read(embyServiceProvider);
      _emby = emby;
      final settings = ref.read(settingsServiceProvider);
      final startTimeTicks = widget.hintPositionTicks ?? 0;

      final seed = await PlaybackPrewarm.resolve(
        emby: emby,
        itemId: widget.itemId,
        startTimeTicks: startTimeTicks,
        reason: 'tv',
      );
      span.stage('playback_info');
      if (!mounted) return;

      final pb = seed.info;
      final item = seed.item;
      _currentItem = item;
      _danmaku.attachItem(item);
      _info = pb;

      // Cold strm MediaSources resolve lazily server-side: the first
      // PlaybackInfo may carry no RunTimeTicks while the item metadata does.
      final effectiveRunTimeTicks = pb.runTimeTicks ?? item.runTimeTicks;
      final resumeAt = resumePlaybackPosition(
        playbackPositionTicks:
            startTimeTicks > 0 ? startTimeTicks : widget.hintPositionTicks,
        runTimeTicks: effectiveRunTimeTicks,
        playedPercentage: widget.hintPlayedPercentage,
      );

      var openUrl = pb.streamUrl;
      if (!mounted) return;

      final proxyUrl = await _transportUrlFor(pb, warmCdn: seed.cdnUrlFuture);
      span.stage('stream_url');
      if (!mounted) return;
      if (proxyUrl != null) openUrl = proxyUrl;

      final headers = proxyUrl != null
          ? null
          : playbackHttpHeaders(
                openUrl,
                embyServerBase: settings.embyServerUrl,
                embyToken: settings.embyAccessToken,
              ) ??
              (isExternalCdnPlaybackUrl(openUrl)
                  ? externalCdnPlaybackHttpHeadersForUrl(openUrl)
                  : (pb.strmViaEmbyStream
                      ? externalCdnPlaybackHttpHeaders()
                      : null));

      // go-emby2openlist resolves MediaSource lazily for strm items: the first
      // PlaybackInfo may return empty MediaStreams (subs=0). Re-fetch to pick
      // up subtitles before ExoPlayer opens (ExoPlayer cannot add external
      // subtitle tracks after setSource).
      //
      // The player's own PlaybackInfo is normally the prewarmed one (fetched on
      // the detail page), so by here the server has usually resolved already.
      // The retry budget is therefore short: waiting 12 s before the first
      // frame costs more than opening without a sidecar subtitle.
      var subtitle = pb.preferredExoTextSubtitle;
      if (subtitle == null &&
          pb.strmViaEmbyStream &&
          pb.subtitles.isEmpty &&
          !pb.hasResolvedMediaStreams) {
        const retryDelays = [Duration(milliseconds: 1200), Duration(milliseconds: 1800)];
        for (var attempt = 0; attempt < retryDelays.length && subtitle == null; attempt++) {
          await Future<void>.delayed(retryDelays[attempt]);
          if (!mounted) return;
          try {
            final freshPb = await emby.getPlaybackInfo(widget.itemId);
            if (!mounted) return;
            if (freshPb.subtitles.isNotEmpty) {
              subtitle = freshPb.preferredExoTextSubtitle;
              AppLog.instance.i(
                'TvPlayer',
                'refetched subtitles: ${freshPb.subtitles.length} tracks '
                    '(attempt ${attempt + 1}) itemId=${widget.itemId}',
              );
            }
          } catch (e) {
            AppLog.instance.w(
              'TvPlayer',
              'refetch subtitles failed (attempt ${attempt + 1}): $e',
            );
          }
        }
      }

      final isHdr = item.isHdr;
      final videoRange = item.videoRange;
      AppLog.instance.i(
        'TvPlayer',
        'open itemId=${widget.itemId} url=${AppLog.redactUrl(openUrl)} '
            'resume=${resumeAt?.inSeconds}s subtitle=${subtitle?.label} '
            'exo=${subtitle != null} hdr=$isHdr range=$videoRange',
      );

      final resumeTarget = resumeAt ?? Duration.zero;
      _resumingMidEpisode = resumeTarget > const Duration(seconds: 5);
      _resetPlaybackSettle(resumeTarget);

      _firstFrameSpan = PerfTracer.start(
        'tv_first_frame',
        context: {
          'itemId': widget.itemId,
          'warm': seed.fromWarm,
          'strm': pb.strmViaEmbyStream,
        },
      );
      await _player.setSource(
        url: openUrl,
        headers: headers,
        startPosition: resumeTarget,
        subtitleUrl: subtitle?.exoStreamUrl,
        subtitleMime: subtitle != null ? exoSubtitleMimeForEmby(subtitle) : null,
        isHdrContent: isHdr,
        videoRange: videoRange,
      );

      if (!mounted) return;
      unawaited(
        _player.setSubtitleStyle(
          _subtitleStyleConfig,
          fontScale: _subtitleFontSize / 48.0,
        ),
      );

      _installPlaybackSettleWatcher(span);

      final reportTicks = resumeTarget > Duration.zero
          ? (resumeTarget.inMicroseconds * 10).clamp(0, 1 << 62).toInt()
          : startTimeTicks;
      unawaited(emby.reportPlaybackStarted(
        itemId: widget.itemId,
        mediaSourceId: pb.mediaSourceId,
        playSessionId: pb.playSessionId,
        positionTicks: reportTicks,
      ));
      recordLocalSeriesWatchAnchor(
        _riverpodContainer,
        item: _currentItem,
        positionTicks: reportTicks,
        runTimeTicks: _effectiveRunTimeTicks,
      );

      _progressTimer ??= Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(_reportProgress()),
      );

      unawaited(_fetchEpisodes());

      final speed = settings.defaultPlaybackSpeed;
      if (speed != 1.0) {
        unawaited(_player.setPlaybackSpeed(speed));
      }
    } catch (e, st) {
      span.endError(e, st);
      _bootstrapSpan = null;
      AppLog.instance.e('TvPlayer', 'bootstrap failed', error: e, stackTrace: st);
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _handlePlaybackError(String raw) async {
    if (!mounted || _codecFallbackInProgress) return;
    if (isRecoverablePlayerCodecError(raw) && !_codecFallbackAttempted) {
      await _handleCodecFallback(raw);
      return;
    }
    if (mounted) {
      setState(() {
        _error = playerCodecErrorFinalMessage(raw);
        _loading = false;
      });
    }
  }

  Future<void> _handleCodecFallback(String raw) async {
    if (_codecFallbackAttempted || _codecFallbackInProgress) return;
    final emby = _emby;
    if (emby == null) return;

    _codecFallbackAttempted = true;
    _codecFallbackInProgress = true;
    try {
      setState(() {
        _error = null;
        _loading = true;
        _reconnecting = true;
      });

      final ticks = (_exoState.position.inMicroseconds * 10)
          .clamp(0, 1 << 62)
          .toInt();
      final pb = await emby.getPlaybackInfo(
        widget.itemId,
        startTimeTicks: ticks > 0 ? ticks : (widget.hintPositionTicks ?? 0),
      );
      if (!mounted) return;

      await _player.stop();
      _info = pb;
      var openUrl = pb.streamUrl;
      if (!mounted) return;

      final settings = ref.read(settingsServiceProvider);
      final proxyUrl = await _transportUrlFor(pb);
      if (!mounted) return;
      if (proxyUrl != null) openUrl = proxyUrl;

      final headers = proxyUrl != null
          ? null
          : playbackHttpHeaders(
                openUrl,
                embyServerBase: settings.embyServerUrl,
                embyToken: settings.embyAccessToken,
              ) ??
              (isExternalCdnPlaybackUrl(openUrl)
                  ? externalCdnPlaybackHttpHeadersForUrl(openUrl)
                  : (pb.strmViaEmbyStream
                      ? externalCdnPlaybackHttpHeaders()
                      : null));

      final resumeAt = Duration(
        microseconds: (ticks > 0 ? ticks : 0) ~/ 10,
      );
      final subtitle = pb.preferredExoTextSubtitle;
      final item = _currentItem;
      final isHdr = item?.isHdr ?? false;
      final videoRange = item?.videoRange;

      _resetPlaybackSettle(resumeAt);
      final fallbackSpan = PerfTracer.start('tv_player_codec_fallback');

      await _player.setSource(
        url: openUrl,
        headers: headers,
        startPosition: resumeAt,
        subtitleUrl: subtitle?.exoStreamUrl,
        subtitleMime: subtitle != null ? exoSubtitleMimeForEmby(subtitle) : null,
        isHdrContent: isHdr,
        videoRange: videoRange,
      );

      if (mounted) {
        _installPlaybackSettleWatcher(fallbackSpan);
      } else {
        fallbackSpan.end(extraContext: {'settle_via': 'unmounted'});
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = playerCodecErrorFinalMessage(raw);
          _loading = false;
          _reconnecting = false;
        });
      }
    } finally {
      _codecFallbackInProgress = false;
    }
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
    final pos = _exoState.position;
    final ticks = (pos.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
    if (_playbackReportedStopped) return;
    await emby.reportProgress(
      itemId: widget.itemId,
      mediaSourceId: i.mediaSourceId,
      playSessionId: i.playSessionId,
      positionTicks: ticks,
      isPaused: !_exoState.isPlaying,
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
      unawaited(ref.read(playHistoryServiceProvider).recordPlay(
            itemId: item.id,
            type: item.type,
            seriesId: item.seriesId,
          ));
    } catch (_) {}
  }

  int? _playbackExitPositionTicks() {
    final pos = _exoState.position;
    if (pos > Duration.zero) {
      return (pos.inMicroseconds * 10).clamp(0, 1 << 62).toInt();
    }
    return _lastReportedPositionTicks;
  }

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

  void _cancelProgressReporting() {
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  Future<void> _fetchEpisodes() async {
    final item = _currentItem;
    if (item?.seasonId == null) return;
    final emby = _emby;
    if (emby == null) return;
    try {
      final episodes = sortEpisodesByIndex(await emby.getEpisodes(item!.seasonId!));
      if (!mounted) return;
      final adj = adjacentEpisodesInSeason(episodes, widget.itemId);
      setState(() {
        _episodes = episodes;
        _nextEpisode = adj.next;
        _hasPrevEpisode = adj.previous != null;
        _hasNextEpisode = adj.next != null;
      });
      _recomputeSkipWindows(_exoState.duration);
    } catch (_) {}
  }

  /// Warms the next episode's playback once the current one is nearly over.
  /// See the phone screen for why the request is deferred to the last
  /// minutes: warm entries expire after ~3 minutes.
  void _maybeWarmNextEpisode() {
    if (_nextEpWarmRequested) return;
    final episodes = _episodes;
    if (episodes == null || episodes.isEmpty) return;
    final next = adjacentEpisodesInSeason(episodes, widget.itemId).next;
    if (next == null) return;
    final pos = _exoState.position;
    final dur = _exoState.duration;
    if (dur <= Duration.zero) return;
    if (dur - pos > const Duration(minutes: 3)) return;
    final emby = _emby;
    if (emby == null) return;
    _nextEpWarmRequested = true;
    PlaybackPrewarm.warm(
      emby: emby,
      itemId: next.id,
      startTimeTicks: playerStartTimeTicks(next),
      reason: 'next-episode',
      prefetchHead: true,
    );
  }

  Future<void> _onPlaybackCompleted() async {
    if (_loading) return;
    if (DateTime.now().difference(_lastSeekAt).inSeconds < 3) return;
    final pos = _exoState.position;
    final dur = _exoState.duration;
    if (!isPlaybackNearEnd(pos, dur)) return;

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
    final item = _currentItem;
    if (item?.seasonId == null) return;

    List<EmbyMediaItem> episodes = _episodes ?? [];
    if (episodes.isEmpty) {
      final emby = _emby;
      if (emby == null) return;
      try {
        episodes = sortEpisodesByIndex(await emby.getEpisodes(item!.seasonId!));
      } catch (_) {
        return;
      }
    }
    final next = adjacentEpisodesInSeason(episodes, widget.itemId).next;
    if (next == null || !mounted) return;
    if (_showNextEp && !_nextEpIsEarlyOutro) {
      _nextEpisode = next;
      _playNextEpisodeNow(fromCompletion: true);
      return;
    }
    setState(() {
      _nextEpisode = next;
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_showChrome) _playerFocusNode.requestFocus();
    });
  }

  void _playNextEpisodeNow({bool fromCompletion = false}) {
    _nextEpCountdownTimer?.cancel();
    if (_episodeSwitching || _nextEpisode == null) return;
    final dur = _exoState.duration;
    final ticksSource =
        (!fromCompletion && dur > Duration.zero) ? dur : _exoState.position;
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
    _episodeSwitching = true;
    context.replace(playerRouteForItem(next.id));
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
    if (!_playbackSettled || _loading || _episodeSwitching) return;
    if (dur < const Duration(seconds: 60)) return;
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
      _noteSeek();
      unawaited(_player.seekTo(target));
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
    _noteSeek();
    unawaited(_player.seekTo(win.end));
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

  void _handleTvBack() {
    if (_episodeListOpenNotifier.value) {
      _episodeListOpenNotifier.value = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showChrome) {
          _controlsPrimaryFocusNode.requestFocus();
        }
      });
      return;
    }
    if (_showNextEp) {
      _cancelNextEp(userDismissed: true);
      return;
    }
    if (_showChrome) {
      _chromeIdleTimer?.cancel();
      setState(() => _showChrome = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playerFocusNode.requestFocus();
      });
      return;
    }
    if (!_showChrome && _introPillVisible) {
      _dismissIntroPill();
      return;
    }
    _leavePlayer();
  }

  Future<void> _openSkipSettingsSheet() async {
    final item = _currentItem;
    if (item == null) return;
    _chromeIdleTimer?.cancel();
    final dur = _exoState.duration;
    final pos = _exoState.position;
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
      isTv: true,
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
    _recomputeSkipWindows(_exoState.duration);
    _evaluateSkipAndNextEpisode(_exoState.position, _exoState.duration);
  }

  Future<void> _openDanmakuSettingsSheet() async {
    _chromeIdleTimer?.cancel();
    await _danmaku.openSettingsSheet(context, isTv: true);
    if (!mounted) return;
    _scheduleChromeHide();
  }

  Future<void> _openSubtitleStyleSheet() async {
    _chromeIdleTimer?.cancel();
    final settings = ref.read(settingsServiceProvider);
    await showSubtitleStyleSheet(
      context,
      initialFontSize: _subtitleFontSize,
      initialStyle: _subtitleStyleConfig,
      defaultFontSize: 48.0,
      isTv: true,
      onChanged: (fontSize, style) {
        setState(() {
          _subtitleFontSize = fontSize;
          _subtitleStyleConfig = style;
        });
        unawaited(settings.setSubtitleFontSize(fontSize));
        unawaited(settings.setSubtitleStyleConfig(style));
        unawaited(
          _player.setSubtitleStyle(style, fontScale: fontSize / 48.0),
        );
      },
    );
    if (!mounted) return;
    _scheduleChromeHide();
  }

  void _leavePlayer() {
    if (_leavingPlayer) return;
    _leavingPlayer = true;
    _discardArrowHold();
    final exitTicks = _playbackExitPositionTicks();
    final stopFuture = () async {
      await _reportStoppedIfNeeded(positionTicks: exitTicks);
      await _player.stop();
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

  void _scheduleChromeHide() {
    _chromeIdleTimer?.cancel();
    if (!_showChrome) return;
    _chromeIdleTimer = Timer(_chromeHideDelay, () {
      if (!mounted) return;
      setState(() => _showChrome = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_showChrome && !_episodeListOpenNotifier.value) {
          _playerFocusNode.requestFocus();
        }
      });
    });
  }

  void _openChromeAndFocusControls() {
    if (!mounted) return;
    if (!_showChrome) {
      setState(() => _showChrome = true);
    }
    _scheduleChromeHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showChrome && !_episodeListOpenNotifier.value) {
        _controlsPrimaryFocusNode.requestFocus();
      }
    });
  }

  void _onUserInteraction() {
    if (!mounted) return;
    if (!_showChrome) {
      setState(() => _showChrome = true);
    }
    _scheduleChromeHide();
  }

  void _onVideoTap() {
    setState(() => _showChrome = !_showChrome);
    if (_showChrome) {
      _scheduleChromeHide();
    } else {
      _chromeIdleTimer?.cancel();
    }
  }

  void _togglePlayPause() {
    if (_exoState.isPlaying) {
      unawaited(_player.pause());
    } else {
      unawaited(_player.play());
    }
    _onUserInteraction();
  }

  Duration _clampToDuration(Duration target) {
    final dur = _exoState.duration;
    var clamped = target < Duration.zero ? Duration.zero : target;
    if (dur > Duration.zero && clamped > dur) clamped = dur;
    return clamped;
  }

  void _seekBy(int seconds) {
    _noteSeek();
    unawaited(_player.seekTo(_clampToDuration(
      _exoState.position + Duration(seconds: seconds),
    )));
    _onUserInteraction();
  }

  /// Starts the accelerated preview for a held D-pad arrow. The first step is
  /// applied immediately; the timer ramps subsequent steps with hold time and
  /// the seek is committed on key-up.
  void _beginArrowHold(int direction, int baseStep) {
    if (_arrowHoldTimer != null) return;
    _arrowHoldDirection = direction;
    _arrowHoldBasePos = _exoState.position;
    _arrowAccumulatedSeconds = direction * baseStep;
    _arrowHoldStart = DateTime.now();
    _onUserInteraction();
    _arrowHoldTimer = Timer.periodic(_arrowHoldTick, (_) {
      if (!mounted || _arrowHoldStart == null) return;
      final held = DateTime.now().difference(_arrowHoldStart!);
      // Remote safety: if the key-up never reaches us, stop instead of
      // accumulating an unbounded offset forever.
      if (held >= const Duration(seconds: 20)) {
        _endArrowHold();
        return;
      }
      setState(() {
        _arrowAccumulatedSeconds +=
            _arrowHoldDirection * gestureSeekStepForHold(held);
      });
    });
    setState(() {});
  }

  Duration? get _arrowSeekTarget {
    final base = _arrowHoldBasePos;
    if (base == null) return null;
    return _clampToDuration(
      base + Duration(seconds: _arrowAccumulatedSeconds),
    );
  }

  /// Commits the accumulated offset. Safe to call twice: the desktop/global
  /// key paths both see the same key-up event.
  void _endArrowHold() {
    if (_arrowHoldTimer == null) return;
    final base = _arrowHoldBasePos;
    final offset = _arrowAccumulatedSeconds;
    _discardArrowHold();
    if (base == null || offset == 0) {
      if (mounted) setState(() {});
      return;
    }
    _noteSeek();
    if (mounted) setState(() {});
    unawaited(
      _player.seekTo(_clampToDuration(base + Duration(seconds: offset))),
    );
  }

  void _discardArrowHold() {
    _arrowHoldTimer?.cancel();
    _arrowHoldTimer = null;
    _arrowHoldStart = null;
    _arrowHoldBasePos = null;
    _arrowAccumulatedSeconds = 0;
    _arrowHoldDirection = 0;
  }

  KeyEventResult _handlePlayerKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      if ((event.logicalKey == LogicalKeyboardKey.arrowLeft ||
              event.logicalKey == LogicalKeyboardKey.arrowRight) &&
          _arrowHoldTimer != null) {
        _endArrowHold();
        return KeyEventResult.handled;
      }
      // Not our hold (e.g. scrolling the episode panel): let it through.
      return KeyEventResult.ignored;
    }
    // The one-shot key below starts the hold; the timer (not the repeat rate)
    // drives the acceleration, so repeats are consumed without extra seeks.
    if (event is KeyRepeatEvent) {
      if ((event.logicalKey == LogicalKeyboardKey.arrowLeft ||
              event.logicalKey == LogicalKeyboardKey.arrowRight) &&
          _arrowHoldTimer != null) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _beginArrowHold(-1, 10);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _beginArrowHold(1, 10);
      return KeyEventResult.handled;
    }
    // Any other key means the hold is over; commit before acting on it.
    _endArrowHold();
    if (key == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-30);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(30);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause ||
        key == LogicalKeyboardKey.space) {
      _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (TvRemoteSelectKeys.isSelect(key)) {
      if (!_showChrome && _showNextEp && _nextEpisode != null) {
        _playNextEpisodeNow();
      } else if (!_showChrome && _introPillVisible && _introWindow != null) {
        _skipIntroNow();
      } else if (!_showChrome) {
        _openChromeAndFocusControls();
      } else {
        _togglePlayPause();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.contextMenu) {
      _openChromeAndFocusControls();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onSelectEpisode(String episodeId) {
    _episodeListOpenNotifier.value = false;
    final exitTicks = _playbackExitPositionTicks();
    unawaited(_reportStoppedIfNeeded(positionTicks: exitTicks));
    _episodeSwitching = true;
    if (mounted) context.replace(playerRouteForItem(episodeId));
  }

  void _goToAdjacentEpisode({bool next = true}) {
    final episodes = _episodes;
    if (episodes == null) return;
    final adj = adjacentEpisodesInSeason(episodes, widget.itemId);
    final target = next ? adj.next : adj.previous;
    if (target != null) _onSelectEpisode(target.id);
  }

  Future<void> _retryPlayback() async {
    setState(() {
      _error = null;
      _loading = true;
      _codecFallbackAttempted = false;
    });
    await _bootstrap();
  }

  bool get _showEpisodeControls =>
      _currentItem?.type == 'Episode' && (_episodes?.isNotEmpty ?? false);

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _leavePlayer,
          ),
        ),
        body: ErrorView(message: _error!, onRetry: () => unawaited(_retryPlayback())),
      );
    }

    return TvRemoteActions(
      onBack: _handleTvBack,
      onPlayPause: _togglePlayPause,
      onFastForward: () => _seekBy(30),
      onRewind: () => _seekBy(-30),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleTvBack();
        },
        child: Theme(
          data: playerCinemaTheme(context),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
            fit: StackFit.expand,
            children: [
              const Center(
                child: TvExoVideoView(),
              ),
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([_danmaku, _exoStateNotifier]),
                  builder: (context, _) {
                    if (!_danmaku.config.enabled ||
                        _danmaku.comments.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    final exoState = _exoStateNotifier.value;
                    return DanmakuOverlay(
                      comments: _danmaku.comments,
                      config: _danmaku.config,
                      position: exoState.position,
                      isPlaying: exoState.isPlaying,
                      offsetSeconds: _danmaku.offsetSeconds,
                    );
                  },
                ),
              ),
              if (_loading)
                ColoredBox(
                  color: Colors.black87,
                  child: LoadingIndicator(
                    message: _reconnecting ? '正在重连…' : '正在准备播放…',
                    foregroundColor: context.playerColors.foreground,
                    indicatorColor: context.playerColors.accent,
                  ),
                ),
              // Buffering mid-playback: keep the frame visible and add a pill, so
              // a slow network reads as "loading" rather than a frozen picture.
              // Gated here as well as in syncBufferingFeedback: a codec fallback
              // flips _loading on between state events, and a stale stage must
              // not paint over the reconnect overlay.
              if (bufferingStage != BufferingStage.hidden &&
                  !_loading &&
                  _error == null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<TvExoPlayerState>(
                      valueListenable: _exoStateNotifier,
                      builder: (context, exoState, _) => BufferingIndicator(
                        stage: bufferingStage,
                        bufferedPosition: exoState.bufferedPosition,
                        duration: exoState.duration,
                      ),
                    ),
                  ),
                ),
              // Key + tap layer above PlatformView (native view steals Flutter focus).
              // Keys are handled once in `_onHardwareKey` (not duplicated here).
              if (!_loading)
                Positioned.fill(
                  child: Focus(
                    focusNode: _playerFocusNode,
                    autofocus: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _onVideoTap,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                // Held D-pad preview: the video only seeks on release, so show
                // where the jump will land.
                if (_arrowHoldTimer != null && !_loading)
                  ValueListenableBuilder<TvExoPlayerState>(
                    valueListenable: _exoStateNotifier,
                    builder: (context, exoState, _) {
                      if (exoState.duration <= Duration.zero) {
                        return const SizedBox.shrink();
                      }
                      final target = _arrowSeekTarget;
                      final chapters = _currentItem?.chapters;
                      final chapterTitle = target != null
                          ? previewLabelForPosition(
                              chapters: chapters,
                              introWindow: _introWindow,
                              outroTrigger: _outroTrigger,
                              position: target,
                            )
                          : null;
                      final ch = target != null
                          ? chapterAtPosition(
                              chapters: chapters,
                              position: target,
                            )
                          : null;
                      final previewUrl = ch != null
                          ? _emby?.chapterImageUrl(widget.itemId, ch)
                          : null;
                      return PlayerGestureHud(
                        visible: true,
                        kind: PlayerGestureHudKind.seek,
                        seekSeconds: _arrowAccumulatedSeconds,
                        seekTarget: target,
                        seekDuration: exoState.duration,
                        seekChapterTitle: chapterTitle,
                        seekPreviewImageUrl: previewUrl,
                        seekPreviewImageHeaders:
                            _emby?.imageAuthHeaders ?? const <String, String>{},
                        isTv: true,
                      );
                    },
                  ),
                if (_introPillVisible &&
                    _introWindow != null &&
                    !_loading)
                  ValueListenableBuilder<bool>(
                    valueListenable: _episodeListOpenNotifier,
                    builder: (context, episodeListOpen, _) {
                      if (episodeListOpen) return const SizedBox.shrink();
                      return Positioned(
                        right: 48,
                        bottom: _showChrome ? 120 : 36,
                        child: SkipIntroPill(
                          targetEnd: _introWindow!.end,
                          onSkip: _skipIntroNow,
                          isTv: true,
                        ),
                      );
                    },
                  ),
                if (_skipToastVisible &&
                    _introWindow != null &&
                    !_loading)
                  ValueListenableBuilder<bool>(
                    valueListenable: _episodeListOpenNotifier,
                    builder: (context, episodeListOpen, _) {
                      if (episodeListOpen) return const SizedBox.shrink();
                      return Positioned(
                        left: 48,
                        bottom: _showChrome ? 120 : 36,
                        child: SkipIntroToast(
                          targetEnd: _introWindow!.end,
                        ),
                      );
                    },
                  ),
                if (_showNextEp &&
                    _nextEpisode != null &&
                    !_loading)
                  ValueListenableBuilder<bool>(
                    valueListenable: _episodeListOpenNotifier,
                    builder: (context, episodeListOpen, _) {
                      if (episodeListOpen) return const SizedBox.shrink();
                      final ep = _nextEpisode!;
                      final emby = _emby;
                      return Positioned(
                        right: 48,
                        bottom: _showChrome ? 120 : 36,
                        child: NextEpisodeCard(
                          nextEpisode: ep,
                          thumbnailUrl: emby?.posterUrlForItem(ep, maxHeight: 240),
                          imageHeaders:
                              emby?.imageAuthHeaders ?? const <String, String>{},
                          countdownSeconds: _nextEpCountdown,
                          totalCountdownSeconds: _nextEpCountdownTotal,
                          onPlayNow: () => _playNextEpisodeNow(),
                          onCancel: () => _cancelNextEp(userDismissed: true),
                          isTv: true,
                        ),
                      );
                    },
                  ),
                if (_showChrome && !_loading)
                  ValueListenableBuilder<bool>(
                    valueListenable: _episodeListOpenNotifier,
                    builder: (context, episodeListOpen, _) {
                      if (episodeListOpen) return const SizedBox.shrink();
                      return PlayerTopInfo(
                        title: _currentItem?.name ?? '',
                        onBack: _leavePlayer,
                        isTv: true,
                      );
                    },
                  ),
                ValueListenableBuilder<bool>(
                  valueListenable: _episodeListOpenNotifier,
                  builder: (context, episodeListOpen, _) {
                    if (!_showChrome || _loading || episodeListOpen) {
                      return const SizedBox.shrink();
                    }
                    return Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([
                          _exoStateNotifier,
                          _danmaku,
                        ]),
                        builder: (context, _) {
                          final exoState = _exoStateNotifier.value;
                          return TvExoPlayerControls(
                            state: exoState,
                            primaryControlFocusNode: _controlsPrimaryFocusNode,
                            onPlayPause: _togglePlayPause,
                            onSeek: (pos) {
                              _noteSeek();
                              unawaited(_player.seekTo(pos));
                            },
                            onUserInteraction: _onUserInteraction,
                            showEpisodeControls: _showEpisodeControls,
                            hasPreviousEpisode: _hasPrevEpisode,
                            hasNextEpisode: _hasNextEpisode,
                            onPreviousEpisode: () =>
                                _goToAdjacentEpisode(next: false),
                            onNextEpisode: () =>
                                _goToAdjacentEpisode(next: true),
                            episodeListOpen: episodeListOpen,
                            onToggleEpisodeList: () {
                              _episodeListOpenNotifier.value =
                                  !_episodeListOpenNotifier.value;
                              _onUserInteraction();
                            },
                            hasSkipConfig: !_seriesSkipConfig.isEmpty,
                            onOpenSkipSettings: _currentItem?.seriesId != null
                                ? () => unawaited(_openSkipSettingsSheet())
                                : null,
                            danmakuEnabled: _danmaku.config.enabled,
                            onOpenDanmakuSettings: () =>
                                unawaited(_openDanmakuSettingsSheet()),
                            onOpenSubtitleStyle: () =>
                                unawaited(_openSubtitleStyleSheet()),
                            chapters: _currentItem?.chapters ?? const [],
                            introWindow: _introWindow,
                            outroTrigger: _outroTrigger,
                          );
                        },
                      ),
                    );
                  },
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: _episodeListOpenNotifier,
                  builder: (context, open, _) {
                    if (!open) return const SizedBox.shrink();
                    final item = _currentItem;
                    if (item == null) return const SizedBox.shrink();
                    return PlayerEpisodePanel(
                      episode: item,
                      playingEpisodeId: widget.itemId,
                      onSelectEpisode: _onSelectEpisode,
                      onClose: () => _episodeListOpenNotifier.value = false,
                    );
                  },
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
