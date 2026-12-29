import 'package:flutter/material.dart';

import 'app_theme_variant.dart';

/// 单个策展主题的完整色盘包：中性画布阶梯 + 强调色 + 播放器暗场联动色。
@immutable
class AppThemePalette {
  const AppThemePalette({
    required this.colorScheme,
    required this.playerPanel,
    required this.playerPanelRaised,
    required this.playerAccent,
  });

  /// 完整 Material 3 [ColorScheme]（含中性画布阶梯与强调色）。
  final ColorScheme colorScheme;

  /// 播放器暗场 HUD 面板底色（浅色主题下亦锁定暗场）。
  final Color playerPanel;

  /// 播放器暗场抬升弹层底色（音轨/字幕菜单）。
  final Color playerPanelRaised;

  /// 播放器暗场高对比强调色（相对 [playerPanel] 满足 ≥7:1）。
  final Color playerAccent;
}

/// 8 套策展氛围主题（4 浅 + 4 暗）的单一事实来源色盘。
///
/// 每套主题均经过 WCAG AA 对比度校验（见 `test/theme_contrast_test.dart`）。
abstract final class AppThemePalettes {
  static AppThemePalette forPreset(AppThemePreset preset) {
    return switch (preset) {
      AppThemePreset.warmPaper => _warmPaper,
      AppThemePreset.daylightPaper => _daylightPaper,
      AppThemePreset.sageMeadow => _sageMeadow,
      AppThemePreset.blossomCream => _blossomCream,
      AppThemePreset.obsidianGold => _obsidianGold,
      AppThemePreset.trueOled => _trueOled,
      AppThemePreset.midnightSlate => _midnightSlate,
      AppThemePreset.vintageEspresso => _vintageEspresso,
    };
  }

  /// 1. 黑曜金（默认）— 经典晚间私人影院。
  static const _obsidianGold = AppThemePalette(
    colorScheme: ColorScheme.dark(
      primary: Color(0xFFF5BE58),
      onPrimary: Color(0xFF261900),
      primaryContainer: Color(0xFF4A3509),
      onPrimaryContainer: Color(0xFFFFE0A6),
      inversePrimary: Color(0xFF8A6200),
      surface: Color(0xFF131315),
      onSurface: Color(0xFFE5E1E4),
      onSurfaceVariant: Color(0xFFA2A2AC),
      surfaceContainerLowest: Color(0xFF0E0E10),
      surfaceContainerLow: Color(0xFF1B1B1D),
      surfaceContainer: Color(0xFF1F1F21),
      surfaceContainerHigh: Color(0xFF2A2A2C),
      surfaceContainerHighest: Color(0xFF353437),
      outline: Color(0xFF7A7A85),
      outlineVariant: Color(0xFF3A3A40),
      secondary: Color(0xFFC8C6C8),
      onSecondary: Color(0xFF303032),
      secondaryContainer: Color(0xFF474649),
      onSecondaryContainer: Color(0xFFE1DFE2),
      tertiary: Color(0xFFE0E1E1),
      onTertiary: Color(0xFF2F3131),
      tertiaryContainer: Color(0xFF474949),
      onTertiaryContainer: Color(0xFFE0E1E1),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      inverseSurface: Color(0xFFE5E1E4),
      onInverseSurface: Color(0xFF232326),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE6121214),
    playerPanelRaised: Color(0xFF202024),
    playerAccent: Color(0xFFF5BE58),
  );

  /// 2. 纯黑影院 — OLED 极黑暗房、防烧屏。
  static const _trueOled = AppThemePalette(
    colorScheme: ColorScheme.dark(
      primary: Color(0xFFD6DCE8),
      onPrimary: Color(0xFF101318),
      primaryContainer: Color(0xFF2A303C),
      onPrimaryContainer: Color(0xFFE8ECF5),
      inversePrimary: Color(0xFF545E70),
      surface: Color(0xFF000000),
      onSurface: Color(0xFFEAECEF),
      onSurfaceVariant: Color(0xFF9A9DA8),
      surfaceContainerLowest: Color(0xFF000000),
      surfaceContainerLow: Color(0xFF0C0C0E),
      surfaceContainer: Color(0xFF121215),
      surfaceContainerHigh: Color(0xFF1A1A1F),
      surfaceContainerHighest: Color(0xFF24242B),
      outline: Color(0xFF6E727D),
      outlineVariant: Color(0xFF2A2A32),
      secondary: Color(0xFFC4C8D0),
      onSecondary: Color(0xFF1A1D22),
      secondaryContainer: Color(0xFF2E3138),
      onSecondaryContainer: Color(0xFFE2E5EC),
      tertiary: Color(0xFFD2D6DE),
      onTertiary: Color(0xFF1B1E24),
      tertiaryContainer: Color(0xFF343840),
      onTertiaryContainer: Color(0xFFE6E9F0),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      inverseSurface: Color(0xFFEAECEF),
      onInverseSurface: Color(0xFF141518),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE6000000),
    playerPanelRaised: Color(0xFF141418),
    playerAccent: Color(0xFFD6DCE8),
  );

  /// 3. 深海胶片 — 通透冷蓝调、桌面长时选片与管理。
  static const _midnightSlate = AppThemePalette(
    colorScheme: ColorScheme.dark(
      primary: Color(0xFF8CC2FF),
      onPrimary: Color(0xFF082442),
      primaryContainer: Color(0xFF1B3A5C),
      onPrimaryContainer: Color(0xFFD6EAFF),
      inversePrimary: Color(0xFF2463A8),
      surface: Color(0xFF0D1117),
      onSurface: Color(0xFFE3E9F2),
      onSurfaceVariant: Color(0xFF98A8BE),
      surfaceContainerLowest: Color(0xFF080B10),
      surfaceContainerLow: Color(0xFF131922),
      surfaceContainer: Color(0xFF18202B),
      surfaceContainerHigh: Color(0xFF202A38),
      surfaceContainerHighest: Color(0xFF2A3647),
      outline: Color(0xFF687A92),
      outlineVariant: Color(0xFF2F3D50),
      secondary: Color(0xFFBAC8DB),
      onSecondary: Color(0xFF1A2636),
      secondaryContainer: Color(0xFF303E52),
      onSecondaryContainer: Color(0xFFDCE5F2),
      tertiary: Color(0xFFA6D8D4),
      onTertiary: Color(0xFF0D2E2C),
      tertiaryContainer: Color(0xFF224745),
      onTertiaryContainer: Color(0xFFD2F2EF),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      inverseSurface: Color(0xFFE3E9F2),
      onInverseSurface: Color(0xFF18202B),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE60D1117),
    playerPanelRaised: Color(0xFF1A222E),
    playerAccent: Color(0xFF8CC2FF),
  );

  /// 4. 复古暖褐 — 35mm 暖炭褐画布、深夜低蓝光护眼。
  static const _vintageEspresso = AppThemePalette(
    colorScheme: ColorScheme.dark(
      primary: Color(0xFFEFA975),
      onPrimary: Color(0xFF2E1605),
      primaryContainer: Color(0xFF4F2C14),
      onPrimaryContainer: Color(0xFFFCDCC3),
      inversePrimary: Color(0xFF9E5220),
      surface: Color(0xFF161210),
      onSurface: Color(0xFFEDE3DC),
      onSurfaceVariant: Color(0xFFB0A39A),
      surfaceContainerLowest: Color(0xFF100D0B),
      surfaceContainerLow: Color(0xFF1E1916),
      surfaceContainer: Color(0xFF241E1A),
      surfaceContainerHigh: Color(0xFF2E2722),
      surfaceContainerHighest: Color(0xFF39302B),
      outline: Color(0xFF82756D),
      outlineVariant: Color(0xFF433933),
      secondary: Color(0xFFD3C3B8),
      onSecondary: Color(0xFF2F251F),
      secondaryContainer: Color(0xFF4A3D35),
      onSecondaryContainer: Color(0xFFEFE3DB),
      tertiary: Color(0xFFD6C99E),
      onTertiary: Color(0xFF2F2811),
      tertiaryContainer: Color(0xFF4A4021),
      onTertiaryContainer: Color(0xFFF2E7C2),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      inverseSurface: Color(0xFFEDE3DC),
      onInverseSurface: Color(0xFF241E1A),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE6161210),
    playerPanelRaised: Color(0xFF26201C),
    playerAccent: Color(0xFFEFA975),
  );

  /// 5. 暖阳米白（默认主题）— 家庭温馨暖米纸 + 暖焦糖橘棕。
  static const _warmPaper = AppThemePalette(
    colorScheme: ColorScheme.light(
      primary: Color(0xFFA84E14),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFFBE4D2),
      onPrimaryContainer: Color(0xFF542306),
      inversePrimary: Color(0xFFF4B07A),
      surface: Color(0xFFF7F3EB),
      onSurface: Color(0xFF231E18),
      onSurfaceVariant: Color(0xFF564E44),
      surfaceContainerLowest: Color(0xFFFFFDF9),
      surfaceContainerLow: Color(0xFFFBF8F2),
      surfaceContainer: Color(0xFFEFE9DD),
      surfaceContainerHigh: Color(0xFFE6DFD1),
      surfaceContainerHighest: Color(0xFFDCD4C4),
      outline: Color(0xFF82786C),
      outlineVariant: Color(0xFFD4CBB9),
      secondary: Color(0xFF665647),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFEFE4D6),
      onSecondaryContainer: Color(0xFF32271D),
      tertiary: Color(0xFF4B6452),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFDAE8DD),
      onTertiaryContainer: Color(0xFF1B3022),
      error: Color(0xFFB42318),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEE4E2),
      onErrorContainer: Color(0xFF690005),
      inverseSurface: Color(0xFF26211B),
      onInverseSurface: Color(0xFFF7F3EB),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE615120F),
    playerPanelRaised: Color(0xFF24201B),
    playerAccent: Color(0xFFF4B07A),
  );

  /// 6. 晴空浅白 — 清爽通透纸白 + 晴空靛蓝。
  static const _daylightPaper = AppThemePalette(
    colorScheme: ColorScheme.light(
      primary: Color(0xFF2B52A8),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFDCE6FA),
      onPrimaryContainer: Color(0xFF142A5E),
      inversePrimary: Color(0xFF9BB7F5),
      surface: Color(0xFFF3F5F9),
      onSurface: Color(0xFF171C26),
      onSurfaceVariant: Color(0xFF4C5364),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF8F9FC),
      surfaceContainer: Color(0xFFEAEFF6),
      surfaceContainerHigh: Color(0xFFE0E6F0),
      surfaceContainerHighest: Color(0xFFD5DCE8),
      outline: Color(0xFF778094),
      outlineVariant: Color(0xFFCCD3E0),
      secondary: Color(0xFF4E5566),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFE4E7F0),
      onSecondaryContainer: Color(0xFF262C3A),
      tertiary: Color(0xFF445D6E),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFDDE9F0),
      onTertiaryContainer: Color(0xFF1D303D),
      error: Color(0xFFB91C1C),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEE2E2),
      onErrorContainer: Color(0xFF690005),
      inverseSurface: Color(0xFF1D2028),
      onInverseSurface: Color(0xFFF3F5F9),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE6121318),
    playerPanelRaised: Color(0xFF1F222A),
    playerAccent: Color(0xFF93B4F5),
  );

  /// 7. 青岚松绿 — 淡青瓷纸感 + 松林青绿，柔和护眼。
  static const _sageMeadow = AppThemePalette(
    colorScheme: ColorScheme.light(
      primary: Color(0xFF1D6852),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFD2EBE2),
      onPrimaryContainer: Color(0xFF0D3B2E),
      inversePrimary: Color(0xFF85CBB7),
      surface: Color(0xFFF1F5F2),
      onSurface: Color(0xFF18231D),
      onSurfaceVariant: Color(0xFF43544B),
      surfaceContainerLowest: Color(0xFFFCFDFC),
      surfaceContainerLow: Color(0xFFF6FAF7),
      surfaceContainer: Color(0xFFE6EFE9),
      surfaceContainerHigh: Color(0xFFDCE7DF),
      surfaceContainerHighest: Color(0xFFD1DFD6),
      outline: Color(0xFF72857A),
      outlineVariant: Color(0xFFC4D3C9),
      secondary: Color(0xFF4C5F55),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFDFEAE3),
      onSecondaryContainer: Color(0xFF1F3027),
      tertiary: Color(0xFF68573B),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFF0E5D2),
      onTertiaryContainer: Color(0xFF362A15),
      error: Color(0xFFB42318),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEE4E2),
      onErrorContainer: Color(0xFF690005),
      inverseSurface: Color(0xFF1D2621),
      onInverseSurface: Color(0xFFF1F5F2),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE6101512),
    playerPanelRaised: Color(0xFF1C2420),
    playerAccent: Color(0xFF7ED4B8),
  );

  /// 8. 浅樱奶白 — 暖樱奶白画布 + 温润玫红。
  static const _blossomCream = AppThemePalette(
    colorScheme: ColorScheme.light(
      primary: Color(0xFFA63A5B),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFFADCE4),
      onPrimaryContainer: Color(0xFF541328),
      inversePrimary: Color(0xFFF29BB5),
      surface: Color(0xFFFAF3F4),
      onSurface: Color(0xFF271A1F),
      onSurfaceVariant: Color(0xFF59464E),
      surfaceContainerLowest: Color(0xFFFFFCFD),
      surfaceContainerLow: Color(0xFFFDF7F8),
      surfaceContainer: Color(0xFFF2E6E8),
      surfaceContainerHigh: Color(0xFFE9DADF),
      surfaceContainerHighest: Color(0xFFDFCED4),
      outline: Color(0xFF8A747D),
      outlineVariant: Color(0xFFD7C3CA),
      secondary: Color(0xFF664F57),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFEFE0E5),
      onSecondaryContainer: Color(0xFF332027),
      tertiary: Color(0xFF73553C),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFF3E3D5),
      onTertiaryContainer: Color(0xFF3A2616),
      error: Color(0xFFB42318),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEE4E2),
      onErrorContainer: Color(0xFF690005),
      inverseSurface: Color(0xFF291D21),
      onInverseSurface: Color(0xFFFAF3F4),
      surfaceTint: Colors.transparent,
    ),
    playerPanel: Color(0xE6171113),
    playerPanelRaised: Color(0xFF261D20),
    playerAccent: Color(0xFFF29BB5),
  );
}
