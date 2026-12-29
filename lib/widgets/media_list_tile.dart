import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';

class MediaListTile extends StatelessWidget {
  const MediaListTile({
    super.key,
    required this.title,
    this.titleBlock2,
    this.subtitle,
    this.imageUrl,
    this.httpHeaders,
    this.onTap,
    this.showThumbnail = true,
    this.leadingLabel,
  });

  final String title;

  /// 与 [title] 同列展示的第二块（如「第N集.集名」）；两块并存时各一行，否则 [title] 最多两行。
  final String? titleBlock2;
  final String? subtitle;
  final String? imageUrl;
  final Map<String, String>? httpHeaders;
  final VoidCallback? onTap;

  /// When false, shows a compact text row (no poster), suitable for long episode lists.
  final bool showThumbnail;

  /// Shown in place of a thumbnail when [showThumbnail] is false (e.g. episode index).
  final String? leadingLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final thumbCacheH =
        (72 * MediaQuery.devicePixelRatioOf(context)).round().clamp(72, 288);
    final Widget leading = showThumbnail
        ? ClipRRect(
            borderRadius: AppRadius.smR,
            child: SizedBox(
              width: 48,
              height: 72,
              child: imageUrl != null && imageUrl!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: imageUrl!,
                      httpHeaders: httpHeaders,
                      memCacheHeight: thumbCacheH,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => ColoredBox(
                        color: cs.surfaceContainerHighest,
                        child: Icon(Icons.movie_outlined,
                            color: cs.onSurfaceVariant, size: 22),
                      ),
                    )
                  : ColoredBox(
                      color: cs.surfaceContainerHighest,
                      child: Icon(Icons.movie_outlined,
                          color: cs.onSurfaceVariant, size: 22),
                    ),
            ),
          )
        : (leadingLabel != null
            ? CircleAvatar(
                radius: 18,
                backgroundColor: cs.surfaceContainerHigh,
                child: Text(
                  leadingLabel!,
                  style: textTheme.labelMedium?.copyWith(color: cs.onSurface),
                ),
              )
            : Icon(Icons.play_circle_outline_rounded,
                color: cs.onSurfaceVariant));

    final hasBlock2 = titleBlock2 != null && titleBlock2!.trim().isNotEmpty;
    final titleStyle =
        (textTheme.titleMedium ?? textTheme.bodyLarge)?.copyWith(
      color: cs.onSurface,
      fontWeight: FontWeight.w600,
    );
    final subtitleStyle = textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints:
              BoxConstraints(minHeight: showThumbnail ? 88 : AppSpacing.minTouchTarget),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: showThumbnail ? AppSpacing.sm : AppSpacing.sm,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                leading,
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: hasBlock2 ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                      if (hasBlock2) ...[
                        const SizedBox(height: 2),
                        Text(
                          titleBlock2!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface.withValues(alpha: 0.88),
                          ),
                        ),
                      ],
                      if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: subtitleStyle,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
