/// Pure-Dart DandanPlay API v2 request signing (SHA-256 + Base64) and
/// anime/episode auto-matching heuristics.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'danmaku_models.dart';

/// Computes the DandanPlay Open API v2 `X-Signature` header:
/// `Base64(SHA256(AppId + Timestamp + Path + AppSecret))`.
///
/// [path] must start with `/` and exclude scheme, host, and query string
/// (e.g. `/api/v2/search/episodes`).
String computeDandanPlaySignature({
  required String appId,
  required String appSecret,
  required String path,
  required int timestampSeconds,
}) {
  final normalizedPath = path.startsWith('/') ? path : '/$path';
  final payload = '$appId$timestampSeconds$normalizedPath$appSecret';
  final digest = sha256Bytes(utf8.encode(payload));
  return base64Encode(digest);
}

/// Builds DandanPlay auth headers when both [appId] and [appSecret] are set.
/// Returns an empty map for unauthenticated self-hosted compatible servers.
Map<String, String> buildDandanPlayAuthHeaders({
  required String? appId,
  required String? appSecret,
  required String path,
  int? timestampSeconds,
}) {
  final id = appId?.trim() ?? '';
  final secret = appSecret?.trim() ?? '';
  if (id.isEmpty || secret.isEmpty) return const {};
  final ts =
      timestampSeconds ?? (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000);
  return {
    'X-AppId': id,
    'X-Timestamp': '$ts',
    'X-Signature': computeDandanPlaySignature(
      appId: id,
      appSecret: secret,
      path: path,
      timestampSeconds: ts,
    ),
  };
}

/// Strips bracketed tags, trailing years, and redundant whitespace to produce
/// clean search candidates for DandanPlay `/api/v2/search/episodes`.
List<String> buildDanmakuSearchQueries({
  required String title,
  int? seasonNumber,
}) {
  final raw = title.trim();
  if (raw.isEmpty) return const [];

  var cleaned = raw
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'【[^】]*】'), ' ')
      .replaceAll(RegExp(r'\(\s*(?:19|20)\d{2}\s*\)'), ' ')
      .replaceAll(RegExp(r'（\s*(?:19|20)\d{2}\s*）'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) cleaned = raw;

  final baseWithoutSeason = cleaned
      .replaceAll(
        RegExp(
          r'(?:\s*(?:第[一二三四五六七八九十\d]+[季部期]|Season\s*\d+|S\d{1,2}))\s*$',
          caseSensitive: false,
        ),
        '',
      )
      .trim();

  final queries = <String>[];
  void addUnique(String q) {
    final trimmed = q.trim();
    if (trimmed.isNotEmpty && !queries.contains(trimmed)) {
      queries.add(trimmed);
    }
  }

  // If season > 1 and the title does not already mention the season, try
  // searching with the base title (DandanPlay returns all seasons under one
  // search when given the base series title).
  if (seasonNumber != null && seasonNumber > 1 && baseWithoutSeason.isNotEmpty) {
    addUnique('$baseWithoutSeason 第$seasonNumber季');
  }
  addUnique(cleaned);
  if (baseWithoutSeason.isNotEmpty && baseWithoutSeason != cleaned) {
    addUnique(baseWithoutSeason);
  }
  return queries;
}

/// Extracts an integer episode number from a DandanPlay episode title such as
/// `第12话 标题`, `第03集`, `EP12`, `E04`, or leading `12. 标题`.
int? extractEpisodeNumberFromTitle(String title) {
  final s = title.trim();
  if (s.isEmpty) return null;

  // Reject special/OVA/SP/PV entries unless no regular episode exists.
  if (RegExp(r'\b(?:ova|oad|sp|pv|ncop|nced|cm|menu)\b', caseSensitive: false)
      .hasMatch(s)) {
    return null;
  }

  final patterns = <RegExp>[
    RegExp(r'第\s*0*(\d{1,4})\s*[话話集回幕]'),
    RegExp(r'(?:^|[\s\-_\[【])(?:ep|e)\.?\s*0*(\d{1,4})(?:\b|[\s\-_\]】])',
        caseSensitive: false),
    RegExp(r'^#?\s*0*(\d{1,4})(?:[\s\.\-:：]|$)'),
  ];
  for (final re in patterns) {
    final m = re.firstMatch(s);
    if (m != null) {
      final n = int.tryParse(m.group(1)!);
      if (n != null && n > 0) return n;
    }
  }
  return null;
}

/// Extracts an explicit season number from an anime title (e.g. `第二季`,
/// `Season 2`, `S3`, `第2期`), or `null` if unspecified.
int? extractSeasonNumberFromTitle(String title) {
  final s = title.trim();
  if (s.isEmpty) return null;

  final arabic = RegExp(
    r'(?:第\s*0*(\d{1,2})\s*[季部期]|Season\s*0*(\d{1,2})|\bS0*(\d{1,2})\b)',
    caseSensitive: false,
  ).firstMatch(s);
  if (arabic != null) {
    for (var g = 1; g <= 3; g++) {
      final raw = arabic.group(g);
      if (raw != null) return int.tryParse(raw);
    }
  }

  final chinese = RegExp(r'第([一二三四五六七八九十]+)[季部期]').firstMatch(s);
  if (chinese != null) {
    return _chineseNumeralToInt(chinese.group(1)!);
  }
  return null;
}

int? _chineseNumeralToInt(String s) {
  const digits = <String, int>{
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  if (s == '十') return 10;
  if (s.length == 1) return digits[s];
  if (s.startsWith('十') && s.length == 2) {
    final ones = digits[s[1]];
    return ones == null ? null : 10 + ones;
  }
  if (s.length == 2 && s.endsWith('十')) {
    final tens = digits[s[0]];
    return tens == null ? null : tens * 10;
  }
  if (s.length == 3 && s[1] == '十') {
    final tens = digits[s[0]];
    final ones = digits[s[2]];
    if (tens != null && ones != null) return tens * 10 + ones;
  }
  return null;
}

String _normalizeForCompare(String raw) {
  return raw
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_:：·・,，.。!！?？~～()（）\[\]【】「」『』]'), '');
}

/// Picks the best matching anime + episode from DandanPlay search results.
DanmakuMatchedTarget? pickBestDanmakuEpisode({
  required List<DanmakuAnimeMatch> animes,
  required String queryTitle,
  int? seasonNumber,
  int? episodeNumber,
  bool isMovie = false,
}) {
  if (animes.isEmpty) return null;

  final normQuery = _normalizeForCompare(
    buildDanmakuSearchQueries(title: queryTitle).lastOrNull ?? queryTitle,
  );
  final wantedSeason = seasonNumber ?? extractSeasonNumberFromTitle(queryTitle);

  DanmakuMatchedTarget? bestTarget;
  var bestScore = -100000;

  for (final anime in animes) {
    if (anime.episodes.isEmpty) continue;

    var score = 0;
    final normTitle = _normalizeForCompare(anime.animeTitle);
    if (normTitle == normQuery) {
      score += 120;
    } else if (normQuery.isNotEmpty && normTitle.contains(normQuery)) {
      score += 75 - (normTitle.length - normQuery.length).clamp(0, 35);
    } else if (normTitle.isNotEmpty && normQuery.contains(normTitle)) {
      score += 55;
    }

    if (isMovie) {
      score += anime.isMovieLike ? 40 : -15;
    } else {
      score += anime.isMovieLike ? -30 : 20;
    }

    final animeSeason = extractSeasonNumberFromTitle(anime.animeTitle);
    if (!isMovie && wantedSeason != null) {
      if (wantedSeason == 1) {
        if (animeSeason == null || animeSeason == 1) {
          score += 35;
        } else {
          score -= 40;
        }
      } else {
        if (animeSeason == wantedSeason) {
          score += 55;
        } else if (animeSeason == null) {
          // Long-running shows (e.g. 凡人修仙传 / 遮天) often list all episodes
          // under a single untitled season entry without "第N季".
          score += 5;
        } else {
          score -= 50;
        }
      }
    }

    final epMatch = _pickEpisodeInAnime(
      anime.episodes,
      episodeNumber: episodeNumber,
      isMovie: isMovie,
    );
    if (epMatch == null) continue;
    score += epMatch.scoreBonus;

    if (score > bestScore) {
      bestScore = score;
      bestTarget = DanmakuMatchedTarget(
        animeId: anime.animeId,
        animeTitle: anime.animeTitle,
        episodeId: epMatch.episode.episodeId,
        episodeTitle: epMatch.episode.episodeTitle,
      );
    }
  }

  return bestTarget;
}

({DanmakuEpisodeMatch episode, int scoreBonus})? _pickEpisodeInAnime(
  List<DanmakuEpisodeMatch> episodes, {
  required int? episodeNumber,
  required bool isMovie,
}) {
  if (episodes.isEmpty) return null;
  if (isMovie || episodeNumber == null || episodeNumber <= 0) {
    return (episode: episodes.first, scoreBonus: 10);
  }

  for (final ep in episodes) {
    final parsed = extractEpisodeNumberFromTitle(ep.episodeTitle);
    if (parsed == episodeNumber) {
      return (episode: ep, scoreBonus: 80);
    }
  }

  // Fallback: match the trailing 4 digits of DandanPlay's episodeId convention
  // (e.g. 117460012 -> episode 12).
  for (final ep in episodes) {
    final tail = ep.episodeId % 10000;
    if (tail == episodeNumber) {
      return (episode: ep, scoreBonus: 45);
    }
  }

  // Last resort: 1-based list index if the series has enough episodes.
  if (episodeNumber >= 1 && episodeNumber <= episodes.length) {
    return (episode: episodes[episodeNumber - 1], scoreBonus: 15);
  }

  return null;
}

// ---------------------------------------------------------------------------
// Pure-Dart FIPS 180-4 SHA-256 (avoids adding an external crypto dependency).
// ---------------------------------------------------------------------------

const List<int> _sha256K = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr32(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

/// Computes the 32-byte SHA-256 digest of [input].
Uint8List sha256Bytes(List<int> input) {
  final bitLen = input.length * 8;
  final paddedLen = ((input.length + 9 + 63) ~/ 64) * 64;
  final data = Uint8List(paddedLen);
  data.setRange(0, input.length, input);
  data[input.length] = 0x80;
  final bd = ByteData.sublistView(data);
  // Write 64-bit big-endian bit length into the last 8 bytes.
  bd.setUint32(paddedLen - 8, (bitLen ~/ 0x100000000) & 0xffffffff, Endian.big);
  bd.setUint32(paddedLen - 4, bitLen & 0xffffffff, Endian.big);

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;

  final w = Uint32List(64);
  for (var offset = 0; offset < paddedLen; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = bd.getUint32(offset + i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr32(w[i - 15], 7) ^ _rotr32(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = _rotr32(w[i - 2], 17) ^ _rotr32(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;
    var f = h5;
    var g = h6;
    var h = h7;

    for (var i = 0; i < 64; i++) {
      final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + _sha256K[i] + w[i]) & 0xffffffff;
      final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  final out = Uint8List(32);
  final outBd = ByteData.sublistView(out);
  outBd.setUint32(0, h0, Endian.big);
  outBd.setUint32(4, h1, Endian.big);
  outBd.setUint32(8, h2, Endian.big);
  outBd.setUint32(12, h3, Endian.big);
  outBd.setUint32(16, h4, Endian.big);
  outBd.setUint32(20, h5, Endian.big);
  outBd.setUint32(24, h6, Endian.big);
  outBd.setUint32(28, h7, Endian.big);
  return out;
}
