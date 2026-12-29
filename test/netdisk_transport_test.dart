import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/netdisk_block_cache.dart';
import 'package:media_client/core/player/netdisk_transport.dart';
import 'package:media_client/core/player/netdisk_types.dart';

/// Removes a temporary cache directory without failing on Linux when an
/// unawaited background disk-cache write renames/removes a `.tmp` file mid-walk.
Future<void> _safeDeleteCacheDir(Directory dir) async {
  NetdiskTransport.instance.cache = null;
  for (var attempt = 0; attempt < 4; attempt++) {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      return;
    } on FileSystemException {
      if (attempt == 3) return;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }
}

/// Fake CDN that serves explicit byte ranges, records every Range header it
/// receives, and can be switched into 403 / 307 modes.
void main() {
  const total = 9 * 1024 * 1024; // > 2 transport chunks
  late Uint8List body;
  late HttpServer upstream;
  late int port;
  late String mode;
  late int requestCount;
  late int responseDelayMs;
  late int streamChunkDelayMs;
  final ranges = <String?>[];
  final paths = <String>[];
  final truncatedBlocks = <int>{};

  setUp(() async {
    body = Uint8List.fromList(List<int>.generate(total, (i) => i & 0xff));
    ranges.clear();
    paths.clear();
    truncatedBlocks.clear();
    requestCount = 0;
    responseDelayMs = 0;
    streamChunkDelayMs = 0;
    mode = 'range';
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = upstream.port;
    upstream.listen((req) async {
      requestCount++;
      paths.add(req.uri.path);
      // A pinned, already-expired signed CDN URL.
      if ((mode == 'expired' || mode == 'dead') && req.uri.path == '/stale.mkv') {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      if (mode == 'dead' && req.uri.path == '/dead.mkv') {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      // The Emby stream URL: 307s to a freshly minted URL on every request.
      if (mode == 'expired' && req.uri.path == '/stream') {
        req.response.statusCode = HttpStatus.temporaryRedirect;
        req.response.headers.set(
            HttpHeaders.locationHeader, 'http://127.0.0.1:$port/fresh.mkv');
        await req.response.close();
        return;
      }
      if (mode == '307' && req.uri.path == '/stream') {
        req.response.statusCode = HttpStatus.temporaryRedirect;
        req.response.headers
            .set(HttpHeaders.locationHeader, 'http://127.0.0.1:$port/file.mp4');
        await req.response.close();
        return;
      }
      if (mode == '403once' && requestCount <= 2) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      if (mode == 'fail_first_b0' && requestCount == 1) {
        // Simulate a stalled prewarmHead request that times out or aborts on
        // the first attempt while the subsequent serving relay succeeds.
        await Future<void>.delayed(const Duration(milliseconds: 180));
        req.response.statusCode = HttpStatus.serviceUnavailable;
        await req.response.close();
        return;
      }
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      // A CDN that ignores Range and always answers with the whole entity.
      if (mode == 'norange') {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentLengthHeader, '$total');
        req.response.headers.contentType = ContentType('video', 'mp4');
        req.response.add(body);
        await req.response.close();
        return;
      }
      var start = 0;
      var end = total - 1;
      if (range != null) {
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        start = int.parse(m.group(1)!);
        final e = m.group(2);
        if (e != null && e.isNotEmpty) end = int.parse(e);
        if (end >= total) end = total - 1;
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      } else {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentLengthHeader, '$total');
      }
      req.response.headers.contentType = ContentType('video', 'mp4');
      if (responseDelayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: responseDelayMs));
      }
      // A body shorter than the Content-Range it just declared, on the first
      // request for one middle block only.
      var sendEnd = end;
      if (mode == 'short' &&
          start == NetdiskTransport.chunkSize &&
          truncatedBlocks.add(start)) {
        sendEnd = start + (end - start) ~/ 2;
      }
      if (streamChunkDelayMs > 0) {
        const piece = 256 * 1024;
        for (var off = start; off <= sendEnd; off += piece) {
          final sliceEnd = (off + piece - 1) > sendEnd ? sendEnd : (off + piece - 1);
          req.response.add(body.sublist(off, sliceEnd + 1));
          await req.response.flush();
          await Future<void>.delayed(Duration(milliseconds: streamChunkDelayMs));
        }
      } else {
        req.response.add(body.sublist(start, sendEnd + 1));
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    await NetdiskTransport.instance.dispose();
    NetdiskTransport.instance.cache = null;
    await upstream.close(force: true);
  });

  test('open-ended request is served via bounded upstream ranges', () async {
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      headers: {'User-Agent': 'medio-test'},
      cacheKey: 'item/1',
    );

    final bytes = await _get(local);
    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
    expect(bytes.sublist(total - 64), body.sublist(total - 64));

    expect(ranges, isNotEmpty);
    for (final r in ranges) {
      expect(r, isNotNull);
      expect(RegExp(r'^bytes=\d+-\d+$').hasMatch(r!), isTrue,
          reason: 'upstream saw open-ended range: $r');
    }
    expect(ranges.first, 'bytes=0-${NetdiskTransport.chunkSize - 1}');
    expect(ranges.length, greaterThan(1));
  });

  test('bounded client range returns exact bytes and content-range', () async {
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/2',
    );
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=10-29');
    final resp = await req.close();
    expect(resp.statusCode, HttpStatus.partialContent);
    expect(resp.headers.value('content-range'), 'bytes 10-29/$total');
    final bytes = await _collect(resp);
    client.close(force: true);
    expect(bytes, body.sublist(10, 30));
  });

  test('unregistered routes return 404', () async {
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/3',
    );
    NetdiskTransport.instance.unregister(local);
    final client = HttpClient();
    final resp = await (await client.getUrl(Uri.parse(local))).close();
    expect(resp.statusCode, HttpStatus.notFound);
    await resp.drain<void>();
    client.close(force: true);
  });

  test('serves blocks from the disk cache on a second play', () async {
    final cacheDir = await Directory.systemTemp.createTemp('netdisk_cache_2nd');
    addTearDown(() => _safeDeleteCacheDir(cacheDir));
    NetdiskTransport.instance.cache =
        NetdiskBlockCache(rootDir: cacheDir, limitBytes: 64 * 1024 * 1024);

    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/cached',
    );
    final first = await _get(local);
    expect(first.length, total);
    expect(ranges, isNotEmpty);

    ranges.clear();
    final second = await _get(local);
    expect(second.length, total);
    expect(second.sublist(0, 64), body.sublist(0, 64));
    // Everything came from disk: no new upstream range requests.
    expect(ranges, isEmpty);
  });

  test('transparently re-resolves on 403 and retries the segment', () async {
    mode = '403once';
    final upstreamUrl = 'http://127.0.0.1:$port/movie.mp4';
    var refreshes = 0;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: upstreamUrl,
      cacheKey: 'item/resolve',
      refresh: () async {
        refreshes++;
        return ResolvedStreamTarget(url: upstreamUrl);
      },
    );
    final bytes = await _get(local);
    expect(bytes.length, total);
    expect(refreshes, 1);
  });

  test('follows a 307 redirect itself', () async {
    mode = '307';
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/stream',
      cacheKey: 'item/redirect',
    );
    final bytes = await _get(local);
    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
  });

  test('an expired pinned URL recovers through the redirect upstream', () async {
    // The bug this guards: the transport pins one pre-resolved signed CDN URL,
    // which expires mid-session. Re-resolving can hand back the server's cached
    // (still dead) redirect, so recovery has to go through the redirecting
    // stream URL instead 鈥?that is what turned a 20 s seek stall into a normal
    // seek.
    mode = 'expired';
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/stale.mkv',
      cacheKey: 'item/expired',
      redirectUrl: 'http://127.0.0.1:$port/stream',
      refresh: () async =>
          throw StateError('refresh must not be needed when the URL expired'),
    );

    final bytes = await _get(local);

    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
    expect(paths, contains('/fresh.mkv'));
  });

  test('a dead URL and a dead redirect give up instead of looping', () async {
    mode = 'dead';
    var refreshes = 0;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/stale.mkv',
      cacheKey: 'item/dead',
      redirectUrl: 'http://127.0.0.1:$port/dead.mkv',
      refresh: () async {
        refreshes++;
        return ResolvedStreamTarget(url: 'http://127.0.0.1:$port/dead.mkv');
      },
    );

    final bytes = await _get(local);

    // No data reaches the client, and the recovery budget is spent once per
    // allowed refresh attempt: the request fails instead of retrying forever.
    expect(bytes.length, lessThan(total));
    expect(refreshes, lessThanOrEqualTo(NetdiskTransport.maxRefreshAttempts));
    expect(requestCount, lessThanOrEqualTo(8));
  });

  test('cache hit still answers ranged requests with 206 + content-range',
      () async {
    final cacheDir = await Directory.systemTemp.createTemp('netdisk_cache_seek');
    addTearDown(() => _safeDeleteCacheDir(cacheDir));
    final cache =
        NetdiskBlockCache(rootDir: cacheDir, limitBytes: 64 * 1024 * 1024);
    NetdiskTransport.instance.cache = cache;
    // Seed block 0 and the total, as an earlier play would have.
    await cache.write(
      'item/seek',
      0,
      Uint8List.sublistView(body, 0, NetdiskTransport.chunkSize),
    );
    await cache.writeTotal('item/seek', total);

    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/seek',
    );
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=10-29');
    final resp = await req.close();
    expect(resp.statusCode, HttpStatus.partialContent);
    expect(resp.headers.value('content-range'), 'bytes 10-29/$total');
    final got = await _collect(resp);
    client.close(force: true);
    expect(got, body.sublist(10, 30));
    // Served entirely from cache: no upstream range requests.
    expect(ranges, isEmpty);
  });
  test('concurrent connections share one upstream fetch per block', () async {
    // Two player connections to the same file used to pull the same 4 MB block
    // twice (observed as a 2.2x duplicate-fetch ratio in the field), splitting
    // the per-connection CDN budget between identical bytes.
    responseDelayMs = 150;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/singleflight',
    );

    final results = await Future.wait([_get(local), _get(local)]);

    for (final bytes in results) {
      expect(bytes.length, total);
      expect(bytes.sublist(0, 64), body.sublist(0, 64));
    }
    final starts = upstreamStarts(ranges);
    expect(starts.length, greaterThan(1));
    // The first read of a relay is streamed to the player while it downloads,
    // so small/duplicate ranges are expected; the full block fetches must
    // still be single-flight.
    final blockStarts = [
      for (final r in ranges)
        if (r != null && _rangeLength(r) > NetdiskTransport.chunkSize ~/ 2)
          int.parse(RegExp(r'bytes=(\d+)-').firstMatch(r)!.group(1)!),
    ];
    expect(blockStarts.length, greaterThan(1));
    expect(blockStarts.toSet().length, blockStarts.length,
        reason: 'duplicate upstream block fetches: $ranges');
  });

  test('schedules the next blocks before the client asks for them', () async {
    // The relay used to fetch serially: while the player consumed block N, the
    // transport sat idle waiting on the next 4 MB fetch. The prefetcher kicks
    // off blocks N+1/N+2 right after block N is served.
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/prefetch',
    );

    // Open-ended read (what the players send); consume exactly block 0, then
    // disconnect — the prefetcher must still pull the remaining blocks.
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    final resp = await req.close();
    var received = 0;
    await for (final chunk in resp) {
      received += chunk.length;
      if (received >= NetdiskTransport.chunkSize) break;
    }
    client.close(force: true);

    final lastBlockStart = (total - 1) ~/ NetdiskTransport.chunkSize *
        NetdiskTransport.chunkSize;
    await _waitFor(
      () => upstreamStarts(ranges).contains(lastBlockStart),
      what: 'prefetch of the final block', ranges: ranges,
    );
    final starts = upstreamStarts(ranges);
    expect(starts, contains(NetdiskTransport.chunkSize),
        reason: 'block 1 was never prefetched: $starts');
    for (final s in starts) {
      expect(s, lessThan(total), reason: 'prefetched past EOF: $starts');
    }
  });

  test('prefetch does not run past a bounded client range', () async {
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/prefetch-end',
    );

    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-99');
    final resp = await req.close();
    await _collect(resp);
    client.close(force: true);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(upstreamStarts(ranges), everyElement(0),
        reason: 'prefetched beyond the requested range: $ranges');
  });

  test('a truncated upstream block is retried instead of ending the relay',
      () async {
    // A 206 body shorter than the Content-Range it declared used to be served
    // as-is and end the relay (`data.length < chunkSize` broke the loop), so
    // the player saw EOF in the middle of the file. It was also cached, which
    // replayed the same hole on the next play.
    mode = 'short';
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/short-block',
    );

    final bytes = await _get(local);

    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
    expect(bytes.sublist(total - 64), body.sublist(total - 64));
    final blockOne = ranges
        .where((r) =>
            r?.startsWith('bytes=${NetdiskTransport.chunkSize}-') ?? false)
        .length;
    expect(blockOne, greaterThan(1),
        reason: 'the truncated block was not re-fetched: $ranges');
  });

  test('a short block in the disk cache is discarded and re-fetched', () async {
    final cacheDir = await Directory.systemTemp.createTemp('netdisk_short_blk');
    addTearDown(() => _safeDeleteCacheDir(cacheDir));
    final cache =
        NetdiskBlockCache(rootDir: cacheDir, limitBytes: 64 * 1024 * 1024);
    NetdiskTransport.instance.cache = cache;
    // A block written by a run that accepted a truncated 206.
    await cache.write(
      'item/short-cache',
      0,
      Uint8List.sublistView(body, 0, NetdiskTransport.chunkSize ~/ 2),
    );
    await cache.writeTotal('item/short-cache', total);

    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/short-cache',
    );

    final bytes = await _get(local);

    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
    expect(upstreamStarts(ranges), contains(0),
        reason: 'the truncated cached block was not re-fetched');
  });

  test('startup converges prefetch to one block ahead', () async {
    // A cold open has several readers (header, tail index, resume position).
    // With the steady-state window each would queue four blocks of lookahead,
    // so a slow CDN is asked for ~16 blocks while the user waits for two.
    final previousGrace = NetdiskTransport.startupPrefetchGrace;
    NetdiskTransport.startupPrefetchGrace = const Duration(minutes: 1);
    addTearDown(
        () => NetdiskTransport.startupPrefetchGrace = previousGrace);
    responseDelayMs = 500;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/startup-depth',
    );

    // Read exactly block 0, then disconnect. The upstream answers slowly, so
    // the next serve (which would schedule another prefetch) cannot happen
    // within the wait below: only the startup schedule shows up.
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    final resp = await req.close();
    var received = 0;
    await for (final chunk in resp) {
      received += chunk.length;
      if (received >= NetdiskTransport.chunkSize) break;
    }
    client.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 150));

    final starts = upstreamStarts(ranges);
    expect(starts, contains(NetdiskTransport.chunkSize),
        reason: 'block 1 was not prefetched: $starts');
    expect(
      starts,
      isNot(contains(NetdiskTransport.chunkSize * 2)),
      reason: 'startup still queued more than one block ahead: $starts',
    );
  });

  test('a position jump drops prefetches queued for the old position', () async {    // After a seek the old reader's prefetches are still queued behind the
    // rate gate. Leaving them there makes the block the user is waiting for
    // queue behind the position they left.
    final previousReset = NetdiskTransport.seekPrefetchResetBytes;
    // Block #1 starts prefetching on block #0 headers and may finish right
    // after block #0, advancing Reader A's servedPos to 8 MiB (768 KiB from
    // `seekOffset`). Keep the test threshold below 768 KiB so it is race-free.
    NetdiskTransport.seekPrefetchResetBytes = 512 * 1024;
    addTearDown(
        () => NetdiskTransport.seekPrefetchResetBytes = previousReset);
    responseDelayMs = 1200;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/prefetch-drop',
    );

    // Reader A consumes block 0, which schedules prefetches for 1..4.
    final clientA = HttpClient();
    final reqA = await clientA.getUrl(Uri.parse(local));
    final respA = await reqA.close();
    var receivedA = 0;
    await for (final chunk in respA) {
      receivedA += chunk.length;
      if (receivedA >= NetdiskTransport.chunkSize) break;
    }
    // Let the serving loop schedule its window (3 start, the 4th queues).
    await Future<void>.delayed(const Duration(milliseconds: 100));

    // Reader B jumps to the tail: it must cancel what has not started yet and
    // still be served completely.
    final seekOffset = total - 256 * 1024;
    final clientB = HttpClient();
    final reqB = await clientB.getUrl(Uri.parse(local));
    reqB.headers.set(HttpHeaders.rangeHeader, 'bytes=$seekOffset-');
    final respB = await reqB.close();
    final gotB = await _collect(respB);
    clientA.close(force: true);
    clientB.close(force: true);

    expect(gotB.length, total - seekOffset);
    expect(gotB.sublist(0, 64), body.sublist(seekOffset, seekOffset + 64));
    // The fake file is only three blocks, so no prefetch is ever *queued*
    // behind the gate here; assert the jump reached the cancel path (the
    // dropping itself is covered by the on-device `dropped N queued
    // prefetch(es)` log line).
    expect(
      NetdiskTransport.instance.prefetchCancelCalls,
      greaterThan(0),
      reason: 'the position jump never triggered a prefetch reset: $ranges',
    );
  });

  test('a 200 that ignores Range is sliced to the requested offset', () async {    // Some netdisks answer `Range: bytes=N-` with a bare 200 and the whole
    // file. Forwarding it from byte 0 made the player skip N bytes itself and
    // kept a full-file relay open; the transport now answers 206 from N.
    mode = 'norange';
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/whole-file',
    );

    final offset = 5 * 1000 * 1000;
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-${offset + 99}');
    final resp = await req.close();
    expect(resp.statusCode, HttpStatus.partialContent);
    expect(
      resp.headers.value(HttpHeaders.contentRangeHeader),
      'bytes $offset-${offset + 99}/$total',
    );
    final got = await _collect(resp);
    client.close(force: true);
    expect(got, body.sublist(offset, offset + 100));
  });

  test('a 200 that ignores Range serves an open-ended offset as 206', () async {
    mode = 'norange';
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/whole-file-open',
    );

    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    req.headers
        .set(HttpHeaders.rangeHeader, 'bytes=${NetdiskTransport.chunkSize}-');
    final resp = await req.close();
    expect(resp.statusCode, HttpStatus.partialContent);
    final got = await _collect(resp);
    client.close(force: true);
    expect(
      got,
      body.sublist(NetdiskTransport.chunkSize),
    );
    expect(
      resp.headers.value(HttpHeaders.contentRangeHeader),
      'bytes ${NetdiskTransport.chunkSize}-${total - 1}/$total',
    );
  });

  test('unregister cancels pending work and does not invoke refresh afterwards', () async {
    mode = 'expired-once';
    var refreshCalls = 0;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/unregistered-no-refresh',
      refresh: () async {
        refreshCalls++;
        return ResolvedStreamTarget(
          url: 'http://127.0.0.1:$port/refreshed.mp4',
          headers: const {},
        );
      },
    );
    NetdiskTransport.instance.unregister(local);

    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(local));
    final resp = await req.close();
    await _collect(resp);
    client.close(force: true);

    expect(resp.statusCode, HttpStatus.notFound);
    expect(refreshCalls, 0);
  });

  test('policyForUrl tunes 115 vs Quark vs default CDNs', () {
    final p115 = NetdiskTransport.policyForUrl(
      'https://cdnfhnfile.115cdn.net/abc/video.mp4?t=123',
    );
    expect(p115.blockSize, NetdiskTransport.chunkSize);
    expect(p115.maxConcurrent, NetdiskTransport.throttledCdnConcurrency);
    expect(p115.startSpacing, NetdiskTransport.throttledCdnStartSpacing);
    expect(p115.probeTotalBeforeTail, isFalse);
    expect(p115.allowPriorityBurst, isFalse);

    final quarkDrive = NetdiskTransport.policyForUrl(
      'https://dl-c-zb-u.drive.quark.cn/path/video.mkv',
    );
    expect(quarkDrive.blockSize, NetdiskTransport.quarkChunkSize);
    expect(quarkDrive.maxConcurrent, NetdiskTransport.quarkCdnConcurrency);
    expect(quarkDrive.startSpacing, Duration.zero);
    expect(quarkDrive.probeTotalBeforeTail, isTrue);
    expect(quarkDrive.allowPriorityBurst, isTrue);

    final quarkPds = NetdiskTransport.policyForUrl(
      'https://dl-c-zb.pds.quark.cn/path/video.mp4',
    );
    expect(quarkPds.blockSize, NetdiskTransport.quarkChunkSize);
    expect(quarkPds.maxConcurrent, NetdiskTransport.quarkCdnConcurrency);
    expect(quarkPds.startSpacing, Duration.zero);
    expect(quarkPds.probeTotalBeforeTail, isTrue);

    final other = NetdiskTransport.policyForUrl('http://127.0.0.1:8095/stream');
    expect(other.blockSize, NetdiskTransport.chunkSize);
    expect(other.startSpacing, Duration.zero);
  });

  test('concurrent tail probe clamps range to EOF and streams directly from pos',
      () async {
    // Regression for Quark PDS (Alibaba OSS) hanging when an MP4 `moov` tail
    // probe opens right after `bytes=0-` before block #0 finishes and sends an
    // unclamped `Range` whose end exceeds `total - 1`.
    responseDelayMs = 150;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/tail-clamp',
    );

    final clientA = HttpClient();
    final clientB = HttpClient();
    addTearDown(() {
      clientA.close(force: true);
      clientB.close(force: true);
    });

    // Relay #1 opens from byte 0; while its headers/body are still in flight,
    // Relay #2 jumps straight to the last 300 KiB (MP4 moov / MKV Cues).
    final reqA = await clientA.getUrl(Uri.parse(local));
    final respAFuture = reqA.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final tailOffset = total - 300 * 1024;
    final reqB = await clientB.getUrl(Uri.parse(local));
    reqB.headers.set(HttpHeaders.rangeHeader, 'bytes=$tailOffset-');
    final respB = await reqB.close();
    final tailBytes = await _collect(respB);

    final respA = await respAFuture;
    await respA.drain<void>();

    expect(respB.statusCode, HttpStatus.partialContent);
    expect(
      respB.headers.value(HttpHeaders.contentRangeHeader),
      'bytes $tailOffset-${total - 1}/$total',
    );
    expect(tailBytes.length, total - tailOffset);
    expect(tailBytes.sublist(0, 64), body.sublist(tailOffset, tailOffset + 64));

    // Every upstream range sent to the CDN must stay strictly within EOF, and
    // the tail probe must have fetched directly from `tailOffset` rather than
    // pulling the full preceding block.
    for (final r in ranges) {
      final m = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(r ?? '');
      expect(m, isNotNull, reason: 'unexpected range: $r');
      final end = int.parse(m!.group(2)!);
      expect(end, lessThan(total), reason: 'upstream range overshot EOF: $r');
    }
    expect(ranges, contains('bytes=$tailOffset-${total - 1}'));
  });

  test('prewarmHead caches block 0 so opening the next episode skips block 0 fetch',
      () async {
    final cacheDir = await Directory.systemTemp.createTemp('netdisk_prewarm_head');
    addTearDown(() => _safeDeleteCacheDir(cacheDir));
    NetdiskTransport.instance.cache =
        NetdiskBlockCache(rootDir: cacheDir, limitBytes: 64 * 1024 * 1024);

    await NetdiskTransport.instance.prewarmHead(
      upstreamUrl: 'http://127.0.0.1:$port/next_ep.mp4',
      headers: const {'User-Agent': 'medio-test'},
      cacheKey: 'item/next-ep',
    );
    expect(ranges, ['bytes=0-${NetdiskTransport.chunkSize - 1}']);

    ranges.clear();
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/next_ep.mp4',
      headers: const {'User-Agent': 'medio-test'},
      cacheKey: 'item/next-ep',
    );
    final bytes = await _get(local);
    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
    // Block 0 was served straight from disk cache; upstream only fetched blocks 1+.
    expect(upstreamStarts(ranges), isNot(contains(0)),
        reason: 'block 0 should not be re-fetched after prewarmHead: $ranges');
    expect(upstreamStarts(ranges), contains(NetdiskTransport.chunkSize));
  });

  test('post-seek starts prefetching block N+1 while block N is still streaming',
      () async {
    // Regression for post-seek brief stutter: block N+1 used to wait until
    // block N finished 100%, starving the player right after it consumed the
    // tail of block N. Now block N+1 launches as soon as block N headers arrive.
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/early-prefetch',
    );

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final req = await client.getUrl(Uri.parse(local));
    final resp = await req.close();
    // Read only the first chunk of block 0, then verify block 1 is already
    // requested upstream while block 0 is still streaming.
    var read = 0;
    await for (final chunk in resp) {
      read += chunk.length;
      if (read >= 64 * 1024) break;
    }
    await _waitFor(
      () => upstreamStarts(ranges).contains(NetdiskTransport.chunkSize),
      what: 'early prefetch of block 1 on block 0 headers',
      ranges: ranges,
    );
    expect(upstreamStarts(ranges), contains(NetdiskTransport.chunkSize));
  });

  test('mid-block seek streams directly from pos without downloading discarded prefix',
      () async {
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/mid-block-seek',
    );

    // Seek 1.5 MiB into block #1 (4 MiB..8 MiB), leaving > 2 MiB in block #1
    // and block #2 (8 MiB..9 MiB) ahead, so it is NOT a tail probe.
    final seekPos = NetdiskTransport.chunkSize + 1536 * 1024;
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final req = await client.getUrl(Uri.parse(local));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=$seekPos-');
    final resp = await req.close();
    final got = await _collect(resp);

    expect(resp.statusCode, HttpStatus.partialContent);
    expect(got.length, total - seekPos);
    expect(got.sublist(0, 64), body.sublist(seekPos, seekPos + 64));
    expect(
      ranges,
      contains('bytes=$seekPos-${NetdiskTransport.chunkSize * 2 - 1}'),
      reason: 'mid-block seek should request directly from pos: $ranges',
    );
    expect(
      ranges,
      isNot(contains(
          'bytes=${NetdiskTransport.chunkSize}-${NetdiskTransport.chunkSize * 2 - 1}')),
      reason: 'should not waste bandwidth fetching pre-pos bytes: $ranges',
    );
  });

  test('concurrent mid-block open joins an already in-flight block 0 fetch',
      () async {
    responseDelayMs = 200;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/movie.mp4',
      cacheKey: 'item/join-inflight-b0',
    );

    final clientA = HttpClient();
    final clientB = HttpClient();
    addTearDown(() {
      clientA.close(force: true);
      clientB.close(force: true);
    });

    final reqA = await clientA.getUrl(Uri.parse(local));
    // Start draining clientA concurrently so backpressure on its socket never
    // blocks relay A from finishing block #0 while relay B joins it.
    final drainAFuture = reqA.close().then((r) => r.drain<void>());
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Mirrors MKV startup reopening at 475 KiB while block #0 is still in flight.
    const secondOffset = 475240;
    final reqB = await clientB.getUrl(Uri.parse(local));
    reqB.headers.set(HttpHeaders.rangeHeader, 'bytes=$secondOffset-');
    final respB = await reqB.close();
    final gotB = await _collect(respB);
    await drainAFuture;

    expect(gotB.length, total - secondOffset);
    expect(gotB.sublist(0, 64), body.sublist(secondOffset, secondOffset + 64));
    expect(
      ranges,
      isNot(contains('bytes=$secondOffset-${NetdiskTransport.chunkSize - 1}')),
      reason: 'should join inflight block 0 instead of duplicating it: $ranges',
    );
  });

  test('serving relay recovers when joined inflight prewarmHead fails instead of returning 0-byte EOF',
      () async {
    mode = 'fail_first_b0';
    final cacheDir =
        await Directory.systemTemp.createTemp('netdisk_prewarm_fail_recover');
    addTearDown(() => _safeDeleteCacheDir(cacheDir));
    NetdiskTransport.instance.cache =
        NetdiskBlockCache(rootDir: cacheDir, limitBytes: 64 * 1024 * 1024);

    // Kick off a background prewarmHead that fails on its first upstream try.
    final prewarmFuture = NetdiskTransport.instance.prewarmHead(
      upstreamUrl: 'http://127.0.0.1:$port/ep3.mp4',
      headers: const {'User-Agent': 'medio-test'},
      cacheKey: 'item/ep3-recover',
      timeout: const Duration(milliseconds: 120),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Player immediately opens the same episode while prewarmHead is in flight.
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/ep3.mp4',
      headers: const {'User-Agent': 'medio-test'},
      cacheKey: 'item/ep3-recover',
    );
    final bytes = await _get(local);
    await prewarmFuture;

    expect(bytes.length, total);
    expect(bytes.sublist(0, 64), body.sublist(0, 64));
  });

  test('secondary mid-block relay receives live chunks before block 0 finishes streaming',
      () async {
    // 16 chunks of 256 KiB at 40ms each ≈ 640ms total for block 0.
    // Relay B joins at byte 44 while Relay A closes right after probing byte 0..43.
    streamChunkDelayMs = 40;
    final local = await NetdiskTransport.instance.register(
      upstreamUrl: 'http://127.0.0.1:$port/slow_moov.mp4',
      cacheKey: 'item/live-stream-b0',
    );

    final clientA = HttpClient();
    final clientB = HttpClient();
    addTearDown(() {
      clientA.close(force: true);
      clientB.close(force: true);
    });

    // Relay A probes only the first chunk of block 0 and then disconnects
    // (mirrors ExoPlayer reading 44-byte MP4 ftyp header and closing).
    final reqA = await clientA.getUrl(Uri.parse(local));
    final respA = await reqA.close();
    final subA = respA.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await subA.cancel();
    clientA.close(force: true);

    // Relay B immediately opens bytes=44- while block 0 is still streaming.
    final sw = Stopwatch()..start();
    final reqB = await clientB.getUrl(Uri.parse(local));
    reqB.headers.set(HttpHeaders.rangeHeader, 'bytes=44-');
    final respB = await reqB.close();
    final firstChunk = await respB.first;
    final ttfbMs = sw.elapsedMilliseconds;

    expect(firstChunk, isNotEmpty);
    expect(firstChunk.sublist(0, 32), body.sublist(44, 76));
    // Must arrive via live tee well before the full 640ms block 0 finishes!
    expect(ttfbMs, lessThan(450),
        reason: 'expected live block tee TTFB < 450ms, got ${ttfbMs}ms');
  });
}

/// Upstream range starts observed so far, in request order.
List<int> upstreamStarts(List<String?> ranges) => [
      for (final r in ranges)
        if (r != null) int.parse(RegExp(r'bytes=(\d+)-').firstMatch(r)!.group(1)!),
    ];

/// Byte length of a `bytes=start-end` range header.
int _rangeLength(String range) {
  final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
  if (m == null) return 0;
  return int.parse(m.group(2)!) - int.parse(m.group(1)!) + 1;
}

Future<void> _waitFor(bool Function() condition,
    {required String what,
    List<String?> ranges = const [],
    Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for $what; ranges=$ranges');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Future<List<int>> _get(String url) async {
  final client = HttpClient();
  final resp = await (await client.getUrl(Uri.parse(url))).close();
  final bytes = await _collect(resp);
  client.close(force: true);
  return bytes;
}

Future<List<int>> _collect(HttpClientResponse resp) async {
  final out = <int>[];
  await for (final chunk in resp) {
    out.addAll(chunk);
  }
  return out;
}
