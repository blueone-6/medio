import 'dart:io' show HandshakeException;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;

import '../core/layout/platform_layout.dart';
import '../config/app_config.dart';
import '../core/logging/app_log.dart';
import '../core/api/api_client.dart';
import '../core/api/api_exception.dart';
import '../core/api/api_interceptor.dart';
import '../core/network/emby_tls_pinning.dart';
import '../models/emby/emby_chapter.dart';
import '../models/emby/emby_device_profile.dart';
import '../models/emby/emby_library.dart';
import '../models/emby/emby_media_item.dart';
import '../models/emby/emby_person.dart';
import '../models/emby/emby_playback_info.dart';
import '../models/emby/emby_search_result.dart';
import '../models/emby/emby_session.dart';
import '../models/emby/emby_user.dart';
import '../utils/emby_item_type.dart';
import '../utils/emby_server_url.dart';
import '../core/player/external_cdn_headers.dart';
import '../core/player/netdisk_types.dart';
import '../core/player/playback_prewarm.dart';
import '../core/player/series_watch_anchor.dart';
import '../integrations/mp_facade.dart';
import '../utils/playback_http_headers.dart';
import '../utils/stream_redirect.dart';
import 'settings_service.dart';

/// 一页 Emby 条目及服务端总数（`TotalRecordCount`）。
typedef EmbyItemsPage = ({List<EmbyMediaItem> items, int total});

/// Emby REST client (paths relative to `{server}/emby`).
class EmbyService {
  EmbyService(
    this._settings, {
    void Function()? onUnauthorized,
    Duration unauthorizedCooldown = const Duration(seconds: 15),
    DateTime Function()? clock,
  }) {
    _authCircuitBreaker = Auth401CircuitBreakerInterceptor(
      cooldown: unauthorizedCooldown,
      onUnauthorized: onUnauthorized,
      clock: clock,
    );
    _dio = createDio(extraInterceptors: [_authCircuitBreaker]);
  }

  final SettingsService _settings;
  late final Auth401CircuitBreakerInterceptor _authCircuitBreaker;
  late final Dio _dio;

  String get _embyRoot {
    final base = _settings.embyServerUrl?.trim();
    if (base == null || base.isEmpty) {
      throw ApiException('Emby server URL not configured');
    }
    return embyApiRootForServerUrl(base);
  }

  void close({bool force = false}) {
    _subtitleCache.clear();
    _dio.close(force: force);
  }

  Map<String, String> _authHeaders() {
    final token = _settings.embyAccessToken;
    final apiKey = _settings.embyApiKey;
    if (token != null && token.isNotEmpty) {
      return {'X-Emby-Token': token};
    }
    if (apiKey != null && apiKey.isNotEmpty) {
      return {'X-Emby-Token': apiKey};
    }
    return {};
  }

  String _embyDeviceLabel() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.windows:
        return 'Windows';
      case TargetPlatform.macOS:
        return 'macOS';
      case TargetPlatform.linux:
        return 'Linux';
      case TargetPlatform.fuchsia:
        return 'Other';
    }
  }

  /// [Emby / Jellyfin requirement](https://github.com/jellyfin/jellyfin/issues/14037):
  /// `Client` / `Device` / `DeviceId` / `Version` must be present or the server throws
  /// `ArgumentNullException` (e.g. `Parameter 'appName'`).
  String _xEmbyAuthorization(String deviceId) {
    final client = AppConfig.embyClientName.replaceAll('"', "'");
    final device = _embyDeviceLabel();
    final ver = AppConfig.embyClientVersion.replaceAll('"', "'");
    return 'MediaBrowser Client="$client", Device="$device", DeviceId="$deviceId", Version="$ver"';
  }

  Future<Map<String, String>> _embyRequestHeaders({bool includeAccessToken = true}) async {
    final deviceId = await _settings.ensureEmbyClientDeviceId();
    final headers = <String, String>{
      'X-Emby-Authorization': _xEmbyAuthorization(deviceId),
    };
    if (includeAccessToken) {
      headers.addAll(_authHeaders());
    }
    return headers;
  }

  Future<void> authenticate({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final candidates = embyServerUrlCandidates(serverUrl);
    if (candidates.isEmpty) {
      throw ApiException('请输入服务器地址');
    }

    ApiException? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final url = candidates[i];
      final hasNext = i < candidates.length - 1;
      try {
        await _authenticateAtUrl(
          serverUrl: url,
          username: username,
          password: password,
        );
        return;
      } on ApiException catch (e) {
        lastError = e;
        if (hasNext && _shouldTryNextServerUrl(e)) continue;
        rethrow;
      }
    }
    throw lastError ?? ApiException('无法连接服务器，请检查地址与网络');
  }

  bool _shouldTryNextServerUrl(ApiException e) {
    final cause = e.cause;
    if (cause is DioException) return isTransientNetworkError(cause);
    return e.statusCode == null;
  }

  Future<void> _authenticateAtUrl({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    _dio.options.baseUrl = embyApiRootForServerUrl(serverUrl);
    try {
      final deviceId = await _settings.ensureEmbyClientDeviceId();
      final res = await _dio.post<Map<String, dynamic>>(
        '/Users/AuthenticateByName',
        data: {'Username': username, 'Pw': password},
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            'X-Emby-Authorization': _xEmbyAuthorization(deviceId),
          },
        ),
      );
      final data = res.data;
      if (data == null) throw ApiException('Empty auth response');
      final access = data['AccessToken'] as String?;
      final userJson = data['User'] as Map<String, dynamic>?;
      if (access == null || userJson == null) {
        throw ApiException('Invalid auth response');
      }
      final user = EmbyUser.fromJson(userJson);
      await _settings.setEmbyServerUrl(serverUrl);
      await _settings.setEmbyAccessToken(access);
      await _settings.setEmbyUserId(user.id);
      await _settings.setEmbyUserName(user.name);
      _authCircuitBreaker.reset();
      // A (re)login can point at another server/user: stale warm entries and
      // cached subtitles would hand the player another account's data.
      PlaybackPrewarm.clear();
      _subtitleCache.clear();
    } on DioException catch (e) {
      if (_isTlsCertificateFailure(e)) {
        final uri = Uri.tryParse(serverUrl);
        if (uri != null && uri.scheme.toLowerCase() == 'https') {
          final fingerprint =
              await EmbyPinnedTlsHttpOverrides.inspectUntrustedCertificate(uri);
          if (fingerprint != null && fingerprint.isNotEmpty) {
            final pinned = _settings.embyTlsCertSha256?.trim();
            final hasPinned = pinned != null && pinned.isNotEmpty;
            final mismatch =
                hasPinned && !certFingerprintsMatch(pinned, fingerprint);
            throw EmbyUntrustedCertException(
              host: uri.host,
              port: uri.hasPort ? uri.port : 443,
              fingerprint: fingerprint,
              mismatch: mismatch,
              pinnedFingerprint: hasPinned ? pinned : null,
            );
          }
        }
      }
      throwApiException(e);
    }
  }

  static bool _isTlsCertificateFailure(DioException e) {
    if (e.type == DioExceptionType.badCertificate) return true;
    final inner = e.error;
    if (inner is HandshakeException) return true;
    final text = '${e.message ?? ''} ${inner ?? ''}'.toUpperCase();
    return text.contains('CERTIFICATE_VERIFY_FAILED') ||
        text.contains('BAD_CERTIFICATE') ||
        text.contains('HANDSHAKEEXCEPTION');
  }

  Future<List<EmbyLibrary>> getUserViews() async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Views',
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data?['Items'] as List<dynamic>? ?? [];
      return items
          .whereType<Map>()
          .map((e) => EmbyLibrary.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 含 [MediaSources]（内嵌 MediaStreams）供 F-C2 规格徽章解析；勿对单卡调 PlaybackInfo。
  static const _streamSpecFields = 'MediaSources,Height,Width';

  static const _listItemFields = 'Overview,PrimaryImageTag,PrimaryImageItemId,ParentThumbItemId,ParentThumbImageTag,'
      'BackdropImageTags,UserData,CommunityRating,ProductionLocations,Genres,'
      'SeriesId,SeriesPrimaryImageTag,SeriesName,SeasonName,ParentIndexNumber,IndexNumber,ImageTags,ImageInfos,'
      '$_streamSpecFields';

  Future<List<EmbyMediaItem>> getItems({
    String? parentId,
    int startIndex = 0,
    int limit = 50,
    String? includeItemTypes,
    bool recursive = false,
    String? sortBy,
    String? sortOrder,
    String? years,
    String? filters,
    String? searchTerm,
    bool enableUserData = false,
  }) async {
    final page = await getItemsPage(
      parentId: parentId,
      startIndex: startIndex,
      limit: limit,
      includeItemTypes: includeItemTypes,
      recursive: recursive,
      sortBy: sortBy,
      sortOrder: sortOrder,
      years: years,
      filters: filters,
      searchTerm: searchTerm,
      enableUserData: enableUserData,
    );
    return page.items;
  }

  /// 一页条目 + Emby 的 `TotalRecordCount`。
  ///
  /// 分页浏览必须知道总数，否则「只显示前 N 条」对用户是静默截断。
  /// 服务端未返回总数时回退为该页条数。
  Future<EmbyItemsPage> getItemsPage({
    String? parentId,
    int startIndex = 0,
    int limit = 50,
    String? includeItemTypes,
    bool recursive = false,
    String? sortBy,
    String? sortOrder,
    String? years,
    String? filters,
    String? searchTerm,
    bool enableUserData = false,
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items',
        queryParameters: {
          if (parentId != null) 'ParentId': parentId,
          'StartIndex': startIndex,
          'Limit': limit,
          'Recursive': recursive,
          'Fields': _listItemFields,
          if (includeItemTypes != null) 'IncludeItemTypes': includeItemTypes,
          if (sortBy != null) 'SortBy': sortBy,
          if (sortOrder != null) 'SortOrder': sortOrder,
          if (searchTerm != null && searchTerm.trim().isNotEmpty) 'SearchTerm': searchTerm.trim(),
          if (years != null && years.isNotEmpty) 'Years': years,
          if (filters != null && filters.isNotEmpty) 'Filters': filters,
          if (enableUserData) 'EnableUserData': true,
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data?['Items'] as List<dynamic>? ?? [];
      final parsed = items
          .whereType<Map>()
          .map((e) => EmbyMediaItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final total = (res.data?['TotalRecordCount'] as num?)?.toInt() ?? parsed.length;
      return (items: parsed, total: total);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  static const _libraryCoverSeedTypes = 'Movie,Series,Season,Episode,Video,BoxSet';

  /// Emby 网页端文件夹封面：优先 [EmbyMediaItem.primaryImageItemId] 指向的子项海报。
  String? libraryCategoryCoverUrl(EmbyMediaItem item, {int maxHeight = 320}) {
    final linkedId = item.primaryImageItemId?.trim();
    if (linkedId != null && linkedId.isNotEmpty) {
      final tag = item.primaryImageTag?.trim();
      return posterUrl(
        linkedId,
        tag: tag != null && tag.isNotEmpty ? tag : null,
        maxHeight: maxHeight,
      );
    }

    final thumbItemId = item.parentThumbItemId?.trim();
    if (thumbItemId != null && thumbItemId.isNotEmpty) {
      final thumbTag = item.parentThumbImageTag?.trim();
      return itemImageUrl(
        thumbItemId,
        'Thumb',
        tag: thumbTag != null && thumbTag.isNotEmpty ? thumbTag : null,
        maxHeight: maxHeight,
      );
    }

    final primary = item.primaryImageTag?.trim();
    if (primary != null && primary.isNotEmpty) {
      return posterUrl(item.id, tag: primary, maxHeight: maxHeight);
    }

    final backdrop = item.backdropImageTags;
    if (backdrop != null && backdrop.isNotEmpty) {
      return backdropUrl(item.id, tag: backdrop.first);
    }

    return null;
  }

  Future<List<EmbyMediaItem>> _getLatestInParent(String parentId, {int limit = 8}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<List<dynamic>>(
        '/Users/$userId/Items/Latest',
        queryParameters: {
          'ParentId': parentId,
          'Limit': limit,
          'Fields': _listItemFields,
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data ?? [];
      return items
          .whereType<Map>()
          .map((e) => EmbyMediaItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  Future<EmbyMediaItem?> getLibraryCategoryCoverItem(String parentId) async {
    final latest = _pickLibraryCategoryCoverSeed(
      await _getLatestInParent(parentId),
    );
    if (latest != null) return latest;

    final direct = _pickLibraryCategoryCoverSeed(
      await getItems(
        parentId: parentId,
        limit: 50,
        includeItemTypes: _libraryCoverSeedTypes,
        recursive: true,
        sortBy: 'SortName',
        sortOrder: 'Ascending',
      ),
    );
    if (direct != null) return direct;

    // 嵌套文件夹：子文件夹内可能才有剧集/电影（如 电视剧/国漫/xxx）。
    final children = await getItems(
      parentId: parentId,
      limit: 40,
      recursive: false,
      sortBy: 'SortName',
      sortOrder: 'Ascending',
    );
    for (final child in children) {
      if (!child.isLibraryBrowseCategory) continue;
      final nestedLatest = _pickLibraryCategoryCoverSeed(
        await _getLatestInParent(child.id),
      );
      if (nestedLatest != null) return nestedLatest;
      final nested = _pickLibraryCategoryCoverSeed(
        await getItems(
          parentId: child.id,
          limit: 30,
          includeItemTypes: _libraryCoverSeedTypes,
          recursive: true,
          sortBy: 'SortName',
          sortOrder: 'Ascending',
        ),
      );
      if (nested != null) return nested;
    }
    return null;
  }

  EmbyMediaItem? _pickLibraryCategoryCoverSeed(List<EmbyMediaItem> items) {
    if (items.isEmpty) return null;
    for (final item in items) {
      if (item.hasLibraryCategoryCoverSeed) return item;
    }
    return items.first;
  }

  Future<List<EmbyMediaItem>> getLatest({int limit = 24}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<List<dynamic>>(
        '/Users/$userId/Items/Latest',
        queryParameters: {
          'Limit': limit,
          'Fields': 'Overview,PrimaryImageTag,BackdropImageTags,UserData,Genres,ProductionYear,DateCreated,SeriesId,SeriesName,ParentIndexNumber,IndexNumber',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data ?? [];
      return items
          .whereType<Map>()
          .map((e) => EmbyMediaItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 最近入库的分集（按 DateCreated 倒序），用于识别哪些剧集有新集数入库。
  Future<List<EmbyMediaItem>> getLatestEpisodes({int limit = 50}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items',
        queryParameters: {
          'Limit': limit,
          'Recursive': true,
          'IncludeItemTypes': 'Episode',
          'SortBy': 'DateCreated',
          'SortOrder': 'Descending',
          'Fields': 'SeriesId,SeriesName,DateCreated,ParentIndexNumber,IndexNumber',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data?['Items'] as List<dynamic>? ?? [];
      return items
          .whereType<Map>()
          .map((e) => EmbyMediaItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// `getResume` 查询字段：显式包含 `UserDataLastPlayedDate`，确保 Emby 4.9+
  /// 在 `UserData` 中返回 `LastPlayedDate`，避免客户端排序全为 `null`。
  @visibleForTesting
  static const String resumeFields =
      'Overview,PrimaryImageTag,BackdropImageTags,UserData,'
      'UserDataLastPlayedDate,CommunityRating,ProductionYear,'
      'RunTimeTicks,SeriesName,SeasonName,ParentIndexNumber,IndexNumber,ImageTags,'
      'SeriesId,SeriesPrimaryImageTag,$_streamSpecFields';

  /// “继续观看 / 最近播放” — Emby 文档要求以**用户**身份认证；部分版本在缺少
  /// [EnableUserData] 或 [IncludeItemTypes] 时 `/Items/Resume` 会返回空列表。
  Future<List<EmbyMediaItem>> getResume({int limit = 30}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      // 1. 获取"可续播"项目（部分观看 / Continue Watching）
      final resumableRes = await _dio.get<dynamic>(
        '/Users/$userId/Items/Resume',
        queryParameters: <String, dynamic>{
          'Limit': limit,
          'EnableUserData': true,
          'Fields': resumeFields,
          'IncludeItemTypes': 'Movie,Episode,Video',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final resumable = _parseUserItemsPayload(resumableRes.data);

      // 2. 获取"已看完"的最近播放项目（Played 但不再 Resumable）
      final playedRes = await _dio.get<dynamic>(
        '/Users/$userId/Items',
        queryParameters: <String, dynamic>{
          'Limit': limit,
          'Recursive': true,
          'EnableUserData': true,
          'Fields': resumeFields,
          'IncludeItemTypes': 'Movie,Episode,Video',
          'SortBy': 'DatePlayed',
          'SortOrder': 'Descending',
          'Filters': 'IsPlayed',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final played = _parseUserItemsPayload(playedRes.data);

      // 3. 合并去重并稳定按 DatePlayed 降序排列
      return mergeAndSortResumeItems(resumable, played, limit: limit);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  Future<List<EmbyMediaItem>> getSeasons(String seriesId) {
    return getItems(
      parentId: seriesId,
      includeItemTypes: 'Season',
      limit: 100,
    );
  }

  Future<List<EmbyMediaItem>> getEpisodes(String seasonId) {
    return getItems(
      parentId: seasonId,
      includeItemTypes: 'Episode',
      limit: 500,
      enableUserData: true,
    );
  }

  /// Returns the "Next Up" episode for a given series, or null if none.
  Future<EmbyMediaItem?> getNextUpForSeries(String seriesId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Shows/NextUp',
        queryParameters: <String, dynamic>{
          'UserId': userId,
          'SeriesId': seriesId,
          'Limit': 1,
          'EnableUserData': true,
          'Fields': 'Overview,PrimaryImageTag,BackdropImageTags,UserData,'
              'UserDataLastPlayedDate,CommunityRating,RunTimeTicks,'
              'SeriesId,SeasonId,SeriesPrimaryImageTag,SeriesName,SeasonName,'
              'ParentIndexNumber,IndexNumber,ImageTags',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data?['Items'] as List<dynamic>? ?? [];
      final first = items.whereType<Map>().firstOrNull;
      if (first == null) return null;
      return EmbyMediaItem.fromJson(Map<String, dynamic>.from(first));
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// Returns the most recently played episode for [seriesId] according to
  /// Emby's `DatePlayed` timestamp, or null if no episode has watch history.
  ///
  /// Unlike `/Shows/NextUp`, this still returns the finished episode when the
  /// user has caught up to the latest aired episode or is rewatching.
  Future<EmbyMediaItem?> getLastPlayedEpisodeForSeries(String seriesId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items',
        queryParameters: <String, dynamic>{
          'ParentId': seriesId,
          'Recursive': true,
          'IncludeItemTypes': 'Episode',
          'SortBy': 'DatePlayed',
          'SortOrder': 'Descending',
          'Limit': 1,
          'EnableUserData': true,
          'Fields': 'Overview,PrimaryImageTag,BackdropImageTags,UserData,'
              'UserDataLastPlayedDate,CommunityRating,RunTimeTicks,'
              'SeriesId,SeasonId,SeriesPrimaryImageTag,SeriesName,SeasonName,'
              'ParentIndexNumber,IndexNumber,ImageTags',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = _parseUserItemsPayload(res.data);
      final first = items.firstOrNull;
      if (first == null || !embyEpisodeHasWatchHistory(first)) return null;
      return first;
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// Fetches both Emby `DatePlayed` last-watched episode and `/Shows/NextUp`
  /// in parallel so series episode auto-locate works reliably even when NextUp
  /// is empty (caught up) or jumps to an unrelated season.
  Future<SeriesRemoteWatchState> getSeriesWatchState(String seriesId) async {
    EmbyMediaItem? lastPlayed;
    EmbyMediaItem? nextUp;
    await Future.wait([
      getLastPlayedEpisodeForSeries(seriesId)
          .then((v) => lastPlayed = v)
          .catchError((Object _) => null),
      getNextUpForSeries(seriesId)
          .then((v) => nextUp = v)
          .catchError((Object _) => null),
    ]);
    return SeriesRemoteWatchState(
      lastPlayedEpisode: lastPlayed,
      nextUpEpisode: nextUp,
    );
  }

  /// First episode of the earliest numbered season (season index greater than 0), else specials / unindexed.
  Future<EmbyMediaItem?> getFirstPlayableEpisodeForSeries(String seriesId) async {
    final seasons = await getSeasons(seriesId);
    if (seasons.isEmpty) return null;
    final sortedSeasons = [...seasons]..sort((a, b) => (a.indexNumber ?? 1 << 20).compareTo(b.indexNumber ?? 1 << 20));
    final nonSpecial = sortedSeasons.where((s) => (s.indexNumber ?? 0) > 0).toList();
    final walk = nonSpecial.isNotEmpty ? nonSpecial : sortedSeasons;
    for (final season in walk) {
      final episodes = await getEpisodes(season.id);
      if (episodes.isEmpty) continue;
      final sortedEpisodes = [...episodes]..sort((a, b) => (a.indexNumber ?? 1 << 20).compareTo(b.indexNumber ?? 1 << 20));
      return sortedEpisodes.first;
    }
    return null;
  }

  /// Lightweight item fetch for player episode navigation (avoids heavy detail fields).
  static const _playerItemFields = 'RunTimeTicks,SeriesId,SeasonId,SeriesName,SeasonName,'
      'ParentIndexNumber,IndexNumber,UserData,Chapters,'
      '$_streamSpecFields';

  Future<EmbyMediaItem> getItemForPlayer(String itemId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items/$itemId',
        queryParameters: {'Fields': _playerItemFields},
        options: Options(headers: await _embyRequestHeaders()),
      );
      final data = res.data;
      if (data == null) throw ApiException('Empty item');
      return EmbyMediaItem.fromJson(data);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  Future<EmbyMediaItem> getItem(String itemId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items/$itemId',
        queryParameters: {
          'Fields': 'Overview,PrimaryImageTag,BackdropImageTags,UserData,People,Genres,ProviderIds,'
              'RunTimeTicks,SeriesId,SeriesPrimaryImageTag,SeriesName,SeasonName,'
              'ParentIndexNumber,IndexNumber,ImageTags,ImageInfos,$_streamSpecFields',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final data = res.data;
      if (data == null) throw ApiException('Empty item');
      return EmbyMediaItem.fromJson(data);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// User playback state (position, played %, resumable flag).
  Future<Map<String, dynamic>?> getUserData(String itemId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items/$itemId/UserData',
        options: Options(headers: await _embyRequestHeaders()),
      );
      return res.data;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      // Some Emby builds only expose UserData on the item DTO, not this route.
      if (code == 404 || code == 405 || code == 400) return null;
      throwApiException(e);
    }
  }

  /// 收藏 / 取消收藏（Emby `/Users/{userId}/FavoriteItems/{itemId}`）。
  Future<bool> setFavorite(String itemId, {required bool isFavorite}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final path = '/Users/$userId/FavoriteItems/$itemId';
      final opts = Options(headers: await _embyRequestHeaders());
      final res = isFavorite
          ? await _dio.post<dynamic>(path, options: opts)
          : await _dio.delete<dynamic>(path, options: opts);
      final data = res.data;
      if (data is Map && data['IsFavorite'] is bool) {
        return data['IsFavorite'] as bool;
      }
      return isFavorite;
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 标记已看 / 未看（Emby `/Users/{userId}/PlayedItems/{itemId}`）。
  Future<bool> setPlayed(String itemId, {required bool played}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final path = '/Users/$userId/PlayedItems/$itemId';
      final opts = Options(headers: await _embyRequestHeaders());
      final res = played
          ? await _dio.post<dynamic>(path, options: opts)
          : await _dio.delete<dynamic>(path, options: opts);
      final data = res.data;
      if (data is Map && data['Played'] is bool) {
        return data['Played'] as bool;
      }
      return played;
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 获取演职员详情（简介、出生日期、出生地、头像）。
  Future<EmbyMediaItem> getPersonDetail(String personId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items/$personId',
        queryParameters: {
          'Fields': 'Overview,PrimaryImageTag,BackdropImageTags,'
              'PremiereDate,ProductionLocations,UserData,ImageTags',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final data = res.data;
      if (data == null) throw ApiException('Empty person');
      return EmbyMediaItem.fromJson(data);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 获取演职员在本媒体库收录的电影与剧集。
  Future<List<EmbyMediaItem>> getPersonItems(
    String personId, {
    int limit = 80,
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items',
        queryParameters: {
          'PersonIds': personId,
          'Recursive': true,
          'IncludeItemTypes': 'Movie,Series',
          'SortBy': 'ProductionYear,SortName',
          'SortOrder': 'Descending',
          'Limit': limit,
          'Fields': _listItemFields,
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      return _parseUserItemsPayload(res.data);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 获取系列合集（BoxSet）内收录的影片，按上映时间升序排列。
  Future<List<EmbyMediaItem>> getBoxSetItems(String boxSetId) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Items',
        queryParameters: {
          'ParentId': boxSetId,
          'SortBy': 'PremiereDate,ProductionYear,SortName',
          'SortOrder': 'Ascending',
          'Limit': 200,
          'Fields': _listItemFields,
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      return _parseUserItemsPayload(res.data);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// GET `/stream` with integration-supplied headers; follows redirect chain
  /// to the final CDN URL.
  ///
  /// Some servers (e.g. go-emby2openlist) return a single CDN Location;
  /// integration plugins may return an intermediate `redirect_url` hop —
  /// both are resolved here before mpv open.
  ///
  /// Always resolves with the same CDN playback headers mpv will use:
  /// 115 signed CDN URLs are bound to the User-Agent of the request that
  /// resolved them, so a URL resolved by Dio with a different UA would be
  /// rejected (403) when mpv re-requests it.
  Future<String> resolveExternalCdnUrl(String embyStreamUrl) async {
    final headers = MpFacade.instance.extraPlaybackHeaders(embyStreamUrl) ??
        MpFacade.instance.strmRedirectPlaybackHeaders() ??
        const <String, String>{};
    final resolved = await resolvePlaybackRedirectChain(
      embyStreamUrl,
      requestHeaders: headers,
      remapUrl: (u) => MpFacade.instance.rewriteDockerHost(u, _settings),
    );
    AppLog.instance.i(
      'ExtCdn',
      'resolve ${AppLog.redactUrl(resolved)}',
    );
    return resolved;
  }

  /// Re-resolves a strm/redirect stream into a fresh upstream target (URL +
  /// the headers it needs). Used by the netdisk transport's `refresh` callback
  /// when a signed CDN URL expires mid-playback.
  Future<ResolvedStreamTarget> reResolveCdnTarget(String embyStreamUrl) async {
    final resolved = await resolveExternalCdnUrl(embyStreamUrl);
    final headers = isExternalCdnPlaybackUrl(resolved)
        ? externalCdnPlaybackHttpHeadersForUrl(resolved)
        : externalCdnPlaybackHttpHeaders();
    return ResolvedStreamTarget(url: resolved, headers: headers);
  }

  /// Auth / CDN headers for [media_kit] playback.
  Map<String, String>? playbackStreamHttpHeaders(
    String streamUrl, {
    bool strmViaEmbyProxy = false,
  }) {
    if (strmViaEmbyProxy) {
      return MpFacade.instance.extraPlaybackHeaders(streamUrl);
    }
    final base = _settings.embyServerUrl?.trim();
    if (base == null || base.isEmpty) return null;
    final normalized = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final token = _settings.embyAccessToken ?? _settings.embyApiKey;
    return playbackHttpHeaders(
      streamUrl,
      embyServerBase: normalized,
      embyToken: token,
    );
  }

  Future<List<EmbySearchHint>> searchHints(String term, {int limit = 30}) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<dynamic>(
        '/Search/Hints',
        queryParameters: {
          'SearchTerm': term,
          'UserId': userId,
          'Limit': limit,
          'IncludeItemTypes': 'Movie,Series',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      final hints = _parseSearchHintsPayload(res.data);
      var results = [
        for (final e in hints)
          if (e is Map) EmbySearchHint.fromJson(Map<String, dynamic>.from(e)),
      ];
      results = _catalogSearchHintsOnly(results);
      // Hints 为空时回退到全库 Items 搜索（支持子串；Emby 部分版本要求 ≥2 字）。
      if (results.isEmpty && term.trim().isNotEmpty) {
        final items = await searchItemsByTerm(term, limit: limit);
        results = [for (final i in items) EmbySearchHint(item: i)];
      }
      return results;
    } on DioException catch (e) {
      throwApiException(e);
    } catch (e) {
      throw ApiException('Failed to parse search results', cause: e);
    }
  }

  /// 全库子串搜索：`/Users/{id}/Items?SearchTerm=&Recursive=true`。
  Future<List<EmbyMediaItem>> searchItemsByTerm(
    String term, {
    int limit = 100,
    String includeItemTypes = 'Movie,Series',
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<dynamic>(
        '/Users/$userId/Items',
        queryParameters: {
          'SearchTerm': term,
          'Recursive': true,
          'Limit': limit,
          'IncludeItemTypes': includeItemTypes,
          'Fields': 'Overview,PrimaryImageTag,BackdropImageTags,UserData,CommunityRating,ProductionLocations,'
              'SeriesId,SeriesPrimaryImageTag,SeriesName,SeasonName,ParentIndexNumber,IndexNumber,ImageTags,ImageInfos,'
              '$_streamSpecFields',
        },
        options: Options(headers: await _embyRequestHeaders()),
      );
      return _parseUserItemsPayload(res.data).where((m) => isEmbyCatalogMediaType(m.type)).toList();
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  Future<EmbyPlaybackInfo> getPlaybackInfo(
    String itemId, {
    int startTimeTicks = 0,
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) throw ApiException('Not logged in', statusCode: 401);
    _dio.options.baseUrl = _embyRoot;
    final body = {
      'UserId': userId,
      // MaxStreamingBitrate comes from the DeviceProfile (140M on Android,
      // effectively unlimited on desktop) — do not override it here.
      'StartTimeTicks': startTimeTicks,
      'DeviceProfile': buildEmbyDeviceProfile(android: isAndroidMobileUi),
    };
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/Items/$itemId/PlaybackInfo',
        queryParameters: {'UserId': userId},
        data: body,
        options: Options(
          headers: await _embyRequestHeaders(),
          extra: const {'idempotent': true},
        ),
      );
      final data = res.data;
      if (data == null) throw ApiException('Empty PlaybackInfo');
      final base = _settings.embyServerUrl?.trim();
      if (base == null || base.isEmpty) {
        throw ApiException('Emby server URL not configured');
      }
      final normalized = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
      final token = _settings.embyAccessToken ?? _settings.embyApiKey;

      // Strm: mpv opens /stream once, follows 307 to the final CDN (do not pre-resolve CDN in Dio).
      final strmProxy = playbackSourcesNeedStreamProxy(data, normalized);
      final serverStartTicks = strmProxy ? 0 : startTimeTicks;

      final raw = EmbyPlaybackInfo.fromResponse(
        data,
        itemId: itemId,
        serverPublicBase: normalized,
        accessToken: token,
        startTimeTicks: serverStartTicks,
      );
      var streamUrl = resolvePlaybackStreamUrl(
        info: raw,
        itemId: itemId,
        serverPublicBase: normalized,
        accessToken: token,
        startTimeTicks: strmProxy ? null : (startTimeTicks > 0 ? startTimeTicks : null),
        forceStrmProxy: strmProxy,
      );
      if (!strmProxy) {
        streamUrl = MpFacade.instance.rewriteDockerHost(streamUrl, _settings);
      }
      if (streamUrl == raw.streamUrl && !strmProxy) {
        return raw;
      }
      return EmbyPlaybackInfo(
        playSessionId: raw.playSessionId,
        mediaSourceId: raw.mediaSourceId,
        streamUrl: streamUrl,
        subtitles: raw.subtitles,
        supportsDirectPlay: raw.supportsDirectPlay,
        directStreamUrl: raw.directStreamUrl,
        transcodingUrl: raw.transcodingUrl,
        fallbackStreamUrl: raw.fallbackStreamUrl,
        runTimeTicks: raw.runTimeTicks,
        strmViaEmbyStream: strmProxy,
      );
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// Notifies Emby that playback started — POST /Sessions/Playing (no EventName).
  Future<void> reportPlaybackStarted({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required int positionTicks,
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) return;
    _dio.options.baseUrl = _embyRoot;
    final body = _playbackBaseBody(
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      playSessionId: playSessionId,
      positionTicks: positionTicks,
      isPaused: false,
    );
    try {
      await _dio.post(
        '/Sessions/Playing',
        data: body,
        options: Options(headers: await _embyRequestHeaders()),
      );
      AppLog.instance.i('Playback', 'Started itemId=$itemId psid=$playSessionId');
    } on DioException catch (e) {
      AppLog.instance.w(
        'Playback',
        'Started FAILED itemId=$itemId status=${e.response?.statusCode} '
            'body=${e.response?.data} msg=${e.message}',
      );
    }
  }

  /// Reports playback position to Emby/Jellyfin — POST /Sessions/Playing/Progress.
  Future<void> reportProgress({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required int positionTicks,
    required bool isPaused,
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) return;
    _dio.options.baseUrl = _embyRoot;
    final body = {
      ..._playbackBaseBody(
        itemId: itemId,
        mediaSourceId: mediaSourceId,
        playSessionId: playSessionId,
        positionTicks: positionTicks,
        isPaused: isPaused,
      ),
      'EventName': isPaused ? 'Pause' : 'TimeUpdate',
    };
    try {
      await _dio.post(
        '/Sessions/Playing/Progress',
        data: body,
        options: Options(headers: await _embyRequestHeaders()),
      );
    } on DioException catch (e) {
      AppLog.instance.w(
        'Playback',
        'Progress FAILED itemId=$itemId status=${e.response?.statusCode} '
            'body=${e.response?.data} msg=${e.message}',
      );
    }
  }

  /// Notifies Emby that playback stopped — POST /Sessions/Playing/Stopped.
  Future<void> reportPlaybackStopped({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required int positionTicks,
  }) async {
    final userId = _settings.embyUserId;
    if (userId == null) return;
    _dio.options.baseUrl = _embyRoot;
    final body = _playbackBaseBody(
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      playSessionId: playSessionId,
      positionTicks: positionTicks,
      isPaused: true,
    );
    try {
      await _dio.post(
        '/Sessions/Playing/Stopped',
        data: body,
        options: Options(headers: await _embyRequestHeaders()),
      );
      AppLog.instance.i('Playback', 'Stopped itemId=$itemId ticks=$positionTicks');
    } on DioException catch (e) {
      AppLog.instance.w(
        'Playback',
        'Stopped FAILED itemId=$itemId status=${e.response?.statusCode} '
            'body=${e.response?.data} msg=${e.message}',
      );
    }
  }

  /// Shared request body for all three playback check-in endpoints.
  /// See https://dev.emby.media/doc/restapi/Playback-Check-ins.html
  Map<String, dynamic> _playbackBaseBody({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required int positionTicks,
    required bool isPaused,
  }) {
    final userId = _settings.embyUserId;
    return {
      'QueueableMediaTypes': ['Audio', 'Video'],
      'CanSeek': true,
      'ItemId': itemId,
      'MediaSourceId': mediaSourceId,
      'IsPaused': isPaused,
      'IsMuted': false,
      'PositionTicks': positionTicks,
      'VolumeLevel': 100,
      'PlayMethod': 'DirectPlay',
      'PlaySessionId': playSessionId,
      'PlaylistIndex': 0,
      'PlaylistLength': 1,
      'PlaybackRate': 1,
      if (userId != null) 'UserId': userId,
    };
  }

  String? posterUrl(String itemId, {String? tag, int maxHeight = 320}) {
    return itemImageUrl(itemId, 'Primary', tag: tag, maxHeight: maxHeight);
  }

  String? itemImageUrl(
    String itemId,
    String imageType, {
    String? tag,
    int maxHeight = 320,
    int index = 0,
  }) {
    final base = _settings.embyServerUrl?.trim();
    if (base == null || base.isEmpty) return null;
    final apiRoot = Uri.parse(embyApiRootForServerUrl(base));
    final pathSuffix = imageType == 'Backdrop'
        ? '/Items/$itemId/Images/Backdrop/$index'
        : '/Items/$itemId/Images/$imageType';
    final root = Uri(
      scheme: apiRoot.scheme,
      host: apiRoot.host,
      port: apiRoot.hasPort ? apiRoot.port : null,
      path: '${apiRoot.path}$pathSuffix',
      queryParameters: {
        if (tag != null) 'tag': tag,
        if (imageType != 'Backdrop') 'maxHeight': '$maxHeight',
        if (imageType == 'Backdrop') ...{
          'maxWidth': '1280',
          'quality': '80',
        },
      },
    );
    return root.toString();
  }

  /// 列表海报：分集若无自己的 Primary，则用剧集 [seriesId] + [seriesPrimaryImageTag]。
  String? posterUrlForItem(EmbyMediaItem item, {int maxHeight = 320}) {
    if (item.type == 'Episode') {
      final own = item.primaryImageTag?.trim();
      if (own != null && own.isNotEmpty) {
        return posterUrl(item.id, tag: own, maxHeight: maxHeight);
      }
      final sid = item.seriesId?.trim();
      if (sid != null && sid.isNotEmpty) {
        final st = item.seriesPrimaryImageTag?.trim();
        return posterUrl(sid, tag: (st != null && st.isNotEmpty) ? st : null, maxHeight: maxHeight);
      }
    }
    return posterUrl(item.id, tag: item.primaryImageTag, maxHeight: maxHeight);
  }

  String? backdropUrl(
    String itemId, {
    String? tag,
    int index = 0,
    int? maxWidth,
    int? maxHeight,
    int quality = 80,
  }) {
    final base = _settings.embyServerUrl?.trim();
    if (base == null || base.isEmpty) return null;
    final apiRoot = Uri.parse(embyApiRootForServerUrl(base));
    // 轻流量 VPS 红线：未显式指定尺寸时默认按 1280px / quality=80 降采样，避免拉取 4K 原图。
    final effectiveMaxWidth =
        (maxWidth == null && maxHeight == null) ? 1280 : maxWidth;
    return Uri(
      scheme: apiRoot.scheme,
      host: apiRoot.host,
      port: apiRoot.hasPort ? apiRoot.port : null,
      path: '${apiRoot.path}/Items/$itemId/Images/Backdrop/$index',
      queryParameters: {
        if (tag != null) 'tag': tag,
        if (effectiveMaxWidth != null) 'maxWidth': '$effectiveMaxWidth',
        if (maxHeight != null) 'maxHeight': '$maxHeight',
        'quality': '$quality',
      },
    ).toString();
  }

  /// 详情页背景：分集常无 Backdrop，回退到 [seriesParent] 或 [seriesId]（与 [logoUrlForItem] 一致）。
  String? backdropUrlForItem(
    EmbyMediaItem item, {
    EmbyMediaItem? seriesParent,
    int index = 0,
    int? maxWidth,
    int? maxHeight,
  }) {
    final ownTags = item.backdropImageTags;
    if (ownTags != null && ownTags.isNotEmpty) {
      final tag = index < ownTags.length ? ownTags[index] : ownTags.first;
      return backdropUrl(
        item.id,
        tag: tag,
        index: index,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      );
    }
    if (seriesParent != null) {
      final parentTags = seriesParent.backdropImageTags;
      if (parentTags != null && parentTags.isNotEmpty) {
        final tag = index < parentTags.length ? parentTags[index] : parentTags.first;
        return backdropUrl(
          seriesParent.id,
          tag: tag,
          index: index,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        );
      }
    }
    if (item.type == 'Episode') {
      final sid = item.seriesId?.trim();
      if (sid != null && sid.isNotEmpty) {
        return backdropUrl(
          sid,
          tag: null,
          index: index,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        );
      }
    }
    return backdropUrl(
      item.id,
      tag: null,
      index: index,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
  }

  /// 章节缩略图 URL（`/Items/{itemId}/Images/Chapter/{chapterIndex}`）。
  ///
  /// 仅当章节自带 `ImageTag` 与原始索引时返回，避免对未开启章节抽图的媒体库发 404 请求。
  String? chapterImageUrl(
    String itemId,
    EmbyChapter chapter, {
    int maxWidth = 320,
  }) {
    if (!chapter.hasImage) return null;
    final base = _settings.embyServerUrl?.trim();
    if (base == null || base.isEmpty) return null;
    final apiRoot = Uri.parse(embyApiRootForServerUrl(base));
    return Uri(
      scheme: apiRoot.scheme,
      host: apiRoot.host,
      port: apiRoot.hasPort ? apiRoot.port : null,
      path: '${apiRoot.path}/Items/$itemId/Images/Chapter/${chapter.chapterIndex}',
      queryParameters: {
        'tag': chapter.imageTag!,
        'maxWidth': '$maxWidth',
      },
    ).toString();
  }

  /// Emby 网页端「艺术字」：[ImageTags.Logo] 透明横版图。
  String? logoUrl(
    String itemId, {
    String? tag,
    int maxHeight = 128,
    int maxWidth = 560,
  }) {
    final base = _settings.embyServerUrl?.trim();
    if (base == null || base.isEmpty) return null;
    final apiRoot = Uri.parse(embyApiRootForServerUrl(base));
    return Uri(
      scheme: apiRoot.scheme,
      host: apiRoot.host,
      port: apiRoot.hasPort ? apiRoot.port : null,
      path: '${apiRoot.path}/Items/$itemId/Images/Logo',
      queryParameters: {
        if (tag != null && tag.isNotEmpty) 'tag': tag,
        'maxHeight': '$maxHeight',
        'maxWidth': '$maxWidth',
      },
    ).toString();
  }

  /// 详情页 Logo：有 [EmbyMediaItem.logoImageTag] 时带 tag；分集无 Logo 时用剧集 Id。
  /// 剧集/电影等常**不在 DTO 里写出 Logo tag**，但 `/Images/Logo` 仍可用，故无 tag 时也请求默认 Logo。
  String? logoUrlForItem(EmbyMediaItem item, {int maxHeight = 128, int maxWidth = 560}) {
    final id = item.id.trim();
    if (id.isEmpty) return null;

    final own = item.logoImageTag?.trim();
    if (own != null && own.isNotEmpty) {
      return logoUrl(id, tag: own, maxHeight: maxHeight, maxWidth: maxWidth);
    }
    if (item.type == 'Episode') {
      final sid = item.seriesId?.trim();
      if (sid != null && sid.isNotEmpty) {
        return logoUrl(sid, tag: null, maxHeight: maxHeight, maxWidth: maxWidth);
      }
    }
    const typesWithDefaultLogo = {
      'Series',
      'Movie',
      'Season',
      'BoxSet',
      'Video',
    };
    if (typesWithDefaultLogo.contains(item.type)) {
      return logoUrl(id, tag: null, maxHeight: maxHeight, maxWidth: maxWidth);
    }
    return null;
  }

  Map<String, String> get imageAuthHeaders {
    final token = _settings.embyAccessToken ?? _settings.embyApiKey;
    if (token == null || token.isEmpty) return {};
    return {'X-Emby-Token': token};
  }

  /// In-memory cache for downloaded external subtitle text (URL → content).
  /// Insertion-ordered so the oldest entry can be evicted once the cap is hit
  /// (subtitle texts are tens of KB each; unbounded growth leaks memory across
  /// long browsing sessions).
  static const _subtitleCacheMaxEntries = 24;
  final Map<String, String> _subtitleCache = {};

  void _cacheSubtitleText(String url, String content) {
    _subtitleCache[url] = content;
    while (_subtitleCache.length > _subtitleCacheMaxEntries) {
      _subtitleCache.remove(_subtitleCache.keys.first);
    }
  }

  /// Downloads an external subtitle file from the given absolute URL and returns its text content.
  Future<String?> fetchSubtitleText(String url) async {
    final cached = _subtitleCache[url];
    if (cached != null) return cached;
    try {
      final base = _settings.embyServerUrl?.trim();
      final sendEmbyAuth = base != null &&
          base.isNotEmpty &&
          isEmbyHostedStreamUrl(url, base);
      final res = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: sendEmbyAuth ? await _embyRequestHeaders() : null,
          receiveTimeout: const Duration(seconds: 12),
        ),
      );
      if (res.statusCode == 200 && res.data != null && res.data!.isNotEmpty) {
        _cacheSubtitleText(url, res.data!);
        AppLog.instance.d('EmbyService', 'fetchSubtitleText ok bytes=${res.data!.length}');
        return res.data;
      }
      AppLog.instance.w(
        'EmbyService',
        'fetchSubtitleText empty status=${res.statusCode} url=${AppLog.redactUrl(url)}',
      );
      return null;
    } on DioException catch (e, st) {
      AppLog.instance.e(
        'EmbyService',
        'fetchSubtitleText failed url=${AppLog.redactUrl(url)}',
        error: e,
        stackTrace: st,
      );
      return null;
    }
  }

  Future<List<EmbyPerson>> getItemPeople(String itemId) async {
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/Items/$itemId/People',
        queryParameters: {'Limit': '20'},
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data?['Items'] as List<dynamic>? ?? [];
      return [
        for (final e in items)
          if (e is Map<String, dynamic>) EmbyPerson.fromJson(e),
      ];
    } on DioException catch (e) {
      AppLog.instance.w(
        'Emby',
        'getItemPeople error: ${e.response?.statusCode} ${e.message}',
      );
      return [];
    }
  }

  Future<List<EmbyMediaItem>> getSimilarItems(String itemId, {int limit = 12}) async {
    final userId = _settings.embyUserId;
    _dio.options.baseUrl = _embyRoot;
    try {
      final params = <String, dynamic>{
        'Limit': '$limit',
        'Fields': 'Overview,PrimaryImageTag,ProductionYear,CommunityRating,Genres,DateCreated',
      };
      if (userId != null && userId.isNotEmpty) {
        params['UserId'] = userId;
      }
      final res = await _dio.get<Map<String, dynamic>>(
        '/Items/$itemId/Similar',
        queryParameters: params,
        options: Options(headers: await _embyRequestHeaders()),
      );
      final items = res.data?['Items'] as List<dynamic>? ?? [];
      return [
        for (final e in items)
          if (e is Map<String, dynamic>) EmbyMediaItem.fromJson(e),
      ];
    } on DioException catch (e) {
      AppLog.instance.w(
        'Emby',
        'getSimilarItems error: ${e.response?.statusCode} ${e.message}',
      );
      return [];
    }
  }

  // ── Session Remote Control（手机 → 客厅电视投播 & 掌上遥控）────────────────

  /// 获取当前 Emby 服务器上可远程控制的在线会话列表（排除本机，电视优先）。
  Future<List<EmbySession>> getControllableSessions() async {
    _dio.options.baseUrl = _embyRoot;
    final myDeviceId = await _settings.ensureEmbyClientDeviceId();
    try {
      final res = await _dio.get<dynamic>(
        '/Sessions',
        options: Options(headers: await _embyRequestHeaders()),
      );
      final data = res.data;
      final parsed = <EmbySession>[];
      if (data is List) {
        for (final entry in data) {
          if (entry is Map) {
            parsed.add(EmbySession.fromJson(Map<String, dynamic>.from(entry)));
          }
        }
      }
      return filterControllableSessions(parsed, excludeDeviceId: myDeviceId);
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 查询指定会话最新播放状态（用于掌上遥控面板轮询）。
  Future<EmbySession?> getSessionById(String sessionId) async {
    _dio.options.baseUrl = _embyRoot;
    try {
      final res = await _dio.get<dynamic>(
        '/Sessions',
        options: Options(headers: await _embyRequestHeaders()),
      );
      final data = res.data;
      if (data is List) {
        for (final entry in data) {
          if (entry is Map) {
            final s = EmbySession.fromJson(Map<String, dynamic>.from(entry));
            if (s.id == sessionId) return s;
          }
        }
      }
      return null;
    } on DioException catch (e) {
      AppLog.instance.w(
        'EmbyRemote',
        'getSessionById failed: ${e.response?.statusCode} ${e.message}',
      );
      return null;
    }
  }

  /// 向指定 Emby 会话下发投播命令（`POST /Sessions/{id}/Playing`）。
  Future<void> castPlayToSession(
    String sessionId, {
    required List<String> itemIds,
    int? startPositionTicks,
    String playCommand = 'PlayNow',
  }) async {
    if (itemIds.isEmpty) return;
    _dio.options.baseUrl = _embyRoot;
    final params = <String, dynamic>{
      'ItemIds': itemIds.join(','),
      'PlayCommand': playCommand,
    };
    if (startPositionTicks != null && startPositionTicks > 0) {
      params['StartPositionTicks'] = startPositionTicks;
    }
    try {
      await _dio.post<void>(
        '/Sessions/$sessionId/Playing',
        queryParameters: params,
        options: Options(headers: await _embyRequestHeaders()),
      );
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 向指定 Emby 会话下发播放控制命令（`PlayPause` / `Pause` / `Unpause` / `Stop` / `NextTrack` / `PreviousTrack` / `Seek`）。
  Future<void> sendPlaystateCommand(
    String sessionId,
    String command, {
    int? seekPositionTicks,
  }) async {
    _dio.options.baseUrl = _embyRoot;
    final params = <String, dynamic>{};
    if (seekPositionTicks != null) {
      params['SeekPositionTicks'] = seekPositionTicks;
    }
    try {
      await _dio.post<void>(
        '/Sessions/$sessionId/Playing/$command',
        queryParameters: params.isEmpty ? null : params,
        options: Options(headers: await _embyRequestHeaders()),
      );
    } on DioException catch (e) {
      throwApiException(e);
    }
  }

  /// 向指定 Emby 会话下发通用控制命令（`SetAudioStreamIndex` / `SetSubtitleStreamIndex` / `ToggleMute` / `SetVolume` 等）。
  Future<void> sendGeneralCommand(
    String sessionId,
    String name, {
    Map<String, dynamic>? arguments,
  }) async {
    _dio.options.baseUrl = _embyRoot;
    final body = <String, dynamic>{
      'Name': name,
      if (arguments != null && arguments.isNotEmpty) 'Arguments': arguments,
    };
    try {
      await _dio.post<void>(
        '/Sessions/$sessionId/Command',
        data: body,
        options: Options(headers: await _embyRequestHeaders()),
      );
    } on DioException catch (e) {
      throwApiException(e);
    }
  }
}

List<EmbySearchHint> _catalogSearchHintsOnly(List<EmbySearchHint> hints) {
  return [
    for (final h in hints)
      if (isEmbyCatalogMediaType(h.item.type)) h,
  ];
}

/// Emby: `{ "SearchHints": [...] }`；部分 Jellyfin/插件直接返回 `[...]` 或 `{ "Items": [...] }`。
List<dynamic> _parseSearchHintsPayload(dynamic data) {
  if (data is List) return data;
  if (data is Map) {
    final m = Map<String, dynamic>.from(data);
    for (final key in ['SearchHints', 'searchHints', 'Items', 'items']) {
      final raw = m[key];
      if (raw is List) return raw;
    }
  }
  return [];
}

List<EmbyMediaItem> _parseUserItemsPayload(dynamic data) {
  if (data is List) {
    return [
      for (final e in data)
        if (e is Map) EmbyMediaItem.fromJson(Map<String, dynamic>.from(e)),
    ];
  }
  if (data is Map) {
    final m = Map<String, dynamic>.from(data);
    final raw = m['Items'] ?? m['items'];
    if (raw is List) {
      return [
        for (final e in raw)
          if (e is Map) EmbyMediaItem.fromJson(Map<String, dynamic>.from(e)),
      ];
    }
  }
  return [];
}

/// 合并 `/Items/Resume` 与 `IsPlayed` 列表并按 `lastPlayedDate` 稳定降序排列：
/// - 去重时优先保留先出现（`/Items/Resume`）的条目；
/// - 均缺失 `lastPlayedDate` 或时间相同时以原始下标作为 tie-breaker，
///   避免 Dart `List.sort` 在长度 > 32 时因非稳定双轴快排打乱服务端顺序。
@visibleForTesting
List<EmbyMediaItem> mergeAndSortResumeItems(
  List<EmbyMediaItem> resumable,
  List<EmbyMediaItem> played, {
  int? limit,
}) {
  final seen = <String>{};
  final indexed = <({EmbyMediaItem item, int order})>[];
  for (final item in [...resumable, ...played]) {
    if (seen.add(item.id)) {
      indexed.add((item: item, order: indexed.length));
    }
  }

  indexed.sort((a, b) {
    final cmp = _compareLastPlayedDesc(a.item, b.item);
    if (cmp != 0) return cmp;
    return a.order.compareTo(b.order);
  });

  final sorted = [for (final entry in indexed) entry.item];
  if (limit == null || sorted.length <= limit) return sorted;
  return sorted.sublist(0, limit);
}

int _compareLastPlayedDesc(EmbyMediaItem a, EmbyMediaItem b) {
  final ta = a.lastPlayedDate;
  final tb = b.lastPlayedDate;
  if (ta == null && tb == null) return 0;
  if (ta == null) return 1;
  if (tb == null) return -1;
  return tb.compareTo(ta);
}
