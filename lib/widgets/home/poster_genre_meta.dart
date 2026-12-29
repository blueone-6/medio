import 'package:flutter/material.dart';

import '../../models/emby/emby_media_item.dart';
import 'home_layout.dart';
import 'home_typography.dart';

/// Poster footer: up to two genre labels (or year fallback) below clean 2:3 posters.
class PosterGenreMeta extends StatelessWidget {
  const PosterGenreMeta({
    super.key,
    required this.item,
    required this.metaColor,
    this.maxGenres = 2,
  });

  final EmbyMediaItem item;
  final Color metaColor;
  final int maxGenres;

  @override
  Widget build(BuildContext context) {
    final labels = item.mediaCardGenreLabels(max: maxGenres);
    final text = labels ?? item.mediaCardRecommendSubtitle;
    if (text.isEmpty) return const SizedBox.shrink();

    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: HomeTypography.cjkLabel(
        fontSize: HomeLayout.posterSubtitleFontSize,
        height: HomeLayout.posterSubtitleLineHeight,
        fontWeight: FontWeight.w500,
        color: metaColor,
      ),
    );
  }
}
