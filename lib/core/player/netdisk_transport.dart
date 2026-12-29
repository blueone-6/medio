import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../logging/app_log.dart';
import 'external_cdn_headers.dart';
import 'netdisk_block_cache.dart';
import 'netdisk_range_plan.dart';
import 'netdisk_recovery.dart';
import 'netdisk_stale_reader.dart';
import 'netdisk_types.dart';

/// Localhost HTTP transport for **all** netdisk / strm playback.
///
/// The player opens a stable `http://127.0.0.1:<port>/<id>` URL; the transport
/// fetches block-aligned byte ranges from the real upstream so it can:
///   * turn open-ended requests into bounded ranges (Quark throttling);
///   * inject per-CDN headers (115 hotlink Referer, Quark UA-only);
///   * follow 307/302 redirects itself (no player-side emby_307 branch);
///   * transparently re-resolve an expired signed URL and retry the segment;
///   * serve/reuse bytes from an on-disk block cache.
///
/// The real upstream URL (with its signed token) never reaches the player.
class NetdiskTransport {
  NetdiskTransport._();

  static final NetdiskTransport instance = NetdiskTransport._();

  /// Monotonic id for relay diagnostics (see `_stream`).
  static int _relaySeq = 0;

  /// Upstream chunk / cache block size for 115 and default CDNs.
  static const int chunkSize = 4 * 1024 * 1024;

  /// Upstream chunk / cache block size for Quark CDN.
  ///
  /// Quark caps single-connection throughput at ~18–21 Mbps (4 MiB takes
  /// 1.6–1.9 s vs ~0.85 s for 2 MiB), so smaller blocks halve cold-start and
  /// seek wait while keeping cache overhead low.
  static const int quarkChunkSize = 2 * 1024 * 1024;

  /// Concurrent upstream fetches allowed per Quark file.
  ///
  /// Unlike 115 (`115 pmt` burst 403 at 4× simultaneous), Quark accepts 4
  /// simultaneous range requests with zero errors and lifts aggregate speed
  /// from ~19 Mbps (1 conn) to ~52 Mbps (4 conns).
  static const int quarkCdnConcurrency = 4;

  /// Minimum intra-block byte offset at which the first uncached block of an
  /// open-ended seek/resume streams directly from `pos` to `blockEnd` instead
  /// of downloading and discarding `blockStart..pos-1`.
  static const int seekHeadDirectMinOffsetBytes = 128 * 1024;

  /// Returns the CDN-specific transport policy for [url].
  static NetdiskCdnPolicy policyForUrl(String url) {
    switch (classifyExternalCdnUrl(url)) {
      case ExternalCdnKind.p115:
        return const NetdiskCdnPolicy(
          blockSize: chunkSize,
          maxConcurrent: throttledCdnConcurrency,
          startSpacing: throttledCdnStartSpacing,
          probeTotalBeforeTail: false,
          allowPriorityBurst: false,
        );
      case ExternalCdnKind.quark:
        return const NetdiskCdnPolicy(
          blockSize: quarkChunkSize,
          maxConcurrent: quarkCdnConcurrency,
          startSpacing: Duration.zero,
          probeTotalBeforeTail: true,
          allowPriorityBurst: true,
        );
      case ExternalCdnKind.none:
        return const NetdiskCdnPolicy(
          blockSize: chunkSize,
          maxConcurrent: maxInflightPerFile,
          startSpacing: Duration.zero,
          probeTotalBeforeTail: false,
          allowPriorityBurst: true,
        );
    }
  }

  /// Best-effort background prefetch of block #0 (`bytes=0-<blockSize-1>`) for
  /// an upcoming episode so episode switches land straight from cache (<300ms)
  /// and already know the file's total length for tail probes.
  ///
  /// Deduplicated via [_inflight]: if the user switches episodes while this
  /// prewarm is still downloading, the new player joins the same fetch instead
  /// of pulling block #0 twice. Never throws.
  Future<void> prewarmHead({
    required String upstreamUrl,
    Map<String, String>? headers,
    required String cacheKey,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final policy = policyForUrl(upstreamUrl);
    final storageKey = policy.storageCacheKey(cacheKey);
    final blockKey = _blockKey(storageKey, 0);
    if (_inflight.containsKey(blockKey) || _recent.containsKey(blockKey)) {
      return;
    }
    if (_cacheUsable && await cache!.exists(storageKey, 0)) {
      final cachedTotal = await cache?.readTotal(storageKey);
      if (cachedTotal != null && cachedTotal > 0) {
        _knownTotals[cacheKey] = cachedTotal;
      }
      return;
    }

    final end = policy.blockSize - 1;
    final completer = Completer<_BlockOutcome>();
    _inflight[blockKey] = completer.future;
    _inflightByKey[cacheKey] = (_inflightByKey[cacheKey] ?? 0) + 1;

    HttpClient? client;
    _BlockOutcome outcome = _BlockOutcome.failed(null);
    try {
      final startedAt = DateTime.now();
      client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = _connectTimeout;
      final req = await client.getUrl(Uri.parse(upstreamUrl)).timeout(timeout);
      (headers ?? const {}).forEach(req.headers.set);
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-$end');
      final upResp = await req.close().timeout(timeout);
      if (upResp.statusCode == HttpStatus.partialContent) {
        final declared = parseContentRangeHeader(
          upResp.headers.value(HttpHeaders.contentRangeHeader),
        );
        final bytes = await _collectBytes(upResp).timeout(timeout);
        final expectedLen = declared?.length ?? (end + 1);
        if ((declared == null || declared.start == 0) &&
            bytes.length >= expectedLen) {
          final block = bytes.length == expectedLen
              ? bytes
              : Uint8List.sublistView(bytes, 0, expectedLen);
          final resolvedTotal = declared?.total;
          await cache?.write(storageKey, 0, block);
          if (resolvedTotal != null && resolvedTotal > 0) {
            _knownTotals.remove(cacheKey);
            _knownTotals[cacheKey] = resolvedTotal;
            while (_knownTotals.length > _knownTotalsCap) {
              _knownTotals.remove(_knownTotals.keys.first);
            }
            unawaited(cache?.writeTotal(storageKey, resolvedTotal));
          }
          outcome = _BlockOutcome.ranged(
            block,
            resolvedTotal,
            upResp.headers.contentType,
          );
          if (!_cacheUsable) _remember(blockKey, outcome);
          final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
          AppLog.instance.i(
            'NetdiskTransport',
            'prewarmHead ok cacheKey=$cacheKey bytes=${block.length} '
                'total=$resolvedTotal in ${elapsedMs}ms',
          );
        }
      } else {
        unawaited(upResp.drain<void>().catchError((_) {}));
      }
    } catch (e) {
      AppLog.instance.d('NetdiskTransport', 'prewarmHead failed $cacheKey: $e');
    } finally {
      client?.close(force: true);
      _inflight.remove(blockKey);
      final n = (_inflightByKey[cacheKey] ?? 1) - 1;
      if (n <= 0) {
        _inflightByKey.remove(cacheKey);
      } else {
        _inflightByKey[cacheKey] = n;
      }
      if (!completer.isCompleted) {
        completer.complete(outcome);
      }
    }
  }

  /// Blocks fetched ahead of the serving position, per connection.
  ///
  /// The netdisk CDNs throttle per connection (~10–13 Mbps observed), so the
  /// serial "fetch a block, then serve" loop tops out at one connection's budget
  /// no matter how much link headroom exists. Fetching the next blocks while
  /// the player consumes the current one hides that round-trip and, just as
  /// importantly, keeps several connections in flight: with the abandoned
  /// readers now throttled (see [_sweepStaleReaders]) a single 4K playback
  /// stream is the only consumer left, and the window depth is what sets its
  /// throughput. Measured after the seek fix: 2 blocks ahead held ~28 Mbps —
  /// exactly the remux's bitrate, so the buffer stayed flat and rebuffered.
  static const int prefetchDepth = 4;

  /// Prefetch depth while a route is still starting up.
  ///
  /// A cold open makes the player open several readers at once (header, index
  /// at the tail, resume position). With depth 4 each of them also queues four
  /// blocks of lookahead, so a slow CDN is asked for ~16 blocks while the user
  /// is waiting for the two that gate the first frame. Depth 1 during the
  /// startup window converges that; steady-state playback gets the full window
  /// once the grace expires.
  static const int startupPrefetchDepth = 1;

  /// How long after registration a route counts as "starting up".
  @visibleForTesting
  static Duration startupPrefetchGrace = const Duration(seconds: 12);

  /// Cap on concurrent upstream fetches for one file (serving fetch + the
  /// prefetch window). Multiple player connections to the same file share
  /// this budget through the single-flight map below.
  ///
  /// Sized for the serving fetch plus one connection's whole prefetch window
  /// ([prefetchDepth]), with headroom for an audio track or a re-bootstrap
  /// while the old route is still winding down. The netdisk CDN throttles per
  /// connection, so this cap is what sets the aggregate ceiling.
  static const int maxInflightPerFile = 8;

  /// Total queued prefetches dropped because the reader moved to a new
  /// position. Diagnostics only.
  int get cancelledPrefetchCount => _routes.values.fold(
        0,
        (sum, route) => sum + route.gate.cancelledPrefetchCount,
      );

  /// How many position jumps asked the gate to drop queued prefetches.
  int get prefetchCancelCalls => _routes.values.fold(
        0,
        (sum, route) => sum + route.gate.prefetchCancelCalls,
      );

  /// Upstream requests a 115 signed URL accepts at once, and the minimum delay
  /// between two request *starts* on it (see [_fetchBlock]).
  ///
  /// Measured against real 115 items: 8 simultaneous 4 MiB ranges got 6
  /// `115 pmt` rejections; the same ranges staggered by 300 ms all succeeded.
  /// Three in flight still delivers ~24 Mbps on a link where one connection
  /// gets ~8 Mbps (measured on the phone), enough for a 4K remux, while staying
  /// under the burst threshold. A route that still trips the limit backs off
  /// via [_FetchGate.penalize].
  static const int throttledCdnConcurrency = 3;
  static const Duration throttledCdnStartSpacing = Duration(milliseconds: 260);
  static const Duration throttledCdnMaxStartSpacing = Duration(milliseconds: 700);

  /// Retries for a `115 pmt` rate-limit rejection before the block is failed.
  static const int maxRateLimitRetries = 3;

  /// Upstream response-header timeout for one range request.
  ///
  /// A CDN edge occasionally accepts the TCP connection and then never answers
  /// (115 cold-storage misses did this three times in one session, wedging the
  /// whole route). Healthy header latency on the same phone network measured
  /// 200-230 ms, so 8 s is generous while still turning a dead edge into a
  /// cheap retry instead of a frozen spinner.
  static const Duration responseHeadersTimeout = Duration(seconds: 8);

  /// Upstream body inactivity timeout: a range that stops sending bytes for this
  /// long is treated as a failed fetch and retried.
  static const Duration bodyIdleTimeout = Duration(seconds: 20);

  /// Recently completed fetches kept when the disk cache is off, so a block
  /// prefetched by an eager connection is not re-fetched by a connection that
  /// reaches it after its future was dropped. Shared by every reader (block
  /// content is immutable); evicted LRU once [_recentCap] is exceeded.
  ///
  /// Sized to hold the whole prefetch window ([prefetchDepth] per active
  /// connection): evicting an unconsumed prefetched block would re-fetch it.
  static const int _recentCap = 12;

  /// Distance from the newest reader of the same file beyond which an older
  /// reader counts as one the player has moved away from.
  @visibleForTesting
  static int staleDistanceBytes = 64 * 1024 * 1024;

  /// Offset jump that counts as "the user seeked": queued prefetches of the
  /// previous position are dropped at that point.
  @visibleForTesting
  static int seekPrefetchResetBytes = 16 * 1024 * 1024;

  /// How long both the newest and the judged reader must have been alive
  /// before the stale rule applies. Covers the Matroska header/tail probes,
  /// which finish in well under a second.
  @visibleForTesting
  static Duration staleGrace = const Duration(seconds: 6);

  /// Delay inserted before each block of a stale reader.
  ///
  /// Throttled rather than closed: a load the player still (mis)uses would
  /// surface as a network error, while one it abandoned simply stops
  /// competing for the per-connection CDN budget. 4 MB / 8 s ≈ 4 Mbps.
  @visibleForTesting
  static Duration staleBlockDelay = const Duration(seconds: 8);

  /// How long a reader may stay stale before the relay is closed outright.
  ///
  /// Player-side logs proved the abandoned loads are dead on the client
  /// (`DataSource.close()` 26–79 ms after opening, zero bytes read) while the
  /// socket stays open and keeps draining our open-ended response, so nothing
  /// ever errors out on our side. After this long the relay is pure waste and
  /// is dropped; the grace above keeps a genuinely concurrent reader (a second
  /// track, a player that seeks and reopens) unharmed.
  @visibleForTesting
  static Duration staleDropAfter = const Duration(seconds: 30);

  /// How often [_sweepStaleReaders] re-evaluates the readers of a file.
  @visibleForTesting
  static Duration staleSweepInterval = const Duration(seconds: 2);

  static const Duration _connectTimeout = Duration(seconds: 15);
  static const int maxRefreshAttempts = 2;

  /// Retries for a 206 whose body is shorter than its own `Content-Range`.
  ///
  /// The old code accepted whatever arrived and then stopped the relay at the
  /// first short block, which surfaced as an unexplained stall; a truncated
  /// body also used to be cached and replayed. Retrying the same range is safe
  /// because block bytes are immutable.
  static const int maxShortBlockRetries = 2;
  static const Duration shortBlockRetryDelay = Duration(milliseconds: 200);

  HttpServer? _server;
  int _nextRouteId = 1;
  final Map<String, _Route> _routes = {};

  /// In-flight upstream fetches, keyed per file block. Concurrent player
  /// connections (and the prefetcher) join the same future instead of
  /// downloading identical bytes twice — that duplicate fetching measured
  /// ~2.2x in the field and burned most of the CDN budget.
  final Map<String, Future<_BlockOutcome>> _inflight = {};
  final Map<String, _LiveBlockBuffer> _liveStreams = {};
  final Map<String, int> _inflightByKey = {};
  final Map<String, _BlockOutcome> _recent = {};

  /// Active relays per file (`cacheKey`), for telling one player from several.
  ///
  /// A remux is read by a single ExoPlayer extractor, so a file with two live
  /// relays is either a seek/re-bootstrap overlap or a zombie reader — the
  /// difference decides whether surplus CDN bandwidth is wasted. Keyed by
  /// [cacheKey] rather than route id because a re-bootstrap registers a new
  /// route for the same file.
  final Map<String, Map<int, _RelayState>> _activeRelays = {};

  /// Last known total entity size per [cacheKey], shared across relays and
  /// re-registered routes so tail probes (MP4 `moov` / MKV `Cues`) clamp their
  /// upstream `Range` end instead of overshooting EOF (which hangs Quark PDS).
  final Map<String, int> _knownTotals = {};
  static const int _knownTotalsCap = 256;

  Timer? _staleSweeper;

  /// Disk block cache; null (or a disabled cache) means no persistence.
  NetdiskBlockCache? cache;

  bool get _cacheUsable => cache?.enabled ?? false;

  static String _blockKey(String cacheKey, int blockIndex) =>
      '$cacheKey|$blockIndex';

  /// Registers [upstreamUrl] and returns the localhost URL to hand the player.
  ///
  /// [redirectUrl] is the stable server stream URL that 307s to a *fresh* signed
  /// URL per request. It is kept as a fallback for the case where the
  /// pre-resolved [upstreamUrl] expires: re-resolving can return the same dead
  /// URL (the server caches its redirect for minutes), whereas retrying through
  /// the redirecting URL mints a new one immediately.
  Future<String> register({
    required String upstreamUrl,
    Map<String, String>? headers,
    required String cacheKey,
    String? redirectUrl,
    Future<ResolvedStreamTarget> Function()? refresh,
  }) async {
    final server = await _ensureServer();
    final id = '${_nextRouteId++}';
    final policy = policyForUrl(upstreamUrl);
    final route = _Route(
      id: int.parse(id),
      upstreamUrl: upstreamUrl,
      headers: headers ?? const {},
      cacheKey: cacheKey,
      policy: policy,
      redirectUrl: redirectUrl,
      refresh: refresh,
    );
    final knownTotal = _knownTotals[cacheKey];
    if (knownTotal != null) {
      route.setTotal(knownTotal);
    }
    _routes[id] = route;
    final local = 'http://127.0.0.1:${server.port}/$id';
    AppLog.instance.i(
      'NetdiskTransport',
      'route $id registered (proxy=$local block=${policy.blockSize ~/ 1024}KB '
          'conc=${policy.maxConcurrent} gap=${policy.startSpacing.inMilliseconds}ms)',
    );
    return local;
  }

  /// Drops the route behind [localUrl], if any.
  ///
  /// Also aborts the route's in-flight upstream fetches: the player is
  /// replacing this route (stall recovery / re-open), and a zombie relay that
  /// keeps downloading duplicates the new route's blocks.
  void unregister(String localUrl) {
    final segments = Uri.tryParse(localUrl)?.pathSegments;
    if (segments == null || segments.isEmpty) return;
    final route = _routes.remove(segments.first);
    if (route != null) {
      route.disposeClient();
      AppLog.instance
          .d('NetdiskTransport', 'route ${segments.first} unregistered');
    }
  }

  /// Closes the localhost server and clears all routes (shutdown / tests).
  Future<void> dispose() async {
    for (final route in _routes.values) {
      route.disposeClient();
    }
    _routes.clear();
    _inflight.clear();
    for (final live in _liveStreams.values) {
      live.finish(succeeded: false);
    }
    _liveStreams.clear();
    _inflightByKey.clear();
    _recent.clear();
    _activeRelays.clear();
    _knownTotals.clear();
    _staleSweeper?.cancel();
    _staleSweeper = null;
    final server = _server;
    _server = null;
    if (server != null) await server.close(force: true);
  }

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    _server = server;
    server.listen(
      (req) => unawaited(_onRequest(req)),
      onError: (Object e) =>
          AppLog.instance.w('NetdiskTransport', 'server error: $e'),
    );
    AppLog.instance
        .i('NetdiskTransport', 'listening on 127.0.0.1:${server.port}');
    return server;
  }

  Future<void> _onRequest(HttpRequest req) async {
    final segments = req.uri.pathSegments;
    final route = segments.isEmpty ? null : _routes[segments.first];
    if (route == null) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    if (req.method != 'GET' && req.method != 'HEAD') {
      req.response.statusCode = HttpStatus.methodNotAllowed;
      await req.response.close();
      return;
    }
    await _stream(req, route);
  }

  Future<void> _stream(HttpRequest req, _Route route) async {
    final resp = req.response;
    final isHead = req.method == 'HEAD';
    final clientReq = resolveRangeRequest(
      req.headers.value(HttpHeaders.rangeHeader),
      null,
    );
    final requestedEnd = clientReq.end;
    var pos = clientReq.start;

    // Relay diagnostics: high-bitrate remuxes (40 Mbps+) stall when the phone
    // cannot sustain the bitrate, and the player only reports "rebuffering".
    // Logging the achieved throughput and slow upstream block fetches makes the
    // real bottleneck visible in the app log / diagnostics screen.
    final relayStartedAt = DateTime.now();
    var relayBytes = 0;
    var blocksServed = 0;
    var cacheHits = 0;
    var lastThroughputLogBytes = 0;
    final relayId = ++_relaySeq;
    final clientPort = req.connectionInfo?.remotePort ?? 0;
    AppLog.instance.i(
      'NetdiskTransport',
      'relay #$relayId start range=${req.headers.value(HttpHeaders.rangeHeader) ?? '-'} '
          'client=$clientPort upstream=${AppLog.redactUrl(route.upstreamUrl)}',
    ); // logcat-visible (the AppLog file is not reachable on a release install) so a
    // slow seek can be attributed to the transport or to the player.
    //
    // `active` counts relays currently open on the same *file* (route ids differ
    // across re-bootstraps): >1 means two readers of one file are competing for
    // the CDN budget, which is what makes a 4K remux starve while the transport
    // still reports healthy aggregate throughput. `ua` names the consumer
    // (ExoPlayer / mpv / Dart HttpClient), and `rid` the transport route, so a
    // phantom reader can be attributed without the app log.
    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
    final userAgent = req.headers.value(HttpHeaders.userAgentHeader) ?? '-';
    final routeRelays = _activeRelays.putIfAbsent(route.cacheKey, () => {});
    final relayState = _RelayState(
      id: relayId,
      startBytes: clientReq.start,
      isBounded: requestedEnd != null,
    );
    routeRelays[relayId] = relayState;
    final activeCount = routeRelays.length;
    debugPrint(
      'MEDIO-TRANSPORT relay #$relayId rid=${route.id} route=${route.cacheKey} '
      'active=$activeCount client=$clientPort range=${rangeHeader ?? '-'} '
      'ua=$userAgent',
    );
    if (activeCount > 1) {
      final peers = routeRelays.entries
          .where((e) => e.key != relayId)
          .map((e) => '#${e.key}:${e.value.rangeLabel}')
          .join(' ');
      debugPrint(
        'MEDIO-TRANSPORT relay #$relayId CONCURRENT route=${route.cacheKey} '
        'active=$activeCount peers=$peers',
      );
    }

    _ensureStaleSweeper();
    const throughputLogEveryBytes = 32 * 1024 * 1024;
    const slowBlockFetchThresholdMs = 1500;

    int? total = route.total ?? _knownTotals[route.cacheKey];
    if (total == null && _cacheUsable) {
      final cachedTotal = await cache?.readTotal(route.storageCacheKey);
      if (cachedTotal != null && cachedTotal > 0) {
        total = cachedTotal;
        _recordTotal(route, cachedTotal);
      }
    }
    // Tail probes (MP4 `moov` / MKV `Cues`) open right after `bytes=0-` while
    // block #0 headers are still arriving. Sending an unclamped `Range` whose
    // end exceeds EOF hangs Alibaba OSS / Quark PDS indefinitely, so wait
    // briefly for the concurrent header relay (or probe 1 byte on Quark) to
    // learn `total` before issuing the upstream range.
    if (total == null && pos > 0 && requestedEnd == null && !isHead) {
      if (activeCount > 1) {
        total = await route.waitForTotal(const Duration(milliseconds: 1500));
      }
      if (total == null &&
          route.policy.probeTotalBeforeTail &&
          !route.disposed) {
        total = await _probeTotalSize(route);
      }
    }

    final blockSize = route.blockSize;
    final isTailProbe = !isHead &&
        requestedEnd == null &&
        total != null &&
        pos > 0 &&
        (total - pos) <= blockSize;

    // A seek or mid-file resume opens a new connection far from an existing
    // reader. Drop queued prefetches for the old position, abort far in-flight
    // prefetch-only fetches, and immediately supersede older far-away
    // open-ended relays so they stop competing for CDN slots during the
    // critical post-seek window. Short tail probes (MP4 moov / MKV Cues) are
    // excluded from superseding the header reader or lifting the cold-start
    // prefetch cap, though they still clear queued prefetches if jumping far.
    final movedAway = routeRelays.values.any(
      (r) =>
          r.id != relayId &&
          r.servedPos > 0 &&
          (r.servedPos - clientReq.start).abs() > seekPrefetchResetBytes,
    );
    if (movedAway) {
      final dropped = route.gate.cancelPendingPrefetch();
      if (dropped > 0) {
        debugPrint(
          'MEDIO-TRANSPORT dropped $dropped queued prefetch(es) after a '
          'position jump route=${route.cacheKey}',
        );
      }
      if (!isTailProbe && requestedEnd == null && !isHead) {
        route.seeked = true;
        final newBlockIndex = clientReq.start ~/ blockSize;
        final aborted = route.abortFarPrefetches(newBlockIndex);
        if (aborted > 0) {
          debugPrint(
            'MEDIO-TRANSPORT aborted $aborted in-flight prefetch(es) after '
            'jump to block #$newBlockIndex route=${route.cacheKey}',
          );
        }
        final now = DateTime.now();
        for (final older in routeRelays.values) {
          if (shouldSupersedeRelayOnJump(
            olderId: older.id,
            olderServedPos: older.servedPos,
            olderIsBounded: older.isBounded,
            newerId: relayId,
            newStartBytes: clientReq.start,
            newerIsBounded: requestedEnd != null,
            newerIsTailProbe: isTailProbe,
            minJumpBytes: seekPrefetchResetBytes,
          )) {
            final newlyStale = !older.stale;
            older.superseded = true;
            older.stale = true;
            older.staleSince ??= now;
            if (newlyStale) {
              debugPrint(
                'MEDIO-TRANSPORT relay #${older.id} stale '
                '(superseded pos=${older.servedPos} '
                'anchor=#$relayId@${clientReq.start} '
                'route=${route.cacheKey} throttle=${staleBlockDelay.inSeconds}s)',
              );
            }
          }
        }
      }
    }
    ContentType? contentType;
    var headersWritten = false;

    try {
      while (true) {
        total ??= route.total;
        if (total != null && pos >= total) break;
        if (requestedEnd != null && pos > requestedEnd) break;

        // A reader the player has moved away from still gets served, but slowly:
        // it no longer competes for the per-connection CDN budget (see
        // [_sweepStaleReaders]). Staying stale for too long means the player
        // closed that load for good, so the relay is dropped.
        if (relayState.stale) {
          final staleFor = DateTime.now().difference(
            relayState.staleSince ?? DateTime.now(),
          );
          final dropAfter = relayState.superseded &&
                  staleDropAfter > const Duration(seconds: 4)
              ? const Duration(seconds: 4)
              : staleDropAfter;
          if (staleFor >= dropAfter) {
            debugPrint(
              'MEDIO-TRANSPORT relay #$relayId dropped after '
              '${staleFor.inSeconds}s stale route=${route.cacheKey}',
            );
            break;
          }
          final waitFor = relayState.superseded &&
                  staleBlockDelay > const Duration(seconds: 2)
              ? const Duration(seconds: 2)
              : staleBlockDelay;
          await Future<void>.delayed(waitFor);
          if (relayState.stale) continue;
        }

        final blockIndex = pos ~/ blockSize;
        final blockStart = blockStartOffset(blockIndex, blockSize);
        final key = _blockKey(route.storageCacheKey, blockIndex);

        // A completed prefetch (no disk cache) is served straight from the
        // shared single-flight slot instead of being re-fetched.
        final prefetched = _takeRecent(key);
        var block = prefetched?.bytes;
        final fromRecent = block != null;

        // A cache hit has no upstream response to read `total` from, so recover
        // it from the cached metadata. Without a known total the response would
        // be a bare 200 (no Content-Range) and mpv would treat the localhost
        // stream as non-seekable ("Cannot seek in this stream.").
        if (block != null && total == null) {
          total = await cache?.readTotal(route.storageCacheKey);
          _recordTotal(route, total);
        }

        if (!fromRecent && block == null) {
          block = await cache?.read(route.storageCacheKey, blockIndex);
          if (block != null && total == null) {
            total = await cache?.readTotal(route.storageCacheKey);
            _recordTotal(route, total);
          }
        }
        var fromDiskCache = !fromRecent && block != null;

        // Reject a short block instead of serving it: a truncated block used to
        // end the relay (the bytes the player still expected never arrived) and
        // a short block cached by an earlier run was replayed forever.
        if (block != null) {
          final expected = expectedBlockLength(
            blockIndex: blockIndex,
            blockSize: blockSize,
            total: total,
          );
          if (expected != null && block.length != expected) {
            debugPrint(
              'MEDIO-TRANSPORT block #$blockIndex rejected '
              '(${block.length}B, expected ${expected}B) route=${route.cacheKey}',
            );
            if (!fromRecent) {
              await cache?.delete(route.storageCacheKey, blockIndex);
            }
            block = null;
            fromDiskCache = false;
          }
        }

        if (block == null || total == null) {
          // Stream any uncached serving block straight to the player as bytes
          // arrive instead of making it wait for the whole 2-4 MiB block.
          // Launching lookahead prefetch the moment upstream headers arrive
          // (onHeadersReady) overlaps block N+1 with block N so playback never
          // hits a dry spell right after a seek lands mid-block.
          if (block == null && !isHead) {
            var earlyPrefetched = false;
            final streamed = await _streamBlockToClient(
              route: route,
              blockIndex: blockIndex,
              total: total,
              resp: resp,
              clientReq: clientReq,
              pos: pos,
              requestedEnd: requestedEnd,
              headersAlreadyWritten: headersWritten,
              onHeadersReady: (resolvedTotal) {
                if (earlyPrefetched || relayState.stale) return;
                earlyPrefetched = true;
                _schedulePrefetch(route, blockIndex, resolvedTotal, requestedEnd);
              },
            );
            if (streamed != null && streamed.wholeFile != null) {
              route.wholeFileMode = true;
              return await _relayWholeFile(
                resp,
                streamed.wholeFile!,
                headersWritten,
                isHead,
                pos,
                requestedEnd,
                total,
              );
            }
            if (streamed != null && streamed.bytes > 0) {
              total ??= streamed.total;
              contentType ??= streamed.contentType;
              headersWritten = true;
              pos += streamed.bytes;
              relayBytes += streamed.bytes;
              relayState.servedPos = pos;
              if (!relayState.stale && !earlyPrefetched) {
                _schedulePrefetch(route, blockIndex, total, requestedEnd);
              }
              continue;
            }
            if (streamed != null && streamed.fetched) {
              // The streaming attempt handed off to the block path, which
              // already stored the block: re-enter the loop and serve it from
              // the cache/`_recent` instead of fetching it twice.
              continue;
            }
            if (streamed != null && streamed.gaveUp) {
              // The fallback already spent the retry/re-resolve budget.
              break;
            }
          }
          final fetchStartedAt = DateTime.now();
          final outcome = await _fetchShared(
            route,
            blockIndex,
            total,
            relayId: relayId,
          );
          final fetchMs =
              DateTime.now().difference(fetchStartedAt).inMilliseconds;
          final relay = outcome.wholeFile;
          if (relay != null) {
            route.wholeFileMode = true;
            return await _relayWholeFile(
              resp,
              relay,
              headersWritten,
              isHead,
              pos,
              requestedEnd,
              total,
            );
          }
          if (outcome.bytes == null) {
            if (block == null) break;
          } else {
            if (fetchMs >= slowBlockFetchThresholdMs) {
              final mbps = outcome.bytes!.length * 8 / (fetchMs * 1000.0);
              AppLog.instance.w(
                'NetdiskTransport',
                'slow upstream block #$blockIndex: '
                    '${(outcome.bytes!.length / 1048576).toStringAsFixed(1)}MB in '
                    '${fetchMs}ms (${mbps.toStringAsFixed(1)} Mbps)',
              );
            }
            total = outcome.total ?? total;
            contentType ??= outcome.contentType;
            block ??= outcome.bytes;
          }
        }
        final data = block;
        if (data == null || data.isEmpty) break;

        if (!headersWritten) {
          _writeResponseHeaders(resp, clientReq, total, contentType);
          headersWritten = true;
          if (isHead) {
            await resp.close();
            return;
          }
          await resp.flush();
        }
        final serveFrom = pos - blockStart;
        if (serveFrom < 0 || serveFrom >= data.length) break;
        var serveTo = data.length;
        if (requestedEnd != null && blockStart + serveTo > requestedEnd + 1) {
          serveTo = requestedEnd + 1 - blockStart;
        }
        final slice = (serveFrom == 0 && serveTo == data.length)
            ? data
            : Uint8List.sublistView(data, serveFrom, serveTo);
        resp.add(slice);
        await resp.flush();
        pos = blockStart + serveTo;
        relayBytes += slice.length;
        blocksServed++;
        if (fromDiskCache) cacheHits++;
        relayState.servedPos = pos;

        // Fetch the next blocks while the player consumes this one, so the
        // serial 4 MB round-trip never sits on the critical path. A stale
        // reader must not pull ahead: its prefetches would fight the anchor
        // for the per-file concurrency budget.
        if (!relayState.stale) {
          _schedulePrefetch(route, blockIndex, total, requestedEnd);
        }

        if (relayBytes - lastThroughputLogBytes >= throughputLogEveryBytes) {
          lastThroughputLogBytes = relayBytes;
          final seconds =
              DateTime.now().difference(relayStartedAt).inMilliseconds / 1000.0;
          final mbps =
              seconds > 0 ? relayBytes * 8 / (seconds * 1000000.0) : 0.0;
          AppLog.instance.i(
            'NetdiskTransport',
            'relay ${(relayBytes / 1048576).toStringAsFixed(0)}MB in '
                '${seconds.toStringAsFixed(0)}s = ${mbps.toStringAsFixed(1)} Mbps '
                '(blocks=$blocksServed cacheHits=$cacheHits)',
          );
        }

        if (total != null && pos >= total) break;
        if (data.length < blockSize) break;
      }
    } catch (e) {
      AppLog.instance.d('NetdiskTransport', 'stream ended: $e');
    } finally {
      routeRelays.remove(relayId);
      if (routeRelays.isEmpty &&
          identical(_activeRelays[route.cacheKey], routeRelays)) {
        _activeRelays.remove(route.cacheKey);
      }
      if (_activeRelays.isEmpty) {
        _staleSweeper?.cancel();
        _staleSweeper = null;
      }
      final seconds =
          DateTime.now().difference(relayStartedAt).inMilliseconds / 1000.0;
      final mbps = seconds > 0 ? relayBytes * 8 / (seconds * 1000000.0) : 0.0;
      // One line per relay on logcat: pairing it with the `relay #N start` line
      // gives the concurrent-reader count and each reader's own throughput.
      debugPrint(
        'MEDIO-TRANSPORT relay #$relayId done route=${route.cacheKey} '
        'bytes=$relayBytes seconds=${seconds.toStringAsFixed(1)} '
        'mbps=${mbps.toStringAsFixed(1)} blocks=$blocksServed '
        'cacheHits=$cacheHits client=$clientPort '
        'active=${routeRelays.length}',
      );
      if (seconds >= 5 && !isHead) {
        AppLog.instance.i(
          'NetdiskTransport',
          'relay #$relayId closed: ${(relayBytes / 1048576).toStringAsFixed(1)}MB in '
              '${seconds.toStringAsFixed(1)}s = ${mbps.toStringAsFixed(1)} Mbps '
              '(blocks=$blocksServed cacheHits=$cacheHits client=$clientPort)',
        );
      }
      try {
        await resp.close();
      } catch (_) {}
    }
  }

  /// Starts the periodic stale-reader sweep (idempotent).
  void _ensureStaleSweeper() {
    _staleSweeper ??= Timer.periodic(
      staleSweepInterval,
      (_) => _sweepStaleReaders(),
    );
  }

  /// Throttles readers of a file that the player has moved away from.
  ///
  /// Media3 happily leaves several open-ended streams running on one file while
  /// it resolves a Matroska seek map (measured: `bytes=0-`, `bytes=7546-` and
  /// the playback position, all reading at full speed for minutes). Only the
  /// newest reader is the one the player is positioned on; an older reader that
  /// is far away has been left behind, and letting it keep reading at line rate
  /// halves the video's effective supply.
  void _sweepStaleReaders() {
    for (final entry in _activeRelays.entries) {
      final relays = entry.value;
      if (relays.length < 2) {
        for (final r in relays.values) {
          if (!r.superseded) r.stale = false;
        }
        continue;
      }
      final now = DateTime.now();
      final newest = relays.values.reduce((a, b) => a.id > b.id ? a : b);
      final newestAlive = now.difference(newest.startedAt);
      for (final r in relays.values) {
        final stale = isStaleReader(
          id: r.id,
          positionBytes: r.servedPos,
          alive: now.difference(r.startedAt),
          newestId: newest.id,
          newestPositionBytes: newest.servedPos,
          newestAlive: newestAlive,
          minDistanceBytes: staleDistanceBytes,
          minAlive: staleGrace,
          wasStale: r.stale,
          superseded: r.superseded,
        );
        if (stale == r.stale) continue;
        r.stale = stale;
        r.staleSince = stale ? DateTime.now() : null;
        if (stale) {
          debugPrint(
            'MEDIO-TRANSPORT relay #${r.id} stale (pos=${r.servedPos} '
            'anchor=#${newest.id}@${newest.servedPos} '
            'route=${entry.key} throttle=${staleBlockDelay.inSeconds}s)',
          );
        } else {
          debugPrint(
            'MEDIO-TRANSPORT relay #${r.id} active again (pos=${r.servedPos})',
          );
        }
      }
    }
  }

  void _writeResponseHeaders(
    HttpResponse resp,
    ResolvedRange clientReq,
    int? total,
    ContentType? contentType,
  ) {
    if (total == null || total <= 0) {
      resp.statusCode = HttpStatus.ok;
      if (contentType != null) resp.headers.contentType = contentType;
      return;
    }
    final start = clientReq.start.clamp(0, total - 1);
    final last = (clientReq.end ?? (total - 1)).clamp(start, total - 1);
    resp.statusCode = HttpStatus.partialContent;
    resp.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (contentType != null) resp.headers.contentType = contentType;
    resp.headers
        .set(HttpHeaders.contentRangeHeader, 'bytes $start-$last/$total');
  }

  /// Relays an upstream response that ignored the client's `Range`.
  ///
  /// A bare 200 is legal ("here is the whole entity"), so the client's offset
  /// has to be honoured here: the old code forwarded from byte 0 regardless and
  /// let the player skip, which turned every later seek into a download from
  /// the start of the file and kept a full-file relay open. When the entity
  /// length is known we answer as a proper 206 and skip [start] bytes
  /// ourselves; only a chunked response with no length falls back to 200.
  Future<void> _relayWholeFile(
    HttpResponse resp,
    _WholeFileRelay relay,
    bool headersWritten,
    bool isHead,
    int start,
    int? requestedEnd,
    int? knownTotal,
  ) async {
    final upstream = relay.response;
    final contentLength = upstream.contentLength;
    final total = contentLength >= 0 ? contentLength : knownTotal;
    final canSatisfyRange = total != null && total > 0 && start < total;
    if (!headersWritten) {
      if (canSatisfyRange) {
        _writeResponseHeaders(
          resp,
          ResolvedRange(start, requestedEnd),
          total,
          upstream.headers.contentType,
        );
      } else {
        resp.statusCode = HttpStatus.ok;
        final ct = upstream.headers.contentType;
        if (ct != null) resp.headers.contentType = ct;
      }
      if (isHead) {
        await upstream.drain<void>();
        await resp.close();
        return;
      }
      await resp.flush();
    }

    // Without a length the response stays a 200 and the client does its own
    // skip from byte 0, so nothing must be skipped or truncated here. Once
    // headers are written the client has already consumed `start` bytes from
    // us, so the skip is required even if the total stays unknown.
    final mustSkip = canSatisfyRange || headersWritten;
    var skip = mustSkip ? start : 0;
    var remaining =
        mustSkip && requestedEnd != null ? requestedEnd - start + 1 : null;
    await for (final chunk in upstream) {
      var data = chunk;
      if (skip > 0) {
        if (data.length <= skip) {
          skip -= data.length;
          continue;
        }
        data = _sliceBytes(data, skip);
        skip = 0;
      }
      if (remaining != null && data.length > remaining) {
        data = _sliceBytes(data, 0, remaining);
      }
      if (data.isNotEmpty) {
        resp.add(data);
        await resp.flush();
        if (remaining != null) {
          remaining -= data.length;
          if (remaining <= 0) break;
        }
      }
    }
  }

  /// Joins or starts the upstream fetch for one block.
  ///
  /// Concurrent relays and the prefetcher share the same future: the observed
  /// field behaviour was 2-4 parallel Range connections pulling identical
  /// blocks, wasting the CDN budget on duplicate bytes.
  Future<_BlockOutcome> _fetchShared(
    _Route route,
    int blockIndex,
    int? total, {
    int? relayId,
  }) async {
    final key = _blockKey(route.storageCacheKey, blockIndex);
    final existing = _inflight[key];
    if (existing != null) {
      if (relayId != null) {
        route.promotePrefetch(blockIndex);
      }
      final joined = await existing;
      // If a serving relay joined a background prewarmHead, cancelled prefetch,
      // or disconnected streaming relay that failed, do NOT hand 0 bytes / EOF
      // to the player — recover immediately with a fresh prioritized fetch.
      if (relayId != null &&
          joined.bytes == null &&
          joined.wholeFile == null &&
          !route.disposed) {
        final recent = _takeRecent(key);
        if (recent != null && recent.bytes != null) return recent;
        final cached = await cache?.read(route.storageCacheKey, blockIndex);
        if (cached != null && cached.isNotEmpty) {
          return _BlockOutcome.ranged(cached, total ?? route.total, null);
        }
        debugPrint(
          'MEDIO-TRANSPORT joined inflight block #$blockIndex failed; '
          'retrying via serve#$relayId route=${route.cacheKey}',
        );
        return _startSharedFetch(
          route,
          blockIndex,
          total,
          key,
          relayId: relayId,
        );
      }
      return joined;
    }
    return _startSharedFetch(
      route,
      blockIndex,
      total,
      key,
      relayId: relayId,
    );
  }

  Future<_BlockOutcome> _startSharedFetch(
    _Route route,
    int blockIndex,
    int? total,
    String key, {
    int? relayId,
  }) {
    final existing = _inflight[key];
    if (existing != null) {
      if (relayId != null) {
        route.promotePrefetch(blockIndex);
      }
      return existing;
    }
    _inflightByKey[route.cacheKey] = (_inflightByKey[route.cacheKey] ?? 0) + 1;
    final fetchStartedAt = DateTime.now();
    final prefetchToken =
        relayId == null ? route.registerPrefetch(blockIndex) : null;
    final future = _fetchBlockWithRecovery(
      route,
      blockIndex,
      total,
      priority: relayId != null,
      prefetchToken: prefetchToken,
    ).then((outcome) async {
      if (outcome.bytes != null) {
        // Logcat-visible per-fetch line (the AppLog file is not reachable
        // on a release install): achieved throughput per block is what
        // separates a CDN-throttled stall from a player-side one.
        final fetchMs =
            DateTime.now().difference(fetchStartedAt).inMilliseconds;
        debugPrint(
          'MEDIO-TRANSPORT block #$blockIndex 206 '
          'bytes=${outcome.bytes!.length} total=${fetchMs}ms '
          'route=${route.cacheKey} rid=${route.id} '
          'via=${relayId == null ? 'prefetch' : 'serve#$relayId'}',
        );
        if (outcome.total != null) {
          _recordTotal(route, outcome.total);
        }
        // Keep hot blocks in RAM and persist to disk asynchronously so disk
        // writes never stall the serving loop or next-block handoff.
        _remember(key, outcome);
        final diskCache = cache;
        if (diskCache != null && diskCache.enabled) {
          unawaited(
            diskCache.write(route.storageCacheKey, blockIndex, outcome.bytes!),
          );
        }
      }
      return outcome;
    }).whenComplete(() {
      if (prefetchToken != null) {
        route.unregisterPrefetch(blockIndex, prefetchToken);
      }
      _inflight.remove(key);
      final n = (_inflightByKey[route.cacheKey] ?? 1) - 1;
      if (n <= 0) {
        _inflightByKey.remove(route.cacheKey);
      } else {
        _inflightByKey[route.cacheKey] = n;
      }
    });
    _inflight[key] = future;
    return future;
  }

  /// Remembers a completed fetch so a connection that reaches the block after
  /// its future dropped does not re-download it (no-disk-cache setups).
  void _remember(String key, _BlockOutcome outcome) {
    _recent.remove(key);
    _recent[key] = outcome;
    while (_recent.length > _recentCap) {
      _recent.remove(_recent.keys.first);
    }
  }

  /// Returns a recently completed fetch for [key], if any.
  ///
  /// Read-only: several connections may be waiting on the same block, and the
  /// entry is only dropped by the LRU cap in [_remember].
  _BlockOutcome? _takeRecent(String key) => _recent[key];

  /// Starts fetching the blocks after [servedIndex] without waiting for the
  /// player to ask for them.
  void _schedulePrefetch(
    _Route route,
    int servedIndex,
    int? total,
    int? requestedEnd,
  ) {
    // Whole-file upstreams (Range ignored) are relayed as one response;
    // block prefetching does not apply.
    if (route.wholeFileMode) return;
    final useStartupCap = route.isStartingUp && !route.seeked;
    final depth = useStartupCap ? startupPrefetchDepth : prefetchDepth;
    if (useStartupCap && !route.loggedStartupPrefetch) {
      route.loggedStartupPrefetch = true;
      debugPrint(
        'MEDIO-TRANSPORT startup prefetch converged to depth $depth '
        'route=${route.cacheKey}',
      );
    }
    final blockSize = route.blockSize;
    for (var i = 1; i <= depth; i++) {
      final index = servedIndex + i;
      final start = blockStartOffset(index, blockSize);
      if (total != null && start >= total) break;
      if (requestedEnd != null && start > requestedEnd) break;
      final key = _blockKey(route.storageCacheKey, index);
      if (_inflight.containsKey(key)) continue;
      // A block that already completed (prefetched moments ago) must not be
      // fetched a second time: it is either in `_recent` (no cache) or on
      // disk, and `_inflight` no longer holds it.
      if (_recent.containsKey(key)) continue;
      final inFlight = _inflightByKey[route.cacheKey] ?? 0;
      if (inFlight >= maxInflightPerFile) {
        // One line per throttle event: shows when a stream is starved because
        // sibling tracks are holding the whole per-file concurrency budget.
        debugPrint(
          'MEDIO-TRANSPORT prefetch cap reached: inFlight=$inFlight '
          'route=${route.cacheKey} servedBlock=$servedIndex',
        );
        break;
      }
      unawaited(_prefetchOne(route, index, total));
    }
  }

  Future<void> _prefetchOne(_Route route, int blockIndex, int? total) async {
    try {
      if (_cacheUsable &&
          await cache!.exists(route.storageCacheKey, blockIndex)) {
        return;
      }
      await _fetchShared(route, blockIndex, total);
    } catch (e) {
      AppLog.instance
          .d('NetdiskTransport', 'prefetch block #$blockIndex failed: $e');
    }
  }

  Future<_BlockOutcome> _fetchBlockWithRecovery(
    _Route route,
    int blockIndex,
    int? total, {
    bool priority = false,
    _PrefetchToken? prefetchToken,
  }) async {
    var attempts = 0;
    var shortAttempts = 0;
    var rateLimitAttempts = 0;
    while (true) {
      if (route.disposed || (prefetchToken?.aborted ?? false)) {
        return _BlockOutcome.failed(null);
      }
      final fetch = await _fetchBlock(
        route,
        blockIndex,
        total,
        priority: priority,
        prefetchToken: prefetchToken,
      );
      if (route.disposed || (prefetchToken?.aborted ?? false)) {
        final wf = fetch.wholeFile;
        if (wf != null) {
          unawaited(wf.response.drain<void>().catchError((_) {}));
        }
        return _BlockOutcome.failed(null);
      }
      if (fetch.wholeFile != null) return _BlockOutcome.whole(fetch.wholeFile!);
      if (fetch.cancelled) {
        // Dropped while queued because the reader moved to another position.
        // Nothing to retry: the new position owns the window now.
        debugPrint(
          'MEDIO-TRANSPORT block #$blockIndex cancelled while queued '
          'route=${route.cacheKey}',
        );
        return _BlockOutcome.failed(null);
      }
      if (fetch.rateLimited) {
        // The URL is fine; the CDN just does not want another range this
        // instant. Retrying the same URL is cheap (no Emby round trip), while
        // the expiry path switched the whole route to the redirecting URL and
        // made every later block pay an Emby round trip (~1.5 s measured).
        rateLimitAttempts++;
        if (rateLimitAttempts <= maxRateLimitRetries) {
          route.gate.penalize();
          final delay = rateLimitRetryDelay(rateLimitAttempts) +
              Duration(milliseconds: (blockIndex * 37) % 120);
          debugPrint(
            'MEDIO-TRANSPORT block #$blockIndex rate-limited '
            '(${fetch.statusCode}), retry $rateLimitAttempts in '
            '${delay.inMilliseconds}ms '
            '(conc=${route.gate.maxConcurrent} '
            'gap=${route.gate.startSpacing.inMilliseconds}ms)',
          );
          await Future<void>.delayed(delay);
          continue;
        }
        debugPrint(
          'MEDIO-TRANSPORT block #$blockIndex still rate-limited after '
          '$rateLimitAttempts retries',
        );
        return _BlockOutcome.failed(fetch.statusCode);
      }
      final shortBytes = fetch.shortBytes;
      if (shortBytes != null) {
        // A truncated body is not a usable block: serving it ends the relay
        // early (the bytes the player still expects never arrive) and caching
        // it would replay the same hole on the next play.
        if (shortAttempts < maxShortBlockRetries) {
          shortAttempts++;
          debugPrint(
            'MEDIO-TRANSPORT block #$blockIndex short/misaligned '
            '($shortBytes bytes) retry $shortAttempts',
          );
          await Future<void>.delayed(shortBlockRetryDelay);
          continue;
        }
        debugPrint(
          'MEDIO-TRANSPORT block #$blockIndex giving up after '
          '$shortAttempts short reads',
        );
        return _BlockOutcome.failed(null);
      }
      if (fetch.bytes != null) {
        return _BlockOutcome.ranged(
          fetch.bytes!,
          fetch.total ?? total,
          fetch.contentType,
        );
      }
      final canRefresh = route.refresh != null &&
          shouldReResolve(
            statusCode: fetch.statusCode,
            connectionFailed: fetch.connectionFailed,
            hasSentBytes: false,
            refreshAttempts: attempts,
            maxRefreshAttempts: maxRefreshAttempts,
          );
      // A signed URL that expired is recovered by going back through the
      // redirecting stream URL: it mints a fresh URL per request, while
      // re-resolving may keep returning the server's cached (dead) redirect for
      // minutes — which is exactly what turned a seek into a 20 s stall.
      if (shouldUseRedirectFallback(
        statusCode: fetch.statusCode,
        connectionFailed: fetch.connectionFailed,
        redirectUrl: route.redirectUrl,
        activeUrl: route.upstreamUrl,
      )) {
        route.upstreamUrl = route.redirectUrl!;
        debugPrint(
          'MEDIO-TRANSPORT upstream expired (${fetch.statusCode}) -> '
          'per-request redirect URL, retrying block=$blockIndex',
        );
        AppLog.instance.w(
          'NetdiskTransport',
          'signed URL expired (${fetch.statusCode}); using per-request '
              'redirect upstream',
        );
        _scheduleRepin(route);
        continue;
      }
      // Per-block logging would be one line per 4 MB (~1–5/s on a 40 Mbps
      // remux), so only the exceptional outcomes are logged; routine throughput
      // already goes to AppLog.
      if (!canRefresh) return _BlockOutcome.failed(fetch.statusCode);
      attempts++;
      debugPrint(
        'MEDIO-TRANSPORT re-resolve #$attempts after '
        '${fetch.statusCode ?? 'connection failure'} block=$blockIndex',
      );
      await Future<void>.delayed(reResolveDelay(attempts));
      if (route.disposed) return _BlockOutcome.failed(null);
      try {
        final refreshedAt = DateTime.now();
        final fresh = await route.refresh!();
        if (route.disposed) return _BlockOutcome.failed(null);
        debugPrint(
          'MEDIO-TRANSPORT re-resolve #$attempts done in '
          '${DateTime.now().difference(refreshedAt).inMilliseconds}ms',
        );
        route.upstreamUrl = fresh.url;
        if (fresh.headers.isNotEmpty) route.headers = fresh.headers;
        AppLog.instance.i(
          'NetdiskTransport',
          're-resolved after ${fetch.statusCode ?? 'connection failure'} '
              '(attempt $attempts)',
        );
      } catch (e) {
        AppLog.instance.w('NetdiskTransport', 'refresh failed: $e');
        return _BlockOutcome.failed(fetch.statusCode);
      }
    }
  }

  /// Re-pins a freshly resolved CDN URL in the background after falling back to
  /// the redirecting stream URL, so the common path stays on the direct CDN.
  ///
  /// At most once per route: if the re-resolved URL turns out to be stale too
  /// (the server caches its redirect for minutes), the route stays on the
  /// redirecting URL instead of ping-ponging between two dead URLs.
  void _scheduleRepin(_Route route) {
    final refresh = route.refresh;
    if (refresh == null || route.repinned) return;
    route.repinned = true;
    unawaited(
      Future<void>.delayed(const Duration(seconds: 2), () async {
        if (!_routes.containsValue(route)) return;
        try {
          final fresh = await refresh();
          if (!_routes.containsValue(route)) return;
          route.upstreamUrl = fresh.url;
          if (fresh.headers.isNotEmpty) route.headers = fresh.headers;
          debugPrint('MEDIO-TRANSPORT re-pinned CDN upstream after expiry');
        } catch (e) {
          AppLog.instance.w('NetdiskTransport', 're-pin failed: $e');
        }
      }),
    );
  }

  /// Fetches one block, pacing each CDN according to its [NetdiskCdnPolicy].
  ///
  /// 115 answers `403 115 pmt` when a burst of range requests hits one signed
  /// URL, so 115 keeps 3 concurrent slots + 200 ms start spacing. Quark has no
  /// burst rejection and runs 4 concurrent slots with 0 ms spacing while still
  /// getting priority queuing and seek-cancel via [_FetchGate].
  Future<_UpstreamFetch> _fetchBlock(
    _Route route,
    int blockIndex,
    int? total, {
    bool priority = false,
    _PrefetchToken? prefetchToken,
  }) {
    if (!isExternalCdnPlaybackUrl(route.upstreamUrl)) {
      return _fetchBlockInner(
        route,
        blockIndex,
        total,
        prefetchToken: prefetchToken,
      );
    }
    return route.gate.run(
      () => _fetchBlockInner(
        route,
        blockIndex,
        total,
        prefetchToken: prefetchToken,
      ),
      priority: priority,
    ).then((outcome) => outcome ?? _UpstreamFetch.cancelled());
  }

  Future<_UpstreamFetch> _fetchBlockInner(
    _Route route,
    int blockIndex,
    int? total, {
    _PrefetchToken? prefetchToken,
  }) async {
    final effectiveTotal = total ?? route.total;
    final blockSize = route.blockSize;
    final start = blockStartOffset(blockIndex, blockSize);
    final end = blockFetchEnd(
      blockIndex: blockIndex,
      blockSize: blockSize,
      total: effectiveTotal,
    );
    if (route.disposed || (prefetchToken?.aborted ?? false)) {
      return _UpstreamFetch.cancelled();
    }
    HttpClientRequest? request;
    try {
      final fetchStartedAt = DateTime.now();
      Future<HttpClientResponse> open() async {
        final req = await route.client.getUrl(Uri.parse(route.upstreamUrl));
        request = req;
        if (prefetchToken != null) {
          prefetchToken.activeRequest = req;
          if (prefetchToken.aborted) {
            req.abort();
            throw const HttpException('prefetch aborted');
          }
        }
        route.headers.forEach(req.headers.set);
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        return req.close();
      }

      final upResp = await open().timeout(responseHeadersTimeout);
      // 轻流量 VPS 熔断护栏：对非回环地址的 Emby STRM /stream 302 入口，若服务端未发生
      // 跨主机 302/307 重定向而直接返回 200/206 视频流，立即中止请求，严禁静默走 VPS 代理大流量。
      if ((upResp.statusCode == HttpStatus.partialContent ||
              upResp.statusCode == HttpStatus.ok) &&
          route.redirectUrl != null &&
          route.upstreamUrl == route.redirectUrl) {
        final originUri = Uri.tryParse(route.redirectUrl!);
        final originHost = originUri?.host.toLowerCase() ?? '';
        final isLoopback = originHost == '127.0.0.1' ||
            originHost == 'localhost' ||
            originHost == '::1';
        final looksLikeStrmEndpoint = originUri != null &&
            originUri.path.toLowerCase().contains('/videos/') &&
            originUri.queryParameters['Static'] == 'true';
        if (!isLoopback && looksLikeStrmEndpoint) {
          final redirectedToExternalHost = upResp.redirects.any((r) {
            final locHost = r.location.host.toLowerCase();
            return locHost.isNotEmpty && locHost != originHost;
          });
          if (!redirectedToExternalHost) {
            request?.abort();
            AppLog.instance.e(
              'NetdiskTransport',
              '熔断拦截：STRM 播放入口未发生 302 跳转至网盘 CDN ($originHost)，已中止以防消耗 VPS 流量',
            );
            throw const HttpException(
              '302 direct redirect missing; blocked VPS video proxy fallback',
            );
          }
        }
      }
      final headersMs =
          DateTime.now().difference(fetchStartedAt).inMilliseconds;
      if (upResp.statusCode == HttpStatus.partialContent) {
        final declared = parseContentRangeHeader(
          upResp.headers.value(HttpHeaders.contentRangeHeader),
        );
        if (declared?.total != null) {
          _recordTotal(route, declared!.total);
        }
        final bytes = await _collectBytes(upResp.timeout(bodyIdleTimeout));
        // The upstream's own Content-Range is authoritative: it says both what
        // this body covers and how long the entity is. Without it, fall back to
        // the requested interval.
        final expectedLength = declared?.length ?? (end - start + 1);
        if (declared != null && declared.start != start) {
          debugPrint(
            'MEDIO-TRANSPORT block #$blockIndex RANGE MISMATCH '
            'requested=$start-$end got=${declared.start}-${declared.end}',
          );
          return _UpstreamFetch.short(bytes.length);
        }
        if (bytes.length < expectedLength) {
          debugPrint(
            'MEDIO-TRANSPORT block #$blockIndex TRUNCATED '
            'got=${bytes.length}B declared=${expectedLength}B',
          );
          return _UpstreamFetch.short(bytes.length);
        }
        final block = bytes.length == expectedLength
            ? bytes
            : Uint8List.sublistView(bytes, 0, expectedLength);
        return _UpstreamFetch.ranged(
          block,
          declared?.total ?? effectiveTotal,
          upResp.headers.contentType,
        );
      }
      if (upResp.statusCode == HttpStatus.ok) {
        debugPrint(
          'MEDIO-TRANSPORT block #$blockIndex WHOLE-FILE 200 (range ignored)',
        );
        return _UpstreamFetch.wholeFile(_WholeFileRelay(upResp));
      }
      debugPrint(
        'MEDIO-TRANSPORT block #$blockIndex status=${upResp.statusCode} '
        'headers=${headersMs}ms',
      );
      if (upResp.statusCode == HttpStatus.unauthorized ||
          upResp.statusCode == HttpStatus.forbidden ||
          upResp.statusCode == HttpStatus.gone) {
        // The body separates "signed URL expired" from "you asked too fast"
        // (`115 pmt`). Both are 403; only the first one should re-resolve.
        var text = '';
        try {
          final body = await _collectBytes(upResp).timeout(
            const Duration(seconds: 2),
          );
          text = utf8.decode(body, allowMalformed: true).trim();
        } catch (_) {
          await upResp.drain<void>();
        }
        if (text.isNotEmpty) {
          final snippet =
              text.length > 240 ? '${text.substring(0, 240)}...' : text;
          AppLog.instance.w(
            'NetdiskTransport',
            'upstream ${upResp.statusCode} body: $snippet',
          );
        }
        if (isCdnRateLimit(statusCode: upResp.statusCode, body: text)) {
          return _UpstreamFetch.rateLimited(upResp.statusCode);
        }
        return _UpstreamFetch.status(upResp.statusCode);
      }
      await upResp.drain<void>();
      return _UpstreamFetch.status(upResp.statusCode);
    } catch (e) {
      try {
        request?.abort();
      } catch (_) {}
      if (route.disposed || (prefetchToken?.aborted ?? false)) {
        return _UpstreamFetch.cancelled();
      }
      debugPrint('MEDIO-TRANSPORT block #$blockIndex failed: $e');
      return _UpstreamFetch.connectionFailure();
    } finally {
      if (prefetchToken != null && identical(prefetchToken.activeRequest, request)) {
        prefetchToken.activeRequest = null;
      }
    }
  }

  /// Streams the block containing [pos] straight to the player while
  /// accumulating it for the block cache.
  ///
  /// The relay used to wait for a whole block before writing the first byte.
  /// On a phone link where one CDN connection delivers ~10 Mbps, a 4 MiB block
  /// is ~3 s — exactly the measured tap -> first-frame and seek latency. Here
  /// the bytes reach the player as they arrive, so playback can start as soon
  /// as its pre-roll requirement is met, and the block still lands in the cache
  /// when the download completes.
  ///
  /// Returns null when nothing could be written (not a 206, a rate-limit, a
  /// connection error): the caller then falls back to the block path, which
  /// owns retries and re-resolution.
  Future<_HeadWindow?> _streamBlockToClient({
    required _Route route,
    required int blockIndex,
    required int? total,
    required HttpResponse resp,
    required ResolvedRange clientReq,
    required int pos,
    required int? requestedEnd,
    bool headersAlreadyWritten = false,
    void Function(int? resolvedTotal)? onHeadersReady,
  }) async {
    if (route.disposed) return _HeadWindow(0, total, null, gaveUp: true);
    final effectiveTotal = total ?? route.total;
    final blockSize = route.blockSize;
    final blockStart = blockStartOffset(blockIndex, blockSize);
    final fullBlockEnd = blockFetchEnd(
      blockIndex: blockIndex,
      blockSize: blockSize,
      total: effectiveTotal,
    );
    // Tail metadata probes (MP4 `moov`, MKV `Cues`) jump straight to the last
    // ~1-2 MiB of a file. Fetching directly from `pos` to EOF avoids downloading
    // megabytes of preceding `mdat` only to discard them before `serveFrom`.
    final isTailDirect = !headersAlreadyWritten &&
        effectiveTotal != null &&
        requestedEnd == null &&
        pos > blockStart &&
        (effectiveTotal - pos) <= blockSize;
    final key = _blockKey(route.storageCacheKey, blockIndex);
    // Mid-block seek / resume head: when the first uncached block of an
    // open-ended relay starts well into the block (>= 128 KiB past blockStart)
    // and that full block is not already in flight (e.g. MKV header re-open at
    // 475 KiB while block #0 is already downloading), fetch directly from `pos`
    // to `fullBlockEnd` instead of downloading and discarding up to 2-4 MiB of
    // pre-`pos` bytes before emitting byte #0.
    final isSeekHeadDirect = !headersAlreadyWritten &&
        !isTailDirect &&
        requestedEnd == null &&
        pos > blockStart &&
        (pos - blockStart) >= seekHeadDirectMinOffsetBytes &&
        !_inflight.containsKey(key);
    final start = (isTailDirect || isSeekHeadDirect) ? pos : blockStart;
    var end = isTailDirect ? effectiveTotal - 1 : fullBlockEnd;
    final isBoundedSubBlock = requestedEnd != null && requestedEnd < fullBlockEnd;
    if (isBoundedSubBlock) end = requestedEnd;
    final isSubBlock = isBoundedSubBlock || isTailDirect || isSeekHeadDirect;
    if (end < pos) return null;

    // Single-flight with the block fetcher: the player can open several
    // connections to one file (index probe, audio, a seek overlap). Only a
    // full-block request may own the single-flight slot and populate the cache;
    // bounded/tail sub-block probes must not publish truncated blocks to other
    // readers or the disk cache.
    Completer<_BlockOutcome>? completer;
    Timer? watchdog;
    _LiveBlockBuffer? live;
    if (!isSubBlock) {
      if (_inflight.containsKey(key)) {
        final activeLive = _liveStreams[key];
        if (activeLive != null) {
          debugPrint(
            'MEDIO-TRANSPORT stream join live block #$blockIndex pos=$pos '
            'route=${route.cacheKey}',
          );
          return _followLiveBlock(
            live: activeLive,
            route: route,
            blockIndex: blockIndex,
            blockStart: blockStart,
            total: effectiveTotal,
            resp: resp,
            clientReq: clientReq,
            pos: pos,
            requestedEnd: requestedEnd,
            headersAlreadyWritten: headersAlreadyWritten,
            onHeadersReady: onHeadersReady,
          );
        }
        debugPrint(
          'MEDIO-TRANSPORT stream skip block #$blockIndex (inflight) '
          'route=${route.cacheKey}',
        );
        return null;
      }
      final c = Completer<_BlockOutcome>();
      completer = c;
      _inflight[key] = c.future;
      _inflightByKey[route.cacheKey] = (_inflightByKey[route.cacheKey] ?? 0) + 1;
      live = _LiveBlockBuffer(expected: end - start + 1);
      _liveStreams[key] = live;
      // Last-resort watchdog: no block fetch may hold the single-flight slot for
      // this long, whatever stalls underneath (a CDN edge that accepted the
      // connection and then went silent wedged the whole route three times before
      // the request-level timeouts existed).
      watchdog = Timer(const Duration(seconds: 60), () {
        AppLog.instance.w(
          'NetdiskTransport',
          'stream watchdog released block #$blockIndex '
              'route=${route.cacheKey} pos=$pos',
        );
        _liveStreams.remove(key);
        live?.finish(succeeded: false);
        _finishStream(key, route, c, null);
      });
    }
    debugPrint(
      'MEDIO-TRANSPORT stream begin block #$blockIndex bytes=$start-$end '
      'pos=$pos route=${route.cacheKey}',
    );

    HttpClientResponse up;
    HttpClientRequest? openReq;
    try {
      final opened = await route.gate.run(
        () {
          Future<HttpClientResponse> open() async {
            if (route.disposed) {
              throw const HttpException('route disposed');
            }
            final request =
                await route.client.getUrl(Uri.parse(route.upstreamUrl));
            openReq = request;
            route.headers.forEach(request.headers.set);
            request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
            request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
            return request.close();
          }

          // One budget for connect + headers: `getUrl` can wait on the
          // connection pool without honouring `connectionTimeout`.
          return open().timeout(responseHeadersTimeout);
        },
        priority: true,
      );
      if (opened == null || route.disposed) {
        if (opened != null) {
          unawaited(opened.drain<void>().catchError((_) {}));
        }
        watchdog?.cancel();
        if (live != null) {
          _liveStreams.remove(key);
          live.finish(succeeded: false);
        }
        if (completer != null) _finishStream(key, route, completer, null);
        return _HeadWindow(0, total, null, gaveUp: true);
      }
      up = opened;
    } catch (e) {
      try {
        openReq?.abort();
      } catch (_) {}
      watchdog?.cancel();
      if (live != null) {
        _liveStreams.remove(key);
        live.finish(succeeded: false);
      }
      if (route.disposed) {
        if (completer != null) _finishStream(key, route, completer, null);
        return _HeadWindow(0, total, null, gaveUp: true);
      }
      AppLog.instance.d('NetdiskTransport', 'block stream open failed: $e');
      debugPrint(
        'MEDIO-TRANSPORT stream open failed block #$blockIndex: $e',
      );
      if (completer == null) return null;
      final fb =
          await _fallBackToBlockFetch(key, route, blockIndex, total, completer);
      return _HeadWindow(
        0,
        total,
        null,
        fetched: fb.kind == _FallbackKind.stored,
        gaveUp: fb.kind == _FallbackKind.failed,
        wholeFile: fb.wholeFile,
      );
    }
    if (up.statusCode == HttpStatus.ok) {
      debugPrint(
        'MEDIO-TRANSPORT block #$blockIndex WHOLE-FILE 200 (range ignored)',
      );
      watchdog?.cancel();
      if (live != null) {
        _liveStreams.remove(key);
        live.finish(succeeded: false);
      }
      if (completer != null) _finishStream(key, route, completer, null);
      return _HeadWindow(0, total, null, wholeFile: _WholeFileRelay(up));
    }
    if (up.statusCode != HttpStatus.partialContent) {
      // 403 rate limit, expired URL… the block path knows how to retry those.
      await up.listen((_) {}, onError: (_) {}, cancelOnError: true).cancel();
      watchdog?.cancel();
      if (live != null) {
        _liveStreams.remove(key);
        live.finish(succeeded: false);
      }
      if (completer == null) return null;
      final fb =
          await _fallBackToBlockFetch(key, route, blockIndex, total, completer);
      return _HeadWindow(
        0,
        total,
        null,
        fetched: fb.kind == _FallbackKind.stored,
        gaveUp: fb.kind == _FallbackKind.failed,
        wholeFile: fb.wholeFile,
      );
    }

    final declared = parseContentRangeHeader(
      up.headers.value(HttpHeaders.contentRangeHeader),
    );
    if (declared != null && declared.start != start) {
      debugPrint(
        'MEDIO-TRANSPORT block #$blockIndex RANGE MISMATCH '
        'requested=$start-$end got=${declared.start}-${declared.end}',
      );
      await up.listen((_) {}, onError: (_) {}, cancelOnError: true).cancel();
      watchdog?.cancel();
      if (live != null) {
        _liveStreams.remove(key);
        live.finish(succeeded: false);
      }
      if (completer == null) return null;
      final fb =
          await _fallBackToBlockFetch(key, route, blockIndex, total, completer);
      return _HeadWindow(
        0,
        total,
        null,
        fetched: fb.kind == _FallbackKind.stored,
        gaveUp: fb.kind == _FallbackKind.failed,
        wholeFile: fb.wholeFile,
      );
    }
    final resolvedTotal = declared?.total ?? effectiveTotal;
    if (resolvedTotal != null) {
      _recordTotal(route, resolvedTotal);
    }
    final contentType = up.headers.contentType;
    final expected = declared?.length ?? (end - start + 1);
    live?.setMeta(resolvedTotal, contentType, expectedLength: expected);
    final builder = isSubBlock ? null : BytesBuilder(copy: false);
    final serveFrom = pos - start;
    var sent = 0;
    var received = 0;
    var clientAlive = true;
    _BlockOutcome? settled;
    var result = _HeadWindow(0, resolvedTotal, contentType);
    try {
      // Anything that throws from here on (including a client disconnect during
      // flush) must still release the single-flight slot, or every later reader
      // of this block would wait on a future that never completes.
      if (!headersAlreadyWritten) {
        try {
          _writeResponseHeaders(resp, clientReq, resolvedTotal, contentType);
          await resp.flush().timeout(const Duration(seconds: 3));
        } catch (_) {
          clientAlive = false;
        }
      }
      // When a direct seek-head slice is small (< half a block, e.g. 5 KB left
      // before the block boundary), do NOT start block N+1 as a non-streaming
      // prefetch: let this tiny slice finish in milliseconds so the main loop
      // immediately streams block N+1 byte-by-byte to the player instead of
      // stalling behind `stream skip block N+1 (inflight)`.
      final seekHeadWorthEarlyPrefetch =
          isSeekHeadDirect && (end - start + 1) >= (blockSize ~/ 2);
      if (!isSubBlock || seekHeadWorthEarlyPrefetch) {
        onHeadersReady?.call(resolvedTotal);
      }

      try {
        await for (final chunk in up.timeout(bodyIdleTimeout)) {
          final remaining = expected - received;
          if (remaining <= 0) break;
          final effectiveChunk = chunk.length <= remaining
              ? chunk
              : _sliceBytes(chunk, 0, remaining);
          final copyChunk = effectiveChunk is Uint8List
              ? effectiveChunk
              : Uint8List.fromList(effectiveChunk);
          builder?.add(copyChunk);
          live?.addChunk(copyChunk);
          received += copyChunk.length;
          // Skip the part of the block before the client's offset (a seek lands
          // mid-block).
          if (clientAlive) {
            final chunkStart = received - copyChunk.length;
            if (received > serveFrom) {
              final from = serveFrom > chunkStart ? serveFrom - chunkStart : 0;
              final slice =
                  from == 0 ? copyChunk : _sliceBytes(copyChunk, from);
              if (slice.isNotEmpty) {
                try {
                  resp.add(slice);
                  sent += slice.length;
                  await resp.flush().timeout(const Duration(seconds: 3));
                } catch (_) {
                  clientAlive = false;
                  // Keep draining upstream if another reader (e.g. MP4 pos=44
                  // playback relay after header probe closed) is following
                  // this live block, or if we're already >25% done.
                  if (live == null ||
                      (!live.hasWaiters && received < expected ~/ 4)) {
                    break;
                  }
                }
              }
            }
          } else if (live != null &&
              !live.hasWaiters &&
              received < expected ~/ 4) {
            break;
          }
          if (received >= expected) break;
        }
      } catch (e) {
        AppLog.instance.d(
          'NetdiskTransport',
          'block stream ended after ${sent}B: $e',
        );
      }

      // Cache the block only when it is complete and not a bounded sub-block.
      if (!isSubBlock && received >= expected && builder != null) {
        final rawBlock = builder.takeBytes();
        final block = rawBlock.length == expected
            ? rawBlock
            : Uint8List.sublistView(rawBlock, 0, expected);
        if (block.length == expected) {
          if (resolvedTotal != null) {
            _recordTotal(route, resolvedTotal);
          }
          settled = _BlockOutcome.ranged(block, resolvedTotal, contentType);
          _remember(key, settled);
          final diskCache = cache;
          if (diskCache != null && diskCache.enabled) {
            unawaited(diskCache.write(route.storageCacheKey, blockIndex, block));
          }
        }
      }
      if (sent > 0 && clientAlive) {
        result = _HeadWindow(sent, resolvedTotal, contentType);
      }
    } finally {
      watchdog?.cancel();
      if (live != null) {
        _liveStreams.remove(key);
        live.finish(succeeded: settled != null);
      }
      if (completer != null) _finishStream(key, route, completer, settled);
    }

    if (sent > 0) {
      debugPrint(
        'MEDIO-TRANSPORT streamed block #$blockIndex ${sent}B/$expected '
        'received=$received route=${route.cacheKey} at=$pos',
      );
    }
    return (sent > 0 && clientAlive) ? result : null;
  }

  /// Streams bytes progressively from an already-active [_LiveBlockBuffer]
  /// (e.g. MP4 playback relay at `bytes=44-` joining an in-flight block #0
  /// opened by the initial header probe `bytes=0-`), so the player gets its
  /// first frame in milliseconds instead of waiting for all 4 MiB to finish.
  Future<_HeadWindow?> _followLiveBlock({
    required _LiveBlockBuffer live,
    required _Route route,
    required int blockIndex,
    required int blockStart,
    required int? total,
    required HttpResponse resp,
    required ResolvedRange clientReq,
    required int pos,
    required int? requestedEnd,
    required bool headersAlreadyWritten,
    void Function(int? resolvedTotal)? onHeadersReady,
  }) async {
    live.addWaiter();
    var headersSent = headersAlreadyWritten;
    var cursor = pos - blockStart;
    var sent = 0;
    int? resolvedTotal = total ?? live.total;
    ContentType? contentType = live.contentType;
    var earlyPrefetched = false;
    try {
      while (!route.disposed) {
        resolvedTotal ??= live.total ?? route.total;
        contentType ??= live.contentType;
        final maxBlockBytes = requestedEnd != null
            ? (requestedEnd + 1 - blockStart).clamp(0, live.expected)
            : live.expected;
        final available = live.length < maxBlockBytes ? live.length : maxBlockBytes;

        if (available > cursor) {
          if (!headersSent) {
            _writeResponseHeaders(resp, clientReq, resolvedTotal, contentType);
            headersSent = true;
            await resp.flush();
          }
          if (!earlyPrefetched) {
            earlyPrefetched = true;
            onHeadersReady?.call(resolvedTotal);
          }
          final slice = live.sliceRange(cursor, available);
          if (slice.isNotEmpty) {
            resp.add(slice);
            await resp.flush();
            sent += slice.length;
            cursor = available;
          }
          if (cursor >= maxBlockBytes) break;
        } else if (live.isDone) {
          break;
        } else {
          // Wait for the next chunk or completion notification.
          try {
            await live.waitForUpdate().timeout(bodyIdleTimeout);
          } catch (_) {
            break;
          }
        }
      }
    } catch (e) {
      AppLog.instance.d(
        'NetdiskTransport',
        'live block follow ended after ${sent}B: $e',
      );
    } finally {
      live.removeWaiter();
    }
    if (sent > 0) {
      debugPrint(
        'MEDIO-TRANSPORT joined live block #$blockIndex ${sent}B '
        'route=${route.cacheKey} at=$pos',
      );
      return _HeadWindow(sent, resolvedTotal, contentType);
    }
    return null;
  }

  /// Hands a streaming fetch's single-flight slot to the normal block path.
  ///
  /// The stream can be refused (403 rate limit, expired URL, bare 200). Waiters
  /// must then get the *retried* outcome, not a failure, because they never ran
  /// the retry logic themselves.
  Future<({_FallbackKind kind, _WholeFileRelay? wholeFile})>
      _fallBackToBlockFetch(
    String key,
    _Route route,
    int blockIndex,
    int? total,
    Completer<_BlockOutcome> completer,
  ) async {
    _BlockOutcome outcome;
    try {
      outcome = await _fetchBlockWithRecovery(
        route,
        blockIndex,
        total,
        priority: true,
      );
    } catch (_) {
      outcome = _BlockOutcome.failed(null);
    }
    final bytes = outcome.bytes;
    if (bytes != null) {
      // Same bookkeeping as [_fetchShared]: the serving loop re-reads the block
      // from the cache/`_recent` on its next pass instead of fetching it again.
      await cache?.write(route.storageCacheKey, blockIndex, bytes);
      if (outcome.total != null) {
        _recordTotal(route, outcome.total);
      }
      if (!_cacheUsable) _remember(key, outcome);
    }
    _finishStream(
      key,
      route,
      completer,
      outcome.wholeFile != null ? _BlockOutcome.failed(null) : outcome,
    );
    if (bytes != null) return (kind: _FallbackKind.stored, wholeFile: null);
    if (outcome.wholeFile != null) {
      return (kind: _FallbackKind.wholeFile, wholeFile: outcome.wholeFile);
    }
    return (kind: _FallbackKind.failed, wholeFile: null);
  }

  /// Releases a streaming fetch's single-flight slot.
  ///
  /// Idempotent: it can be reached both by the fallback path and by the
  /// method's `finally`.
  void _finishStream(
    String key,
    _Route route,
    Completer<_BlockOutcome> completer,
    _BlockOutcome? outcome,
  ) {
    if (_inflight.remove(key) == null) {
      if (!completer.isCompleted) completer.complete(outcome ?? _BlockOutcome.failed(null));
      return;
    }
    final n = (_inflightByKey[route.cacheKey] ?? 1) - 1;
    if (n <= 0) {
      _inflightByKey.remove(route.cacheKey);
    } else {
      _inflightByKey[route.cacheKey] = n;
    }
    if (!completer.isCompleted) {
      // A null outcome means "streaming could not serve this": waiters should
      // retry through the block path rather than treat it as final.
      completer.complete(outcome ?? _BlockOutcome.failed(null));
    }
  }

  void _recordTotal(_Route route, int? total) {
    if (total == null || total <= 0) return;
    route.setTotal(total);
    _knownTotals.remove(route.cacheKey);
    _knownTotals[route.cacheKey] = total;
    while (_knownTotals.length > _knownTotalsCap) {
      _knownTotals.remove(_knownTotals.keys.first);
    }
    unawaited(cache?.writeTotal(route.storageCacheKey, total));
  }

  /// Probes the upstream total byte length via a 1-byte range request (`0-0`)
  /// so a first-read tail jump never sends a `Range` end past EOF.
  Future<int?> _probeTotalSize(_Route route) async {
    HttpClientRequest? probeReq;
    try {
      final resp = await route.gate.run(
        () async {
          if (route.disposed) throw const HttpException('route disposed');
          final req = await route.client.getUrl(Uri.parse(route.upstreamUrl));
          probeReq = req;
          route.headers.forEach(req.headers.set);
          req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
          return req.close().timeout(responseHeadersTimeout);
        },
        priority: true,
      );
      if (resp == null) return null;
      final declared = parseContentRangeHeader(
        resp.headers.value(HttpHeaders.contentRangeHeader),
      );
      final total = declared?.total ??
          (resp.statusCode == HttpStatus.ok && resp.contentLength > 0
              ? resp.contentLength
              : null);
      unawaited(resp.drain<void>().catchError((_) {}));
      if (total != null && total > 0) {
        _recordTotal(route, total);
        return total;
      }
    } catch (e) {
      try {
        probeReq?.abort();
      } catch (_) {}
      AppLog.instance.d('NetdiskTransport', 'total probe failed: $e');
    }
    return null;
  }

  static Future<Uint8List> _collectBytes(Stream<List<int>> resp) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// Byte view of [data] (HTTP chunk lists are not always [Uint8List]).
  static Uint8List _sliceBytes(List<int> data, int start, [int? end]) {
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    return Uint8List.sublistView(bytes, start, end);
  }
}

/// Per-CDN chunking and pacing policy for [NetdiskTransport].
class NetdiskCdnPolicy {
  const NetdiskCdnPolicy({
    required this.blockSize,
    required this.maxConcurrent,
    required this.startSpacing,
    required this.probeTotalBeforeTail,
    this.allowPriorityBurst = true,
  });

  final int blockSize;
  final int maxConcurrent;
  final Duration startSpacing;
  final bool probeTotalBeforeTail;

  /// Whether priority serving reads may exceed [maxConcurrent] by 1 slot.
  ///
  /// 115 enforces a strict concurrent/rate threshold (`115 pmt 3-2` trips on a
  /// 4th simultaneous request), whereas Quark accepts burst connections cleanly.
  final bool allowPriorityBurst;

  /// Namespaced cache key when [blockSize] differs from the legacy 4 MiB chunk
  /// size, preventing cross-block-size collisions with pre-existing disk blocks.
  String storageCacheKey(String cacheKey) =>
      blockSize == NetdiskTransport.chunkSize
          ? cacheKey
          : '$cacheKey/b${blockSize ~/ 1024}k';
}

/// Tracks an in-flight prefetch-only upstream request so a far seek can abort
/// it immediately without disturbing requests that a live serving relay joined.
class _PrefetchToken {
  _PrefetchToken(this.blockIndex);

  final int blockIndex;
  bool promotedToServing = false;
  bool aborted = false;
  HttpClientRequest? activeRequest;

  void abort() {
    if (aborted) return;
    aborted = true;
    try {
      activeRequest?.abort();
    } catch (_) {}
    activeRequest = null;
  }
}

class _Route {
  _Route({
    required this.id,
    required this.upstreamUrl,
    required this.headers,
    required this.cacheKey,
    required this.policy,
    this.redirectUrl,
    this.refresh,
  }) : gate = _FetchGate(
          maxConcurrent: policy.maxConcurrent,
          startSpacing: policy.startSpacing,
          allowPriorityBurst: policy.allowPriorityBurst,
        );

  final int id;
  String upstreamUrl;
  Map<String, String> headers;
  final String cacheKey;
  final NetdiskCdnPolicy policy;
  final Map<int, _PrefetchToken> _activePrefetches = {};

  _PrefetchToken registerPrefetch(int blockIndex) {
    final token = _PrefetchToken(blockIndex);
    _activePrefetches[blockIndex] = token;
    return token;
  }

  void promotePrefetch(int blockIndex) {
    _activePrefetches[blockIndex]?.promotedToServing = true;
  }

  void unregisterPrefetch(int blockIndex, _PrefetchToken token) {
    if (identical(_activePrefetches[blockIndex], token)) {
      _activePrefetches.remove(blockIndex);
    }
  }

  /// Aborts in-flight prefetch-only requests far from [targetBlockIndex] so
  /// their CDN slots and bandwidth return to the new seek position immediately.
  int abortFarPrefetches(int targetBlockIndex, {int keepWithinBlocks = 2}) {
    var aborted = 0;
    final toAbort = <_PrefetchToken>[];
    for (final token in _activePrefetches.values) {
      if (token.promotedToServing || token.aborted) continue;
      if ((token.blockIndex - targetBlockIndex).abs() > keepWithinBlocks) {
        toAbort.add(token);
      }
    }
    for (final token in toAbort) {
      token.abort();
      aborted++;
    }
    return aborted;
  }

  int get blockSize => policy.blockSize;

  String get storageCacheKey => policy.storageCacheKey(cacheKey);

  int? _total;
  int? get total => _total;
  final Completer<int?> _totalReady = Completer<int?>();

  void setTotal(int value) {
    if (value <= 0) return;
    _total = value;
    if (!_totalReady.isCompleted) {
      _totalReady.complete(value);
    }
  }

  Future<int?> waitForTotal(Duration timeout) {
    if (_total != null) return Future<int?>.value(_total);
    if (disposed) return Future<int?>.value(null);
    return _totalReady.future.timeout(timeout, onTimeout: () => _total);
  }

  /// Stable server stream URL that redirects to a fresh signed URL per request.
  final String? redirectUrl;
  final Future<ResolvedStreamTarget> Function()? refresh;

  /// Whether the background re-pin already ran for this route.
  bool repinned = false;

  /// Set once the upstream answered with a bare 200 (Range ignored): the
  /// stream is then relayed whole and block prefetching is pointless.
  bool wholeFileMode = false;

  /// Serialises/caps this route's upstream fetches per [NetdiskCdnPolicy].
  final _FetchGate gate;

  /// When the route was registered; drives [isStartingUp].
  final DateTime registeredAt = DateTime.now();

  /// A cold open is still converging: the player has several readers starting
  /// and only the first frames matter.
  bool get isStartingUp =>
      DateTime.now().difference(registeredAt) <
      NetdiskTransport.startupPrefetchGrace;

  /// Whether the startup-depth log line was already emitted for this route.
  bool loggedStartupPrefetch = false;

  /// Set once the player jumps to a new offset (user seek): clears the cold
  /// startup prefetch cap so post-seek blocks N+1/N+2 pipeline immediately.
  bool seeked = false;

  bool disposed = false;

  HttpClient? _client;

  /// Upstream client shared by every relay and prefetch of this route, so a
  /// TCP connection built for one block is reused by the next, and closing
  /// one relay does not abort fetches the prefetcher is still counting on.
  HttpClient get client {
    if (disposed) {
      throw StateError('Route $cacheKey has been disposed');
    }
    return _client ??= HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = NetdiskTransport._connectTimeout;
  }

  /// Aborts this route's upstream fetches (route replaced / shutdown).
  void disposeClient() {
    disposed = true;
    if (!_totalReady.isCompleted) {
      _totalReady.complete(_total);
    }
    for (final token in _activePrefetches.values.toList()) {
      token.abort();
    }
    _activePrefetches.clear();
    gate.cancelAll();
    _client?.close(force: true);
    _client = null;
  }
}

/// Caps how many upstream fetches run at once and spaces their starts.
///
/// A semaphore plus a monotonic "next allowed start" stamp: the CDN rejects
/// *bursts* (not just excess concurrency), so releasing a slot must also wait
/// for the spacing window.
class _FetchGate {
  _FetchGate({
    this.maxConcurrent = NetdiskTransport.throttledCdnConcurrency,
    this.startSpacing = NetdiskTransport.throttledCdnStartSpacing,
    this.allowPriorityBurst = true,
  });

  /// The request window; a route that keeps getting `115 pmt` only widens the
  /// spacing (see [penalize]), because the CDN limit is a request *rate*.
  final int maxConcurrent;
  Duration startSpacing;
  final bool allowPriorityBurst;

  int _active = 0;
  bool _closed = false;
  DateTime _nextStart = DateTime.fromMillisecondsSinceEpoch(0);

  /// Serving reads wait at the front, prefetches at the back.
  ///
  /// After a seek the player asks for one block immediately; if the prefetch
  /// window were queued ahead of it, the seek would wait a whole prefetch
  /// round-trip before its first byte.
  final List<_GateWaiter> _waiters = <_GateWaiter>[];

  /// How many queued prefetches were dropped because the reader moved away.
  int cancelledPrefetchCount = 0;

  /// How many times a position jump asked the gate to drop prefetches
  /// (regardless of whether any were still queued).
  int prefetchCancelCalls = 0;

  /// Narrows the window after the CDN rejected a request as too fast.
  ///
  /// A single rejection is tolerated (it can be a cold connection racing the
  /// previous request); two within a minute means the requests are starting too
  /// close together. Only the *spacing* grows: the limit is a request rate, not
  /// a connection count, and lowering concurrency too starved a 4K remux on a
  /// link where one connection delivers ~10 Mbps (measured: the window collapsed
  /// to a single in-flight fetch).
  void penalize() {
    final now = DateTime.now();
    final windowStart = _penaltyWindowStart;
    if (windowStart == null || now.difference(windowStart) > const Duration(minutes: 1)) {
      _penaltyWindowStart = now;
      _recentRejections = 0;
    }
    _recentRejections++;
    if (_recentRejections % 2 != 0) return;
    final next = startSpacing + const Duration(milliseconds: 150);
    startSpacing = next > NetdiskTransport.throttledCdnMaxStartSpacing
        ? NetdiskTransport.throttledCdnMaxStartSpacing
        : next;
  }

  DateTime? _penaltyWindowStart;
  int _recentRejections = 0;

  /// Runs [action] under the window. Returns null when a queued prefetch was
  /// cancelled before it started (the reader moved away).
  Future<T?> run<T>(Future<T> Function() action, {bool priority = false}) async {
    if (!await _acquire(priority: priority)) return null;
    try {
      return await action();
    } finally {
      _release();
    }
  }

  /// Drops prefetches that have not started yet, freeing the window for a new
  /// position (a seek).
  ///
  /// Requests already in flight are left alone: they are usually part of a
  /// shared single-flight future other readers are awaiting. Measured on a
  /// phone, a seek left 2-3 queued prefetches of the old position competing
  /// with the block the user was waiting for.
  int cancelPendingPrefetch() {
    prefetchCancelCalls++;
    var dropped = 0;
    for (var i = _waiters.length - 1; i >= 0; i--) {
      final waiter = _waiters[i];
      if (waiter.priority) continue;
      _waiters.removeAt(i);
      if (!waiter.completer.isCompleted) {
        waiter.completer.complete(false);
        dropped++;
      }
    }
    cancelledPrefetchCount += dropped;
    return dropped;
  }

  /// Cancels all queued waiters (both serving and prefetch) on route disposal.
  void cancelAll() {
    _closed = true;
    for (final waiter in _waiters) {
      if (!waiter.completer.isCompleted) {
        waiter.completer.complete(false);
      }
    }
    _waiters.clear();
  }

  Future<bool> _acquire({required bool priority}) async {
    final waitStartedAt = DateTime.now();
    var waited = false;
    // Capacity *and* spacing in one loop: every await must re-check both,
    // otherwise two waiters released by the same event start together (which is
    // what produced `115 pmt` rejections and, earlier, more than the intended
    // number of requests in flight).
    while (true) {
      if (_closed) return false;
      if (_active >= _effectiveLimit(priority)) {
        waited = true;
        final waiter = _GateWaiter(priority: priority);
        if (priority) {
          _waiters.insert(0, waiter);
        } else {
          _waiters.add(waiter);
        }
        final granted = await waiter.completer.future;
        if (!granted || _closed) return false;
        continue;
      }
      final now = DateTime.now();
      if (_nextStart.isAfter(now)) {
        waited = true;
        await Future<void>.delayed(_nextStart.difference(now));
        continue;
      }
      if (_closed) return false;
      _nextStart = now.add(startSpacing);
      break;
    }
    if (waited) {
      final waitedMs = DateTime.now().difference(waitStartedAt).inMilliseconds;
      if (waitedMs >= 300) {
        debugPrint(
          'MEDIO-TRANSPORT gate wait ${waitedMs}ms '
          '(priority=$priority active=$_active limit=${_effectiveLimit(priority)})',
        );
      }
    }
    _active++;
    return true;
  }

  /// Serving reads may always use one slot beyond the window.
  ///
  /// After a seek the previous reader's requests are still in flight and cannot
  /// be interrupted without failing a shared single-flight future. Without the
  /// extra slot the seek waits for one of them to finish (measured: +1 s before
  /// its first byte). The extra request is a rate-limit risk the CDN answers
  /// with a cheap same-URL retry.
  int _effectiveLimit(bool priority) {
    if (priority) {
      return allowPriorityBurst ? maxConcurrent + 1 : maxConcurrent;
    }
    // Prefetches must not squeeze out a serving read that is already waiting:
    // a cold open has several readers at once, and the ones the user is waiting
    // for are the tail index and the resume position. One prefetch may keep
    // running so the window still fills in the background.
    if (_hasPriorityWaiter) return 1;
    return maxConcurrent;
  }

  bool get _hasPriorityWaiter => _waiters.any((w) => w.priority);

  void _release() {
    if (_active > 0) _active--;
    if (_waiters.isNotEmpty) {
      final waiter = _waiters.removeAt(0);
      if (!waiter.completer.isCompleted) waiter.completer.complete(true);
    }
  }
}

/// One queued request waiting for a slot in [_FetchGate].
class _GateWaiter {
  _GateWaiter({required this.priority});
  final bool priority;
  final Completer<bool> completer = Completer<bool>();
}

/// One live localhost connection reading a file, used to spot the readers the
/// player has moved away from (see [isStaleReader]).
class _RelayState {
  _RelayState({
    required this.id,
    required this.startBytes,
    this.isBounded = false,
  });

  final int id;

  /// Byte offset the client asked for when it opened the relay.
  final int startBytes;

  /// True when the client requested a bounded byte range (`bytes=a-b`).
  final bool isBounded;

  final DateTime startedAt = DateTime.now();

  /// Byte offset served so far; [startBytes] until the first block flushes.
  late int servedPos = startBytes;

  /// Set once a newer non-tail open-ended relay jumped far away (seek/resume).
  /// Superseded relays never wake back up even if a later seek comes nearby.
  bool superseded = false;

  /// Set once the relay is throttled as an abandoned reader.
  bool stale = false;

  /// When [stale] was last set; drives the drop-after-stale-long-enough rule.
  DateTime? staleSince;

  String get rangeLabel => 'bytes=$startBytes-';
}

class _WholeFileRelay {
  _WholeFileRelay(this.response);
  final HttpClientResponse response;
}

/// How a failed streaming attempt was resolved.
enum _FallbackKind {
  /// The block path fetched and stored the block; serve it from the cache.
  stored,

  /// The upstream answered a bare 200: the relay must switch to whole-file mode.
  wholeFile,

  /// Retries/re-resolve were spent; end this relay.
  failed,
}

/// Result of [_NetdiskTransport._streamBlockToClient].
class _HeadWindow {
  _HeadWindow(
    this.bytes,
    this.total,
    this.contentType, {
    this.fetched = false,
    this.gaveUp = false,
    this.wholeFile,
  });
  final int bytes;
  final int? total;
  final ContentType? contentType;

  /// True when the streaming attempt fell back to the block path and that
  /// fetch already stored the block: the serving loop can re-read it instead
  /// of fetching the same range again.
  final bool fetched;

  /// True when the fallback retried and still could not get the block: the relay
  /// must end instead of running the same retry cycle a second time.
  final bool gaveUp;

  /// Set when the upstream ignored `Range` and returned `200 OK`; handed back
  /// directly to `_relayWholeFile` so we don't leak the socket or re-fetch.
  final _WholeFileRelay? wholeFile;
}

class _UpstreamFetch {
  _UpstreamFetch.ranged(this.bytes, this.total, this.contentType)
      : wholeFile = null,
        statusCode = null,
        shortBytes = null,
        connectionFailed = false,
        rateLimited = false;
  _UpstreamFetch.wholeFile(this.wholeFile)
      : bytes = null,
        total = null,
        contentType = null,
        statusCode = null,
        shortBytes = null,
        connectionFailed = false,
        rateLimited = false;
  _UpstreamFetch.status(this.statusCode)
      : bytes = null,
        total = null,
        contentType = null,
        wholeFile = null,
        shortBytes = null,
        connectionFailed = false,
        rateLimited = false;
  _UpstreamFetch.rateLimited(this.statusCode)
      : bytes = null,
        total = null,
        contentType = null,
        wholeFile = null,
        shortBytes = null,
        connectionFailed = false,
        rateLimited = true;
  _UpstreamFetch.short(this.shortBytes)
      : bytes = null,
        total = null,
        contentType = null,
        wholeFile = null,
        statusCode = null,
        connectionFailed = false,
        rateLimited = false;
  _UpstreamFetch.connectionFailure()
      : bytes = null,
        total = null,
        contentType = null,
        wholeFile = null,
        statusCode = null,
        shortBytes = null,
        connectionFailed = true,
        rateLimited = false;

  /// Cancelled while queued: the reader moved away before this fetch started.
  _UpstreamFetch.cancelled()
      : bytes = null,
        total = null,
        contentType = null,
        wholeFile = null,
        statusCode = null,
        shortBytes = null,
        connectionFailed = false,
        rateLimited = false;

  final Uint8List? bytes;
  final int? total;
  final ContentType? contentType;
  final _WholeFileRelay? wholeFile;
  final int? statusCode;

  /// Set when a 206 body was shorter than (or offset from) its own
  /// `Content-Range`; the number is the bytes actually received.
  final int? shortBytes;
  final bool connectionFailed;

  /// True for a CDN throttle (`115 pmt`): same URL, retry after backoff.
  final bool rateLimited;

  /// True when the request was dropped while queued (the reader moved away).
  bool get cancelled =>
      bytes == null &&
      wholeFile == null &&
      !connectionFailed &&
      statusCode == null &&
      shortBytes == null &&
      !rateLimited;
}

class _BlockOutcome {
  _BlockOutcome.ranged(this.bytes, this.total, this.contentType)
      : wholeFile = null,
        statusCode = null;
  _BlockOutcome.whole(this.wholeFile)
      : bytes = null,
        total = null,
        contentType = null,
        statusCode = null;
  _BlockOutcome.failed(this.statusCode)
      : bytes = null,
        total = null,
        contentType = null,
        wholeFile = null;

  final Uint8List? bytes;
  final int? total;
  final ContentType? contentType;
  final _WholeFileRelay? wholeFile;
  final int? statusCode;
}

/// Progressive in-memory buffer for an active streaming block download so
/// secondary relays joining the same block (e.g. MP4 playback at `bytes=44-`
/// right after the `bytes=0-` header probe closed) can stream bytes as they
/// arrive instead of blocking until the entire 4 MiB block completes.
class _LiveBlockBuffer {
  _LiveBlockBuffer({required this.expected});

  int expected;
  int? total;
  ContentType? contentType;

  final List<Uint8List> _chunks = [];
  int _length = 0;
  bool _done = false;
  int _waiters = 0;
  Completer<void>? _signal;

  int get length => _length;
  bool get isDone => _done;
  bool get hasWaiters => _waiters > 0;

  void addWaiter() => _waiters++;
  void removeWaiter() {
    if (_waiters > 0) _waiters--;
  }

  void _notify() {
    final s = _signal;
    if (s != null && !s.isCompleted) {
      _signal = null;
      s.complete();
    }
  }

  Future<void> waitForUpdate() {
    if (_done) return Future<void>.value();
    _signal ??= Completer<void>();
    return _signal!.future;
  }

  void setMeta(
    int? resolvedTotal,
    ContentType? ct, {
    int? expectedLength,
  }) {
    if (resolvedTotal != null) total = resolvedTotal;
    if (ct != null) contentType = ct;
    if (expectedLength != null && expectedLength > 0) {
      expected = expectedLength;
    }
    _notify();
  }

  void addChunk(Uint8List chunk) {
    if (chunk.isEmpty) return;
    _chunks.add(chunk);
    _length += chunk.length;
    _notify();
  }

  Uint8List sliceRange(int start, int end) {
    if (end <= start || start >= _length) return Uint8List(0);
    final clampedEnd = end > _length ? _length : end;
    final out = Uint8List(clampedEnd - start);
    var offset = 0;
    var writePos = 0;
    for (final c in _chunks) {
      final chunkEnd = offset + c.length;
      if (chunkEnd <= start) {
        offset = chunkEnd;
        continue;
      }
      if (offset >= clampedEnd) break;
      final from = start > offset ? start - offset : 0;
      final to = clampedEnd < chunkEnd ? clampedEnd - offset : c.length;
      final count = to - from;
      out.setRange(writePos, writePos + count, c, from);
      writePos += count;
      offset = chunkEnd;
    }
    return writePos == out.length ? out : Uint8List.sublistView(out, 0, writePos);
  }

  void finish({required bool succeeded}) {
    if (_done) return;
    _done = true;
    _notify();
  }
}
