import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../logging/app_log.dart';
import '../../models/emby/emby_media_item.dart';
import '../../models/emby/emby_playback_info.dart';
import '../../services/emby_service.dart';
import 'external_cdn_headers.dart';
import 'netdisk_transport.dart';

/// Playback-start prewarming.
///
/// The dominant startup cost on a self-hosted setup is not the player: it is
/// the **round trips before the first byte**.
///
///  * `POST /Items/{id}/PlaybackInfo` can take seconds on a cold strm item
///    (the server resolves the pickcode server-side before it can answer).
///  * The strm target is a 307 chain that has to be walked to reach the CDN.
///
/// Both are item-scoped and side-effect free, so they can be moved out of the
/// critical path: as soon as the user shows intent (opening the detail page,
/// or the player screen's own bootstrap) we fire them in the background and
/// hand the completed futures to the player when it actually starts.
///
/// A warm entry is single-use ([take]) and expires quickly: signed CDN URLs,
/// play sessions and resume ticks all go stale.
abstract final class PlaybackPrewarm {
  /// How long a warmed entry stays usable. PlaybackInfo itself is cheap to
  /// re-fetch, but a stale signed CDN URL would 403 on the first byte.
  static const Duration ttl = Duration(seconds: 180);

  /// Upper bound on the CDN resolve; the player falls back to the Emby
  /// `/stream` 307 (still correct, one extra hop per range request).
  static const Duration _resolveBudget = Duration(seconds: 10);

  /// Upper bound on the edge probe; purely best-effort.
  static const Duration _probeBudget = Duration(seconds: 4);

  static const int _maxEntries = 8;

  /// `itemId@startTicks` → entry. Starts are keyed by ticks because Emby bakes
  /// `StartTimeTicks` into the returned stream URL for direct play.
  static final Map<String, WarmPlayback> _entries = {};

  static int _warmed = 0;
  static int _hits = 0;

  /// Number of prewarm requests started (diagnostics).
  static int get warmedCount => _warmed;

  /// Number of player bootstraps that reused a warm entry (diagnostics).
  static int get hitCount => _hits;

  /// Starts (or reuses) a background warm for [itemId].
  ///
  /// Never throws and never awaits: callers are UI code paths that must not be
  /// blocked by playback I/O. Safe to call repeatedly — one in-flight warm per
  /// `(itemId, ticks)` key.
  static WarmPlayback warm({
    required EmbyService emby,
    required String itemId,
    int startTimeTicks = 0,
    String reason = 'manual',
    bool prefetchHead = false,
  }) {
    final key = _key(itemId, startTimeTicks);
    final existing = _entries[key];
    if (existing != null && !existing.isExpired && !existing.failed) {
      AppLog.instance.d(
        'PlaybackPrewarm',
        'reuse itemId=$itemId ticks=$startTimeTicks reason=$reason '
            'age=${DateTime.now().difference(existing.warmedAt).inMilliseconds}ms',
      );
      return existing;
    }

    final info = emby.getPlaybackInfo(itemId, startTimeTicks: startTimeTicks);
    final item = emby.getItemForPlayer(itemId);
    final entry = WarmPlayback._(
      info: info,
      item: item,
      warmedAt: DateTime.now(),
    );

    // Mark failure instead of letting an unobserved error escape: the player
    // then simply issues the request itself.
    info.then<void>((_) {}, onError: (Object e) {
      entry.failed = true;
      AppLog.instance.w(
        'PlaybackPrewarm',
        'PlaybackInfo warm failed itemId=$itemId ticks=$startTimeTicks: $e',
      );
    });
    item.then<void>((_) {}, onError: (Object e) {
      entry.failed = true;
      AppLog.instance.d(
        'PlaybackPrewarm',
        'item warm failed itemId=$itemId: $e',
      );
    });

    // The CDN chain depends on PlaybackInfo only, so it starts the moment that
    // lands — not after the (often slower) item metadata call. Even mid-episode
    // resumes must read block #0 first (MKV/MP4 container header + total size),
    // so `prefetchHead` accelerates both fresh opens and resumes.
    entry.cdnUrl = info.then<String>((pb) async {
      if (!pb.strmViaEmbyStream) return pb.streamUrl;
      final resolved = await resolveCdn(
        emby,
        pb,
        prefetchHeadCacheKey:
            prefetchHead ? '$itemId/${pb.mediaSourceId}' : null,
      );
      return resolved ?? pb.streamUrl;
    }, onError: (Object _) => '');

    _entries[key] = entry;
    _warmed++;
    _trim();
    AppLog.instance.i(
      'PlaybackPrewarm',
      'warm itemId=$itemId ticks=$startTimeTicks reason=$reason',
    );
    return entry;
  }

  /// Consumes a warm entry for this exact start position, if one is fresh.
  static WarmPlayback? take(String itemId, int startTimeTicks) {
    final entry = _entries.remove(_key(itemId, startTimeTicks));
    if (entry == null) return null;
    if (entry.isExpired || entry.failed) return null;
    _hits++;
    return entry;
  }

  /// Resolves playback info + item metadata, reusing a prewarmed entry when
  /// available and falling back to two parallel Emby calls otherwise.
  ///
  /// The returned [PlaybackSeed.cdnUrlFuture] carries the resolved direct CDN
  /// URL for strm targets. It resolves to the Emby `/stream` URL when the
  /// resolve failed or is not a CDN, so callers can always pass it through the
  /// "pick a fresh CDN URL" helpers unchanged.
  static Future<PlaybackSeed> resolve({
    required EmbyService emby,
    required String itemId,
    required int startTimeTicks,
    String reason = 'player',
  }) async {
    final key = _key(itemId, startTimeTicks);
    final entry = _entries.remove(key);
    AppLog.instance.d(
      'PlaybackPrewarm',
      'resolve itemId=$itemId ticks=$startTimeTicks reason=$reason '
          'entry=${entry == null ? 'absent' : 'present'}',
    );
    final warm = entry != null && !entry.isExpired && !entry.failed ? entry : null;
    if (warm == null) {
      // A miss is the difference between "the tap warmed this exact item" and
      // "the player pays a cold PlaybackInfo again" (seconds on a strm server),
      // so it must be visible in the log together with the cached keys.
      AppLog.instance.i(
        'PlaybackPrewarm',
        'miss itemId=$itemId ticks=$startTimeTicks reason=$reason '
            'entry=${entry == null ? 'absent' : (entry.isExpired ? 'expired' : 'failed')} '
            'cached=${_entries.length}[${_entries.keys.join(',')}]',
      );
    }
    if (warm != null) {
      try {
        final results = await Future.wait<Object>([warm.info, warm.item]);
        AppLog.instance.i(
          'PlaybackPrewarm',
          'hit itemId=$itemId ticks=$startTimeTicks reason=$reason '
              'age=${DateTime.now().difference(warm.warmedAt).inMilliseconds}ms',
        );
        return PlaybackSeed(
          info: results[0] as EmbyPlaybackInfo,
          item: results[1] as EmbyMediaItem,
          cdnUrlFuture: warm.cdnUrl,
          fromWarm: true,
        );
      } catch (e) {
        AppLog.instance.w(
          'PlaybackPrewarm',
          'warm entry unusable itemId=$itemId, refetching: $e',
        );
      }
    }

    final infoFuture = emby.getPlaybackInfo(
      itemId,
      startTimeTicks: startTimeTicks,
    );
    final itemFuture = emby.getItemForPlayer(itemId);
    // Kick the CDN chain as soon as PlaybackInfo is in, without waiting for
    // the item metadata call that runs in parallel with it.
    final cdnFuture = infoFuture.then<String>((pb) async {
      if (!pb.strmViaEmbyStream) return pb.streamUrl;
      final resolved = await resolveCdn(emby, pb);
      return resolved ?? pb.streamUrl;
    }, onError: (Object _) => '');
    unawaited(cdnFuture.then<void>((_) {}, onError: (Object _) {}));

    final info = await infoFuture;
    final item = await itemFuture;
    return PlaybackSeed(
      info: info,
      item: item,
      cdnUrlFuture: cdnFuture,
      fromWarm: false,
    );
  }

  /// Walks the strm redirect chain to the direct CDN URL.
  ///
  /// Best-effort: returns `null` when the target is not a known netdisk CDN or
  /// the resolve failed/timed out. Also kicks a 1-byte edge probe so the CDN
  /// host is resolved and its TLS session is warm before the player asks for
  /// the first block.
  static Future<String?> resolveCdn(
    EmbyService emby,
    EmbyPlaybackInfo pb, {
    String? prefetchHeadCacheKey,
  }) async {
    try {
      final url = await emby.resolveExternalCdnUrl(pb.streamUrl).timeout(
            _resolveBudget,
          );
      if (!isExternalCdnPlaybackUrl(url)) return null;
      if (prefetchHeadCacheKey != null) {
        // Downloading block #0 warms DNS/TLS AND populates the transport cache
        // so an upcoming play or episode switch starts straight from local cache.
        unawaited(
          NetdiskTransport.instance.prewarmHead(
            upstreamUrl: url,
            headers: externalCdnPlaybackHttpHeadersForUrl(url),
            cacheKey: prefetchHeadCacheKey,
          ),
        );
      }
      // Note: Do NOT fire a throwaway `bytes=0-0` probe on a separate
      // HttpClient when opening immediately — that request sits outside
      // NetdiskTransport's rate gate, closes its socket immediately (no
      // keep-alive reuse), and races relay #1/#2 into `115 pmt 3-2` 403s.
      return url;
    } catch (e) {
      AppLog.instance.d('PlaybackPrewarm', 'cdn resolve failed: $e');
      return null;
    }
  }

  /// Best-effort 1-byte range request so DNS + TLS for the signed CDN host are
  /// established before the player opens the stream.
  static Future<void> warmCdnEdge(String url) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = _probeBudget;
      final req = await client.getUrl(Uri.parse(url)).timeout(_probeBudget);
      externalCdnPlaybackHttpHeadersForUrl(url).forEach(req.headers.set);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final resp = await req.close().timeout(_probeBudget);
      await resp.drain<void>().timeout(_probeBudget);
    } catch (_) {
      // A warm cache is an optimization; never surface probe failures.
    } finally {
      client?.close(force: true);
    }
  }

  /// Drops every entry. Called when the server/account changes.
  static void clear() {
    _entries.clear();
  }

  /// Test-only: inserts [entry] as if [warm] had produced it.
  @visibleForTesting
  static void debugPut(String itemId, int startTimeTicks, WarmPlayback entry) {
    _entries[_key(itemId, startTimeTicks)] = entry;
  }

  /// Test-only: current number of cached entries.
  @visibleForTesting
  static int get debugEntryCount => _entries.length;

  static void _trim() {
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  static String _key(String itemId, int ticks) => '$itemId@$ticks';
}

/// A pending (or completed) background warm.
class WarmPlayback {
  WarmPlayback._({
    required this.info,
    required this.item,
    required this.warmedAt,
  });

  /// Test-only construction (the cache must honour expiry / single use).
  @visibleForTesting
  factory WarmPlayback.forTest({
    required Future<EmbyPlaybackInfo> info,
    required Future<EmbyMediaItem> item,
    Future<String>? cdnUrl,
    DateTime? warmedAt,
  }) {
    return WarmPlayback._(
      info: info,
      item: item,
      warmedAt: warmedAt ?? DateTime.now(),
    )..cdnUrl = cdnUrl;
  }

  final Future<EmbyPlaybackInfo> info;
  final Future<EmbyMediaItem> item;
  final DateTime warmedAt;

  /// Direct CDN URL for strm targets; the Emby `/stream` URL otherwise.
  Future<String>? cdnUrl;

  bool failed = false;

  bool get isExpired =>
      DateTime.now().difference(warmedAt) > PlaybackPrewarm.ttl;
}

/// What a player screen needs to start, plus where it came from.
class PlaybackSeed {
  const PlaybackSeed({
    required this.info,
    required this.item,
    required this.cdnUrlFuture,
    required this.fromWarm,
  });

  final EmbyPlaybackInfo info;
  final EmbyMediaItem item;

  /// Resolved direct CDN URL for strm targets (see [PlaybackPrewarm.resolve]).
  final Future<String>? cdnUrlFuture;

  /// True when this came from [PlaybackPrewarm.take] instead of fresh calls.
  final bool fromWarm;
}
