import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:media_kit/media_kit.dart';

import '../../config/app_config.dart';
import '../layout/platform_layout.dart';

// Native mpv backend only; not part of the public media_kit API.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/player/real.dart' as native;

/// Tuned stream-cache values; the background prefetch suspension
/// (`prefetch_suspend.dart`) restores exactly these after resume.
const kStreamCacheSecs = 90;
const kStreamDemuxerReadaheadSecs = 90;

/// Applies HTTP headers and stream tuning on libmpv before opening a remote URL.
extension PlayerPlaybackHttpHeaders on Player {
  Future<void> applyPlaybackHttpHeaders(Map<String, String>? headers) async {
    if (kIsWeb) return;
    final platform = this.platform;
    if (platform is! native.NativePlayer) return;

    if (headers == null || headers.isEmpty) {
      await platform.setProperty('http-header-fields', '');
    } else {
      final value = headers.entries.map((e) => '${e.key}: ${e.value}').join('\r\n');
      await platform.setProperty('http-header-fields', value);
    }
  }

  /// External-CDN playback needs Referer/User-Agent on every byte request
  /// (libavformat level). [headers] supplies the values; pass `null` or an
  /// empty map to clear all overrides.
  Future<void> applyExternalCdnPlaybackOptions(
      {Map<String, String>? headers}) async {
    if (kIsWeb) return;
    final platform = this.platform;
    if (platform is! native.NativePlayer) return;

    if (headers == null || headers.isEmpty) {
      await Future.wait([
        platform.setProperty('referrer', ''),
        platform.setProperty('user-agent', ''),
        platform.setProperty('http-header-fields', ''),
        platform.setProperty('demuxer-lavf-o', ''),
        platform.setProperty('demuxer-lavf-probesize', ''),
        platform.setProperty('demuxer-lavf-analyzeduration', ''),
      ]);
      return;
    }

    final referer = headers['Referer'] ?? headers['Origin'] ?? '';
    final origin = headers['Origin'] ?? headers['Referer'] ?? '';
    final ua = headers['User-Agent'] ?? AppConfig.httpUserAgent;
    final normalizedHeaders = <String, String>{
      if (referer.isNotEmpty) 'Referer': referer,
      if (origin.isNotEmpty) 'Origin': origin,
      'User-Agent': ua,
    };
    final headerBlock =
        normalizedHeaders.entries.map((e) => '${e.key}: ${e.value}').join('\r\n');

    // Quark's CDN rejects requests with a `Referer` (403 Referer ACL), so a
    // provider switch (115 → quark) must clear any previously set referrer
    // instead of leaving the stale 115 value in place.
    // Do not use stream-lavf-o=headers=… — mpv splits lavf options on commas and
    // Referer URLs contain colons, which breaks header injection for external CDNs.
    await Future.wait([
      platform.setProperty('referrer', referer.isNotEmpty ? referer : ''),
      platform.setProperty('user-agent', ua),
      platform.setProperty('http-header-fields', headerBlock),
      platform.setProperty('demuxer-lavf-o', ''),
      platform.setProperty('demuxer-lavf-probesize', ''),
      platform.setProperty('demuxer-lavf-analyzeduration', ''),
    ]);
  }

  /// Android: prefer audiotrack output (OpenSL can fail silently on some OEM builds).
  Future<void> applyAndroidPlaybackOutput() async {
    if (kIsWeb || !isAndroidMobileUi) return;
    final platform = this.platform;
    if (platform is! native.NativePlayer) return;
    await platform.setProperty('ao', 'audiotrack');
  }

  /// Smaller probe window for Emby proxy streams (fallback path).
  ///
  /// `probesize` bounds how many bytes libavformat reads before it reports the
  /// stream layout; `analyzeduration` bounds how much *media time* it studies.
  /// The default analyse window is measured in seconds of media, which on a
  /// 4K remux means megabytes and hundreds of milliseconds before the first
  /// frame. Both are safe to shrink for Matroska/MP4, whose headers are at the
  /// front of the file (and for the localhost netdisk relay, whose "network"
  /// is the loopback, so tiny reads are not exposed to real RTTs).
  Future<void> applyStreamProbeTuning({required bool enabled}) async {
    if (kIsWeb) return;
    // Tiny probes often fail on Android's network stack; desktop can keep the fast path.
    if (isAndroidMobileUi) {
      enabled = false;
    }
    final platform = this.platform;
    if (platform is! native.NativePlayer) return;
    if (enabled) {
      await Future.wait([
        platform.setProperty('demuxer-lavf-probesize', '262144'),
        platform.setProperty('demuxer-lavf-analyzeduration', '0.1'),
      ]);
    } else {
      await Future.wait([
        platform.setProperty('demuxer-lavf-probesize', ''),
        platform.setProperty('demuxer-lavf-analyzeduration', ''),
      ]);
    }
  }

  /// Pre-warm the mpv network cache so `set sid` (demuxer cache flush) does not
  /// stall video while re-reading from the HTTP stream.
  ///
  /// `mpv_set_property('sid', ...)` flushes the ffmpeg demuxer cache but the
  /// mpv network-layer cache (raw HTTP bytes) survives.  With [cacheSecs]
  /// seconds pre-buffered the demuxer re-processes cached data instead of
  /// re-fetching over the network.
  Future<void> applyStreamCacheOptions({
    bool enabled = true,
    int cacheSecs = kStreamCacheSecs,
    String demuxerMaxBytes = '200M',
    int demuxerReadaheadSecs = kStreamDemuxerReadaheadSecs,
  }) async {
    if (kIsWeb) return;
    final platform = this.platform;
    if (platform is! native.NativePlayer) return;
    if (!enabled) {
      await Future.wait([
        platform.setProperty('cache', 'auto'),
        platform.setProperty('cache-secs', ''),
        platform.setProperty('demuxer-max-bytes', ''),
        platform.setProperty('demuxer-readahead-secs', ''),
        platform.setProperty('cache-on-disk', ''),
        platform.setProperty('cache-pause-initial', ''),
        platform.setProperty('cache-pause-wait', ''),
        platform.setProperty('hr-seek', ''),
        platform.setProperty('hr-seek-framedrop', ''),
        platform.setProperty('demuxer-max-back-bytes', ''),
        platform.setProperty('stream-lavf-o', ''),
      ]);
      return;
    }
    // Batch all independent libmpv property writes in parallel:
    // - `cache-on-disk=no`: NetdiskTransport already persists blocks on disk;
    //   avoid double disk writes on the first-byte path.
    // - `cache-pause-initial=yes` + `cache-pause-wait=0.35`: wait briefly for a
    //   small decoded cushion after open/seek so playback does not stutter
    //   while keeping seek/startup wait crisp.
    // - `hr-seek=no` + `hr-seek-framedrop=yes`: default to fast keyframe seeks
    //   (matching Android/TV ExoPlayer `CLOSEST_SYNC`) instead of decoding and
    //   discarding seconds of 4K frames from the prior keyframe; short nudges
    //   (< 15 s) temporarily enable exact seek in PlayerScreen.
    // - `demuxer-max-back-bytes=96M` + `demuxer-seekable-cache=yes`: keep
    //   recent audio+video in RAM for instant rewind without CDN re-fetches.
    await Future.wait([
      platform.setProperty('cache', 'yes'),
      platform.setProperty('cache-secs', cacheSecs.toString()),
      platform.setProperty('demuxer-max-bytes', demuxerMaxBytes),
      platform.setProperty(
          'demuxer-readahead-secs', demuxerReadaheadSecs.toString()),
      platform.setProperty('cache-on-disk', 'no'),
      platform.setProperty('cache-pause-initial', 'yes'),
      platform.setProperty('cache-pause-wait', '0.5'),
      platform.setProperty('hr-seek', 'no'),
      platform.setProperty('hr-seek-framedrop', 'yes'),
      platform.setProperty('demuxer-max-back-bytes', '96M'),
      platform.setProperty('demuxer-seekable-cache', 'yes'),
      platform.setProperty('network-timeout', '60'),
      platform.setProperty(
        'stream-lavf-o',
        'reconnect=1,reconnect_streamed=1,reconnect_delay_max=7,multiple_requests=1',
      ),
    ]);
  }
}
