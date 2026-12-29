import 'package:flutter/material.dart';

import '../../core/player/skip_intro_outro.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_radius.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';

/// Floating dark-cinema pill prompting the user to skip the intro.
///
/// Strictly follows `DESIGN.md` Cinema Player Lock & Flat-By-Default rules:
/// dark translucent panel, 1px hairline border, accent icon, no blurry shadow.
class SkipIntroPill extends StatelessWidget {
  const SkipIntroPill({
    super.key,
    required this.targetEnd,
    required this.onSkip,
    this.onDismiss,
    this.isTv = false,
    this.visible = true,
  });

  final Duration targetEnd;
  final VoidCallback onSkip;
  final VoidCallback? onDismiss;
  final bool isTv;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final dur = AppMotion.effectiveDuration(context, AppMotion.base);

    final pillBody = PlayerCinemaGlass(
      borderRadius: AppRadius.mdR,
      blurSigma: 14,
      opacity: 0.86,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onSkip,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                isTv ? 16 : 14,
                isTv ? 12 : 9,
                onDismiss != null && !isTv ? 10 : (isTv ? 16 : 14),
                isTv ? 12 : 9,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.fast_forward_rounded,
                    size: isTv ? 22 : 18,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '跳过片头',
                    style: TextStyle(
                      color: palette.foreground,
                      fontSize: isTv ? 15.5 : 13,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatSkipClock(targetEnd),
                    style: TextStyle(
                      color: palette.foregroundDim,
                      fontSize: isTv ? 14 : 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (isTv) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: const BoxDecoration(
                        color: Color(0x22FFFFFF),
                        borderRadius: AppRadius.xsR,
                      ),
                      child: Text(
                        'OK',
                        style: TextStyle(
                          color: palette.foreground,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (onDismiss != null && !isTv)
            InkWell(
              onTap: onDismiss,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 9, 10, 9),
                child: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: palette.foregroundDim,
                ),
              ),
            ),
        ],
      ),
    );

    final interactive = isTv
        ? TvFocusRing(
            borderRadius: AppRadius.md,
            scaleFocused: false,
            onActivate: onSkip,
            child: pillBody,
          )
        : pillBody;

    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        duration: dur,
        curve: AppMotion.decelerate,
        offset: visible ? Offset.zero : const Offset(0, 0.15),
        child: AnimatedOpacity(
          duration: dur,
          opacity: visible ? 1.0 : 0.0,
          child: Semantics(
            button: true,
            label: '跳过片头至 ${formatSkipClock(targetEnd)}',
            child: interactive,
          ),
        ),
      ),
    );
  }
}

/// Subtle feedback toast shown briefly after auto-skipping the intro.
class SkipIntroToast extends StatelessWidget {
  const SkipIntroToast({
    super.key,
    required this.targetEnd,
    this.onUndo,
    this.visible = true,
  });

  final Duration targetEnd;
  final VoidCallback? onUndo;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final dur = AppMotion.effectiveDuration(context, AppMotion.base);

    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        duration: dur,
        opacity: visible ? 1.0 : 0.0,
        child: PlayerCinemaGlass(
          borderRadius: AppRadius.mdR,
          blurSigma: 14,
          opacity: 0.86,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.fast_forward_rounded,
                  size: 16,
                  color: palette.accent,
                ),
                const SizedBox(width: 8),
                Text(
                  '已跳过片头 · ${formatSkipClock(targetEnd)}',
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (onUndo != null) ...[
                  const SizedBox(width: 10),
                  InkWell(
                    borderRadius: AppRadius.xsR,
                    onTap: onUndo,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        '撤销',
                        style: TextStyle(
                          color: palette.accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
