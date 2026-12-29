import 'dart:collection';

import 'package:dio/dio.dart';

import '../core/logging/app_log.dart';
import '../core/player/danmaku/danmaku_matcher.dart';
import '../core/player/danmaku/danmaku_models.dart';
import '../models/emby/emby_media_item.dart';
import 'settings_service.dart';

/// Client for DandanPlay Open API v2 (and self-hosted compatible servers).
///
/// Automatically matches Emby items by series title + season/episode number,
/// supports manual keyword search + episode selection, and keeps a small
/// in-memory LRU cache of fetched comment timelines.
class DanmakuService {
  DanmakuService(
    this._settings, {
    Dio? dio,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 12),
                headers: const {
                  'Accept': 'application/json',
                  'User-Agent': 'MediaClient/1.0',
                },
              ),
            );

  final SettingsService _settings;
  final Dio _dio;

  static const int _maxCachedEpisodes = 8;
  final LinkedHashMap<int, List<DanmakuItem>> _commentCache =
      LinkedHashMap<int, List<DanmakuItem>>();

  void close() {
    _dio.close(force: false);
  }

  /// Searches DandanPlay anime & episode candidates for [keyword].
  Future<({List<DanmakuAnimeMatch> animes, String? error, bool requiresAuth})>
      searchEpisodes(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return (animes: const <DanmakuAnimeMatch>[], error: null, requiresAuth: false);
    }

    const path = '/api/v2/search/episodes';
    final baseUrl = _settings.danmakuApiBaseUrl;
    final url = '$baseUrl$path';
    final authHeaders = buildDandanPlayAuthHeaders(
      appId: _settings.danmakuAppId,
      appSecret: _settings.danmakuAppSecret,
      path: path,
    );

    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: {'anime': trimmed},
        options: Options(
          headers: authHeaders.isEmpty ? null : authHeaders,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      final code = resp.statusCode ?? 0;
      if (code == 401 || code == 403) {
        return (
          animes: const <DanmakuAnimeMatch>[],
          error: '弹幕接口需要认证，请在「设置 → 弹幕服务」配置 AppId / AppSecret 或自建服务地址',
          requiresAuth: true,
        );
      }
      if (code < 200 || code >= 300) {
        return (
          animes: const <DanmakuAnimeMatch>[],
          error: '弹幕搜索失败 (HTTP $code)',
          requiresAuth: false,
        );
      }
      final data = resp.data;
      if (data is! Map) {
        return (
          animes: const <DanmakuAnimeMatch>[],
          error: '弹幕接口返回格式异常',
          requiresAuth: false,
        );
      }
      final rawAnimes = data['animes'];
      final list = <DanmakuAnimeMatch>[];
      if (rawAnimes is List) {
        for (final entry in rawAnimes) {
          final parsed = DanmakuAnimeMatch.fromJson(entry);
          if (parsed != null) list.add(parsed);
        }
      }
      return (animes: list, error: null, requiresAuth: false);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) {
        return (
          animes: const <DanmakuAnimeMatch>[],
          error: '弹幕接口需要认证，请在「设置 → 弹幕服务」配置 AppId / AppSecret 或自建服务地址',
          requiresAuth: true,
        );
      }
      AppLog.instance.w('Danmaku', 'searchEpisodes failed: ${e.message}');
      return (
        animes: const <DanmakuAnimeMatch>[],
        error: '无法连接弹幕服务，请检查网络或服务地址',
        requiresAuth: false,
      );
    } catch (e) {
      AppLog.instance.w('Danmaku', 'searchEpisodes error: $e');
      return (
        animes: const <DanmakuAnimeMatch>[],
        error: '弹幕搜索出错',
        requiresAuth: false,
      );
    }
  }

  /// Fetches and parses danmaku comments for a DandanPlay [episodeId].
  Future<({List<DanmakuItem> comments, String? error, bool requiresAuth})>
      fetchComments(int episodeId) async {
    final cached = _commentCache.remove(episodeId);
    if (cached != null) {
      _commentCache[episodeId] = cached;
      return (comments: cached, error: null, requiresAuth: false);
    }

    final path = '/api/v2/comment/$episodeId';
    final baseUrl = _settings.danmakuApiBaseUrl;
    final url = '$baseUrl$path';
    final authHeaders = buildDandanPlayAuthHeaders(
      appId: _settings.danmakuAppId,
      appSecret: _settings.danmakuAppSecret,
      path: path,
    );

    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: const {
          'withRelated': 'true',
          'chConvert': '1',
        },
        options: Options(
          headers: authHeaders.isEmpty ? null : authHeaders,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      final code = resp.statusCode ?? 0;
      if (code == 401 || code == 403) {
        return (
          comments: const <DanmakuItem>[],
          error: '弹幕接口需要认证，请在「设置 → 弹幕服务」配置 AppId / AppSecret 或自建服务地址',
          requiresAuth: true,
        );
      }
      if (code < 200 || code >= 300) {
        return (
          comments: const <DanmakuItem>[],
          error: '获取弹幕失败 (HTTP $code)',
          requiresAuth: false,
        );
      }

      final data = resp.data;
      final rawComments = data is Map ? data['comments'] : null;
      final items = <DanmakuItem>[];
      if (rawComments is List) {
        for (var i = 0; i < rawComments.length; i++) {
          final parsed =
              DanmakuItem.fromDandanPlayJson(rawComments[i], fallbackId: i + 1);
          if (parsed != null) items.add(parsed);
        }
      }
      items.sort((a, b) {
        final cmp = a.timeSeconds.compareTo(b.timeSeconds);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

      _commentCache[episodeId] = items;
      while (_commentCache.length > _maxCachedEpisodes) {
        _commentCache.remove(_commentCache.keys.first);
      }
      return (comments: items, error: null, requiresAuth: false);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) {
        return (
          comments: const <DanmakuItem>[],
          error: '弹幕接口需要认证，请在「设置 → 弹幕服务」配置 AppId / AppSecret 或自建服务地址',
          requiresAuth: true,
        );
      }
      AppLog.instance.w('Danmaku', 'fetchComments($episodeId) failed: ${e.message}');
      return (
        comments: const <DanmakuItem>[],
        error: '加载弹幕失败，请稍后重试',
        requiresAuth: false,
      );
    } catch (e) {
      AppLog.instance.w('Danmaku', 'fetchComments($episodeId) error: $e');
      return (
        comments: const <DanmakuItem>[],
        error: '解析弹幕数据失败',
        requiresAuth: false,
      );
    }
  }

  /// Auto-matches [item] against DandanPlay by title + season/episode number
  /// and loads its comments.
  Future<DanmakuLoadResult> autoMatchAndLoad(EmbyMediaItem item) async {
    final isEpisode = item.type == 'Episode';
    final isMovie = item.type == 'Movie';
    final primaryTitle = (isEpisode && (item.seriesName?.trim().isNotEmpty ?? false))
        ? item.seriesName!.trim()
        : item.name.trim();
    if (primaryTitle.isEmpty) {
      return const DanmakuLoadResult(errorMessage: '当前影片缺少标题，无法匹配弹幕');
    }

    final queries = buildDanmakuSearchQueries(
      title: primaryTitle,
      seasonNumber: isEpisode ? item.parentIndexNumber : null,
    );
    if (queries.isEmpty) {
      return const DanmakuLoadResult(errorMessage: '未找到匹配的弹幕剧集');
    }

    final allCandidates = <DanmakuAnimeMatch>[];
    final seenAnimeIds = <int>{};
    String? lastError;
    var requiresAuth = false;

    for (final q in queries) {
      final res = await searchEpisodes(q);
      if (res.requiresAuth) {
        return DanmakuLoadResult(
          errorMessage: res.error,
          requiresAuth: true,
        );
      }
      if (res.error != null) {
        lastError = res.error;
        continue;
      }
      for (final a in res.animes) {
        if (seenAnimeIds.add(a.animeId)) {
          allCandidates.add(a);
        }
      }
      final hit = pickBestDanmakuEpisode(
        animes: allCandidates,
        queryTitle: primaryTitle,
        seasonNumber: isEpisode ? item.parentIndexNumber : null,
        episodeNumber: isEpisode ? item.indexNumber : null,
        isMovie: isMovie,
      );
      if (hit != null) {
        final commentsRes = await fetchComments(hit.episodeId);
        return DanmakuLoadResult(
          target: hit,
          comments: commentsRes.comments,
          candidates: allCandidates,
          errorMessage: commentsRes.error,
          requiresAuth: commentsRes.requiresAuth,
        );
      }
    }

    return DanmakuLoadResult(
      candidates: allCandidates,
      errorMessage: lastError ?? '未自动匹配到弹幕，可在弹幕设置中手动搜索',
      requiresAuth: requiresAuth,
    );
  }
}
