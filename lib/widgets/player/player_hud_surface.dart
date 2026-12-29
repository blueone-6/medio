import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';

/// Shared dark-cinema gradients and functional frosted HUD surfaces for the
/// three-platform video player (Windows desktop, Android phone, Android TV).
///
/// Strictly enforces `The Cinema Player Lock Rule` and
/// `The Restrained Ambient & HUD Material Rule` from `DESIGN.md`:
/// - Always dark-base regardless of light/dark app theme.
/// - Functional translucency + subtle hairline rim, zero blurry drop shadows.
abstract final class PlayerCinemaScrim {
  /// Smooth 3-stop top scrim for [PlayerTopInfo].
  static const LinearGradient top = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.52, 1.0],
    colors: [
      Color(0xD808080A),
      Color(0x5C08080A),
      Color(0x0008080A),
    ],
  );

  /// Smooth 3-stop bottom scrim for playback control bars.
  static const LinearGradient bottom = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.42, 1.0],
    colors: [
      Color(0x0008080A),
      Color(0x7808080A),
      Color(0xDE08080A),
    ],
  );
}

/// Builds a dark-cinema [ThemeData] anchored to [context.playerColors].
///
/// Guarantees that Material descendants inside the dark player canvas and
/// frosted cinema sheets (e.g. [LoadingIndicator], [CircularProgressIndicator],
/// [Switch], [MenuItemButton], [TvFocusRing], [TextField]) never inherit
/// light-theme dark ink (`onSurface`) or muted light-mode `primary` onto black
/// or dark frosted surfaces.
ThemeData playerCinemaTheme(BuildContext context) {
  final base = Theme.of(context);
  final palette = context.playerColors;
  final onAccent = AppColors.contrastForeground(palette.accent);
  final cinemaCs = ColorScheme.dark(
    primary: palette.accent,
    onPrimary: onAccent,
    secondary: palette.foreground,
    onSecondary: AppColors.darkInk,
    surface: palette.panelRaised,
    onSurface: palette.foreground,
    onSurfaceVariant: palette.foregroundDim,
    outline: palette.foregroundFaint,
    outlineVariant: palette.hudBorder,
    surfaceContainerLowest: Colors.black,
    surfaceContainerLow: palette.panel,
    surfaceContainer: palette.panelRaised,
    surfaceContainerHigh: palette.panelRaised,
    surfaceContainerHighest: palette.panelRaised,
    surfaceTint: Colors.transparent,
  );
  return base.copyWith(
    brightness: Brightness.dark,
    colorScheme: cinemaCs,
    textTheme: base.textTheme.apply(
      bodyColor: palette.foreground,
      displayColor: palette.foreground,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.accent,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.accent,
      selectionColor: palette.accent.withValues(alpha: 0.28),
      selectionHandleColor: palette.accent,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return onAccent;
        return palette.foreground;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return palette.accent;
        return const Color(0x33FFFFFF);
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return palette.hudBorder;
      }),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(palette.foreground),
        iconColor: WidgetStatePropertyAll(palette.foreground),
      ),
    ),
  );
}

/// Functional frosted dark-cinema panel/pill used for player sheets, tooltips,
/// OSDs, and floating chrome controls.
class PlayerCinemaGlass extends StatelessWidget {
  const PlayerCinemaGlass({
    super.key,
    required this.child,
    this.borderRadius = AppRadius.lgR,
    this.blurSigma = 16.0,
    this.opacity = 0.88,
    this.borderColor,
    this.backgroundColor,
    this.showBorder = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;
  final double opacity;
  final Color? borderColor;
  final Color? backgroundColor;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    final bg = backgroundColor ??
        palette.panel.withValues(alpha: opacity.clamp(0.0, 1.0));
    final rim = borderColor ?? palette.hudBorder;

    return Theme(
      data: playerCinemaTheme(context),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: Material(
            color: bg,
            shape: RoundedRectangleBorder(
              borderRadius: borderRadius,
              side: showBorder ? BorderSide(color: rim) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Consistent header bar for player settings modals (subtitle style, danmaku,
/// intro/outro skip).
class PlayerCinemaSheetHeader extends StatelessWidget {
  const PlayerCinemaSheetHeader({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor,
    this.onClose,
    this.isTv = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconColor;
  final VoidCallback? onClose;
  final bool isTv;

  @override
  Widget build(BuildContext context) {
    final palette = context.playerColors;
    return Row(
      children: [
        Container(
          width: isTv ? 36 : 32,
          height: isTv ? 36 : 32,
          decoration: BoxDecoration(
            color: (iconColor ?? palette.accent).withValues(alpha: 0.14),
            borderRadius: AppRadius.smR,
          ),
          child: Icon(
            icon,
            color: iconColor ?? palette.accent,
            size: isTv ? 20 : 18,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.foreground,
                  fontSize: isTv ? 18 : 16,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.foregroundDim,
                    fontSize: isTv ? 13.5 : 12,
                    height: 1.2,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (onClose != null) ...[
          const SizedBox(width: 8),
          Material(
            color: const Color(0x18FFFFFF),
            borderRadius: AppRadius.smR,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: AppRadius.smR,
              onTap: onClose,
              child: SizedBox(
                width: isTv ? 38 : 34,
                height: isTv ? 38 : 34,
                child: Icon(
                  Icons.close_rounded,
                  color: palette.foregroundDim,
                  size: isTv ? 20 : 18,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
