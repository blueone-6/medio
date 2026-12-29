import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout/platform_layout.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../tv/tv_focus_ring.dart';
import 'player_hud_surface.dart';

/// Top info bar shown over the player while the control chrome is visible.
///
/// Mirrors the bottom control bar's feathered cinema scrim and shows:
/// - a frosted cinema back button (left),
/// - the title of the currently playing media (middle),
/// - a live tabular wall clock pill (right).
///
/// Adapts spacing and typography for 10-foot Android TV (48dp safe margin,
/// enlarged title & clock) while keeping desktop and mobile sleek and light.
class PlayerTopInfo extends StatefulWidget {
  const PlayerTopInfo({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.isTv = false,
  });

  /// Title of the currently playing media. Empty hides the title slot.
  final String title;

  /// Optional secondary line (e.g. episode code or season label).
  final String? subtitle;

  /// Invoked when the back button is pressed. When null the button is hidden.
  final VoidCallback? onBack;

  /// Forces 10-foot TV typography & 48dp safe area. Auto-enabled on D-Pad.
  final bool isTv;

  @override
  State<PlayerTopInfo> createState() => _PlayerTopInfoState();
}

class _PlayerTopInfoState extends State<PlayerTopInfo> {
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = DateTime.now();
      // Only rebuild when the displayed minute changes.
      if (next.minute != _now.minute) {
        setState(() => _now = next);
      } else {
        _now = next;
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  static String _fmtClock(DateTime t) {
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final tvMode = widget.isTv || context.inputModality == InputModality.dpad;
    final hasBack = widget.onBack != null;
    final hasTitle = widget.title.trim().isNotEmpty;
    final sub = widget.subtitle?.trim();
    final hasSub = sub != null && sub.isNotEmpty;

    final backSize = tvMode ? 46.0 : 40.0;
    Widget? backBtn;
    if (hasBack) {
      final surface = PlayerCinemaGlass(
        borderRadius: AppRadius.mdR,
        blurSigma: 14,
        opacity: 0.72,
        child: InkWell(
          canRequestFocus: !tvMode,
          borderRadius: AppRadius.mdR,
          onTap: widget.onBack,
          child: SizedBox(
            width: backSize,
            height: backSize,
            child: Center(
              child: Icon(
                Icons.arrow_back_rounded,
                color: palette.foreground,
                size: tvMode ? 24 : 21,
              ),
            ),
          ),
        ),
      );
      backBtn = tvMode
          ? TvFocusRing(
              borderRadius: AppRadius.md,
              scaleFocused: false,
              onActivate: widget.onBack,
              child: surface,
            )
          : surface;
    }

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(gradient: PlayerCinemaScrim.top),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: tvMode
                ? const EdgeInsets.fromLTRB(48, 28, 48, 32)
                : const EdgeInsets.fromLTRB(14, 10, 16, 26),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (backBtn != null) backBtn,
                if (hasBack && hasTitle) SizedBox(width: tvMode ? 16 : 12),
                if (hasTitle)
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.foreground,
                            fontSize: tvMode ? 21 : 15.5,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            shadows: const [
                              Shadow(
                                color: Color(0x88000000),
                                offset: Offset(0, 1),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                        if (hasSub) ...[
                          const SizedBox(height: 2),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.foregroundDim,
                              fontSize: tvMode ? 14.5 : 12,
                              fontWeight: FontWeight.w500,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  const Spacer(),
                const SizedBox(width: 12),
                PlayerCinemaGlass(
                  borderRadius: AppRadius.pillR,
                  blurSigma: 12,
                  opacity: 0.58,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: tvMode ? 14 : 10,
                      vertical: tvMode ? 6 : 5,
                    ),
                    child: Text(
                      _fmtClock(_now),
                      style: TextStyle(
                        color: palette.foreground,
                        fontSize: tvMode ? 17 : 13.5,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        fontFeatures: const [FontFeature.tabularFigures()],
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
}
