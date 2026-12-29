import 'dart:async';

import 'package:flutter/material.dart';

import '../../../models/emby/emby_media_item.dart';
import '../../../services/danmaku_service.dart';
import '../../../services/settings_service.dart';
import '../../../widgets/player/danmaku_settings_sheet.dart';
import 'danmaku_models.dart';

/// Shared per-player danmaku state coordinator used by desktop (`PlayerScreen`),
/// Android phone (`ExoPlayerScreen`), and Android TV (`TvPlayerScreen`).
///
/// Handles lazy auto-matching on episode load, live preference persistence,
/// manual episode re-matching, and generation-guarded async cancellation.
class DanmakuSessionController extends ChangeNotifier {
  DanmakuSessionController({
    required SettingsService settings,
    required DanmakuService service,
  })  : _settings = settings,
        _service = service,
        _config = settings.danmakuConfig;

  final SettingsService _settings;
  final DanmakuService _service;

  DanmakuConfig _config;
  DanmakuConfig get config => _config;

  double _offsetSeconds = 0.0;
  double get offsetSeconds => _offsetSeconds;

  List<DanmakuItem> _comments = const [];
  List<DanmakuItem> get comments => _comments;

  DanmakuMatchedTarget? _matchedTarget;
  DanmakuMatchedTarget? get matchedTarget => _matchedTarget;

  List<DanmakuAnimeMatch> _candidates = const [];
  List<DanmakuAnimeMatch> get candidates => _candidates;

  bool _loading = false;
  bool get loading => _loading;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  EmbyMediaItem? _currentItem;
  bool _attemptedAutoLoad = false;
  int _loadGen = 0;
  bool _disposed = false;

  /// Binds a newly opened [EmbyMediaItem] and auto-loads danmaku if enabled.
  void attachItem(EmbyMediaItem item) {
    if (_disposed) return;
    if (_currentItem?.id == item.id && _attemptedAutoLoad) return;
    _loadGen++;
    _currentItem = item;
    _attemptedAutoLoad = false;
    _comments = const [];
    _matchedTarget = null;
    _candidates = const [];
    _errorMessage = null;
    _offsetSeconds = 0.0;
    _loading = false;
    notifyListeners();
    if (_config.enabled) {
      unawaited(_autoLoad());
    }
  }

  /// Updates & persists [next]. If toggled on for the first time on the current
  /// item, automatically kicks off DandanPlay matching.
  void updateConfig(DanmakuConfig next) {
    if (_disposed) return;
    final turnedOn = next.enabled && !_config.enabled;
    _config = next;
    unawaited(_settings.setDanmakuConfig(next));
    notifyListeners();
    if (turnedOn && _currentItem != null && !_attemptedAutoLoad) {
      unawaited(_autoLoad());
    }
  }

  /// Quick toggle (e.g. desktop keyboard shortcut).
  void toggleEnabled() {
    updateConfig(_config.copyWith(enabled: !_config.enabled));
  }

  void setOffsetSeconds(double seconds) {
    if (_disposed) return;
    _offsetSeconds = seconds.clamp(-60.0, 60.0);
    notifyListeners();
  }

  Future<void> _autoLoad() async {
    final item = _currentItem;
    if (item == null || _disposed) return;
    final gen = ++_loadGen;
    _attemptedAutoLoad = true;
    _loading = true;
    _errorMessage = null;
    notifyListeners();

    final result = await _service.autoMatchAndLoad(item);
    if (_disposed || gen != _loadGen) return;
    _loading = false;
    _matchedTarget = result.target;
    _comments = result.comments;
    _candidates = result.candidates;
    _errorMessage = result.errorMessage;
    notifyListeners();
  }

  Future<({List<DanmakuAnimeMatch> animes, String? error, bool requiresAuth})>
      searchManual(String keyword) {
    return _service.searchEpisodes(keyword);
  }

  Future<void> selectManualEpisode(DanmakuMatchedTarget target) async {
    if (_disposed) return;
    final gen = ++_loadGen;
    _loading = true;
    _errorMessage = null;
    notifyListeners();

    final res = await _service.fetchComments(target.episodeId);
    if (_disposed || gen != _loadGen) return;
    _loading = false;
    _matchedTarget = target;
    _comments = res.comments;
    _errorMessage = res.error;
    if (!_config.enabled && res.error == null) {
      _config = _config.copyWith(enabled: true);
      unawaited(_settings.setDanmakuConfig(_config));
    }
    notifyListeners();
  }

  /// Opens [showDanmakuSettingsSheet] bound to this session controller.
  Future<void> openSettingsSheet(
    BuildContext context, {
    bool isTv = false,
  }) {
    final item = _currentItem;
    final defaultKeyword =
        (item != null && item.type == 'Episode' && (item.seriesName?.trim().isNotEmpty ?? false))
            ? item.seriesName!.trim()
            : (item?.name.trim() ?? '');
    return showDanmakuSettingsSheet(
      context,
      initialConfig: _config,
      onConfigChanged: updateConfig,
      initialOffsetSeconds: _offsetSeconds,
      onOffsetChanged: setOffsetSeconds,
      matchedTarget: _matchedTarget,
      commentCount: _comments.length,
      loading: _loading,
      errorMessage: _errorMessage,
      initialCandidates: _candidates,
      defaultSearchKeyword: defaultKeyword,
      onSearch: searchManual,
      onSelectEpisode: selectManualEpisode,
      isTv: isTv,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGen++;
    super.dispose();
  }
}
