import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/player/danmaku/danmaku_matcher.dart';
import 'package:media_client/core/player/danmaku/danmaku_models.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('sha256Bytes & DandanPlay signature', () {
    test('matches NIST FIPS 180-4 SHA-256 test vectors', () {
      expect(
        _hex(sha256Bytes(utf8.encode(''))),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        _hex(sha256Bytes(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        _hex(sha256Bytes(
          utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
        )),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
    });

    test('computes deterministic Base64(SHA256(AppId+Ts+Path+Secret))', () {
      final sig = computeDandanPlaySignature(
        appId: 'demoApp',
        appSecret: 'demoSecret',
        path: '/api/v2/search/episodes',
        timestampSeconds: 1700000000,
      );
      final expected = base64Encode(
        sha256Bytes(
          utf8.encode('demoApp1700000000/api/v2/search/episodesdemoSecret'),
        ),
      );
      expect(sig, expected);

      final headers = buildDandanPlayAuthHeaders(
        appId: 'demoApp',
        appSecret: 'demoSecret',
        path: '/api/v2/search/episodes',
        timestampSeconds: 1700000000,
      );
      expect(headers['X-AppId'], 'demoApp');
      expect(headers['X-Timestamp'], '1700000000');
      expect(headers['X-Signature'], expected);

      expect(
        buildDandanPlayAuthHeaders(
          appId: null,
          appSecret: 'secret',
          path: '/api/v2/search/episodes',
        ),
        isEmpty,
      );
    });
  });

  group('DanmakuItem & DanmakuConfig parsing', () {
    test('parses native 4-part DandanPlay p format and 8-part Bilibili format', () {
      final native = DanmakuItem.fromDandanPlayJson({
        'cid': 101,
        'p': '12.50,1,16711680,user1',
        'm': '名场面来了！\n第二行',
      });
      expect(native, isNotNull);
      expect(native!.id, 101);
      expect(native.timeSeconds, closeTo(12.5, 0.001));
      expect(native.mode, DanmakuMode.scroll);
      expect(native.colorValue, 0xFFFF0000);
      expect(native.text, '名场面来了！ 第二行');

      final bili = DanmakuItem.fromDandanPlayJson({
        'cid': '202',
        'p': '45.2,5,25,65280,1700000000,0,hash,999',
        'm': '前方高能',
      });
      expect(bili, isNotNull);
      expect(bili!.id, 202);
      expect(bili.mode, DanmakuMode.top);
      expect(bili.colorValue, 0xFF00FF00);

      final bottom = DanmakuItem.fromDandanPlayJson({
        'p': '3.0,4,16777215,u',
        'm': '底部字幕',
      }, fallbackId: 7);
      expect(bottom!.id, 7);
      expect(bottom.mode, DanmakuMode.bottom);
    });

    test('drops malformed or empty comment entries safely', () {
      expect(DanmakuItem.fromDandanPlayJson(null), isNull);
      expect(DanmakuItem.fromDandanPlayJson({'p': '1,1,16777215,u', 'm': '   '}), isNull);
      expect(DanmakuItem.fromDandanPlayJson({'p': 'bad,1,0,u', 'm': 'hi'}), isNull);
      expect(DanmakuItem.fromDandanPlayJson({'p': '-5,1,0,u', 'm': 'hi'}), isNull);
    });

    test('DanmakuConfig encodes/decodes with clamping and corrupt fallback', () {
      const defaults = DanmakuConfig();
      expect(defaults.enabled, isFalse);
      expect(defaults.opacity, closeTo(0.62, 0.001));
      expect(defaults.topAreaFraction, closeTo(0.45, 0.001));
      expect(defaults.allowBottomFixed, isFalse);

      final custom = defaults.copyWith(
        enabled: true,
        opacity: 0.5,
        topAreaFraction: 0.35,
        fontSize: 22,
        speed: 1.2,
        density: 0.4,
        preferMonochrome: true,
      );
      final roundTrip = DanmakuConfig.decode(custom.encode());
      expect(roundTrip, custom);

      final clamped = DanmakuConfig.fromJson({
        'enabled': true,
        'opacity': 99.0,
        'topAreaFraction': 0.01,
        'fontSize': 500,
        'speed': -3,
        'density': 5.0,
      });
      expect(clamped.opacity, DanmakuConfig.maxOpacity);
      expect(clamped.topAreaFraction, DanmakuConfig.minTopAreaFraction);
      expect(clamped.fontSize, DanmakuConfig.maxFontSize);
      expect(clamped.speed, DanmakuConfig.minSpeed);
      expect(clamped.density, DanmakuConfig.maxDensity);

      expect(DanmakuConfig.decode('not valid json{{{'), const DanmakuConfig());
    });
  });

  group('Title cleaning & episode matching', () {
    test('cleans tags/years and generates season queries', () {
      expect(
        buildDanmakuSearchQueries(title: '[字幕组] 葬送的芙莉莲 (2023)', seasonNumber: 1),
        ['葬送的芙莉莲'],
      );
      expect(
        buildDanmakuSearchQueries(title: '咒术回战', seasonNumber: 2),
        ['咒术回战 第2季', '咒术回战'],
      );
    });

    test('extracts episode and season numbers accurately', () {
      expect(extractEpisodeNumberFromTitle('第12话 旅程的终点'), 12);
      expect(extractEpisodeNumberFromTitle('第03集 觉醒'), 3);
      expect(extractEpisodeNumberFromTitle('EP08 - Battle'), 8);
      expect(extractEpisodeNumberFromTitle('05. Prologue'), 5);
      expect(extractEpisodeNumberFromTitle('OVA1 特别篇'), isNull);

      expect(extractSeasonNumberFromTitle('吹响！悠风号 第二季'), 2);
      expect(extractSeasonNumberFromTitle('Attack on Titan Season 3'), 3);
      expect(extractSeasonNumberFromTitle('剑来 S2'), 2);
      expect(extractSeasonNumberFromTitle('凡人修仙传'), isNull);
    });

    test('selects matching season & episode among multiple anime candidates', () {
      const candidates = [
        DanmakuAnimeMatch(
          animeId: 1001,
          animeTitle: '吹响！悠风号',
          type: 'tvseries',
          episodes: [
            DanmakuEpisodeMatch(episodeId: 10010001, episodeTitle: '第1话 欢迎加入'),
            DanmakuEpisodeMatch(episodeId: 10010002, episodeTitle: '第2话 よろしく'),
          ],
        ),
        DanmakuAnimeMatch(
          animeId: 1002,
          animeTitle: '吹响！悠风号 第二季',
          type: 'tvseries',
          episodes: [
            DanmakuEpisodeMatch(episodeId: 10020001, episodeTitle: '第1话 盛夏的号角'),
            DanmakuEpisodeMatch(episodeId: 10020002, episodeTitle: '第2话 迷茫的长笛'),
          ],
        ),
        DanmakuAnimeMatch(
          animeId: 1003,
          animeTitle: '剧场版 吹响！悠风号',
          type: 'movie',
          typeDescription: '剧场版',
          episodes: [
            DanmakuEpisodeMatch(episodeId: 10030001, episodeTitle: '剧场版'),
          ],
        ),
      ];

      final s2e2 = pickBestDanmakuEpisode(
        animes: candidates,
        queryTitle: '吹响！悠风号',
        seasonNumber: 2,
        episodeNumber: 2,
      );
      expect(s2e2?.episodeId, 10020002);

      final s1e1 = pickBestDanmakuEpisode(
        animes: candidates,
        queryTitle: '吹响！悠风号',
        seasonNumber: 1,
        episodeNumber: 1,
      );
      expect(s1e1?.episodeId, 10010001);

      final movie = pickBestDanmakuEpisode(
        animes: candidates,
        queryTitle: '吹响！悠风号',
        isMovie: true,
      );
      expect(movie?.episodeId, 10030001);
    });

    test('parses malformed anime JSON entries gracefully', () {
      expect(DanmakuAnimeMatch.fromJson(null), isNull);
      expect(DanmakuAnimeMatch.fromJson({'animeId': 0, 'animeTitle': 'x'}), isNull);
      final parsed = DanmakuAnimeMatch.fromJson({
        'animeId': 99,
        'animeTitle': '凡人修仙传',
        'episodes': [
          {'episodeId': 990001, 'episodeTitle': '第1话'},
          {'episodeId': 'invalid'},
        ],
      });
      expect(parsed, isNotNull);
      expect(parsed!.episodes.length, 1);
      expect(parsed.episodes.first.episodeId, 990001);
    });
  });
}
