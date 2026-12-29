import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/layout/platform_layout.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/tv/tv_remote_actions.dart';
import '../models/emby/emby_media_item.dart';
import '../providers/emby_provider.dart';
import '../providers/settings_provider.dart';
import '../services/emby_service.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_view.dart';
import '../widgets/home/home_layout.dart';
import '../widgets/home/recommendation_section.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/tv/tv_ambient_backdrop.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_grid_poster_card.dart';
import '../widgets/tv/tv_home_layout.dart';
import '../widgets/tv/tv_keyboard_handler.dart';
import 'media_detail_screen.dart';

enum _PersonWorkFilter { all, movie, series }

/// 演职员作品页（`/person/:id`）：无边框圆形人像画册主舞台 + 纯净 2:3 收录作品网格。
class PersonDetailScreen extends ConsumerStatefulWidget {
  const PersonDetailScreen({
    super.key,
    required this.personId,
    this.initialName,
    this.initialImageTag,
  });

  final String personId;
  final String? initialName;
  final String? initialImageTag;

  @override
  ConsumerState<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends ConsumerState<PersonDetailScreen> {
  bool _expandBio = false;
  _PersonWorkFilter _filter = _PersonWorkFilter.all;
  EmbyMediaItem? _tvFocusedItem;

  List<EmbyMediaItem> _filteredItems(List<EmbyMediaItem> all) {
    switch (_filter) {
      case _PersonWorkFilter.all:
        return all;
      case _PersonWorkFilter.movie:
        return all
            .where((m) => m.type == 'Movie' || m.type == 'Video')
            .toList();
      case _PersonWorkFilter.series:
        return all.where((m) => m.type == 'Series').toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(embyPersonDetailProvider(widget.personId));
    final itemsAsync = ref.watch(embyPersonItemsProvider(widget.personId));
    final emby = ref.watch(embyServiceProvider);
    final cs = Theme.of(context).colorScheme;

    final person = detailAsync.asData?.value;
    final title = (person?.name.trim().isNotEmpty ?? false)
        ? person!.name
        : (widget.initialName?.trim().isNotEmpty ?? false)
            ? widget.initialName!
            : '演职员';

    final body = _buildScrollContent(
      context,
      emby: emby,
      title: title,
      person: person,
      itemsAsync: itemsAsync,
    );

    if (context.isTvUi) {
      final allItems = itemsAsync.asData?.value;
      final ambientItem = _tvFocusedItem ??
          (allItems != null && allItems.isNotEmpty ? allItems.first : null);
      return TvRemoteActions(
        onBack: () {
          if (context.canPop()) context.pop();
        },
        child: Scaffold(
          backgroundColor: cs.surface,
          body: Stack(
            fit: StackFit.expand,
            children: [
              TvAmbientBackdrop(item: ambientItem, emby: emby),
              TvKeyboardHandler(
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: body,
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
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: body,
    );
  }

  Widget _buildScrollContent(
    BuildContext context, {
    required EmbyService emby,
    required String title,
    required EmbyMediaItem? person,
    required AsyncValue<List<EmbyMediaItem>> itemsAsync,
  }) {
    final isTv = context.isTvUi;
    final cs = Theme.of(context).colorScheme;
    final imageTag = person?.primaryImageTag ?? widget.initialImageTag;
    final portraitUrl = (imageTag != null && imageTag.isNotEmpty)
        ? emby.posterUrl(widget.personId, tag: imageTag, maxHeight: 480)
        : emby.posterUrl(widget.personId, maxHeight: 480);

    final metaParts = <String>[
      if (person?.premiereDate != null)
        '${person!.premiereDate!.year}-${person.premiereDate!.month.toString().padLeft(2, '0')}-${person.premiereDate!.day.toString().padLeft(2, '0')}',
      if (person?.productionLocations != null &&
          person!.productionLocations!.isNotEmpty &&
          person.productionLocations!.first.trim().isNotEmpty)
        person.productionLocations!.first.trim(),
    ];
    final bio = person?.overview?.trim() ?? '';

    final header = _buildPersonHeader(
      context,
      emby: emby,
      title: title,
      portraitUrl: portraitUrl,
      metaParts: metaParts,
      bio: bio,
    );

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: MediaDetailSectionFrame(
            topPadding: isTv ? kTvSafeArea : 0,
            bottomPadding: AppSpacing.lg,
            child: header,
          ),
        ),
        SliverToBoxAdapter(
          child: MediaDetailSectionFrame(
            bottomPadding: AppSpacing.lg,
            child: Divider(
              height: 1,
              color: cs.outlineVariant.withValues(alpha: 0.32),
            ),
          ),
        ),
        itemsAsync.when(
          loading: () => const SliverFillRemaining(
            hasScrollBody: false,
            child: LoadingIndicator(message: '正在加载作品…'),
          ),
          error: (e, _) => SliverFillRemaining(
            hasScrollBody: false,
            child: ErrorView(
              error: e,
              onRetry: () =>
                  ref.invalidate(embyPersonItemsProvider(widget.personId)),
            ),
          ),
          data: (allItems) {
            if (allItems.isEmpty) {
              return const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyStateView(
                  icon: Icons.movie_outlined,
                  title: '本库暂无收录作品',
                  subtitle: '当前媒体库中未找到关联影片',
                ),
              );
            }

            final movieCount = allItems
                .where((m) => m.type == 'Movie' || m.type == 'Video')
                .length;
            final seriesCount =
                allItems.where((m) => m.type == 'Series').length;
            final showTypeFilter = movieCount > 0 && seriesCount > 0;
            final filtered =
                showTypeFilter ? _filteredItems(allItems) : allItems;

            return SliverToBoxAdapter(
              child: MediaDetailSectionFrame(
                bottomPadding: isTv ? kTvSafeArea : AppSpacing.xxl,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '收录作品',
                          style:
                              Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontSize: isTv ? 22 : 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${filtered.length}',
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontSize: isTv ? 16 : 14,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                        ),
                        const Spacer(),
                        if (showTypeFilter)
                          _buildFilterPills(
                            context,
                            allCount: allItems.length,
                            movieCount: movieCount,
                            seriesCount: seriesCount,
                          ),
                      ],
                    ),
                    SizedBox(height: isTv ? 18 : 14),
                    _buildWorksGrid(context, emby, filtered),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildPersonHeader(
    BuildContext context, {
    required EmbyService emby,
    required String title,
    required String? portraitUrl,
    required List<String> metaParts,
    required String bio,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final avatarSize = isTv ? 136.0 : (isDesktop ? 120.0 : 92.0);

    final avatar = Container(
      width: avatarSize,
      height: avatarSize,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        shape: BoxShape.circle,
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.55),
          width: 1.2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: portraitUrl != null
          ? CachedNetworkImage(
              imageUrl: portraitUrl,
              httpHeaders: emby.imageAuthHeaders,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -0.25),
              errorWidget: (_, __, ___) => Center(
                child: Icon(
                  Icons.person_rounded,
                  size: avatarSize * 0.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
            )
          : Center(
              child: Icon(
                Icons.person_rounded,
                size: avatarSize * 0.4,
                color: cs.onSurfaceVariant,
              ),
            ),
    );

    final bioStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: cs.onSurface.withValues(alpha: 0.86),
          fontSize: isTv ? 16 : 14.5,
          height: 1.65,
        );

    Widget buildBioToggle() {
      final label = _expandBio ? '收起简介' : '展开全部';
      if (isTv) {
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TvFocusRing(
            onActivate: () => setState(() => _expandBio = !_expandBio),
            borderRadius: AppRadius.pill,
            scaleFocused: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                label,
                style: TextStyle(
                  color: cs.primary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: InkWell(
          onTap: () => setState(() => _expandBio = !_expandBio),
          borderRadius: AppRadius.xsR,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ),
      );
    }

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontSize: isTv ? 32 : (isDesktop ? 28 : 23),
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
        ),
        if (metaParts.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            metaParts.join(' · '),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: isTv ? 15.5 : 13.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ],
        if (bio.isNotEmpty) ...[
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: kMediaDetailOverviewMaxWidth),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final painter = TextPainter(
                  text: TextSpan(text: bio, style: bioStyle),
                  maxLines: 4,
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout(maxWidth: constraints.maxWidth);
                final overflowed = painter.didExceedMaxLines;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bio,
                      maxLines: _expandBio ? null : 4,
                      overflow: _expandBio
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: bioStyle,
                    ),
                    if (overflowed || _expandBio) buildBioToggle(),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        avatar,
        SizedBox(width: isTv ? 28 : (isDesktop ? 24 : 16)),
        Expanded(child: details),
      ],
    );
  }

  Widget _buildFilterPills(
    BuildContext context, {
    required int allCount,
    required int movieCount,
    required int seriesCount,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;

    Widget chip(_PersonWorkFilter value, String label) {
      final selected = _filter == value;
      final content = Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isTv ? 14 : 11,
          vertical: isTv ? 7 : 5,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: isTv ? 14 : 12.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? cs.onPrimary : cs.onSurfaceVariant,
          ),
        ),
      );
      if (isTv) {
        return TvFocusRing(
          onActivate: () => setState(() => _filter = value),
          borderRadius: AppRadius.pill,
          scaleFocused: false,
          child: Material(
            color: selected
                ? cs.primary
                : cs.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: AppRadius.pillR,
            child: content,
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
          onTap: () => setState(() => _filter = value),
          child: content,
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip(_PersonWorkFilter.all, '全部'),
        chip(_PersonWorkFilter.movie, '电影'),
        chip(_PersonWorkFilter.series, '剧集'),
      ],
    );
  }

  Widget _buildWorksGrid(
    BuildContext context,
    EmbyService emby,
    List<EmbyMediaItem> items,
  ) {
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final scaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final spacing = isTv ? 20.0 : (isDesktop ? 16.0 : 12.0);
        final minW = isTv ? 200.0 : (isDesktop ? 176.0 : 108.0);
        final w = constraints.maxWidth;
        final cols = ((w + spacing) / (minW + spacing))
            .floor()
            .clamp(isTv ? 4 : (isDesktop ? 4 : 3), 8);
        final tileW = (w - spacing * (cols - 1)) / cols;
        final tileH = isTv
            ? tileW / (2 / 3) +
                TvGridPosterCard.titleBandHeightFor(scaler) +
                TvHomeLayout.focusBorderWidth * 2
            : HomeLayout.recommendGridCellHeight(
                tileW,
                pcStyle: isDesktop,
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
              final innerW = tileW - TvHomeLayout.focusBorderWidth * 2;
              final innerH = innerW / (2 / 3);
              return Padding(
                padding: const EdgeInsets.all(TvHomeLayout.focusBorderWidth),
                child: TvFocusRing(
                  autofocus: index == 0,
                  onActivate: () => context.push('/item/${m.id}'),
                  onFocusChange: (focused) {
                    if (focused && _tvFocusedItem?.id != m.id) {
                      setState(() => _tvFocusedItem = m);
                    }
                  },
                  borderRadius: TvHomeLayout.cardRadius,
                  child: TvGridPosterCard(
                    item: m,
                    emby: emby,
                    posterWidth: innerW,
                    posterHeight: innerH,
                  ),
                ),
              );
            }
            return HomeRecommendCard(
              item: m,
              emby: emby,
              showCaption: true,
              useHomeTypography: isDesktop,
              onOpenDetail: () => context.push('/item/${m.id}'),
            );
          },
        );
      },
    );
  }
}
