import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/emby/emby_media_item.dart';
import '../../providers/emby_provider.dart';
import '../../providers/home_hub_section_provider.dart';
import '../../providers/home_recommendation_provider.dart';
import '../../providers/settings_provider.dart';
import 'series_watch_anchor.dart';

/// Persists the locally observed episode watch anchor immediately so the series
/// detail screen can auto-locate without waiting for Emby or `/Shows/NextUp`.
void recordLocalSeriesWatchAnchor(
  ProviderContainer? container, {
  required EmbyMediaItem? item,
  required int positionTicks,
  int? runTimeTicks,
  bool forceCompleted = false,
}) {
  if (container == null || item == null) return;
  if (item.type != 'Episode') return;
  final seriesId = item.seriesId?.trim();
  if (seriesId == null || seriesId.isEmpty) return;

  final effectiveRuntime = runTimeTicks ?? item.runTimeTicks;
  final completed = forceCompleted ||
      isEpisodePositionCompleted(
        positionTicks: positionTicks,
        runTimeTicks: effectiveRuntime,
      );
  try {
    final userId = container.read(settingsServiceProvider).embyUserId;
    final anchor = SeriesWatchAnchor(
      seriesId: seriesId,
      episodeId: item.id,
      seasonId: item.seasonId,
      seasonNumber: item.parentIndexNumber,
      episodeNumber: item.indexNumber,
      positionTicks: completed ? 0 : positionTicks,
      runTimeTicks: effectiveRuntime,
      completed: completed,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      userId: userId,
    );
    unawaited(container.read(seriesWatchAnchorsProvider.notifier).record(anchor));
  } catch (_) {}
}

/// Refresh home and series detail lists after the player route pop settles.
///
/// Invalidating during [State.dispose] races the transition and can leave TV
/// home blank/crashed. When [waitFor] is provided (e.g. Emby stop-report
/// request), invalidation waits briefly for Emby to commit the final position
/// so refetched progress bars and NextUp / DatePlayed state are fresh.
void schedulePlayerHomeDataRefresh(
  ProviderContainer container, {
  String? seriesId,
  String? seasonId,
  Future<void>? waitFor,
}) {
  SchedulerBinding.instance.addPostFrameCallback((_) {
    unawaited(() async {
      if (waitFor != null) {
        try {
          await waitFor.timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
      try {
        container.invalidate(embyResumeProvider);
        container.invalidate(homeHubSectionProvider('recent'));
        container.invalidate(homeRecommendationProvider);
        final sid = seriesId?.trim();
        if (sid != null && sid.isNotEmpty) {
          container.invalidate(embySeriesWatchStateProvider(sid));
          container.invalidate(embyNextUpForSeriesProvider(sid));
          container.invalidate(embyItemProvider(sid));
        }
        final seasId = seasonId?.trim();
        if (seasId != null && seasId.isNotEmpty) {
          container.invalidate(embyEpisodesProvider(seasId));
        }
      } catch (_) {}
    }());
  });
}
