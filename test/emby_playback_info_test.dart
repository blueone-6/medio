import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/models/emby/emby_playback_info.dart';
import 'package:media_client/models/emby/emby_subtitle_option.dart';

void main() {
  group('EmbyPlaybackInfo subtitles', () {
    test('parses subtitle streams and builds Subtitles API URLs', () {
      const itemId = 'item-guid';
      const mediaSourceId = 'ms-guid';
      const server = 'http://192.168.1.10:8096';

      final json = {
        'PlaySessionId': 'session-1',
        'MediaSources': [
          {
            'Id': mediaSourceId,
            'Path': 'https://cdn.example.com/movie.mkv',
            'MediaStreams': [
              {
                'Type': 'Video',
                'Index': 0,
              },
              {
                'Type': 'Subtitle',
                'Index': 2,
                'Codec': 'subrip',
                'Language': 'chi',
                'DisplayTitle': '简体中文',
                'IsExternal': true,
                'IsDefault': true,
              },
              {
                'Type': 'Subtitle',
                'Index': 3,
                'Codec': 'ass',
                'Language': 'eng',
                'Title': 'English',
              },
            ],
          },
        ],
      };

      final info = EmbyPlaybackInfo.fromResponse(
        json,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'secret-token',
      );

      expect(info.subtitles.length, 2);
      expect(info.subtitles[0].index, 2);
      expect(info.subtitles[0].label, '简体中文');
      expect(info.subtitles[0].format, 'srt');
      expect(info.subtitles[0].isExternal, isTrue);
      expect(info.subtitles[0].isDefault, isTrue);
      expect(
        info.subtitles[0].streamUrl,
        'http://192.168.1.10:8096/emby/Videos/$itemId/$mediaSourceId/Subtitles/2/Stream.srt?api_key=secret-token',
      );

      expect(info.subtitles[1].format, 'ass');
      expect(info.subtitles[1].isExternal, isFalse);
      expect(
        info.subtitles[1].streamUrl,
        'http://192.168.1.10:8096/emby/Videos/$itemId/$mediaSourceId/Subtitles/3/Stream.ass?api_key=secret-token',
      );
      expect(info.preferredSubtitle?.index, 2);

      final noDefault = EmbyPlaybackInfo.fromResponse(
        {
          'MediaSources': [
            {
              'Id': mediaSourceId,
              'Path': 'https://cdn.example.com/movie.mkv',
              'MediaStreams': [
                {
                  'Type': 'Subtitle',
                  'Index': 5,
                  'Codec': 'srt',
                },
              ],
            },
          ],
        },
        itemId: itemId,
        serverPublicBase: server,
      );
      expect(noDefault.preferredSubtitle, isNull);
    });

    test('preferredExoTextSubtitle skips PGS/embedded streams and prefers external SRT', () {
      const itemId = 'item-guid';
      const mediaSourceId = 'ms-guid';
      const server = 'http://192.168.1.10:8096';

      final json = {
        'MediaSources': [
          {
            'Id': mediaSourceId,
            'Path': 'https://cdn.example.com/movie.mkv',
            'MediaStreams': [
              {
                'Type': 'Subtitle',
                'Index': 1,
                'Codec': 'hdmv_pgs_subtitle',
                'DisplayTitle': '特效字幕',
                'IsDefault': true,
              },
              {
                'Type': 'Subtitle',
                'Index': 2,
                'Codec': 'subrip',
                'Language': 'chi',
                'DisplayTitle': '简体中文',
                'IsExternal': true,
              },
              {
                'Type': 'Subtitle',
                'Index': 3,
                'Codec': 'ass',
                'Language': 'eng',
                'Title': 'English ASS',
                'IsExternal': true,
              },
            ],
          },
        ],
      };

      final info = EmbyPlaybackInfo.fromResponse(
        json,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
      );

      final exo = info.preferredExoTextSubtitle;
      expect(exo, isNotNull);
      expect(exo!.index, 2);
      expect(exo.format, 'srt');
      expect(exo.exoStreamFormat, 'srt');
      expect(exo.exoStreamUrl, contains('/Subtitles/2/Stream.srt'));

      final ass = info.subtitles.firstWhere((t) => t.index == 3);
      expect(ass.exoStreamFormat, 'srt');
      expect(ass.exoStreamUrl, contains('/Subtitles/3/Stream.srt'));
      expect(ass.exoStreamUrl, isNot(contains('Stream.ass')));

      // Embedded text subtitles must NOT be returned for server-side API extraction.
      final embeddedOnly = EmbyPlaybackInfo.fromResponse(
        {
          'MediaSources': [
            {
              'Id': mediaSourceId,
              'Path': 'https://cdn.example.com/movie.mkv',
              'MediaStreams': [
                {
                  'Type': 'Subtitle',
                  'Index': 2,
                  'Codec': 'subrip',
                  'Language': 'chi',
                  'IsExternal': false,
                },
              ],
            },
          ],
        },
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
      );
      expect(embeddedOnly.preferredExoTextSubtitle, isNull);
    });

    test('resolvePlaybackStreamUrl proxies moviepilot strm on fresh play', () {
      const itemId = '2465';
      const mediaSourceId = 'mediasource_2465';
      const server = 'https://media.example.com';

      const info = EmbyPlaybackInfo(
        playSessionId: 'session-1',
        mediaSourceId: mediaSourceId,
        streamUrl:
            'http://moviepilot:3000/api/v1/plugin/P115StrmHelper/redirect_url?pickcode=abc&api_key=tok',
      );

      final url = resolvePlaybackStreamUrl(
        info: info,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
      );

      expect(url, contains('/Videos/$itemId/stream'));
      expect(url, isNot(contains('stream.mkv')));
      expect(url, contains('MediaSourceId=$mediaSourceId'));
      expect(url, contains('Static=true'));
      expect(url, contains('X-Emby-Token=tok'));
      expect(url, isNot(contains('PlaySessionId')));
      expect(url, isNot(contains('moviepilot')));
    });

    test('resolvePlaybackStreamUrl proxies moviepilot strm on resume without stream ticks', () {
      const itemId = '2465';
      const mediaSourceId = 'mediasource_2465';
      const server = 'https://media.example.com';
      const ticks = 1253978370;

      const info = EmbyPlaybackInfo(
        playSessionId: 'session-1',
        mediaSourceId: mediaSourceId,
        streamUrl:
            'http://moviepilot:3000/api/v1/plugin/P115StrmHelper/redirect_url?pickcode=abc',
      );

      final url = resolvePlaybackStreamUrl(
        info: info,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
        startTimeTicks: ticks,
      );

      expect(url, contains('/Videos/$itemId/stream'));
      expect(url, contains('Static=true'));
      expect(url, isNot(contains('StartTimeTicks')));
      expect(url, isNot(contains('PlaySessionId')));
      expect(url, isNot(contains('moviepilot')));
    });

    test('strmViaEmbyStream marks Emby stream entry for P115 strm', () {
      const embyStreamUrl =
          'https://media.example.com/emby/Videos/2465/stream?MediaSourceId=mediasource_2465&Static=true&X-Emby-Token=tok';

      const info = EmbyPlaybackInfo(
        playSessionId: 'session-1',
        mediaSourceId: 'mediasource_2465',
        streamUrl: embyStreamUrl,
        strmViaEmbyStream: true,
      );

      expect(info.streamUrl, embyStreamUrl);
      expect(info.strmViaEmbyStream, isTrue);
    });

    test('resolvePlaybackStreamUrl keeps public CDN on fresh play', () {
      const itemId = 'item-guid';
      const mediaSourceId = 'ms-guid';
      const server = 'http://192.168.1.10:8096';
      const cdn = 'https://cdn.example.com/movie.mkv';

      const info = EmbyPlaybackInfo(
        playSessionId: 's',
        mediaSourceId: mediaSourceId,
        streamUrl: cdn,
      );

      final url = resolvePlaybackStreamUrl(
        info: info,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
      );

      expect(url, cdn);
    });

    test('resolvePlaybackStreamUrl uses Emby stream for external CDN resume', () {
      const itemId = 'item-guid';
      const mediaSourceId = 'ms-guid';
      const server = 'http://192.168.1.10:8096';
      const ticks = 6000000000; // 10 min

      const info = EmbyPlaybackInfo(
        playSessionId: 's',
        mediaSourceId: mediaSourceId,
        streamUrl: 'https://cdn.example.com/movie.mkv',
      );

      final url = resolvePlaybackStreamUrl(
        info: info,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
        startTimeTicks: ticks,
      );

      expect(url, contains('/Videos/$itemId/stream.mkv'));
      expect(url, contains('PlaySessionId=s'));
      expect(url, contains('MediaSourceId=$mediaSourceId'));
      expect(url, contains('StartTimeTicks=$ticks'));
      expect(url, isNot(contains('Static=true')));
      expect(url, contains('api_key=tok'));
    });

    test('playbackSourcesNeedStreamProxy detects moviepilot Path', () {
      final json = {
        'MediaSources': [
          {
            'Id': 'mediasource_2465',
            'Path':
                'http://moviepilot:3000/api/v1/plugin/P115StrmHelper/redirect_url?pickcode=abc',
            'DirectStreamUrl':
                '/videos/2465/stream?MediaSourceId=mediasource_2465&Static=true&StartTimeTicks=4036399835',
          },
        ],
      };
      expect(
        playbackSourcesNeedStreamProxy(json, 'https://media.example.com'),
        isTrue,
      );
    });

    test('needsEmbyStreamProxy treats docker OpenList paths as proxy targets',
        () {
      // Quark strm items expose the OpenList bridge through a Compose service
      // name (`openlist`) that a remote client cannot resolve — it must go
      // through Emby's `/Videos/{id}/stream` proxy.
      expect(
        needsEmbyStreamProxy(
          'http://openlist:5244/d/quarktv/%E5%9B%BD%E6%BC%AB/x.mp4',
          'http://203.0.113.10:8095',
        ),
        isTrue,
      );
      // Public CDN / FQDN / IP hosts are opened directly.
      expect(
        needsEmbyStreamProxy(
          'https://dl-c-zb-u.drive.quark.cn/x.mp4',
          'http://203.0.113.10:8095',
        ),
        isFalse,
      );
    });

    test('resolvePlaybackStreamUrl proxies openlist quark strm through Emby',
        () {
      const itemId = '6753';
      const mediaSourceId = 'mediasource_6753';
      const server = 'http://203.0.113.10:8095';

      const info = EmbyPlaybackInfo(
        playSessionId: 'session-1',
        mediaSourceId: mediaSourceId,
        streamUrl:
            'http://openlist:5244/d/quarktv/x.mp4?api_key=tok',
      );

      final url = resolvePlaybackStreamUrl(
        info: info,
        itemId: itemId,
        serverPublicBase: server,
        accessToken: 'tok',
      );

      expect(url, contains('/emby/Videos/$itemId/stream'));
      expect(url, isNot(contains('openlist')));
      expect(url, contains('Static=true'));
      expect(url, contains('X-Emby-Token=tok'));
    });

    test('buildEmbySubtitleStreamUrl respects /emby in server base path', () {
      final url = buildEmbySubtitleStreamUrl(
        serverPublicBase: 'http://host:8096/emby',
        itemId: 'a',
        mediaSourceId: 'b',
        index: 1,
        format: 'vtt',
        accessToken: 't',
      );
      expect(url, 'http://host:8096/emby/Videos/a/b/Subtitles/1/Stream.vtt?api_key=t');
    });

    test('copyWithSubtitles replaces subtitles and preserves session fields', () {
      const original = EmbyPlaybackInfo(
        playSessionId: 'session-1',
        mediaSourceId: 'ms-guid',
        streamUrl: 'http://server/Videos/123/stream',
        runTimeTicks: 14300000000,
        strmViaEmbyStream: true,
      );
      // Original has no subtitles (lazy resolution: subs=0)
      expect(original.subtitles, isEmpty);

      final freshSubs = [
        const EmbySubtitleOption(
          index: 2,
          label: 'Simplified Chinese',
          streamUrl: 'http://server/Videos/123/ms-guid/Subtitles/2/Stream.srt',
          format: 'srt',
          language: 'chi',
          isDefault: true,
          isForced: false,
          isExternal: true,
        ),
        const EmbySubtitleOption(
          index: 3,
          label: 'English',
          streamUrl: 'http://server/Videos/123/ms-guid/Subtitles/3/Stream.ass',
          format: 'ass',
          language: 'eng',
          isDefault: false,
          isForced: false,
          isExternal: true,
        ),
      ];
      final merged = original.copyWithSubtitles(freshSubs);

      // Subtitles are replaced
      expect(merged.subtitles.length, 2);
      expect(merged.subtitles.first.label, 'Simplified Chinese');
      expect(merged.preferredSubtitle?.label, 'Simplified Chinese');

      // Session fields are preserved (not replaced with fresh PlaybackInfo)
      expect(merged.playSessionId, 'session-1');
      expect(merged.mediaSourceId, 'ms-guid');
      expect(merged.streamUrl, 'http://server/Videos/123/stream');
      expect(merged.runTimeTicks, 14300000000);
      expect(merged.strmViaEmbyStream, isTrue);
    });

    test('hasResolvedMediaStreams distinguishes probed subtitle-free items from unprobed strm', () {
      const server = 'http://emby.local:8095';
      final probedNoSubs = EmbyPlaybackInfo.fromResponse(
        {
          'PlaySessionId': 'ps-probed',
          'MediaSources': [
            {
              'Id': 'ms-1',
              'Path': 'http://openlist:5244/d/115/anime.mp4',
              'MediaStreams': [
                {'Type': 'Video', 'Index': 0, 'Codec': 'hevc'},
                {'Type': 'Audio', 'Index': 1, 'Codec': 'aac'},
              ],
            },
          ],
        },
        itemId: '100',
        serverPublicBase: server,
        accessToken: 'tok',
      );
      expect(probedNoSubs.subtitles, isEmpty);
      expect(probedNoSubs.hasResolvedMediaStreams, isTrue);

      final unprobed = EmbyPlaybackInfo.fromResponse(
        {
          'PlaySessionId': 'ps-cold',
          'MediaSources': [
            {
              'Id': 'ms-2',
              'Path': 'http://openlist:5244/d/115/cold.mp4',
              'MediaStreams': <Map<String, dynamic>>[],
            },
          ],
        },
        itemId: '101',
        serverPublicBase: server,
        accessToken: 'tok',
      );
      expect(unprobed.subtitles, isEmpty);
      expect(unprobed.hasResolvedMediaStreams, isFalse);
    });
  });
}
