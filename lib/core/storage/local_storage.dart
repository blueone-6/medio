import 'dart:async' show TimeoutException;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';

import '../logging/app_log.dart';
import 'secure_store.dart';

/// Typed keys for persisted settings and session.
abstract final class StorageKeys {
  static const embyServerUrl = 'emby_server_url';
  static const embyServerUrlLan = 'emby_server_url_lan';
  static const embyServerUrlWan = 'emby_server_url_wan';
  static const embyAccessToken = 'emby_access_token';
  static const embyUserId = 'emby_user_id';
  static const embyUserName = 'emby_user_name';
  static const embyApiKey = 'emby_api_key';
  static const embyTlsCertSha256 = 'emby_tls_cert_sha256';
  static const embyClientDeviceId = 'emby_client_device_id';

  static const themeMode = 'theme_mode';
  static const themeVariant = 'theme_variant';
  static const themeBrightness = 'theme_brightness';
  static const themeFollowSystem = 'theme_follow_system';
  static const themeDarkPreset = 'theme_dark_preset';
  static const themeLightPreset = 'theme_light_preset';
  static const localeCode = 'locale_code';
  static const defaultPlaybackSpeed = 'default_playback_speed';
  static const playerVolume = 'player_volume';
  static const hardwareDecoding = 'hardware_decoding';
  static const subtitleFontSize = 'subtitle_font_size';
  static const subtitleStyleConfig = 'subtitle_style_config_json';
  static const subtitleOffsetMs = 'subtitle_offset_ms';
  static const avDelayByItem = 'av_delay_by_item_json';
  static const seriesSkipBySeries = 'series_skip_by_series_json';
  static const autoSkipIntroDefault = 'auto_skip_intro_default';
  static const playbackPreferences = 'playback_preferences_json';
  static const homeRecentPlayLimit = 'home_recent_play_limit';
  static const recentAddedWindowDays = 'recent_added_window_days';
  static const autoPlayNext = 'auto_play_next';
  static const audioPassthrough = 'audio_passthrough';
  static const dolbyVisionLibplacebo = 'dolby_vision_libplacebo';
  static const videoFitMode = 'video_fit_mode';
  static const playHistory = 'play_history_json';
  static const seriesWatchAnchors = 'series_watch_anchors_json';
  static const netdiskCacheEnabled = 'netdisk_cache_enabled';
  static const netdiskCacheLimitMb = 'netdisk_cache_limit_mb';

  /// 弹幕设置与弹弹play 接口凭证。
  static const danmakuConfig = 'danmaku_config_json';
  static const danmakuApiBaseUrl = 'danmaku_api_base_url';
  static const danmakuAppId = 'danmaku_app_id';
  static const danmakuAppSecret = 'danmaku_app_secret';

  /// Sensitive credential keys routed to encrypted platform storage.
  static const Set<String> sensitiveKeys = <String>{
    embyAccessToken,
    embyApiKey,
    embyTlsCertSha256,
    danmakuAppSecret,
  };
}

/// Namespaced persistence wrapper over [SharedPreferences] with encrypted
/// backing ([SecureKeyValueStore]) for [StorageKeys.sensitiveKeys].
///
/// Secrets are hydrated into memory during [open] (or [hydrateSecrets]) so
/// callers retain synchronous [getString] reads while sensitive values stay
/// out of plaintext SharedPreferences on disk.
class LocalStorage {
  LocalStorage(
    this._prefs, {
    String keyPrefix = '',
    SecureKeyValueStore? secureStore,
  })  : _keyPrefix = keyPrefix,
        _secureStore = secureStore;

  final SharedPreferences _prefs;
  final String _keyPrefix;
  final SecureKeyValueStore? _secureStore;

  /// In-memory cache of hydrated sensitive values (keyed by namespaced key).
  final Map<String, String> _secrets = <String, String>{};
  bool _secureAvailable = false;

  /// Whether encrypted storage is active for [StorageKeys.sensitiveKeys].
  bool get isSecureStorageActive => _secureAvailable;

  /// Community builds use unprefixed keys to preserve seamless upgrades from
  /// v1.x installs.
  static String get defaultKeyPrefix => '';

  static const Duration _secureOpTimeout = Duration(seconds: 3);

  static bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static Future<LocalStorage> open({
    SecureKeyValueStore? secureStore,
    String? keyPrefix,
  }) async {
    final p = await SharedPreferences.getInstance();
    final effectiveSecureStore =
        secureStore ?? (_isFlutterTest ? null : createPlatformSecureStore());
    final storage = LocalStorage(
      p,
      keyPrefix: keyPrefix ?? defaultKeyPrefix,
      secureStore: effectiveSecureStore,
    );
    await storage.hydrateSecrets();
    return storage;
  }

  /// Loads sensitive keys from [_secureStore] and transparently migrates any
  /// legacy plaintext credentials found in [_prefs] into encrypted storage.
  Future<void> hydrateSecrets() async {
    final store = _secureStore;
    if (store == null) {
      _secureAvailable = false;
      return;
    }

    final loaded = <String, String>{};
    for (final logicalKey in StorageKeys.sensitiveKeys) {
      final storageKey = _key(logicalKey);
      String? secureValue;
      try {
        secureValue = await store.read(storageKey).timeout(_secureOpTimeout);
      } on MissingPluginException {
        _secureAvailable = false;
        return;
      } on UnsupportedError {
        _secureAvailable = false;
        return;
      } on TimeoutException {
        AppLog.instance.w(
          'LocalStorage',
          'Secure storage timed out on read ($logicalKey); falling back to SharedPreferences',
        );
        _secureAvailable = false;
        return;
      } catch (e) {
        AppLog.instance.w(
          'LocalStorage',
          'Secure storage unavailable on read ($logicalKey, ${e.runtimeType}); falling back to SharedPreferences',
        );
        _secureAvailable = false;
        return;
      }

      if (secureValue != null) {
        loaded[storageKey] = secureValue;
        // Remove any lingering plaintext copy once the encrypted copy is live.
        if (_prefs.containsKey(storageKey)) {
          await _prefs.remove(storageKey);
        }
        continue;
      }

      // One-time transparent migration from legacy plaintext SharedPreferences.
      final legacy = _prefs.getString(storageKey);
      if (legacy != null && legacy.isNotEmpty) {
        try {
          await store.write(storageKey, legacy).timeout(_secureOpTimeout);
          loaded[storageKey] = legacy;
          await _prefs.remove(storageKey);
        } catch (e) {
          // Keep existing legacy credential readable in memory so an active
          // session is not lost, while failing closed on new writes.
          loaded[storageKey] = legacy;
          _secrets
            ..clear()
            ..addAll(loaded);
          AppLog.instance.w(
            'LocalStorage',
            'Failed migrating $logicalKey to secure storage (${e.runtimeType}); keeping in-memory only',
          );
          _secureAvailable = false;
          return;
        }
      } else if (_prefs.containsKey(storageKey)) {
        await _prefs.remove(storageKey);
      }
    }

    _secrets
      ..clear()
      ..addAll(loaded);
    _secureAvailable = true;
  }

  /// Re-reads the given sensitive keys from platform [_secureStore] into the
  /// in-memory cache.
  ///
  /// Returns the subset of logical keys whose cached value changed.
  Future<Set<String>> reloadSensitiveKeys(Iterable<String> keys) async {
    final store = _secureStore;
    if (store == null || !_secureAvailable) return const <String>{};
    final changed = <String>{};
    for (final logicalKey in keys) {
      if (!_isSensitive(logicalKey)) continue;
      final storageKey = _key(logicalKey);
      try {
        final fresh = await store.read(storageKey).timeout(_secureOpTimeout);
        if (fresh == null || fresh.isEmpty) continue;
        if (_secrets[storageKey] != fresh) {
          _secrets[storageKey] = fresh;
          changed.add(logicalKey);
        }
      } catch (e) {
        AppLog.instance.w(
          'LocalStorage',
          'Secure storage reload failed ($logicalKey, ${e.runtimeType})',
        );
      }
    }
    return changed;
  }

  String _key(String key) => '$_keyPrefix$key';

  bool _isSensitive(String key) => StorageKeys.sensitiveKeys.contains(key);

  /// Logical keys (with [_keyPrefix] stripped) stored in SharedPreferences
  /// whose logical name starts with [logicalPrefix].
  Iterable<String> keysWithPrefix(String logicalPrefix) {
    final fullPrefix = _key(logicalPrefix);
    return _prefs
        .getKeys()
        .where((k) => k.startsWith(fullPrefix))
        .map((k) => k.substring(_keyPrefix.length));
  }

  String? getString(String key) {
    final storageKey = _key(key);
    if (_isSensitive(key)) {
      if (_secureAvailable) {
        return _secrets[storageKey];
      }
      // If a platform secure store was configured (Android/Windows) but failed
      // to initialize, prefer in-memory secrets and never silently trust stale
      // plaintext copies.
      if (_secureStore != null) {
        return _secrets[storageKey];
      }
    }
    return _prefs.getString(storageKey);
  }

  Future<void> setString(String key, String? value) async {
    final storageKey = _key(key);
    if (_isSensitive(key) && _secureStore != null) {
      if (value == null) {
        _secrets.remove(storageKey);
        try {
          await _secureStore.delete(storageKey).timeout(_secureOpTimeout);
        } catch (e) {
          AppLog.instance.w(
            'LocalStorage',
            'Secure storage delete failed ($key, ${e.runtimeType})',
          );
        }
        if (_prefs.containsKey(storageKey)) {
          await _prefs.remove(storageKey);
        }
        return;
      }
      if (_secureAvailable) {
        try {
          await _secureStore
              .write(storageKey, value)
              .timeout(_secureOpTimeout);
          _secrets[storageKey] = value;
          if (_prefs.containsKey(storageKey)) {
            await _prefs.remove(storageKey);
          }
          return;
        } catch (e) {
          // Fail closed: keep credential in memory for the current session only;
          // NEVER silently downgrade sensitive secrets to plaintext SharedPreferences.
          AppLog.instance.w(
            'LocalStorage',
            'Secure storage write failed ($key, ${e.runtimeType}); keeping in-memory only',
          );
          _secrets[storageKey] = value;
          if (_prefs.containsKey(storageKey)) {
            await _prefs.remove(storageKey);
          }
          return;
        }
      } else {
        // Secure store unavailable on a platform that supports it: keep in memory only.
        _secrets[storageKey] = value;
        if (_prefs.containsKey(storageKey)) {
          await _prefs.remove(storageKey);
        }
        return;
      }
    }

    if (value == null) {
      await _prefs.remove(storageKey);
    } else {
      await _prefs.setString(storageKey, value);
    }
  }

  bool? getBool(String key) {
    final storageKey = _key(key);
    if (!_prefs.containsKey(storageKey)) return null;
    return _prefs.getBool(storageKey);
  }

  Future<void> setBool(String key, bool? value) async {
    final storageKey = _key(key);
    if (value == null) {
      await _prefs.remove(storageKey);
    } else {
      await _prefs.setBool(storageKey, value);
    }
  }

  double? getDouble(String key) {
    final storageKey = _key(key);
    if (!_prefs.containsKey(storageKey)) return null;
    return _prefs.getDouble(storageKey);
  }

  Future<void> setDouble(String key, double? value) async {
    final storageKey = _key(key);
    if (value == null) {
      await _prefs.remove(storageKey);
    } else {
      await _prefs.setDouble(storageKey, value);
    }
  }

  int? getInt(String key) {
    final storageKey = _key(key);
    if (!_prefs.containsKey(storageKey)) return null;
    return _prefs.getInt(storageKey);
  }

  Future<void> setInt(String key, int? value) async {
    final storageKey = _key(key);
    if (value == null) {
      await _prefs.remove(storageKey);
    } else {
      await _prefs.setInt(storageKey, value);
    }
  }

  Future<void> remove(String key) async {
    if (_isSensitive(key)) {
      await setString(key, null);
      return;
    }
    await _prefs.remove(_key(key));
  }

  Future<void> clearSession() async {
    await setString(StorageKeys.embyAccessToken, null);
    await setString(StorageKeys.embyUserId, null);
    await setString(StorageKeys.embyUserName, null);
  }
}
