import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/player/series_watch_anchor.dart';
import '../core/storage/local_storage.dart';
import '../core/theme/app_theme.dart';
import '../integrations/mp_facade.dart';
import '../services/danmaku_service.dart';
import '../services/emby_service.dart';
import '../services/player_service.dart';
import '../services/play_history_service.dart';
import '../services/playback_preferences_service.dart';
import '../services/series_watch_anchor_service.dart';
import '../services/settings_service.dart';

/// Overridden in [main] after [LocalStorage.open].
final localStorageProvider = Provider<LocalStorage>(
  (ref) => throw StateError('localStorageProvider not initialized'),
);

final settingsServiceProvider = Provider<SettingsService>((ref) {
  return SettingsService(ref.watch(localStorageProvider));
});

final playbackPreferencesServiceProvider =
    Provider<PlaybackPreferencesService>((ref) {
  return PlaybackPreferencesService(ref.watch(localStorageProvider));
});

final playHistoryServiceProvider = Provider<PlayHistoryService>((ref) {
  return PlayHistoryService(ref.watch(localStorageProvider));
});

final seriesWatchAnchorServiceProvider =
    Provider<SeriesWatchAnchorService>((ref) {
  return SeriesWatchAnchorService(ref.watch(localStorageProvider));
});

class SeriesWatchAnchorsNotifier
    extends Notifier<Map<String, SeriesWatchAnchor>> {
  @override
  Map<String, SeriesWatchAnchor> build() {
    return ref.watch(seriesWatchAnchorServiceProvider).loadAll();
  }

  Future<void> record(SeriesWatchAnchor anchor) async {
    state = {...state, anchor.seriesId: anchor};
    await ref.read(seriesWatchAnchorServiceProvider).record(anchor);
  }

  Future<void> remove(String seriesId) async {
    if (!state.containsKey(seriesId)) return;
    final next = Map<String, SeriesWatchAnchor>.from(state)..remove(seriesId);
    state = next;
    await ref.read(seriesWatchAnchorServiceProvider).remove(seriesId);
  }
}

final seriesWatchAnchorsProvider = NotifierProvider<SeriesWatchAnchorsNotifier,
    Map<String, SeriesWatchAnchor>>(
  SeriesWatchAnchorsNotifier.new,
);

/// Locally stored last-watched anchor for a single series, scoped to the
/// currently signed-in Emby user when available.
final localSeriesWatchAnchorProvider =
    Provider.family<SeriesWatchAnchor?, String>((ref, seriesId) {
  final anchor = ref.watch(
    seriesWatchAnchorsProvider.select((map) => map[seriesId]),
  );
  if (anchor == null) return null;
  final currentUserId = ref.watch(settingsServiceProvider).embyUserId;
  if (currentUserId != null &&
      currentUserId.isNotEmpty &&
      anchor.userId != null &&
      anchor.userId!.isNotEmpty &&
      anchor.userId != currentUserId) {
    return null;
  }
  return anchor;
});

final embyServiceProvider = Provider<EmbyService>((ref) {
  final svc = EmbyService(
    ref.watch(settingsServiceProvider),
    onUnauthorized: () => MpFacade.instance.onEmbyUnauthorized(ref),
  );
  ref.onDispose(svc.close);
  return svc;
});

final playerServiceProvider = Provider<PlayerService>((ref) {
  final svc = PlayerService();
  ref.onDispose(svc.dispose);
  return svc;
});

final danmakuServiceProvider = Provider<DanmakuService>((ref) {
  final svc = DanmakuService(ref.watch(settingsServiceProvider));
  ref.onDispose(svc.close);
  return svc;
});

// ── 主题 Providers ──

/// 当前主题配置状态（6 套策展主题 + 可选跟随系统明暗自动配对）。
class ThemeSettingsState {
  const ThemeSettingsState({
    required this.preset,
    required this.followSystem,
    required this.darkPreset,
    required this.lightPreset,
  });

  final AppThemePreset preset;
  final bool followSystem;
  final AppThemePreset darkPreset;
  final AppThemePreset lightPreset;

  String get summaryLabel => followSystem
      ? '跟随系统 · ${darkPreset.label} / ${lightPreset.label}'
      : preset.label;

  ThemeSettingsState copyWith({
    AppThemePreset? preset,
    bool? followSystem,
    AppThemePreset? darkPreset,
    AppThemePreset? lightPreset,
  }) {
    return ThemeSettingsState(
      preset: preset ?? this.preset,
      followSystem: followSystem ?? this.followSystem,
      darkPreset: darkPreset ?? this.darkPreset,
      lightPreset: lightPreset ?? this.lightPreset,
    );
  }
}

class ThemeSettingsNotifier extends Notifier<ThemeSettingsState> {
  @override
  ThemeSettingsState build() {
    final svc = ref.watch(settingsServiceProvider);
    return ThemeSettingsState(
      preset: svc.themePreset,
      followSystem: svc.themeFollowSystem,
      darkPreset: svc.themeDarkPreset,
      lightPreset: svc.themeLightPreset,
    );
  }

  /// 选择某套策展主题：
  /// - 手动模式下立即切换全局主题；
  /// - 跟随系统模式下分别更新对应的深色或浅色配对主题。
  Future<void> selectPreset(AppThemePreset preset) async {
    final svc = ref.read(settingsServiceProvider);
    if (state.followSystem) {
      if (preset.isDark) {
        state = state.copyWith(darkPreset: preset);
        await svc.setThemeDarkPreset(preset);
      } else {
        state = state.copyWith(lightPreset: preset);
        await svc.setThemeLightPreset(preset);
      }
      return;
    }

    state = state.copyWith(
      preset: preset,
      darkPreset: preset.isDark ? preset : state.darkPreset,
      lightPreset: preset.isLight ? preset : state.lightPreset,
    );
    await svc.setThemePreset(preset);
  }

  /// 开关「跟随系统明暗」自动切换。
  Future<void> setFollowSystem(bool enabled) async {
    final svc = ref.read(settingsServiceProvider);
    state = state.copyWith(followSystem: enabled);
    await svc.setThemeFollowSystem(enabled);
  }
}

final themeSettingsProvider =
    NotifierProvider<ThemeSettingsNotifier, ThemeSettingsState>(
  ThemeSettingsNotifier.new,
);
