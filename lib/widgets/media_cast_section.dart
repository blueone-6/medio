import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_radius.dart';
import '../models/emby/emby_person.dart';
import '../screens/media_detail_screen.dart';
import '../services/emby_service.dart';
import 'tv/tv_focus_ring.dart';
import 'tv/tv_home_layout.dart';

/// 整理演职员展示顺序：优先导演 + 主演并去重，均为空时保留原序列。
List<EmbyPerson> curateCastPeople(List<EmbyPerson> people) {
  final directors = people.where((p) => p.isDirector).toList();
  final actors = people.where((p) => p.isActor).toList();
  final merged = <EmbyPerson>[...directors, ...actors];
  if (merged.isEmpty) return people;

  final seen = <String>{};
  final result = <EmbyPerson>[];
  for (final p in merged) {
    final key = p.id.isNotEmpty ? p.id : '${p.name}|${p.type ?? ''}';
    if (seen.add(key)) result.add(p);
  }
  return result;
}

class MediaCastSliver extends StatelessWidget {
  const MediaCastSliver({super.key, required this.people, required this.emby});

  final List<EmbyPerson>? people;
  final EmbyService emby;

  @override
  Widget build(BuildContext context) {
    final raw = people;
    if (raw == null || raw.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final curated = curateCastPeople(raw);
    if (curated.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final isTv = context.isTvUi;

    return SliverToBoxAdapter(
      child: MediaDetailSectionFrame(
        topPadding: isTv ? 28 : 24,
        bottomPadding: 4,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '演职员',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontSize: isTv ? 22 : 18,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            SizedBox(height: isTv ? 16 : 14),
            _CastRow(people: curated, emby: emby),
          ],
        ),
      ),
    );
  }
}

class _CastRow extends StatefulWidget {
  const _CastRow({required this.people, required this.emby});

  final List<EmbyPerson> people;
  final EmbyService emby;

  @override
  State<_CastRow> createState() => _CastRowState();
}

class _CastRowState extends State<_CastRow> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _canLeft = ValueNotifier(false);
  final ValueNotifier<bool> _canRight = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncArrows);
    _scroll.dispose();
    _canLeft.dispose();
    _canRight.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!mounted) return;
    final ready = _scroll.hasClients && _scroll.position.hasContentDimensions;
    _canLeft.value = ready && _scroll.offset > 1;
    _canRight.value =
        ready && _scroll.offset < _scroll.position.maxScrollExtent - 1;
  }

  void _nudge(int dir, double step) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final target = (_scroll.offset + dir * step).clamp(0.0, max);
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final avatarSize = isTv ? 112.0 : (isDesktop ? 88.0 : 74.0);
    final cardWidth = avatarSize + (isTv ? 20.0 : 14.0);
    final gap = isTv ? 20.0 : (isDesktop ? 16.0 : 12.0);
    final nameSize = isTv ? 16.0 : (isDesktop ? 13.5 : 12.5);
    final roleSize = isTv ? 14.0 : (isDesktop ? 12.0 : 11.5);
    final scaler = MediaQuery.textScalerOf(context);
    final focusPad = isTv ? TvHomeLayout.focusBorderWidth : 0.0;
    final rowHeight = avatarSize +
        8.0 +
        scaler.scale(nameSize) * 1.35 +
        2.0 +
        scaler.scale(roleSize) * 1.35 +
        12.0 +
        focusPad * 2;

    final listView = SizedBox(
      height: rowHeight,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _syncArrows();
          return false;
        },
        child: ListView.separated(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          clipBehavior: isTv ? Clip.none : Clip.hardEdge,
          padding: EdgeInsets.symmetric(
            horizontal: focusPad,
            vertical: focusPad,
          ),
          itemCount: widget.people.length,
          separatorBuilder: (_, __) => SizedBox(width: gap),
          itemBuilder: (context, i) => _CastCard(
            person: widget.people[i],
            emby: widget.emby,
            avatarSize: avatarSize,
            cardWidth: cardWidth,
            nameSize: nameSize,
            roleSize: roleSize,
          ),
        ),
      ),
    );

    if (!isDesktop) return listView;

    final cs = Theme.of(context).colorScheme;
    final nudgeStep = (cardWidth + gap) * 4;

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
          return Material(
            color: cs.surfaceContainerHigh.withValues(alpha: 0.92),
            shape: CircleBorder(
              side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _nudge(direction, nudgeStep),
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
          );
        },
      );
    }

    return Stack(
      children: [
        listView,
        Positioned(
          left: 0,
          top: (avatarSize - 34) / 2 + 4,
          child: arrowButton(
            notifier: _canLeft,
            icon: Icons.chevron_left_rounded,
            tooltip: '向左翻页',
            direction: -1,
          ),
        ),
        Positioned(
          right: 0,
          top: (avatarSize - 34) / 2 + 4,
          child: arrowButton(
            notifier: _canRight,
            icon: Icons.chevron_right_rounded,
            tooltip: '向右翻页',
            direction: 1,
          ),
        ),
      ],
    );
  }
}

class _CastCard extends StatefulWidget {
  const _CastCard({
    required this.person,
    required this.emby,
    required this.avatarSize,
    required this.cardWidth,
    required this.nameSize,
    required this.roleSize,
  });

  final EmbyPerson person;
  final EmbyService emby;
  final double avatarSize;
  final double cardWidth;
  final double nameSize;
  final double roleSize;

  @override
  State<_CastCard> createState() => _CastCardState();
}

class _CastCardState extends State<_CastCard> {
  bool _hovered = false;

  String? _subtitleText() {
    final role = widget.person.role?.trim();
    if (role != null && role.isNotEmpty) return role;
    if (widget.person.isDirector) return '导演';
    if (widget.person.isWriter) return '编剧';
    return null;
  }

  void _openPerson() {
    final person = widget.person;
    if (person.id.isEmpty) return;
    context.push(
      Uri(
        path: '/person/${person.id}',
        queryParameters: {
          if (person.name.isNotEmpty) 'name': person.name,
          if (person.primaryImageTag != null &&
              person.primaryImageTag!.isNotEmpty)
            'tag': person.primaryImageTag!,
        },
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final person = widget.person;
    final size = widget.avatarSize;
    final isTv = context.isTvUi;
    final isDesktop = context.isDesktopUi && !isTv;
    final motion = AppMotion.animationsEnabled(context);

    String? imageUrl;
    if (person.id.isNotEmpty &&
        person.primaryImageTag != null &&
        person.primaryImageTag!.isNotEmpty) {
      imageUrl = widget.emby.posterUrl(
        person.id,
        tag: person.primaryImageTag,
        maxHeight: AppConfig.posterMaxHeight ~/ 2,
      );
    }

    final subtitle = _subtitleText();

    final avatar = AnimatedScale(
      scale: (motion && _hovered && isDesktop) ? 1.04 : 1.0,
      duration: AppMotion.effectiveDuration(context, AppMotion.fast),
      curve: AppMotion.decelerate,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          shape: BoxShape.circle,
          border: Border.all(
            color: _hovered
                ? cs.primary.withValues(alpha: 0.72)
                : cs.outlineVariant.withValues(alpha: 0.55),
            width: _hovered ? 1.5 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: imageUrl != null
            ? CachedNetworkImage(
                imageUrl: imageUrl,
                httpHeaders: widget.emby.imageAuthHeaders,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.25),
                memCacheHeight: AppConfig.posterMaxHeight ~/ 2,
                placeholder: (_, __) => Center(
                  child: Icon(
                    Icons.person_rounded,
                    size: size * 0.36,
                    color: cs.outlineVariant,
                  ),
                ),
                errorWidget: (_, __, ___) => Center(
                  child: Icon(
                    Icons.person_rounded,
                    size: size * 0.36,
                    color: cs.outlineVariant,
                  ),
                ),
              )
            : Center(
                child: Icon(
                  Icons.person_rounded,
                  size: size * 0.36,
                  color: cs.outlineVariant,
                ),
              ),
      ),
    );

    final content = SizedBox(
      width: widget.cardWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          avatar,
          const SizedBox(height: 8),
          Text(
            person.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: widget.nameSize,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: widget.roleSize,
                height: 1.35,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );

    if (person.id.isEmpty) return content;

    if (isTv) {
      return TvFocusRing(
        onActivate: _openPerson,
        borderRadius: AppRadius.md,
        onFocusChange: (focused) {
          if (focused) {
            Scrollable.ensureVisible(
              context,
              alignment: 0.5,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: content,
        ),
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: isDesktop ? (_) => setState(() => _hovered = true) : null,
      onExit: isDesktop ? (_) => setState(() => _hovered = false) : null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _openPerson,
          borderRadius: AppRadius.mdR,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: content,
          ),
        ),
      ),
    );
  }
}
