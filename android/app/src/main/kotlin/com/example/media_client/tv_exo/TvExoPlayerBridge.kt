package com.example.media_client.tv_exo

import android.app.Activity
import android.content.Context
import android.media.MediaCodecList
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.common.EventChannel

/**
 * Single ExoPlayer instance (Media3 + SurfaceView), shared by TV and phone.
 *
 * Hybrid-composited into Flutter so HDR metadata can reach the display pipeline.
 *
 * Phone additions over the TV baseline (all gated behind [customSubtitleRendering]
 * / explicit methods so the TV path stays byte-identical):
 * - track listing + audio/text selection
 * - player volume / mute
 * - muxed-subtitle delay via a CueGroup history re-rendered into a custom
 *   [SubtitleView] (positive offsets only; external sidecar subs are rendered
 *   by the Flutter overlay which supports both directions)
 * - configurable position event interval + audio focus handling
 */
@OptIn(UnstableApi::class)
class TvExoPlayerBridge(
    private val context: Context,
    private var activityProvider: () -> Activity?,
) {
    private var player: ExoPlayer? = null
    private var playerView: PlayerView? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var positionUpdatesActive = false
    /// Defer [playWhenReady] until [Player.STATE_READY] so resume seeks do not
    /// briefly decode from 0 before jumping to the bookmark.
    private var pendingAutoPlay = false
    private var hdrOutputActive = false

    // ── A/V re-sync after a rebuffer ──
    //
    // ExoPlayer's master clock is the audio renderer, and a network rebuffer
    // stops and restarts both renderers (and the audio clock) around the stall.
    // The observed failure is a fixed tens-to-hundreds-of-ms offset afterwards,
    // with audio ahead of picture, that only clears on the next seek/flush:
    // see docs/superpowers/specs/2026-10-18-android-av-desync-research.md.
    //
    // The clock-side fixes live in media3 1.8.0+ (this build is on 1.11.1), but
    // a rebuffer can still leave a residual offset, so a real rebuffer is
    // followed by one position-preserving seek — the same flush the user
    // performs manually. It is gated to soft-decoded (FFmpeg) audio, i.e.
    // exactly the AC3/EAC3/DTS/TrueHD remuxes that stall, and skipped for
    // seek-induced buffering.
    private var lastPlaybackState = Player.STATE_IDLE
    private var rebufferStartedAtMs = C.TIME_UNSET
    private var rebufferWhilePlaying = false
    private var audioUnderranWhileBuffering = false
    private var seekPending = false
    private var resyncScheduled = false

    // ── Start / seek latency instrumentation ──
    //
    // Dart cannot see the native first frame: its "loading" overlay is driven by
    // position echoes, which lag by up to one position-event interval. Emitting
    // the renderer's own timestamps is what makes "tap → picture" and "seek →
    // picture" measurable instead of estimated.
    private var prepareStartedAtMs = 0L
    private var firstFrameReported = false
    private var seekRequestedAtMs = C.TIME_UNSET
    private var seekRequestedFromMs = -1L
    private var seekRequestedTargetMs = -1L

    private val avResyncRunnable = Runnable {
        resyncScheduled = false
        val p = player ?: return@Runnable
        if (p.playbackState != Player.STATE_READY || !p.playWhenReady) return@Runnable
        if (seekPending) return@Runnable
        val pos = p.currentPosition
        if (pos <= 0) return@Runnable
        // A seek to the position the player already reports is a no-op in
        // ExoPlayerImplInternal, so nudge by 1 ms to force the renderer flush.
        // Force EXACT so user seeks using CLOSEST_SYNC never make resync jump
        // to a distant keyframe.
        Log.i(TAG, "av_resync seek pos=$pos")
        seekPending = true
        p.setSeekParameters(SeekParameters.EXACT)
        p.seekTo(pos + 1)
    }

    // ── 音画同步 (A/V offset compensation) ──
    //
    // A constant audio/video offset that is independent of the network is a
    // physical property of the pipelines (video decode → Surface → display vs
    // the audio output device / soft decoder). ExoPlayer cannot know it, so the
    // user calibrates it once; see lib/core/player/player_av_sync.dart and
    // docs/superpowers/specs/2026-10-18-android-av-desync-research.md.
    //
    // ExoPlayer releases video frames against the audio renderer's clock, so the
    // offset is applied there: positive `audioDelayUs` (声音延后) moves the
    // clock forward, which advances the picture — mpv's `--audio-delay` sign
    // convention. Written from the platform thread, read from the playback
    // thread every clock query, hence @Volatile.
    @Volatile
    private var audioDelayUs = 0L

    /**
     * Wraps the shared audio sink so the media clock the video renderer syncs to
     * carries the user's A/V offset.
     *
     * The sink is created once by [buildRenderersFactory] and shared by the
     * MediaCodec and FFmpeg audio renderers, so both paths get it.
     */
    private inner class AvOffsetAudioSink(delegate: AudioSink) : ForwardingAudioSink(delegate) {
        override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
            val base = super.getCurrentPositionUs(sourceEnded)
            val offset = audioDelayUs
            if (base == C.TIME_UNSET || offset == 0L) return base
            return (base + offset).coerceAtLeast(0L)
        }
    }

    private fun buildRenderersFactory(): DefaultRenderersFactory =
        object : DefaultRenderersFactory(context) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioOutputPlaybackParams: Boolean,
            ): AudioSink? {
                val sink = super.buildAudioSink(
                    context,
                    enableFloatOutput,
                    enableAudioOutputPlaybackParams,
                ) ?: return null
                return AvOffsetAudioSink(sink)
            }
        }.setExtensionRendererMode(
            DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON,
        )

    /** 音画同步补偿，毫秒；正 = 声音延后。Clamped to ±2000 ms. */
    fun setAudioDelayMs(delayMs: Long, sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("setAudioDelayMs", sessionId)
        val clamped = delayMs.coerceIn(-2000L, 2000L)
        if (clamped * 1000L == audioDelayUs) return
        audioDelayUs = clamped * 1000L
        Log.i(TAG, "audio_delay=${clamped}ms")
    }

    fun getAudioDelayMs(): Long = audioDelayUs / 1000L

    // ── Phone-extended state ──
    /** Position event cadence, ms. TV keeps 1000; phone uses 250. */
    private var positionEventIntervalMs = 1000L

    /** Phone path: text tracks render through [delaySubtitleView] with delay support. */
    private var customSubtitleRendering = false

    /** Audio focus (pause on call / headphone unplug). Off for TV (legacy behavior). */
    private var handleAudioFocus = false

    /** Last user-requested volume, 0..1. Re-applied after player rebuilds. */
    private var desiredVolume = 1.0

    private var muted = false

    /** Muxed subtitle delay, ms ≥ 0 (positive = subtitles appear later). */
    private var subtitleDelayMs = 0L

    /** Wall-clock of the last [logBufferLevel] line, to throttle it. */
    private var lastBufferLogAtMs = 0L

    /**
     * Video resize mode (`AspectRatioFrameLayout.RESIZE_MODE_*`).
     * Defaults to FIT so the TV path is unchanged; the phone sets CROP.
     * Stored on the bridge so it survives a PlayerView re-attach.
     */
    private var resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT

    /** Rolling (positionMs → active cues) history for delayed muxed rendering. */
    private val cueHistory = ArrayDeque<Pair<Long, List<Cue>>>()

    /** Custom subtitle surface for the delayed muxed path; PlayerView's own is hidden. */
    private var delaySubtitleView: SubtitleView? = null

    /** Persisted subtitle appearance tuning synced from Flutter. */
    private var subtitleOutlineWidth = 2.0f
    private var subtitleShadowOpacity = 0.75f
    private var subtitleBackgroundOpacity = 0.0f
    private var subtitleBottomOffsetDp = 0.0f
    private var subtitleBold = false

    /**
     * Keeps [applySubtitleLayout] in sync with the *actual* view size.
     *
     * The padding/font-size math is driven by discrete events (resize-mode,
     * font-scale, video-size changes), none of which fire on a plain viewport
     * resize — and a phone rotation is exactly that. Without this listener the
     * portrait letterbox padding (e.g. ~866 px top+bottom for a 16:9 video on
     * a 1080×2340 screen) stayed applied on the 2340×1080 landscape view: the
     * height left for cues went negative and the muxed subtitles vanished for
     * the rest of the session whenever the effective resize mode did not
     * change across the rotation (画面模式=适应). The listener re-runs the
     * layout only on a real size change, so it cannot feed back through
     * setPadding → requestLayout.
     */
    private val subtitleLayoutListener =
        View.OnLayoutChangeListener { v, _, _, _, _, oldLeft, oldTop, oldRight, oldBottom ->
            val widthChanged = v.width != oldRight - oldLeft
            val heightChanged = v.height != oldBottom - oldTop
            if (widthChanged || heightChanged) {
                applySubtitleLayout()
            }
        }

    /** Native (muxed) subtitle scale: user 字幕字号 / 42. */
    private var subtitleFontScale = 1f

    private fun tvTrackSelectorParameters(
        hdrContent: Boolean,
        disableText: Boolean,
    ): DefaultTrackSelector.Parameters {
        // Based on a *fresh* selector's defaults: the parameters are absolute
        // (tunneling / ignored flags / disabled text), and the player that will
        // own them gets its own selector (see buildPlayer) — sharing one
        // selector across player rebuilds raced with the old player's async
        // release and threw "TrackSelector already initialized".
        return DefaultTrackSelector.Parameters.getDefaults(context).buildUpon()
            // No max-video-size cap: 4K direct play is the design intent
            // (hardware decode via ExoPlayer); a 1080p cap silently degraded
            // every 4K source on TV.
            // Tunneling can strip HDR metadata on some MTK SoCs — disable for HDR.
            .setTunnelingEnabled(!hdrContent)
            .setIgnoredTextSelectionFlags(
                C.SELECTION_FLAG_DEFAULT or
                    C.SELECTION_FLAG_FORCED or
                    C.SELECTION_FLAG_AUTOSELECT,
            )
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, disableText)
            .build()
    }

    /** Selector of the *current* player; replaced on every rebuild. */
    private var trackSelector = DefaultTrackSelector(context)

    /**
     * Buffering for high-bitrate remuxes, shared by TV and phone.
     *
     * media3 caps the buffer by *bytes* before the time target
     * (`DEFAULT_VIDEO_BUFFER_SIZE` = 131 MB, prioritise-time-over-size off), so
     * the previous 15 s / 45 s configuration only ever held ~25 s of a 40 Mbps
     * 4K remux — well under its own 45 s target. Anything the link delivers
     * below the bitrate for a few seconds then drains the buffer and rebuffers:
     * both the phone and the TV play the same netdisk/strm 4K remuxes, so both
     * are exposed (the TV even has the netdisk block cache off by default).
     *
     * The pool is only grown as the buffer actually fills, so a device that
     * never reaches these numbers does not pay for them.
     */
    private fun buildLoadControl(): DefaultLoadControl {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? android.app.ActivityManager
        val memInfo = android.app.ActivityManager.MemoryInfo()
        am?.getMemoryInfo(memInfo)
        val totalMb = memInfo.totalMem / (1024L * 1024L)
        val lowRam = (am?.isLowRamDevice == true) || (totalMb in 1..3072)
        val maxBufferMs = if (lowRam) 60_000 else 90_000
        val targetBufferBytes =
            if (lowRam) 128 * 1024 * 1024 else 320 * 1024 * 1024
        val backBufferMs = if (lowRam) 15_000 else 30_000
        Log.i(
            TAG,
            "loadControl totalMem=${totalMb}MB lowRam=$lowRam " +
                "targetBytes=${targetBufferBytes / (1024 * 1024)}MB maxBuf=${maxBufferMs}ms",
        )
        return DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                30_000,
                maxBufferMs,
                // Start / resume after a seek as soon as ~500 ms is buffered
                // instead of ExoPlayer's 2.5 s default.
                BUFFER_FOR_PLAYBACK_MS,
                // Rebuffers recover in ~2 s rather than 5 s.
                BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS,
            )
            .setTargetBufferBytes(targetBufferBytes)
            .setPrioritizeTimeOverSizeThresholds(true)
            // Keep already-played media so small rewinds stay in memory.
            .setBackBuffer(backBufferMs, true)
            .build()
    }

    private val analyticsListener = object : AnalyticsListener {
        override fun onAudioInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            // Container-level audio timing (encoder delay/padding) is handled by
            // the sink's trimmer; logging it keeps a future constant-offset
            // report diagnosable without a device round-trip.
            Log.i(
                TAG,
                "audio format mime=${format.sampleMimeType} rate=${format.sampleRate} " +
                    "ch=${format.channelCount} pcm=${format.pcmEncoding} " +
                    "encoderDelay=${format.encoderDelay} " +
                    "encoderPadding=${format.encoderPadding} " +
                    "avDelay=${getAudioDelayMs()}ms",
            )
        }

        override fun onAudioUnderrun(
            eventTime: AnalyticsListener.EventTime,
            bufferSize: Int,
            bufferSizeMs: Long,
            elapsedSinceLastFeedMs: Long,
        ) {
            // Only meaningful while the player is stalled on the network: an
            // underrun before playout starts or after pause is normal.
            if (player?.playbackState != Player.STATE_BUFFERING) return
            audioUnderranWhileBuffering = true
            Log.i(
                TAG,
                "audio underrun during buffering buffer=${bufferSizeMs}ms " +
                    "elapsedSinceFeed=$elapsedSinceLastFeedMs",
            )
        }
    }

    /**
     * Records the buffer/seek state that [avResyncRunnable] needs.
     *
     * A READY→BUFFERING transition with playback intent is a rebuffer (as
     * opposed to a seek, the initial prepare, or a track change). The resync
     * only runs for soft-decoded audio, so ordinary hardware-decoded playback
     * keeps its previous seek behaviour.
     */
    private fun trackRebufferForResync(state: Int) {
        val wasReady = lastPlaybackState == Player.STATE_READY
        lastPlaybackState = state
        when (state) {
            Player.STATE_BUFFERING -> {
                if (wasReady && player?.playWhenReady == true) {
                    if (seekPending) {
                        // Buffering caused by our own seek: nothing to do.
                        rebufferWhilePlaying = false
                        rebufferStartedAtMs = C.TIME_UNSET
                    } else {
                        rebufferWhilePlaying = true
                        rebufferStartedAtMs = SystemClock.elapsedRealtime()
                        audioUnderranWhileBuffering = false
                    }
                } else {
                    rebufferWhilePlaying = false
                    rebufferStartedAtMs = C.TIME_UNSET
                }
            }

            Player.STATE_READY -> {
                seekPending = false
                if (!rebufferWhilePlaying) return
                rebufferWhilePlaying = false
                val startedAt = rebufferStartedAtMs
                rebufferStartedAtMs = C.TIME_UNSET
                val stalledMs =
                    if (startedAt == C.TIME_UNSET) 0L
                    else SystemClock.elapsedRealtime() - startedAt
                if (!audioUnderranWhileBuffering && stalledMs < RESYNC_MIN_STALL_MS) {
                    return
                }
                scheduleAvResync(stalledMs)
            }

            Player.STATE_IDLE, Player.STATE_ENDED -> {
                seekPending = false
                rebufferWhilePlaying = false
                rebufferStartedAtMs = C.TIME_UNSET
                cancelAvResync()
            }
        }
    }

    private fun scheduleAvResync(stalledMs: Long) {
        val p = player ?: return
        if (!p.playWhenReady) return
        if (!softDecodedAudioSelected()) return
        if (resyncScheduled) return
        resyncScheduled = true
        Log.i(
            TAG,
            "av_resync scheduled after ${stalledMs}ms rebuffer " +
                "(underrun=$audioUnderranWhileBuffering)",
        )
        // Let playout actually resume so the seek lands on a moving player
        // rather than inside the same buffering transition.
        mainHandler.postDelayed(avResyncRunnable, RESYNC_SETTLE_MS)
    }

    private fun cancelAvResync() {
        resyncScheduled = false
        mainHandler.removeCallbacks(avResyncRunnable)
    }

    /** True when the selected audio track is one the FFmpeg extension decodes. */
    private fun softDecodedAudioSelected(): Boolean {
        val tracks = player?.currentTracks ?: return false
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_AUDIO) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSelected(i)) continue
                return group.getTrackFormat(i).sampleMimeType in SOFT_AUDIO_MIMES
            }
        }
        return false
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            trackRebufferForResync(state)
            updateKeepScreenOn()
            // Visible in logcat (the Dart-side logs only reach the app log file):
            // BUFFERING→READY transitions are what "seek stalls" look like from
            // the player's side, and they delimit where the wait happens.
            Log.i(
                TAG,
                "state=$state pos=${player?.currentPosition ?: -1} " +
                    "buf=${player?.bufferedPosition ?: -1}",
            )
            when (state) {
                Player.STATE_READY -> {
                    val p = player
                    if (p != null && pendingAutoPlay) {
                        pendingAutoPlay = false
                        p.playWhenReady = true
                    }
                    emit(
                        mapOf(
                            "event" to "ready",
                            "positionMs" to (p?.currentPosition?.coerceAtLeast(0) ?: 0L),
                            "videoWidth" to (p?.videoSize?.width ?: 0),
                            "videoHeight" to (p?.videoSize?.height ?: 0),
                        ),
                    )
                }
                Player.STATE_ENDED -> emit(mapOf("event" to "completed"))
            }
            emitPosition()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            updateKeepScreenOn()
            emitPosition()
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            updateKeepScreenOn()
        }

        override fun onRenderedFirstFrame() {
            val now = SystemClock.elapsedRealtime()
            val seekMs = if (seekRequestedAtMs != C.TIME_UNSET) now - seekRequestedAtMs else -1L
            Log.i(TAG, "onRenderedFirstFrame sincePrepare=${now - prepareStartedAtMs}ms seek=$seekMs")
            if (seekRequestedAtMs != C.TIME_UNSET) {
                // A seek is followed by a renderer flush, so the first rendered
                // frame after it is exactly "the user can see the new position".
                emit(
                    mapOf(
                        "event" to "seek_landed",
                        "elapsedMs" to seekMs,
                        "fromMs" to seekRequestedFromMs,
                        "requestedMs" to seekRequestedTargetMs,
                        "positionMs" to (player?.currentPosition?.coerceAtLeast(0) ?: 0L),
                    ),
                )
                seekRequestedAtMs = C.TIME_UNSET
            } else if (!firstFrameReported) {
                firstFrameReported = true
                emit(
                    mapOf(
                        "event" to "first_frame",
                        "elapsedMs" to (now - prepareStartedAtMs),
                        "positionMs" to (player?.currentPosition?.coerceAtLeast(0) ?: 0L),
                    ),
                )
            }
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            Log.i(TAG, "video size ${videoSize.width}x${videoSize.height}")
            applySubtitleLayout()
        }

        /**
         * Detects a video track that no renderer can decode.
         *
         * media3 silently drops an unsupported video track and keeps playing
         * audio — the player state still says READY/playing, so Flutter's
         * loading mask drops and the user sees an endless black frame with
         * sound. The common case is Dolby Vision Profile 5 on a device whose
         * MediaCodec list has no `video/dolby-vision` decoder. Reporting it
         * lets the UI explain the limitation instead of pretending to play.
         */
        override fun onTracksChanged(tracks: Tracks) {
            var videoGroups = 0
            var anySupported = false
            var codecDesc = ""
            for (group in tracks.groups) {
                if (group.type != C.TRACK_TYPE_VIDEO) continue
                videoGroups++
                for (i in 0 until group.length) {
                    val format = group.getTrackFormat(i)
                    val supported = group.isTrackSupported(i)
                    val selected = group.isTrackSelected(i)
                    Log.i(
                        TAG,
                        "video track mime=${format.sampleMimeType} codecs=${format.codecs} " +
                            "supported=$supported selected=$selected",
                    )
                    val firstSupported = supported && !anySupported
                    if (supported) anySupported = true
                    val desc = "${format.sampleMimeType ?: "video"}/${format.codecs ?: ""}"
                    if (selected || codecDesc.isEmpty() || firstSupported) {
                        codecDesc = desc
                    }
                }
            }
            Log.i(
                TAG,
                "tracks changed videoGroups=$videoGroups videoSupported=$anySupported",
            )
            if (videoGroups > 0 && !anySupported) {
                Log.w(TAG, "no supported video decoder for this source ($codecDesc)")
                emit(
                    mapOf(
                        "event" to "video_unsupported",
                        "codec" to codecDesc,
                        "reason" to "no_supported_decoder",
                    ),
                )
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "player error code=${error.errorCode} ${error.message}", error)
            emit(
                mapOf(
                    "event" to "error",
                    "message" to (error.message ?: error.errorCodeName),
                    "code" to error.errorCode,
                ),
            )
        }

        override fun onCues(cueGroup: CueGroup) {
            if (!customSubtitleRendering) return
            val p = player ?: return
            val posMs = cueGroup.presentationTimeUs / 1000
            val last = cueHistory.lastOrNull()
            if (last != null && last.first == posMs && last.second == cueGroup.cues) return
            // Keep the buffer position-ordered: a backward seek appends entries
            // older than existing ones — rebuild ordering by dropping stale future.
            while (cueHistory.isNotEmpty() && cueHistory.last().first > posMs) {
                cueHistory.removeLast()
            }
            if (cueHistory.isNotEmpty() && cueHistory.last().first == posMs) {
                cueHistory.removeLast()
            }
            cueHistory.addLast(posMs to cueGroup.cues.toList())
            trimCueHistory(p)
            renderDelayedCues(p)
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) {
            if (reason == Player.DISCONTINUITY_REASON_SEEK &&
                player?.playbackState != Player.STATE_BUFFERING
            ) {
                // The seek landed in existing buffer, so no BUFFERING→READY
                // cycle will clear the flag.
                seekPending = false
            }
            if (!customSubtitleRendering) return
            val p = player ?: return
            // Seeks (and timeline refreshes) invalidate buffered future cues.
            while (cueHistory.isNotEmpty() && cueHistory.last().first > p.currentPosition) {
                cueHistory.removeLast()
            }
            renderDelayedCues(p)
        }
    }

    private val positionRunnable = object : Runnable {
        override fun run() {
            emitPosition()
            logBufferLevel()
            if (positionUpdatesActive) {
                mainHandler.postDelayed(this, positionEventIntervalMs)
            }
        }
    }

    /**
     * Logs how far ahead of the playhead the buffer is, every
     * [BUFFER_LOG_INTERVAL_MS].
     *
     * This is the number the netdisk buffering investigation turns on: healthy
     * transport throughput meant nothing while the buffer stayed at ~2.5 s, and
     * the player only logs on state changes, so steady-state playback left no
     * trace to compare a fix against.
     */
    private fun logBufferLevel() {
        val p = player ?: return
        val now = SystemClock.elapsedRealtime()
        if (now - lastBufferLogAtMs < BUFFER_LOG_INTERVAL_MS) return
        lastBufferLogAtMs = now
        val pos = p.currentPosition.coerceAtLeast(0)
        val buffered = p.bufferedPosition.coerceAtLeast(0)
        Log.i(
            TAG,
            "buffer pos=${pos / 1000}s ahead=${(buffered - pos) / 1000}s " +
                "state=${p.playbackState} playing=${p.isPlaying}",
        )
    }

    /**
     * Re-renders delayed muxed cues while a delay is active.
     *
     * Only runs while [subtitleDelayMs] is non-zero ([syncDelayTicker]): the
     * phone always renders muxed cues itself, so an unconditional 100 ms tick
     * woke the CPU ~10×/s for the whole session even with no delay set.
     */
    private val delayTicker = object : Runnable {
        override fun run() {
            delayTickerScheduled = false
            val p = player
            if (p == null || !customSubtitleRendering || subtitleDelayMs == 0L) return
            renderDelayedCues(p)
            scheduleDelayTicker()
        }
    }

    private var delayTickerScheduled = false

    private fun scheduleDelayTicker() {
        if (delayTickerScheduled) return
        delayTickerScheduled = true
        mainHandler.postDelayed(delayTicker, DELAY_TICK_MS)
    }

    private fun stopDelayTicker() {
        delayTickerScheduled = false
        mainHandler.removeCallbacks(delayTicker)
    }

    /** Starts the cue re-render ticker only while a delay is actually set. */
    private fun syncDelayTicker() {
        if (customSubtitleRendering && subtitleDelayMs != 0L) {
            scheduleDelayTicker()
        } else {
            stopDelayTicker()
        }
    }

    fun setActivityProvider(provider: () -> Activity?) {
        activityProvider = provider
    }

    fun setEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
    }

    private var watchedSurfaceHolder: android.view.SurfaceHolder? = null
    private var watchedSurfaceCallback: android.view.SurfaceHolder.Callback? = null

    fun attachPlayerView(view: PlayerView) {
        val prev = playerView
        if (prev != null && prev !== view) {
            detachPlayerView(prev)
        }
        playerView = view
        player?.let { view.player = it }
        view.resizeMode = resizeMode
        view.addOnLayoutChangeListener(subtitleLayoutListener)
        watchSurface(view)
        updateKeepScreenOn()
        Log.i(
            TAG,
            "view attached playerView=${view.hashCode()} player=${player?.hashCode()} " +
                "resizeMode=$resizeMode size=${view.width}x${view.height}",
        )
        // The platform view can attach before/after the player exists; make sure
        // the player ends up with a live surface either way.
        mainHandler.post { rebindSurface("attach") }
        if (customSubtitleRendering) {
            ensureDelaySubtitleView(view)
        }
    }

    /**
     * Re-asserts the player <-> view binding so PlayerView hands its
     * SurfaceHolder to the player again. media3 only pushes the surface when
     * `PlayerView.setPlayer` is called or the holder (re)appears, so anything
     * that recreates the surface (resize-mode change, platform-view re-attach
     * after an episode switch) could otherwise leave the player decoding video
     * with no output surface — i.e. "audio plays, picture is black".
     */
    private fun rebindSurface(reason: String) {
        val view = playerView ?: return
        val p = player ?: return
        try {
            view.player = null
            view.player = p
            val surfaceView = view.videoSurfaceView as? android.view.SurfaceView
            Log.i(
                TAG,
                "surface rebind ($reason) valid=${surfaceView?.holder?.surface?.isValid}",
            )
        } catch (e: Exception) {
            Log.w(TAG, "surface rebind failed: $e")
        }
    }

    /** Logs the SurfaceView lifecycle so a lost video surface is visible. */
    private fun watchSurface(view: PlayerView) {
        unwatchSurface()
        val surfaceView = view.videoSurfaceView as? android.view.SurfaceView ?: return
        val holder = surfaceView.holder ?: return
        val cb = object : android.view.SurfaceHolder.Callback {
            override fun surfaceCreated(h: android.view.SurfaceHolder) {
                Log.i(TAG, "surfaceCreated valid=${h.surface.isValid}")
            }

            override fun surfaceChanged(
                h: android.view.SurfaceHolder,
                format: Int,
                width: Int,
                height: Int,
            ) {
                Log.i(TAG, "surfaceChanged ${width}x$height")
            }

            override fun surfaceDestroyed(h: android.view.SurfaceHolder) {
                Log.i(TAG, "surfaceDestroyed")
            }
        }
        holder.addCallback(cb)
        watchedSurfaceHolder = holder
        watchedSurfaceCallback = cb
    }

    private fun unwatchSurface() {
        val cb = watchedSurfaceCallback
        val holder = watchedSurfaceHolder
        if (cb != null && holder != null) {
            holder.removeCallback(cb)
        }
        watchedSurfaceCallback = null
        watchedSurfaceHolder = null
    }

    fun detachPlayerView(view: PlayerView) {
        view.removeOnLayoutChangeListener(subtitleLayoutListener)
        view.keepScreenOn = false
        view.player = null
        if (playerView === view) {
            unwatchSurface()
            delaySubtitleView?.let { custom ->
                view.removeView(custom)
            }
            delaySubtitleView = null
            playerView = null
            Log.i(TAG, "view detached playerView=${view.hashCode()}")
        }
    }

    private fun ensureDelaySubtitleView(view: PlayerView) {
        if (delaySubtitleView != null) {
            Log.i(
                TAG,
                "delaySubtitleView already attached parent=${delaySubtitleView?.parent?.hashCode()} " +
                    "view=${view.hashCode()}",
            )
            applySubtitleLayout()
            return
        }
        val custom = SubtitleView(view.context)
        // Match the Flutter overlay (white text + drop shadow, no background).
        // Left unset, media3 paints text cues with the *system* caption style,
        // which on this device is white-on-black — an unexpected black box.
        custom.setStyle(buildCaptionStyle())
        // The style above is authoritative; embedded ASS/SSA looks are not part
        // of the app's caption design and only widen the gap to the overlay.
        custom.setApplyEmbeddedStyles(false)
        // The user's 字幕字号 setting must win over a track's embedded sizes.
        custom.setApplyEmbeddedFontSizes(false)
        val lp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
            Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
        )
        view.addView(custom, lp)
        // PlayerView's own subtitle surface keeps rendering live cues — hide it
        // so the delayed layer is the single visible subtitle source.
        view.subtitleView?.visibility = android.view.View.GONE
        delaySubtitleView = custom
        Log.i(
            TAG,
            "delaySubtitleView added parent=${view.hashCode()} children=${view.childCount}",
        )
        applySubtitleLayout()
        player?.let { renderDelayedCues(it) }
    }

    /**
     * Sizes/positions the delayed cues like the Flutter overlay does.
     *
     * media3 lays cues out relative to the subtitle view minus its padding, so
     * the letterbox bars are applied as view padding. That keeps text cues at
     * the video's bottom edge and — more importantly — keeps PGS/bitmap cues
     * (which carry the positions authored for the video frame) inside the video
     * area instead of the bottom of the screen. The remaining height is then
     * the displayed video height, which is also what the text size fraction is
     * relative to (the same 5.5 % the Flutter overlay uses).
     *
     * Runs from [subtitleLayoutListener] whenever the view is actually resized
     * (rotation), in addition to the discrete events (resize-mode /
     * font-scale / video-size changes). media3's canvas output re-reads the
     * padding and view size on every draw, so the [View.setPadding] applied
     * here takes effect on the next frame without re-sending cues.
     */
    private fun buildCaptionStyle(): CaptionStyleCompat {
        val bgAlpha = (subtitleBackgroundOpacity.coerceIn(0f, 0.85f) * 255f).toInt()
        val bgColor = if (bgAlpha > 4) {
            android.graphics.Color.argb(bgAlpha, 0, 0, 0)
        } else {
            android.graphics.Color.TRANSPARENT
        }
        val edgeType = when {
            subtitleOutlineWidth > 0.05f -> CaptionStyleCompat.EDGE_TYPE_OUTLINE
            subtitleShadowOpacity > 0.02f -> CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW
            else -> CaptionStyleCompat.EDGE_TYPE_NONE
        }
        val typeface = if (subtitleBold) {
            android.graphics.Typeface.DEFAULT_BOLD
        } else {
            null
        }
        return CaptionStyleCompat(
            android.graphics.Color.WHITE,
            bgColor,
            android.graphics.Color.TRANSPARENT,
            edgeType,
            android.graphics.Color.BLACK,
            typeface,
        )
    }

    private fun applySubtitleLayout() {
        val view = playerView ?: return
        val style = buildCaptionStyle()
        val density = view.resources.displayMetrics.density

        // Also style PlayerView's built-in SubtitleView (used on Android TV).
        view.subtitleView?.let { tvSub ->
            tvSub.setStyle(style)
            tvSub.setApplyEmbeddedStyles(false)
            tvSub.setApplyEmbeddedFontSizes(false)
            tvSub.setFractionalTextSize(
                (SUBTITLE_HEIGHT_FRACTION * subtitleFontScale).coerceIn(0.008f, 0.12f),
            )
            val viewH = view.height.toFloat().coerceAtLeast(1f)
            val tvMarginPx =
                (SUBTITLE_BOTTOM_MARGIN_DP + subtitleBottomOffsetDp).coerceAtLeast(4f) * density
            tvSub.setBottomPaddingFraction((tvMarginPx / viewH).coerceIn(0.01f, 0.45f))
        }

        val sub = delaySubtitleView ?: return
        sub.setStyle(style)
        val viewH = view.height.toFloat()
        val viewW = view.width.toFloat()
        if (viewH <= 0f || viewW <= 0f) return
        val videoSize = player?.videoSize
        val aspect = if (videoSize != null && videoSize.width > 0 && videoSize.height > 0) {
            videoSize.width.toFloat() / videoSize.height.toFloat()
        } else {
            viewW / viewH
        }
        val displayedH = if (resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FIT) {
            minOf(viewH, viewW / aspect)
        } else {
            viewH
        }
        val bar = ((viewH - displayedH) / 2f).coerceAtLeast(0f).toInt()
        sub.setPadding(0, bar, 0, bar)
        sub.setFractionalTextSize(
            (SUBTITLE_HEIGHT_FRACTION * subtitleFontScale).coerceIn(0.008f, 0.12f),
        )
        val marginPx =
            (SUBTITLE_BOTTOM_MARGIN_DP + subtitleBottomOffsetDp).coerceAtLeast(4f) * density
        sub.setBottomPaddingFraction(
            (marginPx / displayedH.coerceAtLeast(1f)).coerceIn(0.01f, 0.45f),
        )
    }

    /** Updates native subtitle appearance (stroke, shadow, strip, offset, scale). */
    fun setSubtitleStyle(
        outlineWidth: Float,
        shadowOpacity: Float,
        backgroundOpacity: Float,
        bottomOffsetDp: Float,
        bold: Boolean,
        fontScale: Float,
    ) {
        subtitleOutlineWidth = outlineWidth.coerceIn(0f, 4f)
        subtitleShadowOpacity = shadowOpacity.coerceIn(0f, 1f)
        subtitleBackgroundOpacity = backgroundOpacity.coerceIn(0f, 0.85f)
        subtitleBottomOffsetDp = bottomOffsetDp.coerceIn(-40f, 140f)
        subtitleBold = bold
        subtitleFontScale = fontScale.coerceIn(0.3f, 3f)
        applySubtitleLayout()
    }

    /** Scales native (muxed) subtitle text: the user's 字幕字号 / 42. */
    fun setSubtitleFontScale(scale: Float) {
        subtitleFontScale = scale.coerceIn(0.3f, 3f)
        applySubtitleLayout()
    }

    private fun trimCueHistory(p: Player) {
        val windowMs = CUE_HISTORY_WINDOW_MS
        val minPos = p.currentPosition - windowMs
        while (cueHistory.size > 1 && cueHistory.first().first < minPos) {
            cueHistory.removeFirst()
        }
        while (cueHistory.size > CUE_HISTORY_MAX_ENTRIES) {
            cueHistory.removeFirst()
        }
    }

    private fun renderDelayedCues(p: Player) {
        val target = p.currentPosition - subtitleDelayMs
        var active: List<Cue> = emptyList()
        for (entry in cueHistory) {
            if (entry.first <= target) {
                active = entry.second
            } else {
                break
            }
        }
        delaySubtitleView?.setCues(active)
    }

    /**
     * Keeps the display awake while the player is playing or buffering.
     *
     * ExoPlayer/PlayerView never manage this themselves: the phone dimmed and
     * slept mid-playback once the system screen timeout elapsed. Pausing clears
     * the flag, so a paused player no longer pins the screen on.
     */
    private fun updateKeepScreenOn() {
        val p = player
        val keep = p != null &&
            p.playbackState != Player.STATE_IDLE &&
            p.playbackState != Player.STATE_ENDED &&
            (p.playWhenReady || p.playbackState == Player.STATE_BUFFERING)
        playerView?.keepScreenOn = keep
    }

    private fun buildPlayer(
        httpFactory: DefaultHttpDataSource.Factory,
        selectorParameters: DefaultTrackSelector.Parameters,
    ): ExoPlayer {
        val dataSourceFactory = DefaultDataSource.Factory(
            context,
            LoggingDataSourceFactory(httpFactory),
        )
        val mediaSourceFactory = DefaultMediaSourceFactory(context)
            .setDataSourceFactory(dataSourceFactory)
        // media3 ships no software audio decoders, and this device's platform
        // codec list has AC3/EAC3 commented out, so Dolby remuxes would play
        // silently. `libffmpegJNI.so` (see THIRD_PARTY_NOTICES.md) supplies
        // AC3/EAC3/DTS/MLP/TrueHD. ON means "only where MediaCodec cannot", so
        // hardware decoding — and battery use — is untouched for everything
        // else; when the library is missing (other ABIs) media3 logs and falls
        // back exactly as before.
        val renderersFactory = buildRenderersFactory()
        // A selector belongs to exactly one player: reusing the previous one
        // while its player is still releasing on the playback thread makes
        // `TrackSelector.init` throw ("already initialized"), which surfaced as
        // a failed bootstrap on the second episode of a session.
        val selector = DefaultTrackSelector(context).apply {
            parameters = selectorParameters
        }
        trackSelector = selector
        val builder = ExoPlayer.Builder(context, renderersFactory)
            .setMediaSourceFactory(mediaSourceFactory)
            .setTrackSelector(selector)
            .setLoadControl(buildLoadControl())
        if (handleAudioFocus) {
            builder.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                /* handleAudioFocus = */ true,
            )
        }
        return builder.build().also { exo ->
            exo.addListener(playerListener)
            exo.addAnalyticsListener(analyticsListener)
            exo.videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT
            exo.volume = if (muted) 0f else desiredVolume.toFloat()
            Log.i(
                TAG,
                "player built playerView=${playerView?.hashCode()} " +
                    "size=${playerView?.width}x${playerView?.height}",
            )
            playerView?.let { view ->
                view.player = exo
                if (customSubtitleRendering) ensureDelaySubtitleView(view)
            }
            updateKeepScreenOn()
        }
    }

    private fun applyHdrOutput(isHdrContent: Boolean, videoRange: String?): TvHdrDisplay.SetHdrResult? {
        val activity = activityProvider() ?: return null
        val result = TvHdrDisplay.setHdrOutputEnabled(activity, isHdrContent)
        hdrOutputActive = isHdrContent && result.applied
        val logMap = TvHdrDisplay.toLogMap(result, isHdrContent, videoRange)
        Log.i(TAG, "hdr_output $logMap")
        emit(mapOf("event" to "hdr_output" ) + logMap)
        return result
    }

    private fun restoreHdrOutput() {
        if (!hdrOutputActive) return
        val activity = activityProvider() ?: return
        TvHdrDisplay.setHdrOutputEnabled(activity, false)
        hdrOutputActive = false
        Log.i(TAG, "hdr_output restored colorMode=default")
    }

    fun setSource(
        url: String,
        headers: Map<String, String>?,
        startPositionMs: Long,
        subtitleUrl: String?,
        subtitleMime: String?,
        isHdrContent: Boolean,
        videoRange: String?,
        positionEventIntervalMs: Long = 1000L,
        handleAudioFocus: Boolean = false,
        customSubtitleRendering: Boolean = false,
        sessionId: Int = 0,
    ) {
        activeSessionId = sessionId
        stopPositionUpdates()
        restoreHdrOutput()
        detachPhoneExtras()
        playerView?.player = null
        player?.removeListener(playerListener)
        player?.removeAnalyticsListener(analyticsListener)
        player?.release()
        player = null
        cancelAvResync()
        seekPending = false
        rebufferWhilePlaying = false
        rebufferStartedAtMs = C.TIME_UNSET
        lastPlaybackState = Player.STATE_IDLE
        cueHistory.clear()
        delaySubtitleView?.setCues(emptyList())
        prepareStartedAtMs = SystemClock.elapsedRealtime()
        firstFrameReported = false
        seekRequestedAtMs = C.TIME_UNSET

        this.positionEventIntervalMs = positionEventIntervalMs.coerceIn(100L, 5000L)
        this.handleAudioFocus = handleAudioFocus
        this.customSubtitleRendering = customSubtitleRendering

        val httpFactory = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(30_000)
        if (!headers.isNullOrEmpty()) {
            val ua = headers.entries.firstOrNull {
                it.key.equals("User-Agent", ignoreCase = true)
            }?.value?.trim()
            if (!ua.isNullOrEmpty()) {
                httpFactory.setUserAgent(ua)
            }
            httpFactory.setDefaultRequestProperties(headers)
        }

        // Phone starts with text tracks off; Dart re-enables + overrides once
        // the preference (external overlay vs muxed track) is applied.
        val selectorParameters = tvTrackSelectorParameters(
            isHdrContent,
            disableText = customSubtitleRendering,
        )
        applyHdrOutput(isHdrContent, videoRange)

        val p = buildPlayer(httpFactory, selectorParameters)
        player = p

        val builder = MediaItem.Builder().setUri(Uri.parse(url))
        if (!subtitleUrl.isNullOrBlank()) {
            val mime = subtitleMime?.takeIf { it.isNotBlank() } ?: "application/x-subrip"
            val sub = MediaItem.SubtitleConfiguration.Builder(Uri.parse(subtitleUrl))
                .setMimeType(mime)
                .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                .build()
            builder.setSubtitleConfigurations(listOf(sub))
        }

        val startMs = startPositionMs.coerceAtLeast(0)
        val mediaItem = builder.build()
        if (startMs > 0) {
            pendingAutoPlay = true
            p.playWhenReady = false
            p.setMediaItem(mediaItem, startMs)
        } else {
            pendingAutoPlay = false
            p.setMediaItem(mediaItem)
            p.playWhenReady = true
        }
        p.prepare()
        startPositionUpdates()
        syncDelayTicker()
    }

    fun play(sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("play", sessionId)
        player?.play() ?: return
    }

    fun pause(sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("pause", sessionId)
        player?.pause()
    }

    fun seekTo(positionMs: Long, sessionId: Int = 0) {
        // A stale seek from a screen that is tearing down would otherwise jump
        // the *next* episode to the old position.
        if (!ownsSession(sessionId)) return stale("seekTo", sessionId)
        Log.i(TAG, "seekTo $positionMs (from ${player?.currentPosition ?: -1})")
        seekPending = true
        seekRequestedFromMs = player?.currentPosition ?: -1L
        seekRequestedTargetMs = positionMs
        seekRequestedAtMs = SystemClock.elapsedRealtime()
        // Snap user seeks to the nearest IDR keyframe so 4K HEVC seeks don't
        // burn 300-800 ms decoding discarded GOP frames before the target ms.
        player?.setSeekParameters(SeekParameters.CLOSEST_SYNC)
        player?.seekTo(positionMs.coerceAtLeast(0))
    }

    fun setPlaybackSpeed(speed: Double, sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("setPlaybackSpeed", sessionId)
        player?.setPlaybackSpeed(speed.toFloat().coerceIn(0.25f, 2.0f))
    }

    /**
     * `AspectRatioFrameLayout.RESIZE_MODE_FIT` (0), `RESIZE_MODE_FILL` (3) or
     * `RESIZE_MODE_ZOOM` (4). FIT/ZOOM keep the aspect ratio; FILL stretches.
     */
    fun setResizeMode(mode: Int) {
        resizeMode = when (mode) {
            AspectRatioFrameLayout.RESIZE_MODE_ZOOM -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            AspectRatioFrameLayout.RESIZE_MODE_FILL -> AspectRatioFrameLayout.RESIZE_MODE_FILL
            else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
        playerView?.resizeMode = resizeMode
        Log.i(TAG, "setResizeMode=$resizeMode")
        applySubtitleLayout()
        // A resize re-measures (and can recreate) the SurfaceView; re-assert the
        // binding on the next frame so the player keeps a video output surface.
        mainHandler.post { rebindSurface("resizeMode") }
    }

    fun getResizeMode(): Int = resizeMode

    fun setVolume(volume: Double, sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("setVolume", sessionId)
        desiredVolume = volume.coerceIn(0.0, 1.0)
        player?.volume = if (muted) 0f else desiredVolume.toFloat()
    }

    fun getVolume(): Double = desiredVolume

    fun setMuted(value: Boolean) {
        muted = value
        player?.volume = if (muted) 0f else desiredVolume.toFloat()
    }

    fun isMuted(): Boolean = muted

    /** Muxed subtitle delay, ms. Negative offsets are clamped to 0 (ExoPlayer
     * exposes only the currently-active cues, so future cues cannot be shown
     * early; external sidecar subs are delayed in both directions by the
     * Flutter overlay instead). */
    fun setSubtitleDelayMs(delayMs: Long, sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("setSubtitleDelayMs", sessionId)
        val clamped = delayMs.coerceIn(0L, 30_000L)
        if (clamped != subtitleDelayMs) {
            subtitleDelayMs = clamped
            player?.let { renderDelayedCues(it) }
        }
        syncDelayTicker()
    }

    /**
     * Parses a track id. Current format is `prefix:group:track`; the legacy
     * `t2:0` form (prefix glued to the group index) is still accepted so a
     * mismatched id can never silently turn a pick into a no-op again.
     */
    private fun findTrack(id: String?): Pair<Tracks.Group, Int>? {
        if (id == null) return null
        val parts = id.split(":")
        val groupPart: String
        val trackPart: String
        when (parts.size) {
            3 -> {
                groupPart = parts[1]
                trackPart = parts[2]
            }
            2 -> {
                groupPart = parts[0].drop(1)
                trackPart = parts[1]
            }
            else -> return null
        }
        val groupIndex = groupPart.toIntOrNull() ?: return null
        val trackIndex = trackPart.toIntOrNull() ?: return null
        val p = player ?: return null
        val groups = p.currentTracks.groups
        if (groupIndex < 0 || groupIndex >= groups.size) return null
        val group = groups[groupIndex]
        if (trackIndex < 0 || trackIndex >= group.length) return null
        return group to trackIndex
    }

    private fun trackEntry(
        prefix: String,
        groupIndex: Int,
        trackIndex: Int,
        group: Tracks.Group,
    ): Map<String, Any?> {
        val format = group.getTrackFormat(trackIndex)
        val label = when {
            !format.label.isNullOrBlank() -> format.label
            !format.language.isNullOrEmpty() -> format.language
            else -> "轨道 ${trackIndex + 1}"
        }
        return mapOf(
            // `prefix:group:track` — findTrack() splits on ':' and expects the
            // prefix to be its own segment ("t2:0" silently failed to resolve,
            // which made every native text/audio pick a no-op).
            "id" to "$prefix:$groupIndex:$trackIndex",
            "language" to format.language,
            "label" to label,
            "isSelected" to group.isTrackSelected(trackIndex),
        )
    }

    /** Human-readable codec name for a track the device cannot decode. */
    private fun audioCodecLabel(format: Format): String =
        format.label ?: when (format.sampleMimeType) {
            MimeTypes.AUDIO_AC3 -> "AC3"
            MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_E_AC3_JOC -> "EAC3"
            MimeTypes.AUDIO_DTS -> "DTS"
            MimeTypes.AUDIO_DTS_HD -> "DTS-HD"
            MimeTypes.AUDIO_TRUEHD -> "TrueHD"
            else -> format.sampleMimeType?.substringAfter('/')?.uppercase() ?: "未知音轨"
        }

    /**
     * Video decoders this device actually exposes to apps.
     *
     * Dolby Vision Profile 5 has no backward-compatible base layer, so a device
     * without `video/dolby-vision` can only ever play its audio. Media3 drops
     * the track and reports nothing, hence this capability probe lets the UI
     * explain the limitation before opening the stream.
     */
    fun getVideoDecoderCapabilities(): Map<String, Any?> {
        val videoMimes = mutableSetOf<String>()
        val dvDecoders = mutableListOf<String>()
        try {
            for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
                if (info.isEncoder) continue
                for (type in info.supportedTypes) {
                    if (!type.startsWith("video/")) continue
                    videoMimes.add(type)
                    if (type == MimeTypes.VIDEO_DOLBY_VISION) dvDecoders.add(info.name)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "getVideoDecoderCapabilities failed: $e")
            return mapOf(
                "supported" to false,
                "dolbyVision" to false,
                "videoMimes" to emptyList<String>(),
            )
        }
        Log.i(
            TAG,
            "video decoder capabilities dolbyVision=${dvDecoders.isNotEmpty()} " +
                "decoders=$dvDecoders mimes=${videoMimes.size}",
        )
        return mapOf(
            "supported" to true,
            "dolbyVision" to dvDecoders.isNotEmpty(),
            "dolbyVisionDecoders" to dvDecoders,
            "videoMimes" to videoMimes.toList(),
        )
    }

    fun getTracks(): Map<String, Any?> {
        val p = player
        if (p == null) {
            return mapOf("audio" to emptyList<Any>(), "text" to emptyList<Any>())
        }
        val audio = mutableListOf<Map<String, Any?>>()
        val text = mutableListOf<Map<String, Any?>>()
        val unsupportedAudio = mutableListOf<Map<String, Any?>>()
        p.currentTracks.groups.forEachIndexed { groupIndex, group ->
            val prefix = when (group.type) {
                C.TRACK_TYPE_AUDIO -> "a"
                C.TRACK_TYPE_TEXT -> "t"
                else -> return@forEachIndexed
            }
            for (trackIndex in 0 until group.length) {
                if (!group.isTrackSupported(trackIndex)) {
                    // Unsupported tracks are dropped from the catalog. Keep the
                    // unsupported *audio* ones so the app can say why there is no
                    // sound (e.g. an EAC3 track on a phone with no Dolby decoder)
                    // instead of showing an empty 音轨 list.
                    val format = group.getTrackFormat(trackIndex)
                    Log.w(
                        TAG,
                        "track unsupported type=${group.type} id=$prefix:$groupIndex:$trackIndex " +
                            "mime=${format.sampleMimeType} label=${format.label}",
                    )
                    if (group.type == C.TRACK_TYPE_AUDIO) {
                        unsupportedAudio.add(
                            mapOf(
                                "id" to "$prefix:$groupIndex:$trackIndex",
                                "language" to format.language,
                                "label" to audioCodecLabel(format),
                                "mime" to format.sampleMimeType,
                            ),
                        )
                    }
                    continue
                }
                val entry = trackEntry(prefix, groupIndex, trackIndex, group)
                if (group.type == C.TRACK_TYPE_AUDIO) audio.add(entry) else text.add(entry)
            }
        }
        Log.i(
            TAG,
            "getTracks audio=${audio.size} text=${text.size} " +
                "unsupportedAudio=${unsupportedAudio.size}",
        )
        return mapOf(
            "audio" to audio,
            "text" to text,
            "unsupportedAudio" to unsupportedAudio,
        )
    }

    fun selectAudioTrack(id: String?, sessionId: Int = 0) {
        if (!ownsSession(sessionId)) return stale("selectAudioTrack", sessionId)
        val p = player ?: return
        if (id == null) {
            trackSelector.parameters = trackSelector.buildUponParameters()
                .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                .build()
            return
        }
        val found = findTrack(id) ?: return
        trackSelector.parameters = trackSelector.buildUponParameters()
            .setOverrideForType(TrackSelectionOverride(found.first.mediaTrackGroup, found.second))
            .build()
    }

    fun selectTextTrack(id: String?, sessionId: Int = 0) {
        // A stale pick from the previous episode must not re-target this one.
        if (!ownsSession(sessionId)) return stale("selectTextTrack", sessionId)
        val p = player ?: run {
            Log.i(TAG, "selectTextTrack($id) ignored: no player")
            return
        }
        if (id == null) {
            trackSelector.parameters = trackSelector.buildUponParameters()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .build()
            Log.i(TAG, "selectTextTrack -> off")
            return
        }
        val found = findTrack(id)
        if (found == null) {
            Log.w(TAG, "selectTextTrack id=$id not found in ${p.currentTracks.groups.size} groups")
            return
        }
        trackSelector.parameters = trackSelector.buildUponParameters()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            .setOverrideForType(TrackSelectionOverride(found.first.mediaTrackGroup, found.second))
            .build()
        Log.i(
            TAG,
            "selectTextTrack id=$id -> group=${found.second} " +
                "delayView=${delaySubtitleView != null} view=${playerView?.hashCode()}",
        )
    }

    /**
     * Session that currently owns this (single, shared) bridge.
     *
     * On an episode switch Flutter creates the new platform view *before* the
     * previous screen's `dispose()` reaches native code, so a stale `dispose()`
     * used to null the **new** playerView and release the **new** player —
     * leaving it without a video surface (audio only, black picture). Each
     * screen now sends its own session id and only the owner may stop/dispose.
     * Legacy callers (TV) send no id; 0 always owns the bridge.
     */
    private var activeSessionId = 0

    private fun ownsSession(sessionId: Int): Boolean =
        sessionId == 0 || activeSessionId == 0 || sessionId == activeSessionId

    /** Logs a call dropped because its screen no longer owns the bridge. */
    private fun stale(method: String, sessionId: Int) {
        Log.i(TAG, "ignoring stale $method (session=$sessionId active=$activeSessionId)")
    }

    fun stop(sessionId: Int = 0) {
        if (!ownsSession(sessionId)) {
            Log.i(TAG, "ignoring stale stop (session=$sessionId active=$activeSessionId)")
            return
        }
        stopPositionUpdates()
        cancelAvResync()
        player?.stop()
        player?.clearMediaItems()
        cueHistory.clear()
        delaySubtitleView?.setCues(emptyList())
        restoreHdrOutput()
        playerView?.keepScreenOn = false
    }

    fun dispose(sessionId: Int = 0) {
        if (!ownsSession(sessionId)) {
            Log.i(
                TAG,
                "ignoring stale dispose (session=$sessionId active=$activeSessionId) " +
                    "playerView=${playerView?.hashCode()}",
            )
            return
        }
        stopPositionUpdates()
        cancelAvResync()
        restoreHdrOutput()
        detachPhoneExtras()
        playerView?.keepScreenOn = false
        playerView?.player = null
        player?.removeListener(playerListener)
        player?.removeAnalyticsListener(analyticsListener)
        player?.release()
        player = null
        // Deliberately keep `playerView`: on an episode switch the *new*
        // platform view is already attached by the time this stale teardown
        // lands, and its own session builds a fresh player right after. The
        // view clears the reference itself through detachPlayerView().
        activeSessionId = 0
        cueHistory.clear()
    }

    /** Full teardown when the Flutter engine detaches. */
    fun disposeAll() {
        mainHandler.removeCallbacksAndMessages(null)
        playerView?.let { detachPlayerView(it) }
        dispose(0)
        eventSink = null
    }

    private fun detachPhoneExtras() {
        stopDelayTicker()
        val view = delaySubtitleView
        val parentView = playerView
        if (view != null && parentView != null) {
            parentView.removeView(view)
            parentView.subtitleView?.visibility = android.view.View.VISIBLE
        }
        delaySubtitleView = null
    }

    fun getState(): Map<String, Any?> {
        val p = player ?: return mapOf(
            "positionMs" to 0,
            "durationMs" to 0,
            "bufferedPositionMs" to 0,
            "isPlaying" to false,
            "isBuffering" to false,
            "videoWidth" to 0,
            "videoHeight" to 0,
            "speed" to 1.0,
        )
        return mapOf(
            "positionMs" to p.currentPosition.coerceAtLeast(0),
            "durationMs" to if (p.duration > 0) p.duration else 0,
            "bufferedPositionMs" to p.bufferedPosition.coerceAtLeast(0),
            "isPlaying" to p.isPlaying,
            "isBuffering" to (p.playbackState == Player.STATE_BUFFERING),
            "videoWidth" to p.videoSize.width,
            "videoHeight" to p.videoSize.height,
            "speed" to p.playbackParameters.speed.toDouble(),
        )
    }

    private fun startPositionUpdates() {
        if (positionUpdatesActive) return
        positionUpdatesActive = true
        mainHandler.post(positionRunnable)
    }

    private fun stopPositionUpdates() {
        positionUpdatesActive = false
        mainHandler.removeCallbacks(positionRunnable)
    }

    private fun emitPosition() {
        val p = player ?: return
        emit(
            mapOf(
                "event" to "position",
                "positionMs" to p.currentPosition.coerceAtLeast(0),
                "durationMs" to if (p.duration > 0) p.duration else 0,
                "bufferedPositionMs" to p.bufferedPosition.coerceAtLeast(0),
                "isPlaying" to p.isPlaying,
                "isBuffering" to (p.playbackState == Player.STATE_BUFFERING),
                "videoWidth" to p.videoSize.width,
                "videoHeight" to p.videoSize.height,
                "speed" to p.playbackParameters.speed.toDouble(),
            ),
        )
    }

    private fun emit(payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                eventSink?.success(payload)
            } catch (_: IllegalStateException) {
                // Channel closed.
            }
        }
    }

    companion object {
        /// Shared with [LoggingDataSourceFactory] so every player-side line is
        /// attributable with a single logcat filter.
        internal const val TAG = "TvExoPlayer"
        private const val DELAY_TICK_MS = 100L
        private const val BUFFER_LOG_INTERVAL_MS = 5_000L
        private const val CUE_HISTORY_WINDOW_MS = 180_000L
        private const val CUE_HISTORY_MAX_ENTRIES = 2048

        /** Rebuffers at least this long are re-synced even without an underrun. */
        private const val RESYNC_MIN_STALL_MS = 1_500L

        /**
         * Buffer needed before playback starts (first frame / after a seek).
         * ExoPlayer's default is 2 500 ms; 500 ms gets the picture up while the
         * relay is still delivering the same block, and the 90 s forward buffer
         * covers the steady state. Measured on a phone: a seek's landing time is
         * dominated by this pre-roll at ~10 Mbps per connection.
         */
        private const val BUFFER_FOR_PLAYBACK_MS = 500

        /** Buffer needed to resume after a rebuffer. Default is 5 000 ms. */
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 2_000

        /** Delay between READY and the re-sync flush, so playout has resumed. */
        private const val RESYNC_SETTLE_MS = 500L

        /** Audio codecs the bundled FFmpeg extension decodes (see buildPlayer). */
        private val SOFT_AUDIO_MIMES = setOf(
            MimeTypes.AUDIO_AC3,
            MimeTypes.AUDIO_E_AC3,
            MimeTypes.AUDIO_E_AC3_JOC,
            MimeTypes.AUDIO_DTS,
            MimeTypes.AUDIO_DTS_EXPRESS,
            MimeTypes.AUDIO_DTS_HD,
            MimeTypes.AUDIO_DTS_UHD_P2,
            MimeTypes.AUDIO_TRUEHD,
        )

        /** Subtitle line height as a fraction of the displayed video height. */
        private const val SUBTITLE_HEIGHT_FRACTION = 0.055f

        /** Gap between the video's bottom edge and the cues, in dp. */
        private const val SUBTITLE_BOTTOM_MARGIN_DP = 24f
    }
}
