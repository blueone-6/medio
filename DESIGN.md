---
name: Medio Community
description: 私人影院跨平台多主题视觉系统（v2.1）
colors:
  canvas: "#131315"
  canvas-light: "#F6F2EA"
  surface-lowest: "#0E0E10"
  surface-low: "#1B1B1D"
  surface-container: "#1F1F21"
  surface-raised: "#2A2A2C"
  surface-highest: "#353437"
  ink-primary: "#E5E1E4"
  ink-secondary: "#A2A2AC"
  ink-on-accent: "#261900"
  accent-primary: "#F5BE58"
  accent-container: "#4A3509"
  accent-on-container: "#FFE0A6"
  border-subtle: "#3A3A40"
  play-action: "#F5BE58"
  progress-active: "#4CAF50"
  status-success: "#66BB6A"
  status-warning: "#FFCA28"
  status-danger: "#EF5350"
  status-info: "#64B5F6"
  scrim-overlay: "#0000007A"
  badge-surface: "#16161B"
  badge-ink: "#F2F0F4"
  badge-rim: "#FFFFFF2E"
typography:
  display:
    fontFamily: "Be Vietnam Pro, Noto Sans SC, sans-serif"
    fontSize: "32px"
    fontWeight: 700
    lineHeight: 1.25
    letterSpacing: "-0.02em"
  headline:
    fontFamily: "Be Vietnam Pro, Noto Sans SC, sans-serif"
    fontSize: "24px"
    fontWeight: 600
    lineHeight: 1.33
    letterSpacing: "-0.01em"
  title:
    fontFamily: "Be Vietnam Pro, Noto Sans SC, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: 1.4
    letterSpacing: "-0.01em"
  body:
    fontFamily: "Be Vietnam Pro, Noto Sans SC, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.43
    letterSpacing: "0"
  label:
    fontFamily: "Be Vietnam Pro, Noto Sans SC, sans-serif"
    fontSize: "12px"
    fontWeight: 600
    lineHeight: 1.33
    letterSpacing: "0.04em"
rounded:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "20px"
  xxl: "28px"
  pill: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
  xxl: "32px"
  tv-safe: "48px"
components:
  button-primary:
    backgroundColor: "{colors.accent-primary}"
    textColor: "{colors.ink-on-accent}"
    rounded: "{rounded.sm}"
    padding: "12px 20px"
  button-primary-hover:
    backgroundColor: "{colors.accent-on-container}"
    textColor: "{colors.ink-on-accent}"
    rounded: "{rounded.sm}"
    padding: "12px 20px"
  card-surface:
    backgroundColor: "{colors.surface-raised}"
    textColor: "{colors.ink-primary}"
    rounded: "{rounded.md}"
    padding: "{spacing.md}"
  media-poster:
    backgroundColor: "{colors.surface-container}"
    rounded: "{rounded.md}"
    padding: "0"
  spec-badge:
    backgroundColor: "{colors.badge-surface}"
    textColor: "{colors.badge-ink}"
    rounded: "{rounded.xs}"
    padding: "2px 6px"
---

# Design System: Medio Community

> 版本 v2.1 · 令牌以 `lib/core/theme/` 为唯一事实来源，全主题受 `test/theme_contrast_test.dart` 自动化 WCAG AA 对比度守卫。

## Themes

8 套策展氛围主题（支持跟随系统日/夜自动切换）：
- **浅色（4 套）**：`Warm Paper`（暖阳米白，浅色默认）、`Daylight Paper`（晴空浅白）、`Sage Meadow`（青岚松绿）、`Blossom Cream`（浅樱奶白）
- **深色（4 套）**：`Obsidian Gold`（黑曜影院金，深色默认）、`True OLED`（纯黑 OLED）、`Midnight Slate`（午夜石板）、`Vintage Espresso`（复古意式浓缩）

## Core Rules

- **The Content Canvas Rule**：任何单屏界面，海报或视频画面应占据视觉焦点（≥70%）；accent 色与装饰元素合计不超过可见面积的 10%。
- **The Cohesive Theme Rule**：每套主题自带完整的低饱和中性画布、表面阶梯、强调色与媒体边框，播放主按钮收口至主题 `primary` / `onPrimary` 杜绝双主色冲突。
- **The Monochrome Spec Badge Rule**：4K / HDR / DV / Atmos 规格徽章统一采用低干扰暗场中性胶囊配细亮边与高对比浅字，不使用高饱和四色彩虹角标。
- **The Clean Poster Rule**：2:3 竖版海报三端保持画面边缘纯净，片名与副信息统一置于海报下方；底部渐变 scrim 与叠字仅限 16:9 横版「继续观看」剧照卡与详情/首页 Hero。
- **The Cinema Player Lock Rule**：无论当前处于浅色或深色主题，视频播放页与 HUD 始终保持暗场基底，确保影像色彩不被界面反光干扰。
- **The Restrained Ambient & HUD Material Rule**：详情页允许用 `AmbientTint` 抽取低饱和剧照色相（alpha ≤0.10）营造影院氛围；播放器 HUD 与悬浮导航允许使用克制的半透明/轻模糊；普通浏览卡片保持扁平，不堆砌装饰玻璃拟态。
- **The Over-Image Legibility Rule**：任何压在媒体图上的文字必须由 scrim 或不透明中性胶囊保证 ≥4.5:1 对比度。
- **The Poster First Rule**：卡片片名不超过 14px/600 两行（TV 16px/600）；详情页 display 不超过 32px（TV 36px）。
- **The Flat-By-Default Rule**：暗色静止态靠 tonal 阶梯与细 rim 表达边界，浅色允许 1px 细边框或极轻接触影（不叠加）；悬停/聚焦用 scale + rim/scrim。
- **The Motion Budget & Reduced Motion Rule**：只动 `transform` / `opacity`，退出快于进入，严格尊重系统「减少动态效果」。
