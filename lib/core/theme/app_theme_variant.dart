import 'package:flutter/material.dart';

/// 应用内置的 8 套策展氛围主题（4 浅 + 4 暗）。
///
/// 每套预设内聚定义完整的画布色温、表面阶梯、强调色、边框与播放器暗场微调，
/// 见 [AppThemePalettes]。
enum AppThemePreset {
  /// 暖阳米白 — 家庭温馨米纸 + 暖焦糖橘棕（默认浅色）
  warmPaper(
    label: '暖阳米白',
    subtitle: '默认浅色',
    brightness: Brightness.light,
  ),

  /// 晴空浅白 — 清爽通透纸白 + 晴空靛蓝
  daylightPaper(
    label: '晴空浅白',
    subtitle: '清爽中性',
    brightness: Brightness.light,
  ),

  /// 青岚松绿 — 淡青瓷纸感 + 松林青绿
  sageMeadow(
    label: '青岚松绿',
    subtitle: '柔和护眼',
    brightness: Brightness.light,
  ),

  /// 浅樱奶白 — 暖樱奶白 + 温润玫红
  blossomCream(
    label: '浅樱奶白',
    subtitle: '温润柔粉',
    brightness: Brightness.light,
  ),

  /// 黑曜金 — 经典晚间私人影院（默认深色）
  obsidianGold(
    label: '黑曜金',
    subtitle: '默认深色',
    brightness: Brightness.dark,
  ),

  /// 纯黑影院 — OLED 极黑暗房、防烧屏
  trueOled(
    label: '纯黑',
    subtitle: 'OLED 纯黑',
    brightness: Brightness.dark,
  ),

  /// 深海胶片 — 通透冷蓝调、桌面长时管理
  midnightSlate(
    label: '深海蓝',
    subtitle: '冷调深蓝灰',
    brightness: Brightness.dark,
  ),

  /// 复古暖褐 — 35mm 暖炭褐、深夜低蓝光护眼
  vintageEspresso(
    label: '暖炭褐',
    subtitle: '柔和暖深色',
    brightness: Brightness.dark,
  );

  const AppThemePreset({
    required this.label,
    required this.subtitle,
    required this.brightness,
  });

  final String label;
  final String subtitle;
  final Brightness brightness;

  bool get isDark => brightness == Brightness.dark;
  bool get isLight => brightness == Brightness.light;

  static const AppThemePreset defaultLight = AppThemePreset.warmPaper;
  static const AppThemePreset defaultDark = AppThemePreset.obsidianGold;
  static const AppThemePreset defaultPreset = AppThemePreset.warmPaper;

  static List<AppThemePreset> get lightPresets =>
      values.where((p) => p.isLight).toList(growable: false);

  static List<AppThemePreset> get darkPresets =>
      values.where((p) => p.isDark).toList(growable: false);

  /// 解析本地存储值，同时兼容旧版 `AppThemeVariant` 枚举名称。
  ///
  /// [preferLight] 为 `null` 时表示无历史明暗偏好（新安装默认暖浅色 [defaultPreset]）；
  /// 显式传 `true` / `false` 时按对应明暗回退。
  static AppThemePreset fromStorageKey(
    String? raw, {
    bool? preferLight,
  }) {
    if (raw != null) {
      for (final preset in values) {
        if (preset.name == raw) return preset;
      }
    }

    if (preferLight == true) {
      return switch (raw) {
        'teal' || 'lime' => AppThemePreset.sageMeadow,
        'rose' || 'deepOrange' => AppThemePreset.blossomCream,
        'indigo' || 'cyan' => AppThemePreset.daylightPaper,
        _ => AppThemePreset.defaultLight,
      };
    }

    if (preferLight == false) {
      return switch (raw) {
        'pureDark' => AppThemePreset.trueOled,
        'indigo' || 'cyan' || 'purple' => AppThemePreset.midnightSlate,
        'deepOrange' || 'rose' => AppThemePreset.vintageEspresso,
        'amber' || 'teal' || 'lime' || 'system' || null =>
          AppThemePreset.defaultDark,
        _ => AppThemePreset.defaultDark,
      };
    }

    return switch (raw) {
      'pureDark' => AppThemePreset.trueOled,
      'indigo' || 'cyan' || 'purple' => AppThemePreset.midnightSlate,
      'deepOrange' || 'rose' => AppThemePreset.vintageEspresso,
      'amber' || 'teal' || 'lime' => AppThemePreset.defaultDark,
      _ => AppThemePreset.defaultPreset,
    };
  }
}
