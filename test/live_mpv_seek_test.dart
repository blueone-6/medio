@TestOn('windows')
library;

// Live mpv (desktop) start/seek latency probe against a real Emby strm item.
//
// Skipped unless EMBY_LIVE_SERVER is set (same contract as
// `live_emby_playback_test.dart`):
//
//   $env:EMBY_LIVE_SERVER='https://media.example.top'
//   $env:EMBY_LIVE_API_KEY='...'    # or EMBY_LIVE_USER/PASS
//   $env:EMBY_LIVE_USER_ID='...'
//   $env:EMBY_LIVE_ITEM='190'       # optional
//   $env:EMBY_LIVE_MPV_TUNING='off' # optional: default = the app's profile
//   flutter test test/live_mpv_seek_test.dart
//
// What it measures (the desktop half of "tap → picture" that the API probe
// cannot see):
//   * open → demuxer knows the duration (header + first packets arrived)
//   * open → playback clock advances (mpv filled its cache and started audio)
//   * seek to 50% → clock advances past the target again
//
// `vo=null` keeps the run headless: the video decoder is not part of this
// number, which is intentional — the desktop regression the tuning addresses is
// network + demux + seek, not decode.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:media_client/core/player/netdisk_transport.dart';
import 'package:media_client/core/player/player_http_headers.dart';

const _chromeUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
const _p115Referer = 'https://115.com/';

String? _server;
String? _token;
String? _userId;
HttpClient? _client;

Uri _u(String path) => Uri.parse('$_server$path');

bool _skip() => Platform.environment['EMBY_LIVE_SERVER'] == null;

Map<String, String> _auth() => {if (_token != null) 'X-Emby-Token': _token!};

Future<String> _resolveStreamUrl(String itemId) async {
  final piReq =
      await _client!.postUrl(_u('/emby/Items/$itemId/PlaybackInfo?UserId=$_userId'));
  _auth().forEach(piReq.headers.set);
  piReq.headers.set('Content-Type', 'application/json');
  piReq.headers.set(
    'X-Emby-Authorization',
    'MediaBrowser Client="medio-live-mpv", Device="CI", '
        'DeviceId="live-mpv-0001", Version="1.0.0"',
  );
  piReq.write(jsonEncode({'UserId': _userId, 'StartTimeTicks': 0}));
  final piRes = await piReq.close();
  final json = jsonDecode(await piRes.transform(utf8.decoder).join())
      as Map<String, dynamic>;
  final source = (json['MediaSources'] as List<dynamic>? ?? const []).first
      as Map<String, dynamic>;
  final path = source['Path'] as String? ?? '';
  final strm = !path.startsWith('http') ||
      path.contains('redirect_url') ||
      source['IsRemote'] == true;
  if (strm) {
    final apiKey = Platform.environment['EMBY_LIVE_API_KEY'];
    final streamUrl = '$_server/emby/Videos/$itemId/stream?static=true'
        '${apiKey != null ? '&api_key=$apiKey' : ''}';
    // Mimic the desktop app: resolve the 307 chain first and hand mpv the CDN
    // URL, so range requests do not pay one Emby round trip each.
    var url = streamUrl;
    for (var hop = 0; hop < 4; hop++) {
      final req = await _client!.getUrl(Uri.parse(url));
      req.followRedirects = false;
      _auth().forEach(req.headers.set);
      req.headers.set('User-Agent', _chromeUa);
      req.headers.set('Referer', _p115Referer);
      req.headers.set('Range', 'bytes=0-0');
      final res = await req.close();
      await res.drain<void>();
      final location = res.headers.value(HttpHeaders.locationHeader);
      if (location == null) break;
      url = Uri.parse(url).resolve(location).toString();
    }
    return url;
  }
  return (source['DirectStreamUrl'] as String?) ??
      '$_server/emby/Videos/$itemId/stream?static=true';
}

void main() {
  if (_skip()) {
    test('live mpv probe (skipped: EMBY_LIVE_SERVER not set)', () {});
    return;
  }

  setUpAll(() async {
    MediaKit.ensureInitialized();
    _server = Platform.environment['EMBY_LIVE_SERVER'];
    _userId = Platform.environment['EMBY_LIVE_USER_ID'];
    _token = Platform.environment['EMBY_LIVE_API_KEY'];
    _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    if (_userId == null) {
      throw StateError('EMBY_LIVE_USER_ID is required for this probe');
    }
  });

  tearDownAll(() {
    _client?.close(force: true);
  });

  test('open + seek latency with the app mpv profile', () async {
    final itemId = Platform.environment['EMBY_LIVE_ITEM'] ?? '190';
    final cdnUrl = await _resolveStreamUrl(itemId);
    final tuning = Platform.environment['EMBY_LIVE_MPV_TUNING'] != 'off';
    final viaTransport = Platform.environment['EMBY_LIVE_MPV_TRANSPORT'] == '1';
    final cdnHeaders = <String, String>{
      'Referer': _p115Referer,
      'Origin': _p115Referer,
      'User-Agent': _chromeUa,
    };
    final url = viaTransport
        ? await NetdiskTransport.instance.register(
            upstreamUrl: cdnUrl,
            headers: cdnHeaders,
            cacheKey: 'live-probe/$itemId',
          )
        : cdnUrl;
    // ignore: avoid_print
    print('probe cdn host=${Uri.tryParse(cdnUrl)?.host} len=${cdnUrl.length}');

    final player = Player(configuration: const PlayerConfiguration(libass: true));
    if (tuning) {
      await player.applyExternalCdnPlaybackOptions(
        headers: {
          'Referer': _p115Referer,
          'Origin': _p115Referer,
          'User-Agent': _chromeUa,
        },
      );
      await player.applyStreamCacheOptions(enabled: true);
      await player.applyStreamProbeTuning(enabled: true);
    }

    final sw = Stopwatch()..start();
    int? durationMs;
    int? bufferingDoneMs;
    int? clockMs;
    final subs = <StreamSubscription<dynamic>>[];
    subs.add(player.stream.duration.listen((d) {
      if (durationMs == null && d > Duration.zero) durationMs = sw.elapsedMilliseconds;
    }));
    subs.add(player.stream.buffering.listen((b) {
      if (bufferingDoneMs == null && !b) bufferingDoneMs = sw.elapsedMilliseconds;
    }));
    subs.add(player.stream.position.listen((p) {
      if (clockMs == null && p > const Duration(milliseconds: 300)) {
        clockMs = sw.elapsedMilliseconds;
      }
    }));

    await player.open(Media(url, httpHeaders: {
      'Referer': _p115Referer,
      'User-Agent': _chromeUa,
    }));
    final openReturnedMs = sw.elapsedMilliseconds;

    // Wait for the clock to run.
    await player.stream.position
        .firstWhere((p) => p > const Duration(milliseconds: 300))
        .timeout(const Duration(seconds: 40));
    final playMs = sw.elapsedMilliseconds;
    final duration = player.state.duration;

    // ── seek to 50% → clock lands and advances ──
    final target = Duration(milliseconds: duration.inMilliseconds ~/ 2);
    final seekSw = Stopwatch()..start();
    await player.seek(target);
    final seekIssuedMs = seekSw.elapsedMilliseconds;
    await player.stream.position
        .firstWhere((p) => p >= target + const Duration(milliseconds: 300))
        .timeout(const Duration(seconds: 40));
    final seekLandedMs = seekSw.elapsedMilliseconds;
    final seekPos = player.state.position;

    for (final s in subs) {
      await s.cancel();
    }

    // ignore: avoid_print
    print(
      '===== live mpv probe =====\n'
      '  item=$itemId tuning=$tuning transport=$viaTransport duration=$duration\n'
      '  open() returned: ${openReturnedMs}ms\n'
      '  demuxer header: ${durationMs ?? -1}ms\n'
      '  buffering=false: ${bufferingDoneMs ?? -1}ms\n'
      '  clock > 0.3s: $playMs ms\n'
      '  seek issued: ${seekIssuedMs}ms\n'
      '  seek position >= target+0.3s: ${seekLandedMs}ms '
      '(target=${target.inSeconds}s landed=${seekPos.inSeconds}s)',
    );

    await player.dispose();
    if (viaTransport) {
      NetdiskTransport.instance.unregister(url);
      await NetdiskTransport.instance.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
