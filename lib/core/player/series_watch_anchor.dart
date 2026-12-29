import '../../models/emby/emby_media_item.dart';

/// Classification of the episode automatically targeted when entering a series.
enum SeriesLocateKind {
  /// User left off mid-episode (resumable playback position).
  inProgress,

  /// User finished the previous episode and an immediate next unwatched
  /// episode is available.
  nextEpisode,

  /// User finished this episode and there is no immediate next unwatched
  /// episode (e.g. caught up to the latest aired episode, or rewatching an
  /// earlier episode).
  lastWatched,
}

extension SeriesLocateKindLabel on SeriesLocateKind {
  String get badgeLabel => switch (this) {
        SeriesLocateKind.inProgress => '继续观看',
        SeriesLocateKind.nextEpisode => '下一集',
        SeriesLocateKind.lastWatched => '上次看到',
      };
}

/// Locally persisted watch anchor for a single TV series.
class SeriesWatchAnchor {
  const SeriesWatchAnchor({
    required this.seriesId,
    required this.episodeId,
    required this.updatedAtMs,
    this.seasonId,
    this.seasonNumber,
    this.episodeNumber,
    this.positionTicks = 0,
    this.runTimeTicks,
    this.completed = false,
    this.userId,
  });

  final String seriesId;
  final String episodeId;
  final String? seasonId;
  final int? seasonNumber;
  final int? episodeNumber;
  final int positionTicks;
  final int? runTimeTicks;
  final bool completed;
  final int updatedAtMs;
  final String? userId;

  Map<String, dynamic> toJson() => {
        'seriesId': seriesId,
        'episodeId': episodeId,
        if (seasonId != null) 'seasonId': seasonId,
        if (seasonNumber != null) 'seasonNumber': seasonNumber,
        if (episodeNumber != null) 'episodeNumber': episodeNumber,
        'positionTicks': positionTicks,
        if (runTimeTicks != null) 'runTimeTicks': runTimeTicks,
        'completed': completed,
        'updatedAtMs': updatedAtMs,
        if (userId != null) 'userId': userId,
      };

  static SeriesWatchAnchor? fromJson(Map<String, dynamic> json) {
    final seriesId = (json['seriesId'] as String?)?.trim() ?? '';
    final episodeId = (json['episodeId'] as String?)?.trim() ?? '';
    if (seriesId.isEmpty || episodeId.isEmpty) return null;
    final seasonIdRaw = (json['seasonId'] as String?)?.trim();
    final userIdRaw = (json['userId'] as String?)?.trim();
    return SeriesWatchAnchor(
      seriesId: seriesId,
      episodeId: episodeId,
      seasonId: (seasonIdRaw != null && seasonIdRaw.isNotEmpty)
          ? seasonIdRaw
          : null,
      seasonNumber: (json['seasonNumber'] as num?)?.toInt(),
      episodeNumber: (json['episodeNumber'] as num?)?.toInt(),
      positionTicks: (json['positionTicks'] as num?)?.toInt() ?? 0,
      runTimeTicks: (json['runTimeTicks'] as num?)?.toInt(),
      completed: json['completed'] == true,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      userId: (userIdRaw != null && userIdRaw.isNotEmpty) ? userIdRaw : null,
    );
  }
}

/// Remote watch state fetched from Emby for a series.
class SeriesRemoteWatchState {
  const SeriesRemoteWatchState({
    this.lastPlayedEpisode,
    this.nextUpEpisode,
  });

  /// Most recently played episode by Emby `DatePlayed DESC` (even if finished
  /// and no next episode exists).
  final EmbyMediaItem? lastPlayedEpisode;

  /// Emby `/Shows/NextUp` suggestion (may be null once caught up).
  final EmbyMediaItem? nextUpEpisode;
}

/// Final resolved auto-locate target for a series detail page.
class SeriesLocateTarget {
  const SeriesLocateTarget({
    required this.episodeId,
    required this.kind,
    this.seasonId,
    this.seasonNumber,
    this.episodeNumber,
    this.episode,
  });

  final String episodeId;
  final String? seasonId;
  final int? seasonNumber;
  final int? episodeNumber;
  final SeriesLocateKind kind;
  final EmbyMediaItem? episode;

  String get anchorKey => '${seasonId ?? ''}:$episodeId:${kind.name}';
}

/// Threshold above which an episode is treated as completed rather than mid-way.
const double kSeriesAnchorCompletionFraction = 0.92;

/// Tolerance for local vs Emby timestamp comparison when the same device just
/// reported playback stop (network latency / clock skew).
const int kSeriesAnchorLocalToleranceMs = 5000;

/// Whether [positionTicks] / [runTimeTicks] indicates an episode has been
/// watched to completion.
bool isEpisodePositionCompleted({
  required int positionTicks,
  int? runTimeTicks,
}) {
  if (runTimeTicks == null || runTimeTicks <= 0) return false;
  return positionTicks >= (runTimeTicks * kSeriesAnchorCompletionFraction);
}

/// Whether an Emby episode has any watch history at all.
bool embyEpisodeHasWatchHistory(EmbyMediaItem ep) {
  return ep.lastPlayedDate != null ||
      ep.userDataPlayed == true ||
      (ep.userDataPlaybackPositionTicks ?? 0) > 0;
}

/// Whether an Emby episode is currently mid-progress (resumable, not finished).
///
/// Note: Emby can mark `Played: true` even while keeping a non-zero
/// `PlaybackPositionTicks` (e.g. 51% or 83% on a re-watch or mid-episode stop),
/// so progress must be checked before `userDataPlayed`.
bool embyEpisodeIsInProgress(EmbyMediaItem ep) {
  final pos = ep.userDataPlaybackPositionTicks ?? 0;
  if (pos <= 0) return false;
  final pct = ep.userDataPlayedPercentage;
  if (pct != null) {
    final normalized = pct > 0 && pct <= 1.0 ? pct * 100.0 : pct;
    return normalized < kSeriesAnchorCompletionFraction * 100.0;
  }
  final rt = ep.runTimeTicks;
  if (rt != null && rt > 0) {
    return pos < rt * kSeriesAnchorCompletionFraction;
  }
  return true;
}

bool _embyEpisodeIsCompleted(EmbyMediaItem ep) {
  if (embyEpisodeIsInProgress(ep)) return false;
  if (ep.userDataPlayed == true) return true;
  final pct = ep.userDataPlayedPercentage;
  if (pct != null) {
    final normalized = pct > 0 && pct <= 1.0 ? pct * 100.0 : pct;
    return normalized >= kSeriesAnchorCompletionFraction * 100.0;
  }
  final pos = ep.userDataPlaybackPositionTicks ?? 0;
  return isEpisodePositionCompleted(
    positionTicks: pos,
    runTimeTicks: ep.runTimeTicks,
  );
}

bool _isImmediateNextEpisode({
  required String lastEpisodeId,
  required String? lastSeasonId,
  required int? lastSeasonNumber,
  required int? lastEpisodeNumber,
  required EmbyMediaItem candidate,
  List<EmbyMediaItem>? currentSeasonEpisodes,
}) {
  if (candidate.id == lastEpisodeId) return false;

  // 1. Check sorted episode list in the current season (handles gaps like E10 -> E12).
  if (currentSeasonEpisodes != null && currentSeasonEpisodes.isNotEmpty) {
    final sorted = [...currentSeasonEpisodes]
      ..sort((a, b) => (a.indexNumber ?? 1 << 20).compareTo(b.indexNumber ?? 1 << 20));
    final idx = sorted.indexWhere((e) => e.id == lastEpisodeId);
    if (idx >= 0 && idx + 1 < sorted.length) {
      if (sorted[idx + 1].id == candidate.id) return true;
    }
  }

  final sameSeason = (lastSeasonId != null &&
          candidate.seasonId != null &&
          lastSeasonId == candidate.seasonId) ||
      (lastSeasonNumber != null &&
          candidate.parentIndexNumber != null &&
          lastSeasonNumber == candidate.parentIndexNumber);

  // 2. Same season, next episode number.
  if (sameSeason &&
      lastEpisodeNumber != null &&
      candidate.indexNumber != null &&
      candidate.indexNumber == lastEpisodeNumber + 1) {
    return true;
  }

  // 3. Next numbered season, episode 1.
  if (lastSeasonNumber != null &&
      candidate.parentIndexNumber != null &&
      candidate.parentIndexNumber == lastSeasonNumber + 1 &&
      (candidate.indexNumber == null || candidate.indexNumber == 1)) {
    return true;
  }

  return false;
}

EmbyMediaItem? _findNextUnwatchedInSeason(
  List<EmbyMediaItem>? episodes,
  String lastEpisodeId,
) {
  if (episodes == null || episodes.isEmpty) return null;
  final sorted = [...episodes]
    ..sort((a, b) => (a.indexNumber ?? 1 << 20).compareTo(b.indexNumber ?? 1 << 20));
  final idx = sorted.indexWhere((e) => e.id == lastEpisodeId);
  if (idx < 0 || idx + 1 >= sorted.length) return null;
  final next = sorted[idx + 1];
  if (embyEpisodeIsInProgress(next) || next.userDataPlayed != true) {
    return next;
  }
  return null;
}

/// Resolves which season & episode a series detail page should auto-locate to.
///
/// Merges local device watch memory ([localAnchor]) with Emby server state
/// ([remote]), preferring whichever watch timestamp is newer so both instant
/// same-device return and cross-device sync work reliably.
///
/// Key guarantees:
/// - Never loses position when the latest episode is finished (Emby NextUp empty).
/// - Never jumps to an unrelated season/episode when rewatching an earlier episode.
/// - Advances to the immediate next unwatched episode when the last watched
///   episode was completed and a sequel exists.
SeriesLocateTarget? resolveSeriesLocateTarget({
  SeriesWatchAnchor? localAnchor,
  SeriesRemoteWatchState? remote,
  List<EmbyMediaItem>? currentSeasonEpisodes,
}) {
  final validLocal =
      (localAnchor != null && localAnchor.episodeId.trim().isNotEmpty)
          ? localAnchor
          : null;
  final rawRemoteLast = remote?.lastPlayedEpisode;
  final validRemoteLast =
      (rawRemoteLast != null && embyEpisodeHasWatchHistory(rawRemoteLast))
          ? rawRemoteLast
          : null;
  final remoteNextUp = remote?.nextUpEpisode;

  // Step 1: pick the authoritative "last watched" episode between local and Emby.
  final bool useLocal;
  if (validLocal != null && validRemoteLast != null) {
    final remoteMs =
        validRemoteLast.lastPlayedDate?.millisecondsSinceEpoch ?? 0;
    useLocal =
        remoteMs <= 0 || validLocal.updatedAtMs >= remoteMs - kSeriesAnchorLocalToleranceMs;
  } else if (validLocal != null) {
    useLocal = true;
  } else if (validRemoteLast != null) {
    useLocal = false;
  } else {
    // Neither local nor Emby DatePlayed has history; fall back to Emby NextUp.
    if (remoteNextUp == null) return null;
    return SeriesLocateTarget(
      episodeId: remoteNextUp.id,
      seasonId: remoteNextUp.seasonId,
      seasonNumber: remoteNextUp.parentIndexNumber,
      episodeNumber: remoteNextUp.indexNumber,
      kind: embyEpisodeIsInProgress(remoteNextUp)
          ? SeriesLocateKind.inProgress
          : SeriesLocateKind.nextEpisode,
      episode: remoteNextUp,
    );
  }

  final String lastEpisodeId;
  final String? lastSeasonId;
  final int? lastSeasonNumber;
  final int? lastEpisodeNumber;
  final bool lastCompleted;
  final EmbyMediaItem? lastEpisodeItem;

  if (useLocal) {
    final a = validLocal!;
    lastEpisodeId = a.episodeId;
    lastSeasonId = a.seasonId ??
        (validRemoteLast?.id == a.episodeId ? validRemoteLast?.seasonId : null);
    lastSeasonNumber = a.seasonNumber ??
        (validRemoteLast?.id == a.episodeId
            ? validRemoteLast?.parentIndexNumber
            : null);
    lastEpisodeNumber = a.episodeNumber ??
        (validRemoteLast?.id == a.episodeId
            ? validRemoteLast?.indexNumber
            : null);
    lastCompleted = a.completed;
    lastEpisodeItem = validRemoteLast?.id == a.episodeId
        ? validRemoteLast
        : currentSeasonEpisodes
            ?.where((e) => e.id == a.episodeId)
            .firstOrNull;
  } else {
    final ep = validRemoteLast!;
    lastEpisodeId = ep.id;
    lastSeasonId = ep.seasonId;
    lastSeasonNumber = ep.parentIndexNumber;
    lastEpisodeNumber = ep.indexNumber;
    lastCompleted = _embyEpisodeIsCompleted(ep);
    lastEpisodeItem = ep;
  }

  // Step 2: mid-episode → stay on that episode.
  if (!lastCompleted) {
    return SeriesLocateTarget(
      episodeId: lastEpisodeId,
      seasonId: lastSeasonId,
      seasonNumber: lastSeasonNumber,
      episodeNumber: lastEpisodeNumber,
      kind: SeriesLocateKind.inProgress,
      episode: lastEpisodeItem,
    );
  }

  // Step 3: completed → advance to immediate next unwatched episode if one exists.
  if (remoteNextUp != null &&
      _isImmediateNextEpisode(
        lastEpisodeId: lastEpisodeId,
        lastSeasonId: lastSeasonId,
        lastSeasonNumber: lastSeasonNumber,
        lastEpisodeNumber: lastEpisodeNumber,
        candidate: remoteNextUp,
        currentSeasonEpisodes: currentSeasonEpisodes,
      ) &&
      (embyEpisodeIsInProgress(remoteNextUp) ||
          remoteNextUp.userDataPlayed != true)) {
    return SeriesLocateTarget(
      episodeId: remoteNextUp.id,
      seasonId: remoteNextUp.seasonId,
      seasonNumber: remoteNextUp.parentIndexNumber,
      episodeNumber: remoteNextUp.indexNumber,
      kind: embyEpisodeIsInProgress(remoteNextUp)
          ? SeriesLocateKind.inProgress
          : SeriesLocateKind.nextEpisode,
      episode: remoteNextUp,
    );
  }

  final nextLocal = _findNextUnwatchedInSeason(
    currentSeasonEpisodes,
    lastEpisodeId,
  );
  if (nextLocal != null) {
    return SeriesLocateTarget(
      episodeId: nextLocal.id,
      seasonId: nextLocal.seasonId ?? lastSeasonId,
      seasonNumber: nextLocal.parentIndexNumber ?? lastSeasonNumber,
      episodeNumber: nextLocal.indexNumber,
      kind: embyEpisodeIsInProgress(nextLocal)
          ? SeriesLocateKind.inProgress
          : SeriesLocateKind.nextEpisode,
      episode: nextLocal,
    );
  }

  // Step 4: completed and no immediate next unwatched episode → locate right
  // on the finished episode so the user never gets bounced back to Episode 1.
  return SeriesLocateTarget(
    episodeId: lastEpisodeId,
    seasonId: lastSeasonId,
    seasonNumber: lastSeasonNumber,
    episodeNumber: lastEpisodeNumber,
    kind: SeriesLocateKind.lastWatched,
    episode: lastEpisodeItem,
  );
}
