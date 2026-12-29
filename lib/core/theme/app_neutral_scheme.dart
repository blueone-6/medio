import 'package:flutter/material.dart';

import 'app_accent_palette.dart';
import 'app_theme_variant.dart';

/// 基线中性色阶（保留用于兼容直接按明暗获取默认中性色方案的场景）。
///
/// 多主题完整色阶由 [AppThemePalettes] 按 [AppThemePreset] 统一提供。
abstract final class AppNeutralScheme {
  static ColorScheme forBrightness(Brightness brightness) {
    final preset = brightness == Brightness.dark
        ? AppThemePreset.defaultDark
        : AppThemePreset.defaultLight;
    return AppThemePalettes.forPreset(preset).colorScheme;
  }
}
