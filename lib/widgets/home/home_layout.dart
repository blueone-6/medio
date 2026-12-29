import 'package:flutter/widgets.dart';

import '../../core/theme/app_radius.dart';

/// Stitch home screen layout tokens (`streaming-home-cinematic-clean-ui`).
abstract final class HomeLayout {
  static const horizontalMargin = 20.0;
  /// Section rhythm — generous gaps so poster rows read as distinct shelves.
  static const sectionGap = 40.0;
  static const sectionHeaderGap = 20.0;

  /// Tailwind `underline-offset-4` on recommend filter tabs.
  static const filterUnderlineOffset = 4.0;
  static const filterUnderlineThickness = 2.0;
  static const sectionInnerGap = 12.0;
  static const posterTitleGap = 8.0;
  static const gridGap = 18.0;
  static const cardPadding = 4.0;
  static const badgeInset = 8.0;
  static const searchBarHeight = 48.0;

  /// Search bar `mt-md` / `mb-md` before continue-watching.
  static const searchBarVerticalMargin = 16.0;

  /// Section title (`headline-lg-mobile`) & trailing link (`label-sm`).
  static const sectionTitleFontSize = 20.0;
  static const sectionTitleLineHeight = 28 / 20;
  static const sectionTitleLetterSpacing = -0.2;
  static const sectionLinkFontSize = 12.0;
  static const sectionLinkLineHeight = 16 / 12;
  static const featuredThumbFlex = 2;
  static const featuredBodyFlex = 3;

  /// Stitch `rounded-xl` = 0.75rem (12px) on poster / glass cards.
  static const posterRadius = AppRadius.md;
  static const posterRadiusR = AppRadius.mdR;

  static const cardRadius = posterRadius;
  static const cardRadiusR = posterRadiusR;

  /// `rounded-lg` — featured continue thumb (8px).
  static const thumbRadius = AppRadius.sm;
  static const thumbRadiusR = AppRadius.smR;

  /// `rounded-md` — secondary continue thumb (4px).
  static const smallThumbRadius = AppRadius.xs;
  static const smallThumbRadiusR = AppRadius.xsR;

  /// Stitch `body-md` / `label-sm` line metrics for poster captions.
  /// Recommend poster width:height = 2:3 (slimmer vertical rectangle; matches [MediaCard]).
  static const recommendPosterAspectRatio = 2 / 3;

  /// PC sidebar and content shell (v2.1 sleek cinema rail).
  static const pcSidebarWidth = 224.0;
  static const pcSidebarPaddingTop = 24.0;
  static const pcSidebarNavInset = 12.0;
  static const pcSidebarBrandInset = 20.0;
  static const pcSidebarBrandGap = 20.0;
  static const pcSidebarNavGap = 4.0;
  static const pcSidebarNavPaddingH = 14.0;
  static const pcSidebarNavPaddingV = 10.0;
  static const pcSidebarIconSize = 20.0;
  static const pcSidebarIconGap = 12.0;
  static const pcContentMaxWidth = 1240.0;
  /// 5-up on desktop: denser than the old 4-up while posters stay large.
  static const pcRecommendColumns = 5;
  static const pcHeroAspectRatio = 16 / 9;
  static const pcSectionGap = 32.0;
  static const pcSectionTitleFontSize = 22.0;
  static const pcSectionTitleLineHeight = 30 / 22;
  /// Hero title — scaled down from Stitch `display-lg` for typical desktop DPI.
  static const pcHeroTitleFontSize = 30.0;
  static const pcHeroTitleLineHeight = 38 / 30;
  /// Hero overlay content padding.
  static const pcHeroContentPadding = 32.0;
  /// Secondary continue cards padding.
  static const pcSecondaryContentPadding = 18.0;
  static const pcHeroBadgeTitleGap = 8.0;
  static const pcHeroTitleMetaGap = 6.0;
  static const pcHeroMetaProgressGap = 14.0;
  static const pcHeroProgressButtonGap = 18.0;
  static const pcSecondaryTitleMetaGap = 4.0;
  static const pcSecondaryMetaProgressGap = 10.0;
  /// Progress track on hero card.
  static const pcHeroProgressMaxWidth = 420.0;
  static const pcProgressBarHeight = 3.5;
  /// v2.1 Content Canvas Purity: keep media vibrant at rest; legibility comes from directional scrim.
  static const pcHeroImageOpacity = 1.0;
  static const pcSecondaryImageOpacity = 1.0;
  static const pcSecondaryUniformDarken = 0.0;
  static const pcHeroUniformDarken = 0.0;
  static const pcRecommendImageOpacity = 1.0;
  static const pcRecommendUniformDarken = 0.0;
  /// Badge inset on recommend posters.
  static const pcRecommendBadgeInset = 10.0;
  /// Footer padding on recommend posters.
  static const pcRecommendFooterPadding = 12.0;
  /// Play button inset on recommend posters.
  static const pcRecommendPlayButtonInset = 10.0;
  static const pcRecommendPlayButtonSize = 40.0;
  /// Footer lift before hover.
  static const pcRecommendFooterHoverOffset = 8.0;
  static const pcRecommendImageHoverScale = 1.04;
  static const pcHeroMetaFontSize = 14.0;
  /// Hero action pills — balanced 14px consumer-grade proportions.
  static const pcActionButtonHPad = 24.0;
  static const pcActionButtonVPad = 11.0;
  static const pcActionButtonGap = 12.0;
  static const pcActionButtonFontSize = 14.0;
  static const pcHeroPlayIconSize = 20.0;
  static const pcHeroPlayIconGap = 6.0;

  static const posterTitleFontSize = 14.0;
  static const posterTitleLineHeight = 20 / 14;
  static const posterTitleSubtitleGap = 2.0;
  static const posterSubtitleFontSize = 12.0;
  static const posterSubtitleLineHeight = 16 / 12;

  /// Caption block below recommend posters at 1.0x text scale.
  static double get recommendCaptionHeight =>
      recommendCaptionHeightFor(TextScaler.noScaling);

  /// Scaled caption block height below 2:3 posters (title + gap + meta).
  static double recommendCaptionHeightFor(TextScaler textScaler) =>
      posterTitleGap +
      textScaler.scale(posterTitleFontSize) * posterTitleLineHeight +
      posterTitleSubtitleGap +
      textScaler.scale(posterSubtitleFontSize) * posterSubtitleLineHeight;

  /// Grid cell height for [HomeRecommendCard] tiles.
  ///
  /// Under DESIGN v2.1 (Clean Poster Rule), both Mobile and Desktop render
  /// titles & metadata beneath the 2:3 poster rather than overlaying the art.
  /// Always reserve scaled caption space so rows never clip or occlude.
  static double recommendGridCellHeight(
    double tileWidth, {
    bool pcStyle = false,
    TextScaler textScaler = TextScaler.noScaling,
    bool showCaption = true,
  }) {
    const layoutSlopPx = 4.0;
    final posterH = tileWidth / recommendPosterAspectRatio;
    if (!showCaption) return posterH + layoutSlopPx;
    return posterH + recommendCaptionHeightFor(textScaler) + layoutSlopPx;
  }
}
