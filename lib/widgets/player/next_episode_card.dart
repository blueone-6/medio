import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import '../../models/emby/emby_media_item.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';

/// Cinema-grade bottom-right "Next Episode" countdown preview card.
///
/// Renders episode thumbnail (16:9), episode badge/title, linear countdown bar,
/// and "立即播放" / "取消" actions with full TV D-Pad and reduced-motion support.
class NextEpisodeCard extends StatelessWidget {
  const NextEpisodeCard({
    super.key,
    required this.nextEpisode,
    this.thumbnailUrl,
    this.imageHeaders = const <String, String>{},
    required this.countdownSeconds,
    this.totalCountdownSeconds = 15,
    required this.onPlayNow,
    required this.onCancel,
    this.isTv = false,
    this.compact = false,
  });

  final EmbyMediaItem nextEpisode;
  final String? thumbnailUrl;
  final Map<String, String> imageHeaders;
  final int countdownSeconds;
  final int totalCountdownSeconds;
  final VoidCallback onPlayNow;
  final VoidCallback onCancel;
  final bool isTv;
  final bool compact;

  String _episodeBadge() {
    final s = nextEpisode.parentIndexNumber;
    final e = nextEpisode.indexNumber;
    if (s != null && e != null) return 'S${s}E$e';
    if (e != null) return 'E$e';
    return '下一集';
  }

  String _displayTitle() {
    final raw = nextEpisode.name.trim();
    final e = nextEpisode.indexNumber;
    if (raw.isEmpty && e != null) return '第 $e 集';
    if (e != null && !raw.startsWith('第')) return '第$e集 · $raw';
    return raw.isEmpty ? '下一集' : raw;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final safeCountdown = countdownSeconds < 0 ? 0 : countdownSeconds;
    final total = totalCountdownSeconds > 0 ? totalCountdownSeconds : 1;
    final progress = (safeCountdown / total).clamp(0.0, 1.0);
    final dur = AppMotion.effectiveDuration(context, AppMotion.base);

    final thumbWidth = compact ? 96.0 : (isTv ? 124.0 : 112.0);
    final thumbHeight = thumbWidth * 9 / 16;

    final cardContent = PlayerCinemaGlass(
      borderRadius: AppRadius.lgR,
      blurSigma: 16,
      opacity: 0.88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.all(compact ? 10 : (isTv ? 14 : 12)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _Thumbnail(
                  url: thumbnailUrl,
                  headers: imageHeaders,
                  width: thumbWidth,
                  height: thumbHeight,
                  badge: _episodeBadge(),
                  palette: palette,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '下一集',
                            style: TextStyle(
                              color: palette.foregroundDim,
                              fontSize: isTv ? 13 : 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${safeCountdown}s',
                            style: TextStyle(
                              color: palette.accent,
                              fontSize: isTv ? 14 : 12,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _displayTitle(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.foreground,
                          fontSize: isTv ? 15.5 : (compact ? 13.5 : 14),
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _PlayNowButton(
                            onTap: onPlayNow,
                            isTv: isTv,
                            accent: palette.accent,
                            onAccent:
                                AppColors.contrastForeground(palette.accent),
                          ),
                          _CancelButton(
                            onTap: onCancel,
                            isTv: isTv,
                            palette: palette,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 2px hairline countdown progress bar at the bottom edge.
          SizedBox(
            height: 2.5,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: progress,
                child: ColoredBox(
                  color: palette.accent,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final bounded = compact
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: cardContent,
          )
        : SizedBox(
            width: isTv ? 380 : 336,
            child: cardContent,
          );

    return AnimatedSize(
      duration: dur,
      curve: AppMotion.decelerate,
      child: Semantics(
        container: true,
        label: '下一集 ${_displayTitle()}，$safeCountdown秒后播放',
        child: bounded,
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.url,
    required this.headers,
    required this.width,
    required this.height,
    required this.badge,
    required this.palette,
  });

  final String? url;
  final Map<String, String> headers;
  final double width;
  final double height;
  final String badge;
  final PlayerColors palette;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: AppRadius.smR,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: palette.panelRaised),
            if (url != null && url!.isNotEmpty)
              CachedNetworkImage(
                imageUrl: url!,
                httpHeaders: headers.isEmpty ? null : headers,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => Icon(
                  Icons.movie_outlined,
                  color: palette.foregroundFaint,
                  size: 24,
                ),
              )
            else
              Icon(
                Icons.movie_outlined,
                color: palette.foregroundFaint,
                size: 24,
              ),
            Positioned(
              left: 5,
              bottom: 5,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: const BoxDecoration(
                  color: Color(0xB8000000),
                  borderRadius: AppRadius.xsR,
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayNowButton extends StatelessWidget {
  const _PlayNowButton({
    required this.onTap,
    required this.isTv,
    required this.accent,
    required this.onAccent,
  });

  final VoidCallback onTap;
  final bool isTv;
  final Color accent;
  final Color onAccent;

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: accent,
      borderRadius: AppRadius.smR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.play_arrow_rounded, size: 16, color: onAccent),
              const SizedBox(width: 4),
              Text(
                '立即播放',
                style: TextStyle(
                  color: onAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!isTv) return btn;
    return TvFocusRing(
      autofocus: true,
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: btn,
    );
  }
}

class _CancelButton extends StatelessWidget {
  const _CancelButton({
    required this.onTap,
    required this.isTv,
    required this.palette,
  });

  final VoidCallback onTap;
  final bool isTv;
  final PlayerColors palette;

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: const Color(0x1AFFFFFF),
      borderRadius: AppRadius.smR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            '取消',
            style: TextStyle(
              color: palette.foregroundDim,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );

    if (!isTv) return btn;
    return TvFocusRing(
      borderRadius: AppRadius.sm,
      scaleFocused: false,
      onActivate: onTap,
      child: btn,
    );
  }
}
