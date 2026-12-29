import 'dart:math';

import '../core/layout/platform_layout.dart';
import '../core/player/danmaku/danmaku_models.dart';
import '../core/player/exo/video_fit_mode.dart';
import '../core/player/netdisk_cache_defaults.dart';
import '../core/player/player_av_sync.dart';
import '../core/player/skip_intro_outro.dart';
import '../core/player/subtitle_style_config.dart';
import '../core/storage/local_storage.dart';
import '../core/theme/app_theme.dart';

/// Reads/writes app settings and Emby server endpoints.
class SettingsService {
  SettingsService(this._storage);

  final LocalStorage _storage;

  String? get embyServerUrl => _storage.getString(StorageKeys.embyServerUrl);

  Future<void> setEmbyServerUrl(String? v) =>
      _storage.setString(StorageKeys.embyServerUrl, v);

  /// Emby 局域网直连地址（可选，用于多网络自动探测优先走内网）。
  String? get embyServerUrlLan =>
      _storage.getString(StorageKeys.embyServerUrlLan);

  Future<void> setEmbyServerUrlLan(String? v) =>
      _storage.setString(StorageKeys.embyServerUrlLan, v);

  /// Emby 公网地址（如 Cloudflare Tunnel 域名；缺省回退 [embyServerUrl]）。
  String? get embyServerUrlWan =>
      _storage.getString(StorageKeys.embyServerUrlWan);

  Future<void> setEmbyServerUrlWan(String? v) =>
      _storage.setString(StorageKeys.embyServerUrlWan, v);

  bool get hasDualEmbyEndpoints {
    final lan = embyServerUrlLan?.trim() ?? '';
    final wan = embyServerUrlWan?.trim() ?? '';
    return lan.isNotEmpty && wan.isNotEmpty && lan != wan;
  }

  /// 当前生效 Emby 线路标签（仅双地址配置时返回 `局域网直连` / `公网地址`）。
  String? get activeEmbyRouteLabel {
    if (!hasDualEmbyEndpoints) return null;
    final cur = (embyServerUrl ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    final lan = (embyServerUrlLan ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (cur.isNotEmpty && lan.isNotEmpty && (cur == lan || cur.contains(lan))) {
      return '局域网直连';
    }
    return '公网地址';
  }

  String? get embyAccessToken =>
      _storage.getString(StorageKeys.embyAccessToken);

  Future<void> setEmbyAccessToken(String? v) =>
      _storage.setString(StorageKeys.embyAccessToken, v);

  String? get embyUserId => _storage.getString(StorageKeys.embyUserId);

  Future<void> setEmbyUserId(String? v) =>
      _storage.setString(StorageKeys.embyUserId, v);

  String? get embyUserName => _storage.getString(StorageKeys.embyUserName);

  Future<void> setEmbyUserName(String? v) =>
      _storage.setString(StorageKeys.embyUserName, v);

  String? get embyApiKey => _storage.getString(StorageKeys.embyApiKey);

  Future<void> setEmbyApiKey(String? v) =>
      _storage.setString(StorageKeys.embyApiKey, v);

  /// Optional pinned SHA-256 certificate fingerprint for self-signed HTTPS
  /// Emby servers (TOFU). Stored in encrypted credential storage.
  String? get embyTlsCertSha256 =>
      _storage.getString(StorageKeys.embyTlsCertSha256);

  Future<void> setEmbyTlsCertSha256(String? v) {
    final trimmed = v?.trim();
    return _storage.setString(
      StorageKeys.embyTlsCertSha256,
      (trimmed == null || trimmed.isEmpty) ? null : trimmed,
    );
  }

  bool get hardwareDecoding =>
      _storage.getBool(StorageKeys.hardwareDecoding) ?? true;

  Future<void> setHardwareDecoding(bool v) =>
      _storage.setBool(StorageKeys.hardwareDecoding, v);

  double get defaultPlaybackSpeed =>
      _storage.getDouble(StorageKeys.defaultPlaybackSpeed) ?? 1.0;

  Future<void> setDefaultPlaybackSpeed(double v) =>
      _storage.setDouble(StorageKeys.defaultPlaybackSpeed, v);

  /// Volume remembered from the last session (see `player_volume_memory.dart`).
  double? get playerVolume => _storage.getDouble(StorageKeys.playerVolume);

  Future<void> setPlayerVolume(double? v) =>
      _storage.setDouble(StorageKeys.playerVolume, v);

  /// 字幕默认字号。Android 手机/平板屏幕较小且观看距离近，42 既清晰又不
  /// 占据过多画面；桌面端观看距离远、画面宽，保持 48。TV 走 ExoPlayer
  /// 独立渲染路径，此值主要影响 media_kit 的 SubtitleView。
  double get subtitleFontSize =>
      _storage.getDouble(StorageKeys.subtitleFontSize) ??
      (isAndroidMobileUi ? 42.0 : 48.0);

  Future<void> setSubtitleFontSize(double v) =>
      _storage.setDouble(StorageKeys.subtitleFontSize, v);

  SubtitleStyleConfig get subtitleStyleConfig => SubtitleStyleConfig.decode(
        _storage.getString(StorageKeys.subtitleStyleConfig),
      );

  Future<void> setSubtitleStyleConfig(SubtitleStyleConfig config) =>
      _storage.setString(StorageKeys.subtitleStyleConfig, config.encode());

  int get subtitleOffsetMs =>
      _storage.getInt(StorageKeys.subtitleOffsetMs) ?? 0;

  Future<void> setSubtitleOffsetMs(int v) =>
      _storage.setInt(StorageKeys.subtitleOffsetMs, v);

  /// 音画同步（音频相对画面的延迟补偿，毫秒，正 = 声音延后）**按片源记忆**。
  ///
  /// 只有个别片源自带音频延迟（现场实测一部 EAC3 软解 remux 需要约 1 s），
  /// 全局设置会把正常片源一起带偏，所以按 `itemId` 存、未记录的一律为 0。
  /// 见 `player_av_sync.dart` 与
  /// `docs/superpowers/specs/2026-10-18-android-av-desync-research.md`。
  int audioDelayMsFor(String itemId) => decodeAvDelayMemory(
        _storage.getString(StorageKeys.avDelayByItem),
      )[itemId] ??
      0;

  Future<void> setAudioDelayMsFor(String itemId, int ms) async {
    if (itemId.isEmpty) return;
    final memory = decodeAvDelayMemory(
      _storage.getString(StorageKeys.avDelayByItem),
    );
    await _storage.setString(
      StorageKeys.avDelayByItem,
      encodeAvDelayMemory(avDelayMemoryWith(memory, itemId, ms)),
    );
  }

  /// 首页「最近播放」条数上限（Emby `/Items/Resume` 的 `Limit`，1–50）。
  static const int homeRecentPlayLimitMin = 1;
  static const int homeRecentPlayLimitMax = 50;
  static const int homeRecentPlayLimitDefault = 30;

  int get homeRecentPlayLimit {
    final raw = _storage.getInt(StorageKeys.homeRecentPlayLimit);
    final v = raw ?? homeRecentPlayLimitDefault;
    return v.clamp(homeRecentPlayLimitMin, homeRecentPlayLimitMax);
  }

  Future<void> setHomeRecentPlayLimit(int v) => _storage.setInt(
        StorageKeys.homeRecentPlayLimit,
        v.clamp(homeRecentPlayLimitMin, homeRecentPlayLimitMax),
      );

  /// 「为你推荐」优先展示最近入库媒体的窗口（天，1–90，默认 7）。
  static const int recentAddedWindowDaysMin = 1;
  static const int recentAddedWindowDaysMax = 90;
  static const int recentAddedWindowDaysDefault = 7;

  int get recentAddedWindowDays {
    final raw = _storage.getInt(StorageKeys.recentAddedWindowDays);
    final v = raw ?? recentAddedWindowDaysDefault;
    return v.clamp(recentAddedWindowDaysMin, recentAddedWindowDaysMax);
  }

  Future<void> setRecentAddedWindowDays(int v) => _storage.setInt(
        StorageKeys.recentAddedWindowDays,
        v.clamp(recentAddedWindowDaysMin, recentAddedWindowDaysMax),
      );

  bool get autoPlayNext => _storage.getBool(StorageKeys.autoPlayNext) ?? true;

  Future<void> setAutoPlayNext(bool v) =>
      _storage.setBool(StorageKeys.autoPlayNext, v);

  /// 检测到服务端片头标记时是否默认自动跳过（各剧集内也可单独覆盖）。
  bool get autoSkipIntroDefault =>
      _storage.getBool(StorageKeys.autoSkipIntroDefault) ?? false;

  Future<void> setAutoSkipIntroDefault(bool v) =>
      _storage.setBool(StorageKeys.autoSkipIntroDefault, v);

  /// 按剧集（`seriesId`）记忆的片头/片尾跳过配置。
  SeriesSkipConfig seriesSkipFor(String seriesId) {
    final key = seriesId.trim();
    if (key.isEmpty) return const SeriesSkipConfig();
    return decodeSeriesSkipMemory(
          _storage.getString(StorageKeys.seriesSkipBySeries),
        )[key] ??
        const SeriesSkipConfig();
  }

  Future<void> setSeriesSkipFor(String seriesId, SeriesSkipConfig config) async {
    final key = seriesId.trim();
    if (key.isEmpty) return;
    final memory = decodeSeriesSkipMemory(
      _storage.getString(StorageKeys.seriesSkipBySeries),
    );
    final next = seriesSkipMemoryWith(memory, key, config);
    await _storage.setString(
      StorageKeys.seriesSkipBySeries,
      next.isEmpty ? null : encodeSeriesSkipMemory(next),
    );
  }

  /// Windows: 把 TrueHD/EAC3/DTS 等压缩音频源码送到 AVR/回音壁（Atmos/DTS:X）。
  /// 默认关；开启后走 WASAPI 独占模式，其他应用可能没有声音。
  bool get audioPassthrough =>
      _storage.getBool(StorageKeys.audioPassthrough) ?? false;

  Future<void> setAudioPassthrough(bool v) =>
      _storage.setBool(StorageKeys.audioPassthrough, v);

  /// Windows: 用 FFmpeg `libplacebo` 处理 DV RPU（P5 正常色的关键）。
  /// 默认开；关闭后只剥离 DV 元数据，P5 仍可能偏色。
  bool get dolbyVisionLibplacebo =>
      _storage.getBool(StorageKeys.dolbyVisionLibplacebo) ?? true;

  Future<void> setDolbyVisionLibplacebo(bool v) =>
      _storage.setBool(StorageKeys.dolbyVisionLibplacebo, v);

  /// 画面缩放模式（Android 手机 ExoPlayer）：适应 / 裁剪铺满 / 拉伸填满。
  /// 默认「裁剪铺满」（等比例放大铺满，见 `VideoFitMode.fromName`）；未设置或
  /// 已废弃的名字也回落到它。竖屏自动回退「适应」（见 `effectiveVideoFitMode`）。
  VideoFitMode get videoFitMode =>
      VideoFitMode.fromName(_storage.getString(StorageKeys.videoFitMode));

  Future<void> setVideoFitMode(VideoFitMode m) =>
      _storage.setString(StorageKeys.videoFitMode, m.name);

  // ── 网盘播放磁盘块缓存 ──

  /// Cache size bounds (MiB). 0 disables the cache entirely.
  static const int netdiskCacheLimitMbMin = 0;
  static const int netdiskCacheLimitMbMax = 20480;

  /// Whether the netdisk block cache is enabled. Defaults from [type]
  /// (TV off, others on).
  bool netdiskCacheEnabledFor(DeviceType type) =>
      _storage.getBool(StorageKeys.netdiskCacheEnabled) ??
      defaultNetdiskCacheEnabled(type);

  Future<void> setNetdiskCacheEnabled(bool v) =>
      _storage.setBool(StorageKeys.netdiskCacheEnabled, v);

  /// Cache cap in MiB. Defaults from [type].
  int netdiskCacheLimitMbFor(DeviceType type) {
    final raw = _storage.getInt(StorageKeys.netdiskCacheLimitMb) ??
        defaultNetdiskCacheLimitMb(type);
    return raw.clamp(netdiskCacheLimitMbMin, netdiskCacheLimitMbMax);
  }

  Future<void> setNetdiskCacheLimitMb(int v) => _storage.setInt(
        StorageKeys.netdiskCacheLimitMb,
        v.clamp(netdiskCacheLimitMbMin, netdiskCacheLimitMbMax),
      );

  // ── 弹幕（弹弹play） ──

  DanmakuConfig get danmakuConfig =>
      DanmakuConfig.decode(_storage.getString(StorageKeys.danmakuConfig));

  Future<void> setDanmakuConfig(DanmakuConfig config) =>
      _storage.setString(StorageKeys.danmakuConfig, config.encode());

  /// 弹弹play 兼容接口基址（留空时回退官方地址）。
  String get danmakuApiBaseUrl {
    final raw = _storage.getString(StorageKeys.danmakuApiBaseUrl)?.trim();
    if (raw == null || raw.isEmpty) return defaultDanmakuApiBaseUrl;
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  Future<void> setDanmakuApiBaseUrl(String? url) {
    final trimmed = url?.trim();
    if (trimmed == null ||
        trimmed.isEmpty ||
        trimmed == defaultDanmakuApiBaseUrl) {
      return _storage.setString(StorageKeys.danmakuApiBaseUrl, null);
    }
    return _storage.setString(StorageKeys.danmakuApiBaseUrl, trimmed);
  }

  String? get danmakuAppId => _storage.getString(StorageKeys.danmakuAppId);

  Future<void> setDanmakuAppId(String? v) {
    final t = v?.trim();
    return _storage.setString(
      StorageKeys.danmakuAppId,
      (t == null || t.isEmpty) ? null : t,
    );
  }

  String? get danmakuAppSecret =>
      _storage.getString(StorageKeys.danmakuAppSecret);

  Future<void> setDanmakuAppSecret(String? v) {
    final t = v?.trim();
    return _storage.setString(
      StorageKeys.danmakuAppSecret,
      (t == null || t.isEmpty) ? null : t,
    );
  }

  // ── 主题设置（8 套策展氛围主题 + 可选跟随系统日/夜配对） ──

  bool get themeFollowSystem {
    final stored = _storage.getBool(StorageKeys.themeFollowSystem);
    if (stored != null) return stored;
    // 兼容旧版 `theme_brightness = system`
    return _storage.getString(StorageKeys.themeBrightness) == 'system';
  }

  Future<void> setThemeFollowSystem(bool follow) =>
      _storage.setBool(StorageKeys.themeFollowSystem, follow);

  AppThemePreset get themePreset {
    final raw = _storage.getString(StorageKeys.themeVariant);
    final legacyBrightness = _storage.getString(StorageKeys.themeBrightness);
    final bool? preferLight = switch (legacyBrightness) {
      'light' => true,
      'dark' => false,
      _ => null,
    };
    return AppThemePreset.fromStorageKey(raw, preferLight: preferLight);
  }

  Future<void> setThemePreset(AppThemePreset preset) async {
    await _storage.setString(StorageKeys.themeVariant, preset.name);
    if (preset.isDark) {
      await _storage.setString(StorageKeys.themeDarkPreset, preset.name);
    } else {
      await _storage.setString(StorageKeys.themeLightPreset, preset.name);
    }
  }

  AppThemePreset get themeDarkPreset {
    final raw = _storage.getString(StorageKeys.themeDarkPreset);
    if (raw != null) {
      final parsed = AppThemePreset.fromStorageKey(raw, preferLight: false);
      if (parsed.isDark) return parsed;
    }
    final active = themePreset;
    if (active.isDark) return active;
    final legacyRaw = _storage.getString(StorageKeys.themeVariant);
    return AppThemePreset.fromStorageKey(legacyRaw, preferLight: false);
  }

  Future<void> setThemeDarkPreset(AppThemePreset preset) async {
    final target = preset.isDark ? preset : AppThemePreset.defaultDark;
    await _storage.setString(StorageKeys.themeDarkPreset, target.name);
  }

  AppThemePreset get themeLightPreset {
    final raw = _storage.getString(StorageKeys.themeLightPreset);
    if (raw != null) {
      final parsed = AppThemePreset.fromStorageKey(raw, preferLight: true);
      if (parsed.isLight) return parsed;
    }
    final active = themePreset;
    if (active.isLight) return active;
    final legacyRaw = _storage.getString(StorageKeys.themeVariant);
    return AppThemePreset.fromStorageKey(legacyRaw, preferLight: true);
  }

  Future<void> setThemeLightPreset(AppThemePreset preset) async {
    final target = preset.isLight ? preset : AppThemePreset.defaultLight;
    await _storage.setString(StorageKeys.themeLightPreset, target.name);
  }

  Future<void> clearEmbySession() => _storage.clearSession();

  Future<void> clearLocalWatchHistory() async {
    await _storage.setString(StorageKeys.playHistory, null);
    await _storage.setString(StorageKeys.seriesWatchAnchors, null);
  }

  /// Stable UUID for `X-Emby-Authorization` → `DeviceId="..."`.
  Future<String> ensureEmbyClientDeviceId() async {
    var id = _storage.getString(StorageKeys.embyClientDeviceId);
    if (id == null || id.isEmpty) {
      id = _generateUuidV4();
      await _storage.setString(StorageKeys.embyClientDeviceId, id);
    }
    return id;
  }
}

String _generateUuidV4() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int v) => v.toRadixString(16).padLeft(2, '0');
  return '${h(b[0])}${h(b[1])}${h(b[2])}${h(b[3])}-'
      '${h(b[4])}${h(b[5])}-'
      '${h(b[6])}${h(b[7])}-'
      '${h(b[8])}${h(b[9])}-'
      '${h(b[10])}${h(b[11])}${h(b[12])}${h(b[13])}${h(b[14])}${h(b[15])}';
}
