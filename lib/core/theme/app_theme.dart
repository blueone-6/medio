import 'package:flutter/material.dart';

import 'app_accent_palette.dart';
import 'app_colors.dart';
import 'app_elevation.dart';
import 'app_fonts.dart';
import 'app_motion.dart';
import 'app_radius.dart';
import 'app_text.dart';
import 'app_theme_variant.dart';

export 'app_theme_variant.dart';

/// 根据策展主题预设 [AppThemePreset] 生成完整 [ThemeData]。
class AppTheme {
  AppTheme._();

  static ThemeData fromPreset(AppThemePreset preset) {
    final palette = AppThemePalettes.forPreset(preset);
    final cs = palette.colorScheme;
    final isDark = preset.isDark;

    final appColors = AppColors.forPreset(preset, cs);
    final playerColors = PlayerColors.forPreset(preset, cs);

    final baseTextTheme = buildAppTextTheme();
    final textTheme = baseTextTheme.apply(
      bodyColor: cs.onSurface,
      displayColor: cs.onSurface,
    );

    return ThemeData(
      colorScheme: cs,
      useMaterial3: true,
      brightness: preset.brightness,
      fontFamily: AppFonts.latinFamily,
      fontFamilyFallback: AppFonts.fallback,
      scaffoldBackgroundColor: cs.surface,
      textTheme: textTheme,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: cs.primary,
        selectionColor: cs.primary.withValues(alpha: isDark ? 0.28 : 0.20),
        selectionHandleColor: cs.primary,
      ),
      extensions: <ThemeExtension<dynamic>>[appColors, playerColors],
      appBarTheme: AppBarTheme(
        backgroundColor: cs.surface,
        foregroundColor: cs.onSurface,
        elevation: AppElevation.level0,
        scrolledUnderElevation: AppElevation.level1,
        centerTitle: false,
        titleTextStyle: AppFonts.apply(textTheme.titleLarge!).copyWith(
          color: cs.onSurface,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.24,
          height: 32 / 24,
        ),
        // 与主 Tab 的 MobilePageHeader 同一字号；返回箭头后的标题收紧 8dp，
        // 避免大标题被推到屏幕中间。
        titleSpacing: 8,
      ),
      cardTheme: CardThemeData(
        color: isDark ? cs.surfaceContainerHigh : cs.surfaceContainerLowest,
        elevation: AppElevation.level0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.mdR,
          side: isDark
              ? BorderSide.none
              : BorderSide(color: cs.outlineVariant.withValues(alpha: 0.65)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: cs.outlineVariant,
        thickness: 0.5,
        space: 0.5,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: cs.onSurface,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.all(
            const RoundedRectangleBorder(borderRadius: AppRadius.smR),
          ),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          animationDuration: AppMotion.base,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return cs.onPrimary.withValues(alpha: 0.12);
            }
            if (states.contains(WidgetState.hovered)) {
              return cs.onPrimary.withValues(alpha: 0.08);
            }
            return null;
          }),
          textStyle: WidgetStateProperty.all(
            AppFonts.apply(textTheme.labelLarge!).copyWith(letterSpacing: 0.2),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.all(
            const RoundedRectangleBorder(borderRadius: AppRadius.smR),
          ),
          animationDuration: AppMotion.base,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return cs.primary.withValues(alpha: 0.12);
            }
            if (states.contains(WidgetState.hovered)) {
              return cs.primary.withValues(alpha: 0.08);
            }
            return null;
          }),
          textStyle: WidgetStateProperty.all(AppFonts.apply(textTheme.labelLarge!)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.all(
            const RoundedRectangleBorder(borderRadius: AppRadius.smR),
          ),
          side: WidgetStateProperty.all(BorderSide(color: cs.outlineVariant)),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          animationDuration: AppMotion.base,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return cs.primary.withValues(alpha: 0.10);
            }
            if (states.contains(WidgetState.hovered)) {
              return cs.primary.withValues(alpha: 0.06);
            }
            return null;
          }),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: cs.surfaceContainerHighest,
        selectedColor: cs.primaryContainer,
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.pillR),
        labelStyle: AppFonts.apply(textTheme.labelMedium!).copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: cs.onSurface,
        ),
        secondaryLabelStyle: AppFonts.apply(textTheme.labelMedium!).copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: cs.onPrimaryContainer,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      ),
      listTileTheme: ListTileThemeData(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdR),
        iconColor: cs.onSurfaceVariant,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cs.surfaceContainerLow,
        elevation: AppElevation.level4,
        modalElevation: AppElevation.level4,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.sheetTop),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? cs.surfaceContainerHigh : cs.surfaceContainerLowest,
        elevation: AppElevation.level4,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.xxlR),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: cs.inverseSurface,
        contentTextStyle: AppFonts.apply(textTheme.bodyMedium!).copyWith(
          color: cs.onInverseSurface,
        ),
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.smR),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: cs.inverseSurface.withValues(alpha: 0.92),
          borderRadius: AppRadius.smR,
        ),
        textStyle: AppFonts.apply(textTheme.bodySmall!).copyWith(
          color: cs.onInverseSurface,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cs.surface,
        indicatorColor: cs.primaryContainer,
        elevation: AppElevation.level1,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return AppFonts.apply(textTheme.labelMedium!).copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? cs.onSurface : cs.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: cs.surface,
        indicatorColor: cs.primaryContainer,
        selectedIconTheme: IconThemeData(color: cs.onPrimaryContainer),
        unselectedIconTheme: IconThemeData(color: cs.onSurfaceVariant),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: cs.primary,
        // onSurfaceVariant clears 3:1 against every neutral surface layer in
        // all light and dark themes.
        inactiveTrackColor: cs.onSurfaceVariant,
        thumbColor: cs.primary,
        overlayColor: cs.primary.withValues(alpha: 0.12),
        trackHeight: 3,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: AppRadius.smR,
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: AppRadius.smR,
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadius.smR,
          borderSide: BorderSide(color: cs.primary, width: 1.5),
        ),
      ),
    );
  }
}
