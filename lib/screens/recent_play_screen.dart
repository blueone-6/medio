import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../models/emby/emby_media_item.dart';
import '../providers/emby_provider.dart';
import '../providers/recent_play_provider.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../utils/media_navigation.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_view.dart';
import '../widgets/home/home_layout.dart';
import '../widgets/home/home_typography.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/tv/tv_ambient_backdrop.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_home_layout.dart';
import '../widgets/tv/tv_keyboard_handler.dart';

class RecentPlayScreen extends ConsumerStatefulWidget {
  const RecentPlayScreen({super.key});

  @override
  ConsumerState<RecentPlayScreen> createState() => _RecentPlayScreenState();
}

class _RecentPlayScreenState extends ConsumerState<RecentPlayScreen> {
  RecentPlayFilter _filter = RecentPlayFilter.all;
  EmbyMediaItem? _tvFocusedItem;

  Future<void> _onRefresh() async {
    ref.invalidate(embyResumeProvider);
    try {
      await ref.read(embyResumeProvider.future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final emby = ref.watch(embyServiceProvider);
    final itemsAsync = ref.watch(recentPlayFilteredProvider(_filter));
    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final count = itemsAsync.value?.length;

    if (isTv) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: TvAmbientBackdrop(
                item: _tvFocusedItem ?? itemsAsync.value?.firstOrNull,
                emby: emby,
              ),
            ),
          ),
          TvScreenShell(
            title: '最近播放',
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _FilterPills(
                      selected: _filter,
                      tv: true,
                      onChanged: (f) => setState(() => _filter = f),
                    ),
                    const Spacer(),
                    if (count != null && count > 0)
                      Text(
                        '共 $count 部',
                        style: HomeTypography.cjkLabel(
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurfaceVariant,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                Expanded(
                  child: itemsAsync.when(
                    loading: () => const LoadingIndicator.list(),
                    error: (e, _) => ErrorView(
                      error: e,
                      onRetry: () => ref.invalidate(embyResumeProvider),
                    ),
                    data: (items) {
                      if (items.isEmpty) {
                        return EmptyStateView(
                          icon: Icons.history_rounded,
                          title: _emptyLabel(_filter),
                          subtitle: '观看影片后会自动记录进度',
                        );
                      }
                      return ListView.separated(
                        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                        itemCount: items.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (context, i) {
                          final item = items[i];
                          return _TvRecentPlayRow(
                            item: item,
                            emby: emby,
                            autofocus: i == 0,
                            onFocused: () {
                              if (_tvFocusedItem?.id != item.id) {
                                setState(() => _tvFocusedItem = item);
                              }
                            },
                            onActivate: () =>
                                playMediaFromCard(context, emby, item),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final hPad =
        isDesktop ? HomeLayout.horizontalMargin : kMobileHorizontalPadding;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: '返回',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
        title: const Text('最近播放'),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth:
                  isDesktop ? HomeLayout.pcContentMaxWidth : double.infinity,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    hPad,
                    AppSpacing.sm,
                    hPad,
                    AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _FilterPills(
                          selected: _filter,
                          tv: false,
                          onChanged: (f) => setState(() => _filter = f),
                        ),
                      ),
                      if (count != null && count > 0)
                        Text(
                          '共 $count 部',
                          style: HomeTypography.cjkLabel(
                            fontSize: 13,
                            height: 18 / 13,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurfaceVariant,
                          ).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: itemsAsync.when(
                    loading: () => const LoadingIndicator.list(),
                    error: (e, _) => ErrorView(
                      error: e,
                      onRetry: () => ref.invalidate(embyResumeProvider),
                    ),
                    data: (items) {
                      if (items.isEmpty) {
                        return EmptyStateView(
                          icon: Icons.history_rounded,
                          title: _emptyLabel(_filter),
                          subtitle: '观看影片后会自动记录进度',
                        );
                      }
                      return RefreshIndicator(
                        onRefresh: _onRefresh,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            if (isDesktop && constraints.maxWidth >= 680) {
                              final cols =
                                  constraints.maxWidth >= 1040 ? 3 : 2;
                              return _DesktopRecentGrid(
                                items: items,
                                emby: emby,
                                columns: cols,
                                horizontalPadding: hPad,
                              );
                            }
                            return ListView.separated(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(
                                hPad,
                                0,
                                hPad,
                                AppSpacing.xxl,
                              ),
                              itemCount: items.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: AppSpacing.sm),
                              itemBuilder: (context, i) => _MobileRecentRow(
                                item: items[i],
                                emby: emby,
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _emptyLabel(RecentPlayFilter filter) {
    switch (filter) {
      case RecentPlayFilter.series:
        return '暂无剧集播放记录';
      case RecentPlayFilter.movie:
        return '暂无电影播放记录';
      case RecentPlayFilter.all:
        return '暂无最近播放';
    }
  }
}

double? _progressRatioOf(EmbyMediaItem item) {
  final pct = item.userDataPlayedPercentage;
  if (pct != null && pct > 0) {
    return (pct / 100).clamp(0.02, 1.0);
  }
  final pos = item.userDataPlaybackPositionTicks;
  final total = item.runTimeTicks;
  if (pos != null && total != null && total > 0 && pos > 0) {
    return (pos / total).clamp(0.02, 1.0);
  }
  return null;
}

class _StillThumbnail extends StatelessWidget {
  const _StillThumbnail({
    required this.item,
    required this.emby,
    required this.width,
    required this.height,
    this.hovered = false,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final double width;
  final double height;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final url = emby.backdropUrlForItem(item, maxWidth: 640) ??
        emby.posterUrlForItem(item, maxHeight: AppConfig.posterMaxHeight);
    final progress = _progressRatioOf(item);
    final cacheW = (width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(160, 720);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadius.smR,
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: ClipRRect(
        borderRadius: AppRadius.smR,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (url != null && url.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: url,
                  httpHeaders: emby.imageAuthHeaders,
                  memCacheWidth: cacheW,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => _fallback(cs),
                )
              else
                _fallback(cs),
              if (hovered)
                ColoredBox(
                  color: Colors.black.withValues(alpha: 0.28),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: cs.onPrimary,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              if (progress != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SizedBox(
                    height: 3,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: Colors.black.withValues(alpha: 0.45),
                        ),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: progress,
                          child: ColoredBox(color: cs.primary),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallback(ColorScheme cs) {
    return ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Icon(Icons.play_circle_outline_rounded,
          color: cs.onSurfaceVariant, size: 28),
    );
  }
}

class _MobileRecentRow extends StatelessWidget {
  const _MobileRecentRow({required this.item, required this.emby});

  final EmbyMediaItem item;
  final EmbyService emby;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isSeries = item.isRecentPlaySeriesItem;
    final title = isSeries ? item.mediaCardSeriesSeasonLine : item.name;
    final episodeLine = isSeries ? item.mediaCardEpisodeLine : null;
    final subtitle = item.recentPlayListSubtitle();

    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: AppRadius.mdR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => playMediaFromCard(context, emby, item),
        borderRadius: AppRadius.mdR,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _StillThumbnail(
                item: item,
                emby: emby,
                width: 132,
                height: 74,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: episodeLine != null ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: HomeTypography.cjkLabel(
                        fontSize: 15,
                        height: 21 / 15,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if (episodeLine != null && episodeLine.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        episodeLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTypography.cjkLabel(
                          fontSize: 13,
                          height: 18 / 13,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                    if (subtitle.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTypography.cjkLabel(
                          fontSize: 12,
                          height: 16 / 12,
                          fontWeight: FontWeight.w400,
                          color: cs.onSurfaceVariant,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.play_arrow_rounded,
                size: 22,
                color: cs.onSurfaceVariant.withValues(alpha: 0.72),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopRecentGrid extends StatelessWidget {
  const _DesktopRecentGrid({
    required this.items,
    required this.emby,
    required this.columns,
    required this.horizontalPadding,
  });

  final List<EmbyMediaItem> items;
  final EmbyService emby;
  final int columns;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    const gap = 18.0;
    final rowCount = (items.length / columns).ceil();
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        0,
        horizontalPadding,
        AppSpacing.xxl,
      ),
      itemCount: rowCount,
      separatorBuilder: (_, __) => const SizedBox(height: 22),
      itemBuilder: (context, row) {
        final start = row * columns;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var col = 0; col < columns; col++) ...[
              if (col > 0) const SizedBox(width: gap),
              Expanded(
                child: start + col < items.length
                    ? _DesktopRecentCard(
                        item: items[start + col],
                        emby: emby,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _DesktopRecentCard extends StatefulWidget {
  const _DesktopRecentCard({required this.item, required this.emby});

  final EmbyMediaItem item;
  final EmbyService emby;

  @override
  State<_DesktopRecentCard> createState() => _DesktopRecentCardState();
}

class _DesktopRecentCardState extends State<_DesktopRecentCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    final isSeries = item.isRecentPlaySeriesItem;
    final title = isSeries ? item.mediaCardSeriesSeasonLine : item.name;
    final episodeLine = isSeries ? item.mediaCardEpisodeLine : null;
    final subtitle = item.recentPlayListSubtitle();

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () => playMediaFromCard(context, widget.emby, item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final h = w * 9 / 16;
                return _StillThumbnail(
                  item: item,
                  emby: widget.emby,
                  width: w,
                  height: h,
                  hovered: _hovered,
                );
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HomeTypography.bodyMdSemibold(cs.onSurface),
            ),
            if (episodeLine != null && episodeLine.trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                episodeLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HomeTypography.cjkLabel(
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface.withValues(alpha: 0.82),
                ),
              ),
            ],
            if (subtitle.trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HomeTypography.cjkLabel(
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w400,
                  color: cs.onSurfaceVariant,
                ).copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TvRecentPlayRow extends StatefulWidget {
  const _TvRecentPlayRow({
    required this.item,
    required this.emby,
    required this.autofocus,
    required this.onFocused,
    required this.onActivate,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final bool autofocus;
  final VoidCallback onFocused;
  final VoidCallback onActivate;

  @override
  State<_TvRecentPlayRow> createState() => _TvRecentPlayRowState();
}

class _TvRecentPlayRowState extends State<_TvRecentPlayRow> {
  void _onFocusChange(bool focused) {
    if (!focused) return;
    widget.onFocused();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.35,
        duration: AppMotion.base,
        curve: AppMotion.decelerate,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    final isSeries = item.isRecentPlaySeriesItem;
    final title = isSeries ? item.mediaCardSeriesSeasonLine : item.name;
    final episodeLine = isSeries ? item.mediaCardEpisodeLine : null;
    final subtitle = item.recentPlayListSubtitle();

    return TvFocusRing(
      autofocus: widget.autofocus,
      borderRadius: TvHomeLayout.cardRadius,
      scaleFocused: false,
      onFocusChange: _onFocusChange,
      onActivate: widget.onActivate,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh.withValues(alpha: 0.84),
          borderRadius: BorderRadius.circular(TvHomeLayout.cardRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              _StillThumbnail(
                item: item,
                emby: widget.emby,
                width: 176,
                height: 99,
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HomeTypography.cjkLabel(
                        fontSize: 18,
                        height: 24 / 18,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if (episodeLine != null && episodeLine.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        episodeLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTypography.cjkLabel(
                          fontSize: 16,
                          height: 22 / 16,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface.withValues(alpha: 0.88),
                        ),
                      ),
                    ],
                    if (subtitle.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTypography.cjkLabel(
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w400,
                          color: cs.onSurfaceVariant,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.play_arrow_rounded, size: 26, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterPills extends StatelessWidget {
  const _FilterPills({
    required this.selected,
    required this.tv,
    required this.onChanged,
  });

  final RecentPlayFilter selected;
  final bool tv;
  final ValueChanged<RecentPlayFilter> onChanged;

  static const _labels = {
    RecentPlayFilter.all: '全部',
    RecentPlayFilter.series: '剧集',
    RecentPlayFilter.movie: '电影',
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < RecentPlayFilter.values.length; i++) ...[
          if (i > 0) SizedBox(width: tv ? 10 : 6),
          _buildPill(
            context,
            filter: RecentPlayFilter.values[i],
            cs: cs,
            isDark: isDark,
          ),
        ],
      ],
    );
  }

  Widget _buildPill(
    BuildContext context, {
    required RecentPlayFilter filter,
    required ColorScheme cs,
    required bool isDark,
  }) {
    final isSelected = filter == selected;
    final bg = isSelected
        ? cs.primaryContainer.withValues(alpha: isDark ? 0.48 : 0.88)
        : cs.surfaceContainerLow;
    final fg = isSelected
        ? (isDark ? cs.primary : cs.onPrimaryContainer)
        : cs.onSurfaceVariant;
    final pill = Semantics(
      button: true,
      selected: isSelected,
      label: _labels[filter],
      child: Material(
        color: bg,
        borderRadius: AppRadius.pillR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onChanged(filter),
          borderRadius: AppRadius.pillR,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tv ? 16 : 14,
              vertical: tv ? 9 : 7,
            ),
            child: Text(
              _labels[filter]!,
              style: HomeTypography.cjkLabel(
                fontSize: tv ? 15 : 13,
                height: tv ? 20 / 15 : 18 / 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );

    if (tv) {
      return TvFocusRing(
        borderRadius: AppRadius.pill,
        scaleFocused: false,
        borderWidth: 2,
        onActivate: () => onChanged(filter),
        child: pill,
      );
    }
    return pill;
  }
}
