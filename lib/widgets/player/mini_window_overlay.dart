import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';

/// Ultra-minimal hover HUD for the Windows always-on-top floating mini-window.
///
/// - Dragging anywhere on the frame repositions the borderless mini-window.
/// - Double-clicking restores the normal window.
/// - Hover reveals a restrained dark scrim with title, restore, play/pause,
///   and close buttons plus a 2px playback progress hairline.
class MiniWindowOverlay extends StatefulWidget {
  const MiniWindowOverlay({
    super.key,
    required this.title,
    required this.isPlaying,
    required this.progressFraction,
    required this.onStartDrag,
    required this.onTogglePlayPause,
    required this.onExitMiniWindow,
    required this.onClosePlayer,
  });

  final String title;
  final bool isPlaying;
  final double progressFraction;
  final VoidCallback onStartDrag;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onExitMiniWindow;
  final VoidCallback onClosePlayer;

  @override
  State<MiniWindowOverlay> createState() => _MiniWindowOverlayState();
}

class _MiniWindowOverlayState extends State<MiniWindowOverlay> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final fraction = widget.progressFraction.clamp(0.0, 1.0);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => widget.onStartDrag(),
        onDoubleTap: widget.onExitMiniWindow,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Subtle 1px rim so the borderless floating window stands out
            // cleanly over dark desktop apps.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: const Color(0x38FFFFFF),
                    width: 1,
                  ),
                ),
              ),
            ),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 140),
              opacity: _hovering ? 1.0 : 0.0,
              child: IgnorePointer(
                ignoring: !_hovering,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xB8000000),
                        Color(0x18000000),
                        Color(0xA8000000),
                      ],
                      stops: [0.0, 0.5, 1.0],
                    ),
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 8, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.foreground,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _MiniIconBtn(
                              icon: Icons.open_in_full_rounded,
                              tooltip: '还原窗口 (P / Esc)',
                              onTap: widget.onExitMiniWindow,
                            ),
                            const SizedBox(width: 4),
                            _MiniIconBtn(
                              icon: Icons.close_rounded,
                              tooltip: '关闭播放',
                              onTap: widget.onClosePlayer,
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Material(
                          color: const Color(0x99121212),
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: widget.onTogglePlayPause,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Icon(
                                widget.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: palette.foreground,
                                size: 24,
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
            // Always-visible 2px progress hairline along bottom edge.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2,
              child: IgnorePointer(
                child: ColoredBox(
                  color: const Color(0x33FFFFFF),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fraction,
                    child: ColoredBox(color: palette.accent),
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

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x44000000),
        borderRadius: AppRadius.xsR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(
              icon,
              size: 16,
              color: const Color(0xFFE8E8E8),
            ),
          ),
        ),
      ),
    );
  }
}
