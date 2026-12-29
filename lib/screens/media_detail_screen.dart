import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../core/layout/platform_layout.dart';
import '../core/player/playback_prewarm.dart';
import '../core/player/playback_resume.dart';
import '../core/player/series_watch_anchor.dart';
import '../core/theme/ambient_tint.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../core/tv/tv_remote_actions.dart';
import '../models/emby/emby_media_item.dart';
import '../providers/emby_provider.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../utils/media_navigation.dart';
import '../utils/player_route.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_view.dart';
import '../widgets/home/home_layout.dart';
import '../widgets/home/recommendation_section.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/media_badges.dart';
import '../widgets/media_cast_section.dart';
import '../widgets/media_similar_section.dart';
import '../widgets/poster_skeleton.dart';
import '../widgets/remote/emby_remote_control_sheet.dart';
import '../widgets/skeleton.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_grid_poster_card.dart';
import '../widgets/tv/tv_home_layout.dart';
import '../widgets/tv/tv_keyboard_handler.dart';

/// 详情页简介默认折叠行数（支持展开阅读全文）。
const int kMediaDetailOverviewMaxLines = 4;

/// 简介正文最大宽度：宽屏下限制在约 45 字/行的人眼舒适阅读宽度。
const double kMediaDetailOverviewMaxWidth = 760;

/// 桌面宽屏详情页最大版心宽度（对齐首页/影视库呼吸感）。
const double kMediaDetailMaxWidth = 1320;

/// 详情页及下属区块统一水平边距（手机 16 / 桌面 36 / TV 48dp 安全区）。
double mediaDetailHorizontalPadding(BuildContext context) {
  if (context.isTvUi) return kTvSafeArea;
  if (context.isDesktopUi) return 36.0;
  return kMobileHorizontalPadding;
}

/// 详情页统一居中版心包裹器：桌面宽屏居中并限宽，手机与 TV 铺满安全区。
class MediaDetailSectionFrame extends StatelessWidget {
  const MediaDetailSectionFrame({
    super.key,
    required this.child,
    this.topPadding = 0,
    this.bottomPadding = 0,
  });

  final Widget child;
  final double topPadding;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final hPad = mediaDetailHorizontalPadding(context);
    final padded = Padding(
      padding: EdgeInsets.fromLTRB(hPad, topPadding, hPad, bottomPadding),
      child: child,
    );
    if (!context.isDesktopUi || context.isTvUi) return padded;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kMediaDetailMaxWidth),
        child: padded,
      ),
    );
  }
}

/// 对外为 [ConsumerWidget]；状态在 [_MediaDetailScreenBody]（与收窄为 `ConsumerWidget?` 的路由/封装兼容）。
class MediaDetailScreen extends ConsumerWidget {
  const MediaDetailScreen({super.key, required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _MediaDetailScreenBody(itemId: itemId);
  }
}

class _MediaDetailScreenBody extends ConsumerStatefulWidget {
  const _MediaDetailScreenBody({required this.itemId});

  final String itemId;

  @override
  ConsumerState<_MediaDetailScreenBody> createState() =>
      _MediaDetailScreenBodyState();
}

class _MediaDetailScreenBodyState
    extends ConsumerState<_MediaDetailScreenBody> {
  final _scrollController = ScrollController();

  /// Last item this screen asked [PlaybackPrewarm] to warm.
  String? _warmedItemId;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Starts the playback I/O while the user is still reading the detail page,
  /// so the player's first byte is not gated by PlaybackInfo + the strm 307
  /// chain. See `playback_prewarm.dart`.
  void _warmPlayback(EmbyService emby, EmbyMediaItem item) {
    if (_warmedItemId == item.id) return;
    _warmedItemId = item.id;
    PlaybackPrewarm.warm(
      emby: emby,
      itemId: item.id,
      startTimeTicks: playerStartTimeTicks(item),
      reason: 'detail',
      prefetchHead: true,
    );
  }

  void _scrollToHero() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final asyncItem = ref.watch(embyItemProvider(widget.itemId));
    final emby = ref.watch(embyServiceProvider);

    return asyncItem.when(
      data: (item) {
        if (item.type == 'Series') {
          return _SeriesDetailPage(key: ValueKey(item.id), series: item);
        }
        _warmPlayback(emby, item);
        return _buildNonSeriesScaffold(context, ref, emby, item);
      },
      loading: () => const Scaffold(body: LoadingIndicator()),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: ErrorView(
          error: e,
          onRetry: () => ref.invalidate(embyItemProvider(widget.itemId)),
        ),
      ),
    );
  }

  Widget _buildNonSeriesScaffold(
    BuildContext context,
    WidgetRef ref,
    EmbyService emby,
    EmbyMediaItem item,
  ) {
    final backdrop = emby.backdropUrlForItem(item);

    return _detailScrollBody(
      context,
      scrollController: context.isTvUi ? _scrollController : null,
      slivers: [
        _detailHeroSliver(
          context,
          emby,
          seriesItem: item,
          hero: item,
          focusedEpisode: null,
          heroIsSeries: false,
          itemIdForPlay: widget.itemId,
          primaryPlayLabel: '播放',
          onPrimaryPlay: () => playMediaFromCard(context, emby, item),
          onPlayFocusChange: context.isTvUi
              ? (focused) {
                  if (focused) _scrollToHero();
                }
              : null,
          overview: item.overview,
          backdropUrl: backdrop,
        ),
        if (item.type == 'BoxSet')
          _BoxSetItemsSliver(boxSetId: item.id, emby: emby),
        MediaCastSliver(people: item.people, emby: emby),
        MediaSimilarItemsSliver(itemId: widget.itemId, emby: emby),
      ],
    );
  }
}

/// 电视剧：季列表与分集订阅拆到子树，避免在 [when] 分支中间歇 [ref.watch] 导致卸载断言。
class _SeriesDetailPage extends ConsumerStatefulWidget {
  const _SeriesDetailPage({super.key, required this.series});

  final EmbyMediaItem series;

  @override
  ConsumerState<_SeriesDetailPage> createState() => _SeriesDetailPageState();
}

class _SeriesDetailPageState extends ConsumerState<_SeriesDetailPage> {
  @override
  Widget build(BuildContext context) {
    final seasonsAsync = ref.watch(embySeasonsProvider(widget.series.id));

    return seasonsAsync.when(
      loading: () => const Scaffold(body: LoadingIndicator()),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: ErrorView(
          error: e,
          onRetry: () => ref.invalidate(embySeasonsProvider(widget.series.id)),
        ),
      ),
      data: (seasons) {
        final sorted = [...seasons]
          ..sort((a, b) =>
              (a.indexNumber ?? 9999).compareTo(b.indexNumber ?? 9999));
        if (sorted.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: Text(widget.series.name)),
            body: const EmptyStateView(
              icon: Icons.layers_outlined,
              title: '暂无季信息',
              subtitle: '该剧集暂无可用分季数据',
            ),
          );
        }
        return _SeriesDetailLoaded(
          series: widget.series,
          sortedSeasons: sorted,
        );
      },
    );
  }
}

class _SeriesDetailLoaded extends ConsumerStatefulWidget {
  const _SeriesDetailLoaded({
    required this.series,
    required this.sortedSeasons,
  });

  final EmbyMediaItem series;
  final List<EmbyMediaItem> sortedSeasons;

  @override
  ConsumerState<_SeriesDetailLoaded> createState() =>
      _SeriesDetailLoadedState();
}

class _SeriesDetailLoadedState extends ConsumerState<_SeriesDetailLoaded> {
  String? _selectedSeasonId;
  bool _userSelectedSeasonManually = false;
  int _lastLocalAnchorUpdatedAtMs = 0;
  bool _episodeSortAscending = true;
  String? _focusedEpisodeId;
  String? _warmedEpisodeId;
  bool _seriesFirstRequested = false;
  EmbyMediaItem? _seriesFirstEpisode;
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToHero() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _onTvBack() {
    if (_focusedEpisodeId != null) {
      setState(() => _focusedEpisodeId = null);
      _scrollToHero();
      return;
    }
    if (context.canPop()) context.pop();
  }

  void _onSeasonChanged(String newSeasonId) {
    setState(() {
      _selectedSeasonId = newSeasonId;
      _userSelectedSeasonManually = true;
      _focusedEpisodeId = null;
    });
  }

  void _toggleEpisodeSort() {
    setState(() => _episodeSortAscending = !_episodeSortAscending);
  }

  String? _formatRuntime(int? runTimeTicks) {
    if (runTimeTicks == null || runTimeTicks <= 0) return null;
    const ticksPerMinute = 600000000;
    final totalMin = (runTimeTicks / ticksPerMinute).round();
    if (totalMin <= 0) return null;
    if (totalMin < 60) return '$totalMin 分钟';
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    if (m == 0) return '$h 小时';
    return '$h 小时 $m 分钟';
  }

  String _effectiveSeasonId(SeriesLocateTarget? target) {
    final sorted = widget.sortedSeasons;
    if (_userSelectedSeasonManually) {
      final sel = _selectedSeasonId;
      if (sel != null && sorted.any((s) => s.id == sel)) {
        return sel;
      }
    }
    if (target != null) {
      final byId = target.seasonId != null
          ? sorted.firstWhereOrNull((s) => s.id == target.seasonId)
          : null;
      if (byId != null) return byId.id;
      final byNumber = target.seasonNumber != null
          ? sorted.firstWhereOrNull((s) => s.indexNumber == target.seasonNumber)
          : null;
      if (byNumber != null) return byNumber.id;
    }
    final firstNumbered =
        sorted.firstWhereOrNull((s) => (s.indexNumber ?? 0) > 0);
    return (firstNumbered ?? sorted.first).id;
  }

  String _episodeContextLine(EmbyMediaItem ep, EmbyMediaItem series) {
    final parts = <String>[];
    final sn = series.name.trim();
    if (sn.isNotEmpty) parts.add(sn);
    final p = ep.parentIndexNumber;
    final n = ep.indexNumber;
    if (p != null && n != null) {
      parts.add('S$p · E$n');
    } else if (n != null) {
      parts.add('第 $n 集');
    }
    return parts.join(' · ');
  }

  String _seriesPrimaryPlayLabel(
    EmbyMediaItem? fe,
    SeriesLocateTarget? locateTarget,
  ) {
    if (fe != null) return context.isTvUi ? '播放本集' : '播放本集';
    if (locateTarget != null) {
      final epNum = locateTarget.episodeNumber;
      switch (locateTarget.kind) {
        case SeriesLocateKind.inProgress:
          return epNum != null ? '继续播放 · 第$epNum集' : '继续播放';
        case SeriesLocateKind.nextEpisode:
          return epNum != null ? '播放第$epNum集' : '播下一集';
        case SeriesLocateKind.lastWatched:
          return '播放第 1 集';
      }
    }
    return context.isTvUi ? '播放' : '播放第 1 集';
  }

  @override
  Widget build(BuildContext context) {
    final emby = ref.watch(embyServiceProvider);
    final item = widget.series;
    final sorted = widget.sortedSeasons;

    // Dual-source watch anchor: local instant memory + Emby DatePlayed/NextUp.
    final localAnchor = ref.watch(localSeriesWatchAnchorProvider(item.id));
    final remoteWatchAsync = ref.watch(embySeriesWatchStateProvider(item.id));
    final remoteWatch = remoteWatchAsync.whenOrNull(data: (v) => v);

    // If a new playback event updated the local anchor while this screen was
    // mounted (e.g. user played an episode in another season and returned),
    // follow the newly watched season instead of staying pinned to an old manual pick.
    if (localAnchor != null &&
        localAnchor.updatedAtMs > _lastLocalAnchorUpdatedAtMs) {
      if (_lastLocalAnchorUpdatedAtMs > 0) {
        _userSelectedSeasonManually = false;
        _selectedSeasonId = null;
      }
      _lastLocalAnchorUpdatedAtMs = localAnchor.updatedAtMs;
    }

    final initialLocateTarget = resolveSeriesLocateTarget(
      localAnchor: localAnchor,
      remote: remoteWatch,
    );
    final effectiveSeasonId = _effectiveSeasonId(initialLocateTarget);

    final episodesAsync = ref.watch(embyEpisodesProvider(effectiveSeasonId));
    final episodeList = episodesAsync.whenOrNull(data: (v) => v);

    final locateTarget = resolveSeriesLocateTarget(
      localAnchor: localAnchor,
      remote: remoteWatch,
      currentSeasonEpisodes: episodeList,
    );

    String? locateEpisodeId;
    String? locateBadgeLabel;
    if (locateTarget != null) {
      final inCurrentSeason = locateTarget.seasonId == effectiveSeasonId ||
          (episodeList?.any((e) => e.id == locateTarget.episodeId) ?? false);
      if (inCurrentSeason) {
        locateEpisodeId = locateTarget.episodeId;
        locateBadgeLabel = locateTarget.kind.badgeLabel;
      }
    }

    final EmbyMediaItem? focusedEpisode =
        _focusedEpisodeId != null && episodeList != null
            ? episodeList.firstWhereOrNull((e) => e.id == _focusedEpisodeId)
            : null;

    final fe = focusedEpisode;
    final hero = fe ?? item;

    // Warm whichever episode the user is most likely to start: the focused
    // episode, else the located resume/next episode.
    final locatedEpisodeItem = locateTarget?.episode ??
        (locateEpisodeId != null && episodeList != null
            ? episodeList.firstWhereOrNull((e) => e.id == locateEpisodeId)
            : null);
    final warmTarget = fe ?? locatedEpisodeItem;
    if (warmTarget != null && _warmedEpisodeId != warmTarget.id) {
      _warmedEpisodeId = warmTarget.id;
      PlaybackPrewarm.warm(
        emby: emby,
        itemId: warmTarget.id,
        startTimeTicks: playerStartTimeTicks(warmTarget),
        reason: 'series-detail',
        prefetchHead: true,
      );
    }

    if (_seriesFirstEpisode == null && !_seriesFirstRequested) {
      _seriesFirstRequested = true;
      unawaited(
        emby.getFirstPlayableEpisodeForSeries(item.id).then((ep) {
          if (ep == null || !mounted) return;
          _seriesFirstEpisode = ep;
          PlaybackPrewarm.warm(
            emby: emby,
            itemId: ep.id,
            startTimeTicks: playerStartTimeTicks(ep),
            reason: 'series-first',
          );
        }).catchError((Object _) {}),
      );
    }

    final backdrop = emby.backdropUrlForItem(hero, seriesParent: item);
    final playTarget = fe ??
        ((locateTarget?.kind == SeriesLocateKind.inProgress ||
                locateTarget?.kind == SeriesLocateKind.nextEpisode)
            ? locatedEpisodeItem
            : null);

    return _detailScrollBody(
      context,
      scrollController: context.isTvUi ? _scrollController : null,
      onBack: context.isTvUi ? _onTvBack : null,
      slivers: [
        _detailHeroSliver(
          context,
          emby,
          seriesItem: item,
          hero: hero,
          focusedEpisode: fe,
          heroIsSeries: true,
          itemIdForPlay: item.id,
          primaryPlayLabel: _seriesPrimaryPlayLabel(fe, locateTarget),
          onPrimaryPlay: () {
            if (playTarget != null) {
              playMediaFromCard(context, emby, playTarget);
            } else {
              playMediaFromCard(context, emby, item);
            }
          },
          onClearEpisodeFocus: fe != null && !context.isTvUi
              ? () => setState(() => _focusedEpisodeId = null)
              : null,
          onPlayFocusChange: context.isTvUi
              ? (focused) {
                  if (focused) _scrollToHero();
                }
              : null,
          episodeContextLine: fe != null ? _episodeContextLine(fe, item) : null,
          formatRuntime: fe != null ? _formatRuntime(fe.runTimeTicks) : null,
          overview: hero.overview,
          backdropUrl: backdrop,
        ),
        SliverToBoxAdapter(
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: MediaDetailSectionFrame(
              topPadding: context.isTvUi ? 16 : 8,
              bottomPadding: 8,
              child: _SeriesEpisodePanel(
                sortedSeasons: sorted,
                effectiveSeasonId: effectiveSeasonId,
                onSeasonChanged: _onSeasonChanged,
                episodeSortAscending: _episodeSortAscending,
                onToggleSort: _toggleEpisodeSort,
                episodesAsync: episodesAsync,
                emby: emby,
                focusedEpisodeId: _focusedEpisodeId,
                onEpisodeFocus: (id) => setState(() => _focusedEpisodeId = id),
                onPlayEpisode: (ep) => playMediaFromCard(context, emby, ep),
                locateEpisodeId: locateEpisodeId,
                locateBadgeLabel: locateBadgeLabel,
              ),
            ),
          ),
        ),
        MediaCastSliver(people: item.people, emby: emby),
        MediaSimilarItemsSliver(itemId: item.id, emby: emby),
      ],
    );
  }
}

/// 详情页主体：[CustomScrollView]；非 TV 端悬浮克制返回键，与剧照自然融色。
Widget _detailScrollBody(
  BuildContext context, {
  required List<Widget> slivers,
  ScrollController? scrollController,
  VoidCallback? onBack,
}) {
  final cs = Theme.of(context).colorScheme;
  final surface = cs.surface;
  final isDark = cs.brightness == Brightness.dark;
  final scroll = CustomScrollView(
    controller: scrollController,
    slivers: slivers,
  );

  if (context.isTvUi) {
    return TvRemoteActions(
      onBack: onBack ??
          () {
            if (context.canPop()) context.pop();
          },
      child: Scaffold(
        backgroundColor: surface,
        body: TvKeyboardHandler(
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: scroll,
          ),
        ),
      ),
    );
  }

  final statusBarHeight = MediaQuery.paddingOf(context).top;
  final screenW = MediaQuery.sizeOf(context).width;
  final backLeft = isAndroidMobileUi
      ? 12.0
      : ((screenW - kMediaDetailMaxWidth) / 2).clamp(0.0, double.infinity) +
          36.0;
  return Scaffold(
    backgroundColor: surface,
    body: Stack(
      children: [
        scroll,
        if (isAndroidMobileUi)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Container(
                height: statusBarHeight + 10,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      isDark
                          ? Colors.black.withValues(alpha: 0.52)
                          : surface.withValues(alpha: 0.78),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        // 左上角悬浮磨砂返回按钮（对齐 R1.5 悬浮磨砂控件语言，且与桌面版心左缘一线贯通）
        Positioned(
          top: statusBarHeight + (isAndroidMobileUi ? 8 : 16),
          left: backLeft,
          child: _DetailFloatingBackButton(onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else if (context.canPop()) {
              context.pop();
            }
          }),
        ),
      ],
    ),
  );
}

/// 悬浮磨砂圆角返回键：手机端保证 ≥48×48dp 触控热区，深/浅主题自动融色。
class _DetailFloatingBackButton extends StatelessWidget {
  const _DetailFloatingBackButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final fill = isDark
        ? Colors.black.withValues(alpha: 0.44)
        : cs.surface.withValues(alpha: 0.80);
    final rim = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : cs.outlineVariant.withValues(alpha: 0.65);
    final fg = isDark ? Colors.white : cs.onSurface;

    final button = ClipRRect(
      borderRadius: AppRadius.pillR,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Material(
          color: fill,
          shape: StadiumBorder(side: BorderSide(color: rim, width: 0.9)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            customBorder: const StadiumBorder(),
            child: SizedBox(
              width: isAndroidMobileUi ? 44 : 40,
              height: isAndroidMobileUi ? 44 : 40,
              child: Center(
                child: Icon(Icons.arrow_back_rounded, size: 21, color: fg),
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      label: '返回',
      child: isAndroidMobileUi
          ? SizedBox(
              width: 48,
              height: 48,
              child: Center(child: button),
            )
          : Tooltip(message: '返回', child: button),
    );
  }
}

/// 详情页 Hero 主标题：暗色主题优先展示 Emby 透明横版艺术字 Logo，浅色主题或无 Logo 时
/// 平滑回退至高对比 `Noto Sans SC` 主标题（避免白字透明 Logo 在米白画布消失）。
class _DetailHeroTitleOrLogo extends StatelessWidget {
  const _DetailHeroTitleOrLogo({
    required this.title,
    required this.logoUrl,
    required this.headers,
    required this.textStyle,
    this.maxHeight = 72,
    this.maxWidth = 420,
  });

  final String title;
  final String? logoUrl;
  final Map<String, String> headers;
  final TextStyle? textStyle;
  final double maxHeight;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = Text(
      title,
      style: textStyle,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final url = cs.brightness == Brightness.dark ? logoUrl?.trim() : null;
    if (url == null || url.isEmpty) return fallback;

    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      label: title,
      header: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxHeight,
          maxWidth: maxWidth,
        ),
        child: Image.network(
          url,
          headers: headers,
          fit: BoxFit.contain,
          alignment: Alignment.centerLeft,
          cacheWidth: (maxWidth * dpr).round(),
          cacheHeight: (maxHeight * dpr).round(),
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, wasSync) {
            if (wasSync) return child;
            return AnimatedSwitcher(
              duration: AppMotion.effectiveDuration(context, AppMotion.base),
              switchInCurve: AppMotion.decelerate,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              ),
              child: frame != null
                  ? KeyedSubtree(
                      key: const ValueKey('hero-logo'),
                      child: child,
                    )
                  : KeyedSubtree(
                      key: const ValueKey('hero-text'),
                      child: fallback,
                    ),
            );
          },
          errorBuilder: (_, __, ___) => fallback,
        ),
      ),
    );
  }
}

String _formatMovieRuntime(int? runTimeTicks) {
  if (runTimeTicks == null || runTimeTicks <= 0) return '';
  const ticksPerMinute = 600000000;
  final totalMin = (runTimeTicks / ticksPerMinute).round();
  if (totalMin <= 0) return '';
  if (totalMin < 60) return '$totalMin 分钟';
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  if (m == 0) return '$h 小时';
  return '$h 小时 $m 分钟';
}

/// 简洁点分隔元信息行（含评分星标、等宽数字与单色规格微标），告别多方块堆砌。
class _DetailMetaAndSpecsRow extends StatelessWidget {
  const _DetailMetaAndSpecsRow({
    required this.seriesItem,
    required this.hero,
    required this.heroIsSeries,
    this.formatRuntime,
    this.fontSize = 14.0,
  });

  final EmbyMediaItem seriesItem;
  final EmbyMediaItem hero;
  final bool heroIsSeries;
  final String? formatRuntime;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rating = hero.communityRating ?? seriesItem.communityRating;
    final hasRating = rating != null && rating > 0;
    final parts = <String>[
      if (seriesItem.productionYear != null) '${seriesItem.productionYear}',
      _typeLabel(seriesItem.type),
      if (!heroIsSeries &&
          seriesItem.runTimeTicks != null &&
          seriesItem.runTimeTicks! > 0)
        _formatMovieRuntime(seriesItem.runTimeTicks),
      if (heroIsSeries && formatRuntime != null && formatRuntime!.isNotEmpty)
        formatRuntime!,
      if ((seriesItem.productionLocations?.isNotEmpty ?? false) &&
          seriesItem.productionLocations!.first.trim().isNotEmpty)
        seriesItem.productionLocations!.first.trim(),
      if (seriesItem.genres != null && seriesItem.genres!.isNotEmpty)
        seriesItem.genres!.take(2).join(' / '),
    ];
    final badges = hero.mediaSpecBadges;

    if (!hasRating && parts.isEmpty && badges.isEmpty) {
      return const SizedBox.shrink();
    }

    final metaStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: cs.onSurfaceVariant,
          fontSize: fontSize,
          height: 1.4,
          fontFeatures: const [FontFeature.tabularFigures()],
        );

    final inlineSpans = <InlineSpan>[
      if (hasRating) ...[
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 3, bottom: 1),
            child: Icon(
              Icons.star_rounded,
              size: fontSize + 2.5,
              color: context.appColors.ratingStar,
            ),
          ),
        ),
        TextSpan(
          text: rating.toStringAsFixed(1),
          style: metaStyle?.copyWith(
            color: cs.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (parts.isNotEmpty) TextSpan(text: ' · ', style: metaStyle),
      ],
      if (parts.isNotEmpty)
        TextSpan(
          text: parts.join(' · '),
          style: metaStyle,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (inlineSpans.isNotEmpty)
              Text.rich(TextSpan(children: inlineSpans)),
            if (badges.isNotEmpty) MediaBadges(badges: badges, compact: true),
          ],
        ),
      ],
    );
  }
}

/// 纯净 2:3 详情页主海报（零角标遮挡艺术画面，仅配极细 1px 主题 rim）。
class _DetailCleanPoster extends StatelessWidget {
  const _DetailCleanPoster({
    required this.width,
    required this.height,
    required this.imageUrl,
    required this.httpHeaders,
    required this.heroTag,
    required this.fallbackIconSize,
  });

  final double width;
  final double height;
  final String? imageUrl;
  final Map<String, String>? httpHeaders;
  final String heroTag;
  final double fallbackIconSize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;

    final image = ClipRRect(
      borderRadius: AppRadius.mdR,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageUrl != null && imageUrl!.isNotEmpty)
              CachedNetworkImage(
                imageUrl: imageUrl!,
                httpHeaders: httpHeaders,
                fit: BoxFit.cover,
                memCacheHeight: AppConfig.posterMaxHeight,
                fadeInDuration: AppMotion.base,
                fadeInCurve: AppMotion.decelerate,
                placeholder: (_, __) => const PosterImageSkeleton(),
                errorWidget: (_, __, ___) => ColoredBox(
                  color: cs.surfaceContainerHighest,
                  child: Icon(
                    Icons.movie_outlined,
                    size: fallbackIconSize,
                    color: cs.outline.withValues(alpha: 0.5),
                  ),
                ),
              )
            else
              ColoredBox(
                color: cs.surfaceContainerHighest,
                child: Center(
                  child: Icon(
                    Icons.movie_outlined,
                    size: fallbackIconSize,
                    color: cs.outline,
                  ),
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.mdR,
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.14)
                          : cs.outlineVariant.withValues(alpha: 0.72),
                      width: 1,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Hero(
      tag: heroTag,
      flightShuttleBuilder: (_, __, ___, ____, toHero) => toHero.widget,
      child: image,
    );
  }
}

/// 可展开/收起的舒适行长简介正文（TV 端不加冗余展开钮，保持 10ft 清晰 4 行）。
class _DetailOverviewBlock extends StatefulWidget {
  const _DetailOverviewBlock({
    required this.text,
    this.fontSize = 15.0,
    this.collapsedLines = kMediaDetailOverviewMaxLines,
    this.expandable = true,
  });

  final String text;
  final double fontSize;
  final int collapsedLines;
  final bool expandable;

  @override
  State<_DetailOverviewBlock> createState() => _DetailOverviewBlockState();
}

class _DetailOverviewBlockState extends State<_DetailOverviewBlock> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant _DetailOverviewBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodyLarge!.copyWith(
          color: cs.onSurface.withValues(alpha: 0.88),
          height: 1.66,
          fontSize: widget.fontSize,
        );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kMediaDetailOverviewMaxWidth),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: style),
            maxLines: widget.collapsedLines,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final didOverflow = painter.didExceedMaxLines;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.text,
                style: style,
                maxLines: _expanded ? null : widget.collapsedLines,
                overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
              if (widget.expandable && (didOverflow || _expanded)) ...[
                const SizedBox(height: 4),
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  borderRadius: AppRadius.xsR,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 4,
                      horizontal: 2,
                    ),
                    child: Text(
                      _expanded ? '收起' : '展开全部',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

Widget _detailHeroSliver(
  BuildContext context,
  EmbyService emby, {
  required EmbyMediaItem seriesItem,
  required EmbyMediaItem hero,
  required EmbyMediaItem? focusedEpisode,
  required bool heroIsSeries,
  required String itemIdForPlay,
  required String primaryPlayLabel,
  required VoidCallback onPrimaryPlay,
  VoidCallback? onClearEpisodeFocus,
  ValueChanged<bool>? onPlayFocusChange,
  String? episodeContextLine,
  String? formatRuntime,
  String? overview,
  String? backdropUrl,
}) {
  if (isAndroidMobileUi && !context.isTvUi) {
    return _detailHeroSliverMobile(
      context: context,
      emby: emby,
      seriesItem: seriesItem,
      hero: hero,
      focusedEpisode: focusedEpisode,
      heroIsSeries: heroIsSeries,
      itemIdForPlay: itemIdForPlay,
      primaryPlayLabel: primaryPlayLabel,
      onPrimaryPlay: onPrimaryPlay,
      onClearEpisodeFocus: onClearEpisodeFocus,
      episodeContextLine: episodeContextLine,
      formatRuntime: formatRuntime,
      overview: overview,
      backdropUrl: backdropUrl,
    );
  }

  return _detailHeroSliverWide(
    context: context,
    emby: emby,
    seriesItem: seriesItem,
    hero: hero,
    focusedEpisode: focusedEpisode,
    heroIsSeries: heroIsSeries,
    itemIdForPlay: itemIdForPlay,
    primaryPlayLabel: primaryPlayLabel,
    onPrimaryPlay: onPrimaryPlay,
    onClearEpisodeFocus: onClearEpisodeFocus,
    onPlayFocusChange: onPlayFocusChange,
    episodeContextLine: episodeContextLine,
    formatRuntime: formatRuntime,
    overview: overview,
    backdropUrl: backdropUrl,
  );
}

/// 桌面 & Android TV 全出血无边框影院 Hero（自适应高度，1.3× 字号与窄窗零溢出）。
Widget _detailHeroSliverWide({
  required BuildContext context,
  required EmbyService emby,
  required EmbyMediaItem seriesItem,
  required EmbyMediaItem hero,
  required EmbyMediaItem? focusedEpisode,
  required bool heroIsSeries,
  required String itemIdForPlay,
  required String primaryPlayLabel,
  required VoidCallback onPrimaryPlay,
  VoidCallback? onClearEpisodeFocus,
  ValueChanged<bool>? onPlayFocusChange,
  String? episodeContextLine,
  String? formatRuntime,
  String? overview,
  String? backdropUrl,
}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final isDark = cs.brightness == Brightness.dark;
  final isTv = context.isTvUi;
  final screen = MediaQuery.sizeOf(context);
  final isNarrowDesktop = !isTv && screen.width < 1100;

  final poster = emby.posterUrlForItem(hero, maxHeight: 540);
  final fe = focusedEpisode;
  final overviewText = overview?.trim() ?? '';
  final hasOverview = overviewText.isNotEmpty;

  final posterW = isTv ? 204.0 : (isNarrowDesktop ? 168.0 : 204.0);
  final posterH = posterW * 1.5;
  final minBandH = isTv
      ? (screen.height * 0.48).clamp(430.0, 520.0)
      : (screen.height * 0.45).clamp(360.0, 480.0);
  final topSpacer = isTv ? 42.0 : (MediaQuery.paddingOf(context).top + 72.0);
  final showPlayButton = heroIsSeries ||
      seriesItem.type == 'Movie' ||
      seriesItem.type == 'Episode' ||
      seriesItem.type == 'Video';

  final content = MediaDetailSectionFrame(
    topPadding: topSpacer,
    bottomPadding: isTv ? 28 : 30,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _DetailCleanPoster(
          width: posterW,
          height: posterH,
          imageUrl: poster,
          httpHeaders: emby.imageAuthHeaders,
          heroTag: 'poster-$itemIdForPlay',
          fallbackIconSize: posterW * 0.34,
        ),
        SizedBox(width: isTv ? 32 : 28),
        Expanded(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: posterH),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (episodeContextLine != null &&
                    episodeContextLine.isNotEmpty) ...[
                  Text(
                    episodeContextLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: cs.primary,
                      fontSize: isTv ? 15 : 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                _DetailHeroTitleOrLogo(
                  title: hero.name,
                  logoUrl: fe == null
                      ? emby.logoUrlForItem(
                          seriesItem,
                          maxHeight: 148,
                          maxWidth: 560,
                        )
                      : null,
                  headers: emby.imageAuthHeaders,
                  maxHeight: isTv ? 68 : 76,
                  maxWidth: isTv ? 420 : 460,
                  textStyle: theme.textTheme.displaySmall?.copyWith(
                    color: cs.onSurface,
                    fontSize: isTv ? 38 : 32,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 10),
                _DetailMetaAndSpecsRow(
                  seriesItem: seriesItem,
                  hero: hero,
                  heroIsSeries: heroIsSeries,
                  formatRuntime: formatRuntime,
                  fontSize: isTv ? 16 : 14,
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (showPlayButton)
                      _ModernPlayButton(
                        autofocus: isTv,
                        traversalOrder: isTv ? 1 : null,
                        onPressed: onPrimaryPlay,
                        label: primaryPlayLabel,
                        onFocusChange: onPlayFocusChange,
                      ),
                    if (heroIsSeries &&
                        fe != null &&
                        !isTv &&
                        onClearEpisodeFocus != null)
                      OutlinedButton.icon(
                        onPressed: onClearEpisodeFocus,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: cs.onSurface,
                          side: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: 0.55),
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        icon: const Icon(Icons.arrow_back_rounded, size: 16),
                        label: const Text('返回整部剧'),
                      ),
                    _DetailUserActionButtons(
                      item: fe ?? seriesItem,
                      emby: emby,
                      seriesIdForRefresh: seriesItem.id,
                    ),
                  ],
                ),
                if (hasOverview) ...[
                  SizedBox(height: isTv ? 18 : 16),
                  _DetailOverviewBlock(
                    text: overviewText,
                    fontSize: isTv ? 17 : 14.5,
                    collapsedLines: isTv ? 4 : kMediaDetailOverviewMaxLines,
                    expandable: !isTv,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );

  final hasBackdrop = backdropUrl != null && backdropUrl.isNotEmpty;
  final backdropCacheW = (screen.width * MediaQuery.devicePixelRatioOf(context))
      .round()
      .clamp(720, 1920);

  return SliverToBoxAdapter(
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: minBandH),
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: cs.surface,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasBackdrop)
                    CachedNetworkImage(
                      imageUrl: backdropUrl,
                      httpHeaders: emby.imageAuthHeaders,
                      memCacheWidth: backdropCacheW,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0.2, -0.25),
                      errorWidget: (_, __, ___) =>
                          ColoredBox(color: cs.surfaceContainerLow),
                    ),
                  if (hasBackdrop)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.24, 0.58, 0.84, 1.0],
                          colors: [
                            isDark
                                ? Colors.black.withValues(alpha: 0.36)
                                : cs.surface.withValues(alpha: 0.42),
                            Colors.transparent,
                            cs.surface.withValues(alpha: isDark ? 0.34 : 0.46),
                            cs.surface.withValues(alpha: isDark ? 0.84 : 0.88),
                            cs.surface,
                          ],
                        ),
                      ),
                    ),
                  if (hasBackdrop)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          stops: const [0.0, 0.34, 0.58, 0.84, 1.0],
                          colors: [
                            cs.surface.withValues(alpha: isDark ? 0.88 : 0.90),
                            cs.surface.withValues(alpha: isDark ? 0.62 : 0.70),
                            cs.surface.withValues(alpha: isDark ? 0.22 : 0.32),
                            cs.surface.withValues(alpha: 0.04),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  DetailAmbientTintLayer(
                    imageUrl: poster ?? backdropUrl,
                    headers: emby.imageAuthHeaders,
                  ),
                ],
              ),
            ),
          ),
          content,
        ],
      ),
    ),
  );
}

/// 移动端通栏剧照融合 Hero：剧照穿透状态栏、下沿衔接纯净 2:3 海报、
/// 独立单手操作行（≥48dp 触控热区），1.3× 大字号下零拥挤溢出。
Widget _detailHeroSliverMobile({
  required BuildContext context,
  required EmbyService emby,
  required EmbyMediaItem seriesItem,
  required EmbyMediaItem hero,
  required EmbyMediaItem? focusedEpisode,
  required bool heroIsSeries,
  required String itemIdForPlay,
  required String primaryPlayLabel,
  required VoidCallback onPrimaryPlay,
  VoidCallback? onClearEpisodeFocus,
  String? episodeContextLine,
  String? formatRuntime,
  String? overview,
  String? backdropUrl,
}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final isDark = cs.brightness == Brightness.dark;
  final screen = MediaQuery.sizeOf(context);
  final topInset = MediaQuery.paddingOf(context).top;

  final hasBackdrop = backdropUrl != null && backdropUrl.isNotEmpty;
  final backdropH =
      hasBackdrop ? (screen.height * 0.34).clamp(220.0, 300.0) + topInset : topInset + 64.0;
  final poster = emby.posterUrlForItem(hero, maxHeight: 480);
  final fe = focusedEpisode;
  final overviewText = overview?.trim() ?? '';
  final hasOverview = overviewText.isNotEmpty;
  const posterW = 92.0;
  const posterH = 138.0;
  const hPad = kMobileHorizontalPadding;
  final overlap = hasBackdrop ? 50.0 : 0.0;

  final showPlayButton = heroIsSeries ||
      seriesItem.type == 'Movie' ||
      seriesItem.type == 'Episode' ||
      seriesItem.type == 'Video';

  final mobileBackdropCacheW =
      (screen.width * MediaQuery.devicePixelRatioOf(context))
          .round()
          .clamp(720, 1920);

  return SliverToBoxAdapter(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              height: backdropH,
              width: double.infinity,
              child: ColoredBox(
                color: cs.surface,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasBackdrop)
                      CachedNetworkImage(
                        imageUrl: backdropUrl,
                        httpHeaders: emby.imageAuthHeaders,
                        memCacheWidth: mobileBackdropCacheW,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -0.25),
                        errorWidget: (_, __, ___) =>
                            ColoredBox(color: cs.surfaceContainerLow),
                      ),
                    if (hasBackdrop)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.35, 0.72, 1.0],
                            colors: [
                              isDark
                                  ? Colors.black.withValues(alpha: 0.45)
                                  : cs.surface.withValues(alpha: 0.40),
                              Colors.transparent,
                              cs.surface.withValues(alpha: isDark ? 0.65 : 0.74),
                              cs.surface,
                            ],
                          ),
                        ),
                      ),
                    DetailAmbientTintLayer(
                      imageUrl: poster ?? backdropUrl,
                      headers: emby.imageAuthHeaders,
                    ),
                  ],
                ),
              ),
            ),
            // 剧照下沿自然重叠海报与主标题区
            Padding(
              padding: EdgeInsets.fromLTRB(
                hPad,
                (backdropH - overlap).clamp(topInset + 56.0, double.infinity),
                hPad,
                0,
              ),
              child: Row(
                crossAxisAlignment: hasBackdrop
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.center,
                children: [
                  _DetailCleanPoster(
                    width: posterW,
                    height: posterH,
                    imageUrl: poster,
                    httpHeaders: emby.imageAuthHeaders,
                    heroTag: 'poster-$itemIdForPlay',
                    fallbackIconSize: 34,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (episodeContextLine != null &&
                              episodeContextLine.isNotEmpty) ...[
                            Text(
                              episodeContextLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                          ],
                          _DetailHeroTitleOrLogo(
                            title: hero.name,
                            logoUrl: fe == null
                                ? emby.logoUrlForItem(
                                    seriesItem,
                                    maxHeight: 108,
                                    maxWidth: 420,
                                  )
                                : null,
                            headers: emby.imageAuthHeaders,
                            maxHeight: 50,
                            maxWidth: 240,
                            textStyle: theme.textTheme.titleLarge?.copyWith(
                              color: cs.onSurface,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              height: 1.22,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _DetailMetaAndSpecsRow(
                            seriesItem: seriesItem,
                            hero: hero,
                            heroIsSeries: heroIsSeries,
                            formatRuntime: formatRuntime,
                            fontSize: 13,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(hPad, 16, hPad, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (showPlayButton)
                    Expanded(
                      child: _ModernPlayButton(
                        onPressed: onPrimaryPlay,
                        label: primaryPlayLabel,
                        expanded: true,
                      ),
                    ),
                  if (showPlayButton) const SizedBox(width: 10),
                  _DetailUserActionButtons(
                    item: fe ?? seriesItem,
                    emby: emby,
                    seriesIdForRefresh: seriesItem.id,
                    compact: true,
                  ),
                ],
              ),
              if (heroIsSeries && fe != null && onClearEpisodeFocus != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: onClearEpisodeFocus,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('返回整部剧'),
                  ),
                ),
              ],
              if (hasOverview) ...[
                const SizedBox(height: 16),
                _DetailOverviewBlock(
                  text: overviewText,
                  fontSize: 14.5,
                  collapsedLines: kMediaDetailOverviewMaxLines,
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// 商业级主播放胶囊按钮：遵循主题 `playAction` / `onPlayAction`，TV 端使用 10ft 焦点按钮。
class _ModernPlayButton extends StatelessWidget {
  const _ModernPlayButton({
    required this.onPressed,
    required this.label,
    this.autofocus = false,
    this.traversalOrder,
    this.onFocusChange,
    this.expanded = false,
  });

  final VoidCallback onPressed;
  final String label;
  final bool autofocus;
  final double? traversalOrder;
  final ValueChanged<bool>? onFocusChange;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    if (context.isTvUi) {
      final colors = context.appColors;
      Widget btn = TvFocusRing(
        autofocus: autofocus,
        onActivate: onPressed,
        onFocusChange: onFocusChange,
        borderRadius: AppRadius.pill,
        child: Material(
          color: colors.playAction,
          borderRadius: AppRadius.pillR,
          child: SizedBox(
            height: 46,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 22,
                    color: colors.onPlayAction,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: colors.onPlayAction,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (traversalOrder != null) {
        btn = FocusTraversalOrder(
          order: NumericFocusOrder(traversalOrder!),
          child: btn,
        );
      }
      return btn;
    }

    final colors = context.appColors;
    return FilledButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.play_arrow_rounded, size: 22),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.2),
      ),
      style: FilledButton.styleFrom(
        foregroundColor: colors.onPlayAction,
        backgroundColor: colors.playAction,
        shape: const StadiumBorder(),
        padding: EdgeInsets.symmetric(
          horizontal: expanded ? 18 : 22,
          vertical: isAndroidMobileUi ? 12 : 11,
        ),
        elevation: 0,
        minimumSize: isAndroidMobileUi ? const Size(48, 48) : const Size(0, 42),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

/// 类型中文标签。
String _typeLabel(String type) {
  switch (type) {
    case 'Movie':
    case 'Video':
      return '电影';
    case 'Series':
      return '剧集';
    case 'Episode':
      return '分集';
    case 'Season':
      return '季';
    case 'BoxSet':
      return '合集';
    default:
      return '媒体';
  }
}

// ══════════════════════════════════════════ 分集面板 ══════════════════════════════════════════

double _episodeCardWidth(BuildContext context) {
  if (context.isTvUi) return 268.0;
  if (context.isDesktopUi) return 188.0;
  return 156.0;
}

double _episodeTitleFontSize(BuildContext context) {
  if (context.isTvUi) return 15.5;
  if (context.isDesktopUi) return 13.5;
  return 13.0;
}

double _episodeCardHeight(BuildContext context, double cardWidth) {
  final scaler = MediaQuery.textScalerOf(context);
  final titleFont = _episodeTitleFontSize(context);
  final posterH = cardWidth / (16 / 9);
  final titleH = scaler.scale(titleFont) * 1.42 * 2 + 4.0;
  final focusPad = context.isTvUi ? TvHomeLayout.focusBorderWidth * 2 + 4 : 0.0;
  return posterH + 8.0 + titleH + focusPad + 4.0;
}

class _SeriesEpisodePanel extends ConsumerStatefulWidget {
  const _SeriesEpisodePanel({
    required this.sortedSeasons,
    required this.effectiveSeasonId,
    required this.onSeasonChanged,
    required this.episodeSortAscending,
    required this.onToggleSort,
    required this.episodesAsync,
    required this.emby,
    required this.focusedEpisodeId,
    required this.onEpisodeFocus,
    required this.onPlayEpisode,
    this.locateEpisodeId,
    this.locateBadgeLabel,
  });

  final List<EmbyMediaItem> sortedSeasons;
  final String effectiveSeasonId;
  final ValueChanged<String> onSeasonChanged;
  final bool episodeSortAscending;
  final VoidCallback onToggleSort;
  final AsyncValue<List<EmbyMediaItem>> episodesAsync;
  final EmbyService emby;
  final String? focusedEpisodeId;
  final ValueChanged<String> onEpisodeFocus;
  final void Function(EmbyMediaItem episode) onPlayEpisode;
  final String? locateEpisodeId;
  final String? locateBadgeLabel;

  @override
  ConsumerState<_SeriesEpisodePanel> createState() =>
      _SeriesEpisodePanelState();
}

class _SeriesEpisodePanelState extends ConsumerState<_SeriesEpisodePanel> {
  bool _panelExpanded = false;
  int? _quickRangeStart;

  @override
  void didUpdateWidget(covariant _SeriesEpisodePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effectiveSeasonId != widget.effectiveSeasonId) {
      _quickRangeStart = null;
    }
  }

  String _seasonLabel(EmbyMediaItem s, int displayIndex) {
    final n = s.name.trim();
    if (n.isNotEmpty) return n;
    return '第 ${s.indexNumber ?? displayIndex + 1} 季';
  }

  String _episodeTitle(EmbyMediaItem ep, int index) {
    final n = ep.indexNumber ?? index + 1;
    final t = ep.name.trim();
    if (t.isEmpty) return '第$n集';
    if (RegExp(r'^第\s*\d+\s*集').hasMatch(t)) return t;
    return '第$n集 $t';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;
    final episodeCount = widget.episodesAsync.asData?.value.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 融合单行顶栏：标题 + 季切换（或单季计数）+ 轻量化排序/展开控制
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '分集',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontSize: isTv ? 22 : 18,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  if (widget.sortedSeasons.length > 1)
                    _CompactSeasonMenu(
                      sortedSeasons: widget.sortedSeasons,
                      effectiveSeasonId: widget.effectiveSeasonId,
                      seasonLabel: _seasonLabel,
                      onChanged: widget.onSeasonChanged,
                    )
                  else
                    Text(
                      episodeCount != null
                          ? '${_seasonLabel(widget.sortedSeasons.first, 0)} · $episodeCount 集'
                          : _seasonLabel(widget.sortedSeasons.first, 0),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: isTv ? 15 : 13.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _EpisodePanelButton(
              icon: Icons.swap_vert_rounded,
              label: widget.episodeSortAscending ? '正序' : '倒序',
              onPressed: widget.onToggleSort,
            ),
            const SizedBox(width: 4),
            _EpisodePanelButton(
              icon: _panelExpanded
                  ? Icons.unfold_less_rounded
                  : Icons.grid_view_rounded,
              label: _panelExpanded ? '收起' : '选集',
              onPressed: () => setState(() => _panelExpanded = !_panelExpanded),
            ),
          ],
        ),
        const SizedBox(height: 12),
        widget.episodesAsync.when(
          data: (raw) {
            final list = [...raw]
              ..sort((a, b) {
                final cmp = (a.indexNumber ?? 1 << 20)
                    .compareTo(b.indexNumber ?? 1 << 20);
                return widget.episodeSortAscending ? cmp : -cmp;
              });
            if (list.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: EmptyStateView(
                  compact: true,
                  icon: Icons.video_library_outlined,
                  title: '本季暂无分集',
                  subtitle: '可切换其他分季查看',
                  iconColor: cs.onSurfaceVariant,
                  titleStyle: TextStyle(color: cs.onSurfaceVariant),
                  subtitleStyle: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                  ),
                ),
              );
            }

            final maxEpNum = list
                .map((e) => e.indexNumber ?? 0)
                .reduce((a, b) => a > b ? a : b);
            final rangeStart = _quickRangeStart;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 仅当总集数超过 50（存在多个区间）时展示快捷分段，避免短剧多出无意义的「1-12」胶囊
                if (!_panelExpanded && maxEpNum > 50) ...[
                  _EpisodeRangeSelector(
                    maxEpisodeNumber: maxEpNum,
                    selectedStart: rangeStart,
                    onSelect: (start) {
                      setState(() {
                        _quickRangeStart =
                            _quickRangeStart == start ? null : start;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (_panelExpanded)
                  _EpisodeCardGrid(
                    key: ValueKey('grid-${widget.effectiveSeasonId}'),
                    episodes: list,
                    emby: widget.emby,
                    focusedEpisodeId: widget.focusedEpisodeId,
                    locateEpisodeId: widget.locateEpisodeId,
                    locateBadgeLabel: widget.locateBadgeLabel,
                    onEpisodeFocus: widget.onEpisodeFocus,
                    onPlayEpisode: widget.onPlayEpisode,
                    titleFor: _episodeTitle,
                  )
                else
                  _EpisodeCardRow(
                    key: ValueKey('row-${widget.effectiveSeasonId}'),
                    episodes: list,
                    emby: widget.emby,
                    focusedEpisodeId: widget.focusedEpisodeId,
                    locateEpisodeId: widget.locateEpisodeId,
                    locateBadgeLabel: widget.locateBadgeLabel,
                    episodeSortAscending: widget.episodeSortAscending,
                    scrollToEpisodeNumber: rangeStart,
                    onEpisodeFocus: widget.onEpisodeFocus,
                    onPlayEpisode: widget.onPlayEpisode,
                    titleFor: _episodeTitle,
                  ),
              ],
            );
          },
          loading: () {
            final cardW = _episodeCardWidth(context);
            final cardH = _episodeCardHeight(context, cardW);
            return SizedBox(
              height: cardH,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: 6,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, __) => SizedBox(
                  width: cardW,
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: Skeleton(borderRadius: AppRadius.smR),
                      ),
                      SizedBox(height: 8),
                      Skeleton(height: 13, borderRadius: AppRadius.xsR),
                      SizedBox(height: 5),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: 0.65,
                        child: Skeleton(height: 12, borderRadius: AppRadius.xsR),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
          error: (e, _) => ErrorView(
            error: e,
            compact: true,
            onRetry: () =>
                ref.invalidate(embyEpisodesProvider(widget.effectiveSeasonId)),
          ),
        ),
      ],
    );
  }
}

/// Quick episode range selector: e.g., 1-50, 51-100, 101-150...
class _EpisodeRangeSelector extends StatelessWidget {
  const _EpisodeRangeSelector({
    required this.maxEpisodeNumber,
    required this.selectedStart,
    required this.onSelect,
  });

  final int maxEpisodeNumber;
  final int? selectedStart;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    if (maxEpisodeNumber <= 50) return const SizedBox.shrink();

    final ranges = <({String label, int start})>[];
    for (var start = 1; start <= maxEpisodeNumber; start += 50) {
      final end = (start + 49).clamp(1, maxEpisodeNumber);
      ranges.add((label: '$start-$end', start: start));
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final r in ranges)
          _RangeChip(
            label: r.label,
            selected: selectedStart == r.start,
            onTap: () => onSelect(r.start),
          ),
      ],
    );
  }
}

class _EpisodePanelButton extends StatelessWidget {
  const _EpisodePanelButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (context.isTvUi) {
      return TvFocusActionButton(
        label: label,
        icon: icon,
        filled: false,
        compact: true,
        onActivate: onPressed,
      );
    }
    final cs = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label, style: Theme.of(context).textTheme.labelLarge),
      style: TextButton.styleFrom(
        foregroundColor: cs.onSurfaceVariant,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        visualDensity: VisualDensity.compact,
        shape: const StadiumBorder(),
      ),
    );
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;

    final child = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isTv ? 14 : 12,
        vertical: isTv ? 7 : 5,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: isTv ? 14 : 12.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? cs.onPrimary : cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    if (isTv) {
      return TvFocusRing(
        onActivate: onTap,
        borderRadius: AppRadius.pill,
        scaleFocused: false,
        child: Material(
          color: selected
              ? cs.primary
              : cs.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: AppRadius.pillR,
          child: child,
        ),
      );
    }

    return Material(
      color: selected
          ? cs.primary
          : cs.surfaceContainerHighest.withValues(alpha: 0.42),
      borderRadius: AppRadius.pillR,
      child: InkWell(
        borderRadius: AppRadius.pillR,
        onTap: onTap,
        hoverColor: cs.onSurface.withValues(alpha: 0.06),
        child: child,
      ),
    );
  }
}

/// Horizontal scrollable episode card list with 16:9 stills, bottom progress bar,
/// and dynamic font-scale-safe card height.
class _EpisodeCardRow extends StatefulWidget {
  const _EpisodeCardRow({
    super.key,
    required this.episodes,
    required this.emby,
    required this.focusedEpisodeId,
    required this.locateEpisodeId,
    this.locateBadgeLabel,
    this.episodeSortAscending = true,
    this.scrollToEpisodeNumber,
    required this.onEpisodeFocus,
    required this.onPlayEpisode,
    required this.titleFor,
  });

  final List<EmbyMediaItem> episodes;
  final EmbyService emby;
  final String? focusedEpisodeId;
  final String? locateEpisodeId;
  final String? locateBadgeLabel;
  final bool episodeSortAscending;
  final int? scrollToEpisodeNumber;
  final ValueChanged<String> onEpisodeFocus;
  final void Function(EmbyMediaItem episode) onPlayEpisode;
  final String Function(EmbyMediaItem ep, int index) titleFor;

  @override
  State<_EpisodeCardRow> createState() => _EpisodeCardRowState();
}

class _EpisodeCardRowState extends State<_EpisodeCardRow> {
  late ScrollController _scroll;
  final ValueNotifier<bool> _canScrollLeftNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _canScrollRightNotifier = ValueNotifier(false);

  static const _separatorW = 12.0;

  double _currentItemExtent = 200.0;
  String? _alignedAutoKey;
  bool _pendingAutoAlign = true;
  bool _pendingAnimate = false;

  String get _currentAutoKey =>
      '${widget.locateEpisodeId ?? ''}|${widget.episodes.length}|'
      '${widget.episodes.firstOrNull?.id ?? ''}|'
      '${widget.episodes.lastOrNull?.id ?? ''}|'
      '${widget.episodeSortAscending}';

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryScrollToTarget();
      _updateScrollNotifiers();
    });
  }

  void _onScroll() {
    _updateScrollNotifiers();
  }

  void _updateScrollNotifiers() {
    if (!mounted) return;
    final ready = _scroll.hasClients && _scroll.position.hasContentDimensions;
    _canScrollLeftNotifier.value = ready && _scroll.offset > 1;
    _canScrollRightNotifier.value =
        ready && _scroll.offset < _scroll.position.maxScrollExtent - 1;
  }

  void _scheduleUpdateScrollNotifiers() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateScrollNotifiers();
    });
  }

  void _nudge(int direction) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final step = _currentItemExtent * 3;
    final target = (_scroll.offset + direction * step).clamp(0.0, max);
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didUpdateWidget(_EpisodeCardRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final rangeChanged =
        oldWidget.scrollToEpisodeNumber != widget.scrollToEpisodeNumber;
    final autoKeyChanged = _currentAutoKey != _alignedAutoKey;
    if (rangeChanged || autoKeyChanged) {
      _pendingAutoAlign = true;
      _pendingAnimate = rangeChanged || _alignedAutoKey != null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tryScrollToTarget();
      });
    }
    if (rangeChanged ||
        autoKeyChanged ||
        !identical(oldWidget.episodes, widget.episodes)) {
      _scheduleUpdateScrollNotifiers();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _canScrollLeftNotifier.dispose();
    _canScrollRightNotifier.dispose();
    super.dispose();
  }

  void _applyOffset(double targetOffset, {required bool animate}) {
    if ((_scroll.offset - targetOffset).abs() <= 1.0) return;
    if (animate) {
      _scroll.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(targetOffset);
    }
  }

  void _tryScrollToTarget() {
    if (!mounted || !_pendingAutoAlign) return;
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;

    final maxExtent = _scroll.position.maxScrollExtent;
    final itemExtent = _currentItemExtent;

    final targetEpNum = widget.scrollToEpisodeNumber;
    if (targetEpNum != null) {
      final idx = widget.episodeSortAscending
          ? widget.episodes
              .indexWhere((e) => (e.indexNumber ?? 0) >= targetEpNum)
          : widget.episodes.indexWhere((e) {
              final n = e.indexNumber ?? 0;
              return n >= targetEpNum && n <= targetEpNum + 49;
            });
      if (idx >= 0) {
        final targetOffset = (idx * itemExtent).clamp(0.0, maxExtent);
        _pendingAutoAlign = false;
        _applyOffset(targetOffset, animate: _pendingAnimate);
        _updateScrollNotifiers();
        return;
      }
    }

    final locateId = widget.locateEpisodeId;
    if (locateId == null) {
      _pendingAutoAlign = false;
      return;
    }
    final idx = widget.episodes.indexWhere((e) => e.id == locateId);
    if (idx < 0) return;

    final rawOffset = idx > 0 ? (idx - 0.5) * itemExtent : 0.0;
    final targetOffset = rawOffset.clamp(0.0, maxExtent);
    _pendingAutoAlign = false;
    _alignedAutoKey = _currentAutoKey;
    _applyOffset(targetOffset, animate: _pendingAnimate);
    _updateScrollNotifiers();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.episodes;
    final emby = widget.emby;
    final locateId = widget.locateEpisodeId;
    final locateBadge = widget.locateBadgeLabel ?? '上次看到';
    final cardWidth = _episodeCardWidth(context);
    final itemExtent = cardWidth + _separatorW;
    _currentItemExtent = itemExtent;
    final posterH = cardWidth / (16 / 9);
    final isTv = context.isTvUi;
    final focusPad = isTv ? TvHomeLayout.focusBorderWidth : 0.0;
    final cardH = _episodeCardHeight(context, cardWidth);

    final listView = SizedBox(
      height: cardH,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (_pendingAutoAlign) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _tryScrollToTarget();
            });
          }
          _updateScrollNotifiers();
          return false;
        },
        child: ListView.builder(
          controller: _scroll,
          clipBehavior: isTv ? Clip.none : Clip.hardEdge,
          scrollDirection: Axis.horizontal,
          itemExtent: itemExtent,
          padding: EdgeInsets.fromLTRB(focusPad, focusPad, focusPad, 0),
          itemCount: list.length,
          itemBuilder: (context, index) {
            final ep = list[index];
            final isLocated = ep.id == locateId;
            final isFocused = ep.id == widget.focusedEpisodeId;
            final url =
                emby.posterUrlForItem(ep, maxHeight: AppConfig.posterMaxHeight);
            return Padding(
              padding: const EdgeInsets.only(right: _separatorW),
              child: _EpisodeCard(
                cardWidth: cardWidth,
                imageUrl: url,
                title: widget.titleFor(ep, index),
                badgeLabel: isLocated ? locateBadge : null,
                isPlayed: ep.userDataPlayed == true,
                isSelected: isFocused,
                progress: ep.userDataPlayedPercentage,
                httpHeaders: emby.imageAuthHeaders,
                onTap: () => widget.onEpisodeFocus(ep.id),
                onPlay: () => widget.onPlayEpisode(ep),
              ),
            );
          },
        ),
      ),
    );

    if (!context.isDesktopUi || context.isTvUi) return listView;

    final cs = Theme.of(context).colorScheme;

    Widget arrowButton({
      required ValueNotifier<bool> notifier,
      required IconData icon,
      required String tooltip,
      required int direction,
    }) {
      return ValueListenableBuilder<bool>(
        valueListenable: notifier,
        builder: (_, canScroll, __) {
          if (!canScroll) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Material(
              color: cs.surfaceContainerHigh.withValues(alpha: 0.92),
              shape: CircleBorder(
                side: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _nudge(direction),
                customBorder: const CircleBorder(),
                child: Tooltip(
                  message: tooltip,
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Icon(icon, size: 20, color: cs.onSurface),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    return Stack(
      children: [
        listView,
        Positioned(
          left: 0,
          top: (posterH - 34) / 2,
          child: arrowButton(
            notifier: _canScrollLeftNotifier,
            icon: Icons.chevron_left_rounded,
            tooltip: '向左翻页',
            direction: -1,
          ),
        ),
        Positioned(
          right: 0,
          top: (posterH - 34) / 2,
          child: arrowButton(
            notifier: _canScrollRightNotifier,
            icon: Icons.chevron_right_rounded,
            tooltip: '向右翻页',
            direction: 1,
          ),
        ),
      ],
    );
  }
}

/// Emby [PlayedPercentage] 多为 0–100；转为进度条 0–1。已看完（≥99.5%）不显示。
double? _episodeProgressFraction(double? raw) {
  final pct = normalizePlayedPercentage(raw);
  if (pct == null || pct <= 0 || pct >= 99.5) return null;
  return (pct / 100.0).clamp(0.0, 1.0);
}

/// Expanded 选集 mode: full-width adaptive grid of the same episode cards used
/// by the horizontal strip, auto-scrolling to the located episode row.
class _EpisodeCardGrid extends StatefulWidget {
  const _EpisodeCardGrid({
    super.key,
    required this.episodes,
    required this.emby,
    required this.focusedEpisodeId,
    required this.locateEpisodeId,
    this.locateBadgeLabel,
    required this.onEpisodeFocus,
    required this.onPlayEpisode,
    required this.titleFor,
  });

  final List<EmbyMediaItem> episodes;
  final EmbyService emby;
  final String? focusedEpisodeId;
  final String? locateEpisodeId;
  final String? locateBadgeLabel;
  final ValueChanged<String> onEpisodeFocus;
  final void Function(EmbyMediaItem episode) onPlayEpisode;
  final String Function(EmbyMediaItem ep, int index) titleFor;

  @override
  State<_EpisodeCardGrid> createState() => _EpisodeCardGridState();
}

class _EpisodeCardGridState extends State<_EpisodeCardGrid> {
  static const _gap = 12.0;
  static const _maxVisibleRows = 4;

  final ScrollController _scroll = ScrollController();
  String? _alignedKey;
  int _lastCols = 1;
  double _lastRowHeight = 140.0;

  String get _currentKey =>
      '${widget.locateEpisodeId ?? ''}|${widget.episodes.length}|'
      '${widget.episodes.firstOrNull?.id ?? ''}|$_lastCols';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scheduleAlign(int cols, double rowHeight) {
    _lastCols = cols;
    _lastRowHeight = rowHeight;
    final key = _currentKey;
    if (key == _alignedKey) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions) {
        return;
      }
      final locateId = widget.locateEpisodeId;
      if (locateId == null) {
        _alignedKey = key;
        return;
      }
      final idx = widget.episodes.indexWhere((e) => e.id == locateId);
      if (idx < 0) return;
      final row = idx ~/ cols;
      final targetOffset = (row * (_lastRowHeight + _gap))
          .clamp(0.0, _scroll.position.maxScrollExtent);
      _alignedKey = key;
      if ((_scroll.offset - targetOffset).abs() > 1.0) {
        _scroll.jumpTo(targetOffset);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final minCardW = _episodeCardWidth(context);
    final locateBadge = widget.locateBadgeLabel ?? '上次看到';

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = ((w + _gap) / (minCardW + _gap)).floor().clamp(2, 8);
        final tileW = (w - _gap * (cols - 1)) / cols;
        final tileH = _episodeCardHeight(context, tileW);
        final totalRows = (widget.episodes.length / cols).ceil();
        final visibleRows = totalRows.clamp(1, _maxVisibleRows);
        final maxH = tileH * visibleRows + _gap * (visibleRows - 1) + 4;
        _scheduleAlign(cols, tileH);

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: GridView.builder(
            controller: _scroll,
            shrinkWrap: true,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: _gap,
              crossAxisSpacing: _gap,
              childAspectRatio: tileW / tileH,
            ),
            itemCount: widget.episodes.length,
            itemBuilder: (context, i) {
              final ep = widget.episodes[i];
              return _EpisodeCard(
                cardWidth: tileW,
                imageUrl: widget.emby.posterUrlForItem(
                  ep,
                  maxHeight: AppConfig.posterMaxHeight,
                ),
                title: widget.titleFor(ep, i),
                badgeLabel: ep.id == widget.locateEpisodeId ? locateBadge : null,
                isPlayed: ep.userDataPlayed == true,
                isSelected: ep.id == widget.focusedEpisodeId,
                progress: ep.userDataPlayedPercentage,
                httpHeaders: widget.emby.imageAuthHeaders,
                onTap: () => widget.onEpisodeFocus(ep.id),
                onPlay: () => widget.onPlayEpisode(ep),
              );
            },
          ),
        );
      },
    );
  }
}

class _EpisodeCard extends StatefulWidget {
  const _EpisodeCard({
    required this.cardWidth,
    required this.imageUrl,
    required this.title,
    this.badgeLabel,
    this.isPlayed = false,
    this.isSelected = false,
    this.progress,
    this.httpHeaders,
    required this.onTap,
    required this.onPlay,
  });

  final double cardWidth;
  final String? imageUrl;
  final String title;
  final String? badgeLabel;
  final bool isPlayed;
  final bool isSelected;
  final double? progress;
  final Map<String, String>? httpHeaders;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  @override
  State<_EpisodeCard> createState() => _EpisodeCardState();
}

class _EpisodeCardState extends State<_EpisodeCard> {
  bool _hovered = false;

  bool get _isHighlighted =>
      widget.badgeLabel != null && widget.badgeLabel!.isNotEmpty;

  void _ensureVisible(BuildContext context) {
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colors = context.appColors;
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final progressFraction = _episodeProgressFraction(widget.progress);
    final posterH = widget.cardWidth / (16 / 9);
    final titleFont = _episodeTitleFontSize(context);
    final motion = AppMotion.animationsEnabled(context);

    final imageChild = widget.imageUrl != null
        ? CachedNetworkImage(
            imageUrl: widget.imageUrl!,
            httpHeaders: widget.httpHeaders ?? const {},
            fit: BoxFit.cover,
            memCacheHeight: AppConfig.posterMaxHeight,
            errorWidget: (_, __, ___) => ColoredBox(
              color: cs.surfaceContainerHighest,
              child: Center(
                child: Icon(
                  Icons.movie_outlined,
                  size: 28,
                  color: cs.outline.withValues(alpha: 0.5),
                ),
              ),
            ),
          )
        : ColoredBox(
            color: cs.surfaceContainerHighest,
            child: Center(
              child: Icon(
                Icons.movie_outlined,
                size: 28,
                color: cs.outline.withValues(alpha: 0.5),
              ),
            ),
          );

    final posterBody = Stack(
      fit: StackFit.expand,
      children: [
        AnimatedScale(
          scale: (motion && _hovered && isDesktop) ? 1.04 : 1.0,
          duration: AppMotion.effectiveDuration(context, AppMotion.fast),
          curve: AppMotion.decelerate,
          child: imageChild,
        ),
        if (_isHighlighted)
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xCC141418),
                borderRadius: AppRadius.xsR,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                  width: 0.6,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    widget.badgeLabel!,
                    style: const TextStyle(
                      color: Color(0xFFF2F0F4),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (widget.isPlayed)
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
        // 3px 紧贴底缘进度微线
        if (progressFraction != null)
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
                    widthFactor: progressFraction,
                    child: ColoredBox(color: colors.progressActive),
                  ),
                ],
              ),
            ),
          ),
        // 桌面悬停居中播放圆钮（静默态零遮挡）；手机端保留轻盈右下播放微钮
        if (isDesktop && _hovered)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.28),
              child: Center(
                child: Material(
                  color: colors.playAction,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: widget.onPlay,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 22,
                        color: colors.onPlayAction,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        else if (!isTv && !isDesktop)
          Positioned(
            bottom: progressFraction != null ? 6 : 5,
            right: 5,
            child: Material(
              color: const Color(0xB8141418),
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: widget.onPlay,
                child: const SizedBox(
                  width: 28,
                  height: 28,
                  child: Center(
                    child: Icon(
                      Icons.play_arrow_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 细边与选中高光描边
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: AppRadius.smR,
                border: Border.all(
                  color: widget.isSelected
                      ? cs.primary
                      : cs.outlineVariant.withValues(alpha: 0.35),
                  width: widget.isSelected ? 1.8 : 0.8,
                ),
              ),
            ),
          ),
        ),
      ],
    );

    final poster = ClipRRect(
      borderRadius: AppRadius.smR,
      child: SizedBox(height: posterH, child: posterBody),
    );

    final titleWidget = Text(
      widget.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: titleFont,
        fontWeight: (_isHighlighted || widget.isSelected)
            ? FontWeight.w600
            : FontWeight.w500,
        color: widget.isSelected ? cs.primary : cs.onSurface,
        height: 1.42,
      ),
    );

    if (isTv) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TvFocusRing(
            onActivate: widget.onPlay,
            borderRadius: AppRadius.sm,
            scaleFocused: false,
            onFocusChange: (focused) {
              if (focused) {
                widget.onTap();
                _ensureVisible(context);
              }
            },
            child: poster,
          ),
          const SizedBox(height: 8),
          titleWidget,
        ],
      );
    }

    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        poster,
        const SizedBox(height: 8),
        titleWidget,
      ],
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: isDesktop ? (_) => setState(() => _hovered = true) : null,
      onExit: isDesktop ? (_) => setState(() => _hovered = false) : null,
      child: Semantics(
        button: true,
        label: widget.title,
        child: GestureDetector(
          onTap: widget.onTap,
          child: card,
        ),
      ),
    );
  }
}

/// 紧凑圆角季切换胶囊（勾选当前季，融合至分集标题行）。
class _CompactSeasonMenu extends StatelessWidget {
  const _CompactSeasonMenu({
    required this.sortedSeasons,
    required this.effectiveSeasonId,
    required this.seasonLabel,
    required this.onChanged,
  });

  final List<EmbyMediaItem> sortedSeasons;
  final String effectiveSeasonId;
  final String Function(EmbyMediaItem s, int displayIndex) seasonLabel;
  final ValueChanged<String> onChanged;

  Future<void> _showTvSeasonPicker(BuildContext context) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('选择分季'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < sortedSeasons.length; i++)
                  TvFocusListTile(
                    autofocus: sortedSeasons[i].id == effectiveSeasonId,
                    title: seasonLabel(sortedSeasons[i], i),
                    trailing: sortedSeasons[i].id == effectiveSeasonId
                        ? Icon(
                            Icons.check_rounded,
                            color: Theme.of(ctx).colorScheme.primary,
                          )
                        : null,
                    onActivate: () => Navigator.pop(ctx, sortedSeasons[i].id),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final idx = sortedSeasons.indexWhere((s) => s.id == effectiveSeasonId);
    final safeIdx = idx >= 0 ? idx : 0;
    final currentLabel = seasonLabel(sortedSeasons[safeIdx], safeIdx);
    final cs = Theme.of(context).colorScheme;

    if (context.isTvUi) {
      const focusPad = TvHomeLayout.focusBorderWidth;
      return Padding(
        padding: const EdgeInsets.all(focusPad),
        child: TvFocusRing(
          onActivate: () => _showTvSeasonPicker(context),
          borderRadius: AppRadius.pill,
          scaleFocused: false,
          child: Material(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
            borderRadius: AppRadius.pillR,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    currentLabel,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return MenuAnchor(
      consumeOutsideTap: true,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: AppRadius.mdR),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
        minimumSize: const WidgetStatePropertyAll(Size(156, 0)),
      ),
      menuChildren: [
        for (var i = 0; i < sortedSeasons.length; i++)
          MenuItemButton(
            leadingIcon: SizedBox(
              width: 20,
              child: sortedSeasons[i].id == effectiveSeasonId
                  ? Icon(Icons.check_rounded, size: 18, color: cs.primary)
                  : const SizedBox.shrink(),
            ),
            onPressed: () {
              onChanged(sortedSeasons[i].id);
              MenuController.maybeOf(context)?.close();
            },
            child: Text(
              seasonLabel(sortedSeasons[i], i),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      builder: (context, menuController, _) {
        return Material(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          shape: StadiumBorder(
            side: BorderSide(
              color: cs.outlineVariant.withValues(alpha: 0.45),
              width: 0.8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const StadiumBorder(),
            hoverColor: cs.onSurface.withValues(alpha: 0.06),
            onTap: () {
              if (menuController.isOpen) {
                menuController.close();
              } else {
                menuController.open();
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    currentLabel,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    menuController.isOpen
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 详情页「收藏」「标为已看」「投屏电视」克制操作组（手机 ≥48dp 圆形热区 / 桌面轻胶囊 / TV 焦点）。
class _DetailUserActionButtons extends ConsumerStatefulWidget {
  const _DetailUserActionButtons({
    required this.item,
    required this.emby,
    required this.seriesIdForRefresh,
    this.compact = false,
  });

  final EmbyMediaItem item;
  final EmbyService emby;
  final String seriesIdForRefresh;
  final bool compact;

  @override
  ConsumerState<_DetailUserActionButtons> createState() =>
      _DetailUserActionButtonsState();
}

class _DetailUserActionButtonsState
    extends ConsumerState<_DetailUserActionButtons> {
  late bool _isFavorite;
  late bool _isPlayed;
  bool _busyFavorite = false;
  bool _busyPlayed = false;

  @override
  void initState() {
    super.initState();
    _isFavorite = widget.item.userDataIsFavorite;
    _isPlayed = widget.item.userDataPlayed == true;
  }

  @override
  void didUpdateWidget(covariant _DetailUserActionButtons oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.userDataIsFavorite != widget.item.userDataIsFavorite ||
        oldWidget.item.userDataPlayed != widget.item.userDataPlayed) {
      _isFavorite = widget.item.userDataIsFavorite;
      _isPlayed = widget.item.userDataPlayed == true;
    }
  }

  Future<void> _toggleFavorite() async {
    if (_busyFavorite) return;
    final next = !_isFavorite;
    setState(() {
      _isFavorite = next;
      _busyFavorite = true;
    });
    try {
      final serverVal =
          await widget.emby.setFavorite(widget.item.id, isFavorite: next);
      if (!mounted) return;
      setState(() => _isFavorite = serverVal);
      ref.invalidate(embyItemProvider(widget.item.id));
      if (widget.seriesIdForRefresh != widget.item.id) {
        ref.invalidate(embyItemProvider(widget.seriesIdForRefresh));
      }
      _toast(serverVal ? '已加入收藏' : '已取消收藏');
    } catch (_) {
      if (!mounted) return;
      setState(() => _isFavorite = !next);
      _toast('收藏状态更新失败');
    } finally {
      if (mounted) setState(() => _busyFavorite = false);
    }
  }

  Future<void> _togglePlayed() async {
    if (_busyPlayed) return;
    final next = !_isPlayed;
    setState(() {
      _isPlayed = next;
      _busyPlayed = true;
    });
    try {
      final serverVal =
          await widget.emby.setPlayed(widget.item.id, played: next);
      if (!mounted) return;
      setState(() => _isPlayed = serverVal);
      ref.invalidate(embyItemProvider(widget.item.id));
      if (widget.seriesIdForRefresh != widget.item.id) {
        ref.invalidate(embyItemProvider(widget.seriesIdForRefresh));
      }
      final sid = widget.seriesIdForRefresh;
      if (!serverVal) {
        final local = ref.read(localSeriesWatchAnchorProvider(sid));
        if (widget.item.type == 'Series' ||
            (local != null && local.episodeId == widget.item.id)) {
          unawaited(ref.read(seriesWatchAnchorsProvider.notifier).remove(sid));
        }
      }
      ref.invalidate(embySeriesWatchStateProvider(sid));
      ref.invalidate(embyNextUpForSeriesProvider(sid));
      final seasId = widget.item.seasonId;
      if (seasId != null && seasId.isNotEmpty) {
        ref.invalidate(embyEpisodesProvider(seasId));
      }
      ref.invalidate(embyResumeProvider);
      _toast(serverVal ? '已标记为看过' : '已标记为未看');
    } catch (_) {
      if (!mounted) return;
      setState(() => _isPlayed = !next);
      _toast('观看状态更新失败');
    } finally {
      if (mounted) setState(() => _busyPlayed = false);
    }
  }

  void _toast(String msg) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildAction({
    required IconData icon,
    required String label,
    required bool active,
    required Color activeColor,
    required VoidCallback onTap,
    required bool busy,
  }) {
    final cs = Theme.of(context).colorScheme;
    final fg = active ? activeColor : cs.onSurfaceVariant;
    final isCompact = widget.compact;

    final bg = active
        ? activeColor.withValues(alpha: 0.14)
        : cs.surfaceContainerHigh.withValues(alpha: 0.72);
    final borderColor = active
        ? activeColor.withValues(alpha: 0.45)
        : cs.outlineVariant.withValues(alpha: 0.42);

    if (context.isTvUi) {
      return TvFocusRing(
        onActivate: onTap,
        borderRadius: AppRadius.pill,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: AppRadius.pillR,
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              else
                Icon(icon, size: 20, color: fg),
              const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: active ? cs.onSurface : cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
        ),
      );
    }

    if (isCompact) {
      return Tooltip(
        message: label,
        child: Material(
          color: bg,
          shape: CircleBorder(side: BorderSide(color: borderColor)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: busy
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: fg,
                        ),
                      )
                    : Icon(icon, size: 21, color: fg),
              ),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: label,
      child: Material(
        color: bg,
        shape: StadiumBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: fg,
                      ),
                    )
                  else
                    Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: active ? cs.onSurface : cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colors = context.appColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildAction(
          icon: _isFavorite
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded,
          label: _isFavorite ? '已收藏' : '收藏',
          active: _isFavorite,
          activeColor: cs.primary,
          onTap: _toggleFavorite,
          busy: _busyFavorite,
        ),
        const SizedBox(width: 8),
        _buildAction(
          icon: _isPlayed
              ? Icons.check_circle_rounded
              : Icons.check_circle_outline_rounded,
          label: _isPlayed ? '已看' : '标为已看',
          active: _isPlayed,
          activeColor: colors.success,
          onTap: _togglePlayed,
          busy: _busyPlayed,
        ),
        if (!context.isTvUi) ...[
          const SizedBox(width: 8),
          _buildAction(
            icon: Icons.cast_rounded,
            label: '投屏',
            active: false,
            activeColor: cs.primary,
            onTap: () => showCastToTvSheet(
              context,
              emby: widget.emby,
              item: widget.item,
            ),
            busy: false,
          ),
        ],
      ],
    );
  }
}

/// 系列合集（BoxSet）内收录影片网格：对齐三端纯净 2:3 海报规范与 1.3× 字号缩放。
class _BoxSetItemsSliver extends ConsumerWidget {
  const _BoxSetItemsSliver({
    required this.boxSetId,
    required this.emby,
  });

  final String boxSetId;
  final EmbyService emby;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final itemsAsync = ref.watch(embyBoxSetItemsProvider(boxSetId));
    final isTv = context.isTvUi;
    final cs = Theme.of(context).colorScheme;

    return itemsAsync.when(
      loading: () => const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 28),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      ),
      error: (e, _) => SliverToBoxAdapter(
        child: MediaDetailSectionFrame(
          topPadding: 16,
          bottomPadding: 16,
          child: ErrorView(
            error: e,
            onRetry: () => ref.invalidate(embyBoxSetItemsProvider(boxSetId)),
          ),
        ),
      ),
      data: (items) {
        if (items.isEmpty) {
          return const SliverToBoxAdapter(
            child: MediaDetailSectionFrame(
              topPadding: 20,
              bottomPadding: 20,
              child: EmptyStateView(
                icon: Icons.collections_bookmark_outlined,
                title: '该合集暂无影片',
                subtitle: '当前媒体库中未收录该系列条目',
              ),
            ),
          );
        }
        return SliverToBoxAdapter(
          child: MediaDetailSectionFrame(
            topPadding: 20,
            bottomPadding: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '合集收录',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontSize: isTv ? 22 : 18,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${items.length}',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final spacing = isTv ? 20.0 : (context.isDesktopUi ? 16.0 : 12.0);
                    final minW = isTv
                        ? 200.0
                        : (context.isDesktopUi ? 176.0 : 108.0);
                    final w = constraints.maxWidth;
                    final cols = ((w + spacing) / (minW + spacing))
                        .floor()
                        .clamp(isTv ? 4 : (context.isDesktopUi ? 4 : 3), 8);
                    final tileW = (w - spacing * (cols - 1)) / cols;
                    final scaler = MediaQuery.textScalerOf(context);
                    final tileH = isTv
                        ? tileW / (2 / 3) +
                            TvGridPosterCard.titleBandHeightFor(scaler) +
                            TvHomeLayout.focusBorderWidth * 2
                        : HomeLayout.recommendGridCellHeight(
                            tileW,
                            pcStyle: context.isDesktopUi,
                            textScaler: scaler,
                            showCaption: true,
                          );

                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: spacing,
                        crossAxisSpacing: spacing,
                        childAspectRatio: tileW / tileH,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final m = items[index];
                        if (isTv) {
                          final posterH = tileW / (2 / 3);
                          return Padding(
                            padding: const EdgeInsets.all(
                              TvHomeLayout.focusBorderWidth,
                            ),
                            child: TvFocusRing(
                              onActivate: () => context.push('/item/${m.id}'),
                              borderRadius: TvHomeLayout.cardRadius,
                              child: TvGridPosterCard(
                                item: m,
                                emby: emby,
                                posterWidth:
                                    tileW - TvHomeLayout.focusBorderWidth * 2,
                                posterHeight: posterH -
                                    TvHomeLayout.focusBorderWidth * 2,
                              ),
                            ),
                          );
                        }
                        return HomeRecommendCard(
                          item: m,
                          emby: emby,
                          showCaption: true,
                          useHomeTypography: context.isDesktopUi,
                          onOpenDetail: () => context.push('/item/${m.id}'),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
