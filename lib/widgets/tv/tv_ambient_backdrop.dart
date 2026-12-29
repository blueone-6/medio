import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_motion.dart';
import '../../core/tv/tv_image_cache.dart';
import '../../models/emby/emby_media_item.dart';
import '../../services/emby_service.dart';

/// 解析 TV 氛围剧照 URL：优先高清横版 Backdrop，无剧照标签时回退 Poster，无任何图时返回 null。
String? tvAmbientBackdropUrlForItem(EmbyService emby, EmbyMediaItem? item) {
  if (item == null) return null;
  final hasOwnBackdrop = item.backdropImageTags?.isNotEmpty ?? false;
  final hasEpisodeSeriesArt = item.type == 'Episode' &&
      ((item.seriesId?.trim().isNotEmpty ?? false) ||
          (item.parentThumbItemId?.trim().isNotEmpty ?? false));
  if (hasOwnBackdrop || hasEpisodeSeriesArt) {
    final backdrop = emby.backdropUrlForItem(
      item,
      maxWidth: TvImageCache.backdropRequestMaxWidth,
      maxHeight: TvImageCache.backdropRequestMaxHeight,
    );
    if (backdrop != null && backdrop.isNotEmpty) return backdrop;
  }
  final hasPoster = (item.primaryImageTag?.trim().isNotEmpty ?? false) ||
      (item.seriesPrimaryImageTag?.trim().isNotEmpty ?? false);
  if (hasPoster) {
    final poster = emby.posterUrlForItem(item, maxHeight: 720);
    if (poster != null && poster.isNotEmpty) return poster;
  }
  return null;
}

/// 根据系统「减少动态效果」设置决定氛围剧照 crossfade 时长。
Duration tvAmbientCrossfadeDuration(BuildContext context) {
  return AppMotion.effectiveDuration(context, AppMotion.slow);
}

/// TV 首页焦点动态剧照氛围背景（Ambient Backdrop）。
///
/// 随遥控器焦点在「最近播放 / 最近更新」间移动，防抖后平滑 crossfade
/// 切换当前聚焦影片的高清剧照，并叠加与当前主题色阶融合的影院暗场 scrim。
class TvAmbientBackdrop extends StatefulWidget {
  const TvAmbientBackdrop({
    super.key,
    required this.item,
    required this.emby,
    this.debounceDuration = const Duration(milliseconds: 180),
  });

  final EmbyMediaItem? item;
  final EmbyService emby;
  final Duration debounceDuration;

  @override
  State<TvAmbientBackdrop> createState() => _TvAmbientBackdropState();
}

class _TvAmbientBackdropState extends State<TvAmbientBackdrop> {
  String? _activeUrl;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _activeUrl = tvAmbientBackdropUrlForItem(widget.emby, widget.item);
  }

  @override
  void didUpdateWidget(covariant TvAmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextUrl = tvAmbientBackdropUrlForItem(widget.emby, widget.item);
    if (nextUrl == _activeUrl) {
      _debounceTimer?.cancel();
      return;
    }

    // 首次拿到剧照或禁用防抖时立即展示，避免首屏空白延迟。
    if (_activeUrl == null || widget.debounceDuration <= Duration.zero) {
      _debounceTimer?.cancel();
      setState(() => _activeUrl = nextUrl);
      return;
    }

    _debounceTimer?.cancel();
    _debounceTimer = Timer(widget.debounceDuration, () {
      if (!mounted) return;
      setState(() => _activeUrl = nextUrl);
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final surface = cs.surface;
    final isDark = cs.brightness == Brightness.dark;
    final isPureOled = isDark && surface == Colors.black;
    // 方案 A 无边框客厅主舞台：提高全屏背景剧照亮度，同时依靠左/下双向暗角保障文字与货架对比度。
    final imageOpacity = isPureOled
        ? 0.52
        : isDark
            ? 0.78
            : 0.44;
    final duration = tvAmbientCrossfadeDuration(context);
    final url = _activeUrl;

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: surface),
          AnimatedSwitcher(
            duration: duration,
            reverseDuration: duration,
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                fit: StackFit.expand,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              );
            },
            child: url != null && url.isNotEmpty
                ? Opacity(
                    key: ValueKey<String>(url),
                    opacity: imageOpacity,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return CachedNetworkImage(
                          imageUrl: url,
                          httpHeaders: widget.emby.imageAuthHeaders,
                          fit: BoxFit.cover,
                          alignment: const Alignment(0.25, -0.15),
                          filterQuality: FilterQuality.medium,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          memCacheWidth: TvImageCache.memCachePx(
                            context,
                            constraints.maxWidth,
                          ),
                          memCacheHeight: TvImageCache.memCachePx(
                            context,
                            constraints.maxHeight,
                          ),
                          errorWidget: (_, __, ___) =>
                              const SizedBox.expand(),
                        );
                      },
                    ),
                  )
                : const SizedBox.expand(key: ValueKey<String>('empty')),
          ),
          // 左侧与侧边栏平滑过渡的横向影院暗角遮罩
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  surface.withValues(alpha: isDark ? 0.96 : 0.92),
                  surface.withValues(alpha: isDark ? 0.72 : 0.72),
                  surface.withValues(alpha: isDark ? 0.18 : 0.34),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.30, 0.62, 0.92],
              ),
            ),
          ),
          // 底部向顶部渐变 scrim，保证下方「最近更新」货架与标题清晰克制
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  surface,
                  surface.withValues(alpha: isDark ? 0.92 : 0.90),
                  surface.withValues(alpha: isDark ? 0.32 : 0.46),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.34, 0.66, 0.96],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
