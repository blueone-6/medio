import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tv/tv_image_cache.dart';
import '../../models/emby/emby_media_item.dart';
import '../../providers/emby_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/emby_service.dart';
import '../home/home_layout.dart';
import '../home/home_media_type_badge.dart';
import '../home/home_typography.dart';
import 'tv_home_layout.dart';

/// Clean 2:3 TV browse-grid poster — pure artwork, single optional corner pill,
/// 10ft-legible 16sp title cleanly positioned below the poster.
class TvGridPosterCard extends ConsumerWidget {
  const TvGridPosterCard({
    super.key,
    required this.item,
    required this.emby,
    required this.posterWidth,
    required this.posterHeight,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final double posterWidth;
  final double posterHeight;

  static const double titleFontSize = 16.0;
  static const double titleLineHeight = 22 / 16;
  static const double titleTopGap = 8.0;

  static double titleBandHeightFor(TextScaler textScaler) =>
      titleTopGap + textScaler.scale(titleFontSize) * titleLineHeight + 4.0;

  String? _resolveImageUrl(WidgetRef ref, int requestH) {
    if (!item.isLibraryBrowseCategory) {
      return emby.posterUrlForItem(item, maxHeight: requestH);
    }
    final syncUrl = emby.libraryCategoryCoverUrl(item, maxHeight: requestH);
    if (syncUrl != null) return syncUrl;
    final seed = ref.watch(embyLibraryCategoryCoverProvider(item.id)).value;
    if (seed != null) {
      return emby.posterUrlForItem(seed, maxHeight: requestH);
    }
    return emby.posterUrl(item.id, maxHeight: requestH);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final requestH = TvImageCache.posterRequestMaxHeight(posterHeight);
    final url = _resolveImageUrl(ref, requestH);
    final memCacheH = TvImageCache.memCachePosterHeightPx(context, posterHeight);
    final memCacheW = TvImageCache.memCachePosterWidthPx(context, posterHeight);
    final recentWindow = Duration(
      days: ref.read(settingsServiceProvider).recentAddedWindowDays,
    );
    final showRecent =
        !item.isLibraryBrowseCategory && item.isRecentlyAdded(recentWindow);
    final rating = !item.isLibraryBrowseCategory ? item.mediaCardRatingText : null;

    return SizedBox(
      width: posterWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: posterWidth,
            height: posterHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(TvHomeLayout.cardRadius),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(TvHomeLayout.cardRadius),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (url != null && url.isNotEmpty)
                      CachedNetworkImage(
                        imageUrl: url,
                        httpHeaders: emby.imageAuthHeaders,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.low,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        memCacheWidth: memCacheW,
                        memCacheHeight: memCacheH,
                        width: posterWidth,
                        height: posterHeight,
                        errorWidget: (_, __, ___) => _placeholder(cs),
                      )
                    else
                      _placeholder(cs),
                    if (showRecent)
                      const Positioned(
                        top: HomeLayout.badgeInset,
                        right: HomeLayout.badgeInset,
                        child: HomeRecentAddedBadge(),
                      )
                    else if (rating != null)
                      Positioned(
                        top: HomeLayout.badgeInset,
                        right: HomeLayout.badgeInset,
                        child: HomeRatingBadge(
                          label: rating,
                          showStar: true,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: titleTopGap),
          Text(
            item.mediaCardDisplayTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HomeTypography.cjkLabel(
              fontSize: titleFontSize,
              height: titleLineHeight,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(ColorScheme cs) {
    return ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Icon(
        item.isLibraryBrowseCategory
            ? Icons.folder_rounded
            : Icons.movie_outlined,
        color: cs.outline,
        size: 30,
      ),
    );
  }
}
