import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/player/chapter_timeline.dart';
import '../../core/player/skip_intro_outro.dart';
import '../../core/player/tv_exo/tv_exo_player.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../../models/emby/emby_chapter.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';
import 'timeline_chapter_preview.dart';

/// 10-foot Android TV playback HUD for ExoPlayer (D-Pad friendly).
///
/// Honors `DESIGN.md` TV legibility & overscan rules:
/// - 48dp horizontal / 36dp bottom TV safe margin
/// - 16sp tabular timecodes & 14sp labeled frosted tool pills
/// - 6px high-visibility timeline with hairline chapter ticks & intro/outro spans
/// - Clear [TvFocusRing] on every focusable control
class TvExoPlayerControls extends StatelessWidget {
  const TvExoPlayerControls({
    super.key,
    required this.state,
    required this.onPlayPause,
    required this.onSeek,
    this.primaryControlFocusNode,
    this.onUserInteraction,
    this.showEpisodeControls = false,
    this.hasPreviousEpisode = false,
    this.hasNextEpisode = false,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.onToggleEpisodeList,
    this.episodeListOpen = false,
    this.hasSkipConfig = false,
    this.onOpenSkipSettings,
    this.danmakuEnabled = false,
    this.onOpenDanmakuSettings,
    this.onOpenSubtitleStyle,
    this.chapters = const [],
    this.introWindow,
    this.outroTrigger,
  });

  final TvExoPlayerState state;
  final VoidCallback onPlayPause;
  final void Function(Duration position) onSeek;
  final FocusNode? primaryControlFocusNode;
  final VoidCallback? onUserInteraction;
  final bool showEpisodeControls;
  final bool hasPreviousEpisode;
  final bool hasNextEpisode;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final VoidCallback? onToggleEpisodeList;
  final bool episodeListOpen;
  final bool hasSkipConfig;
  final VoidCallback? onOpenSkipSettings;
  final bool danmakuEnabled;
  final VoidCallback? onOpenDanmakuSettings;
  final VoidCallback? onOpenSubtitleStyle;
  final List<EmbyChapter> chapters;
  final SkipIntroWindow? introWindow;
  final ({Duration triggerAt, bool isEarlyOutro})? outroTrigger;

  String _format(Duration d) {
    final total = d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:'
          '${m.toString().padLeft(2, '0')}:'
          '${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final onAccent = AppColors.contrastForeground(palette.accent);
    final durMs = state.duration.inMilliseconds;
    final posMs = state.position.inMilliseconds;
    final fraction = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;
    final chapterTicks = computeChapterTicks(
      chapters: chapters,
      duration: state.duration,
    );
    final highlightRanges = computeTimelineHighlightRanges(
      introWindow: introWindow,
      outroTrigger: outroTrigger,
      duration: state.duration,
    );
    final activeChapterLabel = previewLabelForPosition(
      chapters: chapters,
      introWindow: introWindow,
      outroTrigger: outroTrigger,
      position: state.position,
    );

    return DecoratedBox(
      decoration: const BoxDecoration(gradient: PlayerCinemaScrim.bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(48, 32, 48, 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top metadata strip: tabular timecode + current chapter pill
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    _format(state.position),
                    style: TextStyle(
                      color: palette.foreground,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    '  /  ',
                    style: TextStyle(
                      color: palette.foregroundFaint,
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    _format(state.duration),
                    style: TextStyle(
                      color: palette.foregroundDim,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (activeChapterLabel != null &&
                      activeChapterLabel.trim().isNotEmpty) ...[
                    const SizedBox(width: 14),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x22FFFFFF),
                          borderRadius: AppRadius.pillR,
                          border: Border.all(color: palette.hudBorder),
                        ),
                        child: Text(
                          activeChapterLabel.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.foreground,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              // 6px high-visibility timeline with D-Pad ←/→ seeking + chapter ticks
              _TvSeekTimeline(
                fraction: fraction,
                position: state.position,
                duration: state.duration,
                palette: palette,
                chapterTicks: chapterTicks,
                highlightRanges: highlightRanges,
                onSeek: (target) {
                  onUserInteraction?.call();
                  onSeek(target);
                },
              ),
              const SizedBox(height: 12),
              // Transport cluster (left) + labeled frosted tool pills (right)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (showEpisodeControls) ...[
                    _iconBtn(
                      palette: palette,
                      onAccent: onAccent,
                      icon: Icons.skip_previous_rounded,
                      onPressed: hasPreviousEpisode ? onPreviousEpisode : null,
                    ),
                    const SizedBox(width: 10),
                  ],
                  _iconBtn(
                    palette: palette,
                    onAccent: onAccent,
                    icon: state.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    onPressed: onPlayPause,
                    filled: true,
                    autofocus: true,
                    focusNode: primaryControlFocusNode,
                  ),
                  if (showEpisodeControls) ...[
                    const SizedBox(width: 10),
                    _iconBtn(
                      palette: palette,
                      onAccent: onAccent,
                      icon: Icons.skip_next_rounded,
                      onPressed: hasNextEpisode ? onNextEpisode : null,
                    ),
                  ],
                  const Spacer(),
                  Flexible(
                    flex: 0,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showEpisodeControls &&
                              onToggleEpisodeList != null) ...[
                            _toolPill(
                              palette: palette,
                              icon: episodeListOpen
                                  ? Icons.close_rounded
                                  : Icons.playlist_play_rounded,
                              label: '选集',
                              active: episodeListOpen,
                              onPressed: onToggleEpisodeList,
                            ),
                            const SizedBox(width: 10),
                          ],
                          if (showEpisodeControls &&
                              onOpenSkipSettings != null) ...[
                            _toolPill(
                              palette: palette,
                              icon: Icons.fast_forward_rounded,
                              label: '片头片尾',
                              active: hasSkipConfig,
                              onPressed: onOpenSkipSettings,
                            ),
                            const SizedBox(width: 10),
                          ],
                          if (onOpenDanmakuSettings != null) ...[
                            _toolPill(
                              palette: palette,
                              icon: Icons.comment_outlined,
                              label: danmakuEnabled ? '弹幕 开' : '弹幕',
                              active: danmakuEnabled,
                              onPressed: onOpenDanmakuSettings,
                            ),
                            const SizedBox(width: 10),
                          ],
                          if (onOpenSubtitleStyle != null)
                            _toolPill(
                              palette: palette,
                              icon: Icons.subtitles_outlined,
                              label: '字幕',
                              active: false,
                              onPressed: onOpenSubtitleStyle,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconBtn({
    required PlayerColors palette,
    required Color onAccent,
    required IconData icon,
    VoidCallback? onPressed,
    bool filled = false,
    bool autofocus = false,
    FocusNode? focusNode,
  }) {
    final enabled = onPressed != null;
    final size = filled ? 52.0 : 46.0;
    final child = Icon(
      icon,
      color: filled
          ? onAccent
          : (enabled ? palette.foreground : palette.foregroundFaint),
      size: filled ? 28 : 24,
    );
    final surface = filled
        ? Material(
            color: palette.accent,
            borderRadius: AppRadius.mdR,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              canRequestFocus: false,
              borderRadius: AppRadius.mdR,
              onTap: onPressed == null
                  ? null
                  : () {
                      onUserInteraction?.call();
                      onPressed();
                    },
              child: SizedBox(
                width: size,
                height: size,
                child: Center(child: child),
              ),
            ),
          )
        : PlayerCinemaGlass(
            borderRadius: AppRadius.mdR,
            blurSigma: 12,
            opacity: enabled ? 0.72 : 0.40,
            child: InkWell(
              canRequestFocus: false,
              borderRadius: AppRadius.mdR,
              onTap: onPressed == null
                  ? null
                  : () {
                      onUserInteraction?.call();
                      onPressed();
                    },
              child: SizedBox(
                width: size,
                height: size,
                child: Center(child: child),
              ),
            ),
          );
    if (!enabled) return surface;
    return TvFocusRing(
      focusNode: focusNode,
      autofocus: autofocus,
      borderRadius: AppRadius.md,
      onActivate: () {
        onUserInteraction?.call();
        onPressed();
      },
      child: surface,
    );
  }

  Widget _toolPill({
    required PlayerColors palette,
    required IconData icon,
    required String label,
    required bool active,
    VoidCallback? onPressed,
  }) {
    final fg = active ? palette.accent : palette.foreground;
    final surface = PlayerCinemaGlass(
      borderRadius: AppRadius.mdR,
      blurSigma: 12,
      opacity: active ? 0.82 : 0.68,
      borderColor:
          active ? palette.accent.withValues(alpha: 0.55) : palette.hudBorder,
      child: InkWell(
        canRequestFocus: false,
        borderRadius: AppRadius.mdR,
        onTap: onPressed == null
            ? null
            : () {
                onUserInteraction?.call();
                onPressed();
              },
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 14.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (onPressed == null) return surface;
    return TvFocusRing(
      borderRadius: AppRadius.md,
      onActivate: () {
        onUserInteraction?.call();
        onPressed();
      },
      child: surface,
    );
  }
}

/// D-Pad friendly timeline slider: Left/Right seek ±10s directly when focused.
class _TvSeekTimeline extends StatefulWidget {
  const _TvSeekTimeline({
    required this.fraction,
    required this.position,
    required this.duration,
    required this.palette,
    required this.chapterTicks,
    required this.highlightRanges,
    required this.onSeek,
  });

  final double fraction;
  final Duration position;
  final Duration duration;
  final PlayerColors palette;
  final List<ChapterTickMark> chapterTicks;
  final List<TimelineHighlightRange> highlightRanges;
  final ValueChanged<Duration> onSeek;

  @override
  State<_TvSeekTimeline> createState() => _TvSeekTimelineState();
}

class _TvSeekTimelineState extends State<_TvSeekTimeline> {
  bool _focused = false;

  void _stepSeconds(int delta) {
    final dur = widget.duration;
    if (dur <= Duration.zero) return;
    var next = widget.position + Duration(seconds: delta);
    if (next < Duration.zero) next = Duration.zero;
    if (next > dur) next = dur;
    widget.onSeek(next);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _stepSeconds(-10);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _stepSeconds(10);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final durMs = widget.duration.inMilliseconds;
    return Focus(
      onFocusChange: (f) {
        if (f != _focused) setState(() => _focused = f);
      },
      onKeyEvent: _onKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          borderRadius: AppRadius.smR,
          border: Border.all(
            color: _focused ? widget.palette.accent : Colors.transparent,
            width: 2.5,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 6,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 8,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 16,
                  ),
                  activeTrackColor: widget.palette.accent,
                  inactiveTrackColor: widget.palette.progressTrack,
                  thumbColor: widget.palette.accent,
                  overlayColor: widget.palette.accent.withValues(alpha: 0.22),
                ),
                child: Slider(
                  value: widget.fraction,
                  onChanged: durMs > 0
                      ? (v) => widget.onSeek(
                            Duration(milliseconds: (v * durMs).round()),
                          )
                      : null,
                ),
              ),
            ),
            if (widget.chapterTicks.isNotEmpty ||
                widget.highlightRanges.isNotEmpty)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TimelineChapterTrackOverlay(
                    ticks: widget.chapterTicks,
                    highlightRanges: widget.highlightRanges,
                    playedFraction: widget.fraction,
                    trackHeight: 6,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
