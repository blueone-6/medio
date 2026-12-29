import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../core/layout/platform_layout.dart';
import '../core/player/playback_resume.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/tv/tv_remote_actions.dart';
import '../models/emby/emby_media_item.dart';
import '../providers/emby_provider.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../utils/media_navigation.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_view.dart';
import '../widgets/skeleton.dart';
import '../widgets/tv/tv_ambient_backdrop.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_home_layout.dart';
import '../widgets/tv/tv_keyboard_handler.dart';
import 'media_detail_screen.dart';

/// 独立分季选集页（`/item/:id/season/:seasonId`）：16:9 剧照缩略图 + 3px 进度微线 + 时长简介扫读。
class SeasonEpisodeScreen extends ConsumerStatefulWidget {
  const SeasonEpisodeScreen({
    super.key,
    required this.seriesId,
    required this.seasonId,
    this.seasonName,
  });

  // ignore: unused_field
  final String seriesId;
  final String seasonId;
  final String? seasonName;

  @override
  ConsumerState<SeasonEpisodeScreen> createState() =>
      _SeasonEpisodeScreenState();
}

class _SeasonEpisodeScreenState extends ConsumerState<SeasonEpisodeScreen> {
  bool _ascending = true;
  EmbyMediaItem? _tvFocused;

  String _formatRuntime(int? ticks) {
    if (ticks == null || ticks <= 0) return '';
    final min = (ticks / 600000000).round();
    if (min <= 0) return '';
    if (min < 60) return '$min 分钟';
    final h = min ~/ 60;
    final m = min % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分钟';
  }

  double? _progressFraction(double? raw) {
    final pct = normalizePlayedPercentage(raw);
    if (pct == null || pct <= 0 || pct >= 99.5) return null;
    return (pct / 100.0).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final episodesAsync = ref.watch(embyEpisodesProvider(widget.seasonId));
    final emby = ref.watch(embyServiceProvider);
    final cs = Theme.of(context).colorScheme;
    final title = (widget.seasonName?.trim().isNotEmpty ?? false)
        ? widget.seasonName!.trim()
        : '剧集列表';

    if (context.isTvUi) {
      final list = episodesAsync.asData?.value;
      final ambient =
          _tvFocused ?? (list != null && list.isNotEmpty ? list.first : null);
      return TvRemoteActions(
        onBack: () {
          if (context.canPop()) context.pop();
        },
        child: Scaffold(
          backgroundColor: cs.surface,
          body: Stack(
            fit: StackFit.expand,
            children: [
              TvAmbientBackdrop(item: ambient, emby: emby),
              TvKeyboardHandler(
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MediaDetailSectionFrame(
                        topPadding: kTvSafeArea,
                        bottomPadding: AppSpacing.md,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            TvFocusActionButton(
                              label: _ascending ? '正序' : '倒序',
                              icon: Icons.swap_vert_rounded,
                              filled: false,
                              compact: true,
                              onActivate: () =>
                                  setState(() => _ascending = !_ascending),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: _buildBody(context, episodesAsync, emby),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: Text(title),
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        actions: [
          TextButton.icon(
            onPressed: () => setState(() => _ascending = !_ascending),
            icon: const Icon(Icons.swap_vert_rounded, size: 18),
            label: Text(_ascending ? '正序' : '倒序'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _buildBody(context, episodesAsync, emby),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AsyncValue<List<EmbyMediaItem>> episodesAsync,
    EmbyService emby,
  ) {
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;

    return episodesAsync.when(
      loading: () => MediaDetailSectionFrame(
        topPadding: AppSpacing.md,
        bottomPadding: AppSpacing.xl,
        child: ListView.separated(
          itemCount: 8,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (_, __) => Row(
            children: [
              SizedBox(
                width: isTv ? 200 : 136,
                child: const AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Skeleton(borderRadius: AppRadius.smR),
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Skeleton(height: 15, borderRadius: AppRadius.xsR),
                    SizedBox(height: 8),
                    FractionallySizedBox(
                      widthFactor: 0.6,
                      child: Skeleton(height: 12, borderRadius: AppRadius.xsR),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      error: (err, _) => ErrorView(
        error: err,
        onRetry: () => ref.invalidate(embyEpisodesProvider(widget.seasonId)),
      ),
      data: (raw) {
        if (raw.isEmpty) {
          return const EmptyStateView(
            icon: Icons.tv_off_outlined,
            title: '暂无剧集',
            subtitle: '这一季还没有可播放的分集',
          );
        }
        final list = [...raw]
          ..sort((a, b) {
            final cmp = (a.indexNumber ?? 1 << 20)
                .compareTo(b.indexNumber ?? 1 << 20);
            return _ascending ? cmp : -cmp;
          });

        if (isDesktop) {
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: MediaDetailSectionFrame(
                  topPadding: AppSpacing.sm,
                  bottomPadding: AppSpacing.xxl,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final twoCols = constraints.maxWidth >= 820;
                      if (!twoCols) {
                        return Column(
                          children: [
                            for (var i = 0; i < list.length; i++) ...[
                              _SeasonEpisodeRowTile(
                                episode: list[i],
                                fallbackIndex: i + 1,
                                emby: emby,
                                runtimeText:
                                    _formatRuntime(list[i].runTimeTicks),
                                progress: _progressFraction(
                                  list[i].userDataPlayedPercentage,
                                ),
                                onTap: () =>
                                    playMediaFromCard(context, emby, list[i]),
                              ),
                              if (i < list.length - 1)
                                const SizedBox(height: 12),
                            ],
                          ],
                        );
                      }
                      const gap = 16.0;
                      final colW = (constraints.maxWidth - gap) / 2;
                      return Wrap(
                        spacing: gap,
                        runSpacing: 14,
                        children: [
                          for (var i = 0; i < list.length; i++)
                            SizedBox(
                              width: colW,
                              child: _SeasonEpisodeRowTile(
                                episode: list[i],
                                fallbackIndex: i + 1,
                                emby: emby,
                                runtimeText:
                                    _formatRuntime(list[i].runTimeTicks),
                                progress: _progressFraction(
                                  list[i].userDataPlayedPercentage,
                                ),
                                onTap: () =>
                                    playMediaFromCard(context, emby, list[i]),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        }

        final hPad = mediaDetailHorizontalPadding(context);
        return ListView.separated(
          padding: EdgeInsets.fromLTRB(
            hPad,
            AppSpacing.sm,
            hPad,
            isTv ? kTvSafeArea : AppSpacing.xxl,
          ),
          itemCount: list.length,
          separatorBuilder: (_, __) => SizedBox(height: isTv ? 14 : 12),
          itemBuilder: (context, i) {
            final ep = list[i];
            return _SeasonEpisodeRowTile(
              episode: ep,
              fallbackIndex: i + 1,
              emby: emby,
              autofocus: isTv && i == 0,
              runtimeText: _formatRuntime(ep.runTimeTicks),
              progress: _progressFraction(ep.userDataPlayedPercentage),
              onTap: () => playMediaFromCard(context, emby, ep),
              onTvFocus: isTv
                  ? (focused) {
                      if (focused && _tvFocused?.id != ep.id) {
                        setState(() => _tvFocused = ep);
                      }
                    }
                  : null,
            );
          },
        );
      },
    );
  }
}

class _SeasonEpisodeRowTile extends StatelessWidget {
  const _SeasonEpisodeRowTile({
    required this.episode,
    required this.fallbackIndex,
    required this.emby,
    required this.runtimeText,
    required this.progress,
    required this.onTap,
    this.autofocus = false,
    this.onTvFocus,
  });

  final EmbyMediaItem episode;
  final int fallbackIndex;
  final EmbyService emby;
  final String runtimeText;
  final double? progress;
  final VoidCallback onTap;
  final bool autofocus;
  final ValueChanged<bool>? onTvFocus;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colors = context.appColors;
    final isTv = context.isTvUi;
    final thumbW = isTv ? 208.0 : (context.isDesktopUi ? 168.0 : 132.0);
    final epNum = episode.indexNumber ?? fallbackIndex;
    final title = episode.name.trim().isEmpty ? '第$epNum集' : episode.name.trim();
    final overview = episode.overview?.trim() ?? '';
    final url =
        emby.posterUrlForItem(episode, maxHeight: AppConfig.posterMaxHeight);
    final isPlayed = episode.userDataPlayed == true;

    final thumb = ClipRRect(
      borderRadius: AppRadius.smR,
      child: SizedBox(
        width: thumbW,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (url != null && url.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: url,
                  httpHeaders: emby.imageAuthHeaders,
                  fit: BoxFit.cover,
                  memCacheHeight: AppConfig.posterMaxHeight,
                  errorWidget: (_, __, ___) => ColoredBox(
                    color: cs.surfaceContainerHighest,
                    child: Icon(
                      Icons.movie_outlined,
                      color: cs.outline.withValues(alpha: 0.5),
                    ),
                  ),
                )
              else
                ColoredBox(
                  color: cs.surfaceContainerHighest,
                  child: Icon(
                    Icons.movie_outlined,
                    color: cs.outline.withValues(alpha: 0.5),
                  ),
                ),
              if (isPlayed)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: const Color(0xBD141418),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                        width: 0.6,
                      ),
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: colors.success,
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
                        ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: progress,
                          child: ColoredBox(color: colors.progressActive),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: AppRadius.smR,
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.32),
                        width: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final metaParts = <String>[
      '第 $epNum 集',
      if (runtimeText.isNotEmpty) runtimeText,
    ];

    final content = Container(
      padding: EdgeInsets.all(isTv ? 12 : 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow.withValues(alpha: isTv ? 0.72 : 0.78),
        borderRadius: AppRadius.mdR,
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.34),
          width: 0.8,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          thumb,
          SizedBox(width: isTv ? 18 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  metaParts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontSize: isTv ? 14 : 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
                const SizedBox(height: 3),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontSize: isTv ? 17 : 14.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                        height: 1.35,
                      ),
                ),
                if (overview.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    overview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: isTv ? 14 : 12.5,
                          height: 1.45,
                        ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    if (isTv) {
      return TvFocusRing(
        autofocus: autofocus,
        onActivate: onTap,
        onFocusChange: onTvFocus,
        borderRadius: TvHomeLayout.cardRadius,
        scaleFocused: false,
        child: content,
      );
    }

    return Material(
      color: Colors.transparent,
      borderRadius: AppRadius.mdR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.mdR,
        child: content,
      ),
    );
  }
}
