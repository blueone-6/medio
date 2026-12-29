import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import '../../models/emby/emby_media_item.dart';
import '../../models/emby/emby_session.dart';
import '../../services/emby_service.dart';
import '../../utils/user_facing_error.dart';

/// 解析待投播的媒体条目：若为剧集（Series）优先取下一集，否则直接返回原条目。
Future<EmbyMediaItem> resolvePlayableItemForCast(
  EmbyService emby,
  EmbyMediaItem item,
) async {
  if (item.type != 'Series') return item;
  try {
    final nextUp = await emby.getNextUpForSeries(item.id);
    if (nextUp != null) return nextUp;
  } catch (_) {}
  try {
    final seasons = await emby.getSeasons(item.id);
    if (seasons.isNotEmpty) {
      final eps = await emby.getEpisodes(seasons.first.id);
      if (eps.isNotEmpty) return eps.first;
    }
  } catch (_) {}
  return item;
}

/// 打开「在客厅电视播放」设备选择与掌上遥控弹窗。
///
/// 窄屏（手机）使用暗场影院 ModalBottomSheet，宽屏（桌面）使用居中 Dialog。
Future<void> showCastToTvSheet(
  BuildContext context, {
  required EmbyService emby,
  required EmbyMediaItem item,
}) {
  final wide = MediaQuery.sizeOf(context).width >= 680;
  final body = EmbyCastAndRemoteSheet(emby: emby, itemToCast: item);

  if (wide) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620),
          child: body,
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.84,
        ),
        child: body,
      ),
    ),
  );
}

/// 直接打开指定 Emby 会话的掌上遥控面板。
Future<void> showEmbyRemoteControlSheet(
  BuildContext context, {
  required EmbyService emby,
  required EmbySession initialSession,
}) {
  final wide = MediaQuery.sizeOf(context).width >= 680;
  final body = EmbyCastAndRemoteSheet(
    emby: emby,
    initialRemoteSession: initialSession,
  );

  if (wide) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620),
          child: body,
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.84,
        ),
        child: body,
      ),
    ),
  );
}

/// 手机 → 电视一键投播设备选择 + 影院暗场掌上遥控一体化视图。
class EmbyCastAndRemoteSheet extends StatefulWidget {
  const EmbyCastAndRemoteSheet({
    super.key,
    required this.emby,
    this.itemToCast,
    this.initialRemoteSession,
  });

  final EmbyService emby;
  final EmbyMediaItem? itemToCast;
  final EmbySession? initialRemoteSession;

  @override
  State<EmbyCastAndRemoteSheet> createState() => _EmbyCastAndRemoteSheetState();
}

class _EmbyCastAndRemoteSheetState extends State<EmbyCastAndRemoteSheet> {
  List<EmbySession> _sessions = const [];
  bool _loadingSessions = false;
  String? _loadError;
  bool _casting = false;

  EmbySession? _activeSession;
  Timer? _pollTimer;
  bool _sendingCommand = false;
  double? _scrubFraction;

  @override
  void initState() {
    super.initState();
    if (widget.initialRemoteSession != null) {
      _enterRemoteMode(widget.initialRemoteSession!);
    } else {
      _loadSessions();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadSessions() async {
    setState(() {
      _loadingSessions = true;
      _loadError = null;
    });
    try {
      final list = await widget.emby.getControllableSessions();
      if (!mounted) return;
      setState(() {
        _sessions = list;
        _loadingSessions = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = userFacingMessage(e);
        _loadingSessions = false;
      });
    }
  }

  Future<void> _castToSession(EmbySession session) async {
    final item = widget.itemToCast;
    if (item == null) {
      _enterRemoteMode(session);
      return;
    }
    if (_casting) return;
    setState(() => _casting = true);
    try {
      final playable = await resolvePlayableItemForCast(widget.emby, item);
      await widget.emby.castPlayToSession(
        session.id,
        itemIds: [playable.id],
        startPositionTicks: playable.userDataPlaybackPositionTicks,
      );
      if (!mounted) return;
      _toast('已投播至 ${session.displayName}');
      _enterRemoteMode(session);
      // 投播后短延迟刷新一次状态以尽快显示正在播放标题与音轨。
      Future<void>.delayed(const Duration(milliseconds: 900), _pollSession);
    } catch (e) {
      if (!mounted) return;
      _toast('投播失败：${userFacingMessage(e)}');
    } finally {
      if (mounted) setState(() => _casting = false);
    }
  }

  void _enterRemoteMode(EmbySession session) {
    _pollTimer?.cancel();
    setState(() {
      _activeSession = session;
      _scrubFraction = null;
    });
    _pollSession();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollSession(),
    );
  }

  void _backToDeviceList() {
    _pollTimer?.cancel();
    setState(() {
      _activeSession = null;
      _scrubFraction = null;
    });
    _loadSessions();
  }

  Future<void> _pollSession() async {
    final current = _activeSession;
    if (current == null || !mounted) return;
    final updated = await widget.emby.getSessionById(current.id);
    if (!mounted || updated == null) return;
    setState(() => _activeSession = updated);
  }

  Future<void> _runCommand(Future<void> Function() action, {String? toast}) async {
    if (_sendingCommand) return;
    setState(() => _sendingCommand = true);
    try {
      await action();
      if (toast != null && mounted) _toast(toast);
      await Future<void>.delayed(const Duration(milliseconds: 280));
      await _pollSession();
    } catch (e) {
      if (mounted) _toast(userFacingMessage(e));
    } finally {
      if (mounted) setState(() => _sendingCommand = false);
    }
  }

  Future<void> _seekRelativeSeconds(int deltaSeconds) async {
    final session = _activeSession;
    if (session == null) return;
    final cur = session.playState?.positionTicks ?? 0;
    final total = session.nowPlayingItem?.runTimeTicks;
    var next = cur + deltaSeconds * 10000000;
    if (next < 0) next = 0;
    if (total != null && total > 0 && next > total) next = total;
    await _runCommand(
      () => widget.emby.sendPlaystateCommand(
        session.id,
        'Seek',
        seekPositionTicks: next,
      ),
    );
  }

  Future<void> _pickAudioStream(EmbySession session) async {
    final streams = session.nowPlayingItem?.audioStreams ?? const [];
    if (streams.isEmpty) {
      _toast('当前播放内容无可切换音轨');
      return;
    }
    final currentIdx = session.playState?.audioStreamIndex;
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => _StreamPickerSheet(
        title: '选择音轨',
        streams: streams,
        selectedIndex: currentIdx,
        allowDisable: false,
      ),
    );
    if (picked == null || !mounted) return;
    await _runCommand(
      () => widget.emby.sendGeneralCommand(
        session.id,
        'SetAudioStreamIndex',
        arguments: {'Index': '$picked'},
      ),
      toast: '已切换音轨',
    );
  }

  Future<void> _pickSubtitleStream(EmbySession session) async {
    final streams = session.nowPlayingItem?.subtitleStreams ?? const [];
    final currentIdx = session.playState?.subtitleStreamIndex;
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => _StreamPickerSheet(
        title: '选择字幕',
        streams: streams,
        selectedIndex: currentIdx,
        allowDisable: true,
      ),
    );
    if (picked == null || !mounted) return;
    await _runCommand(
      () => widget.emby.sendGeneralCommand(
        session.id,
        'SetSubtitleStreamIndex',
        arguments: {'Index': '$picked'},
      ),
      toast: picked < 0 ? '已关闭字幕' : '已切换字幕',
    );
  }

  void _toast(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final session = _activeSession;

    return Material(
      color: cs.surfaceContainerLow,
      child: session != null
          ? _buildRemoteView(context, session)
          : _buildDevicePickerView(context),
    );
  }

  Widget _buildDevicePickerView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final item = widget.itemToCast;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.cast_connected_rounded, size: 22, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item != null ? '投播到电视' : '选择要遥控的设备',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (item != null)
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新设备',
                onPressed: _loadingSessions ? null : _loadSessions,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loadingSessions)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_loadError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.wifi_off_rounded, size: 32, color: cs.error),
                  const SizedBox(height: 10),
                  Text(
                    _loadError!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: _loadSessions,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试'),
                  ),
                ],
              ),
            )
          else if (_sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.tv_off_rounded,
                    size: 36,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '暂未发现可投播的电视设备',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '请确认电视端已登录同一服务器',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: _loadSessions,
                    icon: const Icon(Icons.radar_rounded, size: 18),
                    label: const Text('重新扫描'),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _sessions.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  final s = _sessions[i];
                  return _SessionDeviceTile(
                    session: s,
                    busy: _casting,
                    hasItemToCast: item != null,
                    onCast: () => _castToSession(s),
                    onOpenRemote: () => _enterRemoteMode(s),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRemoteView(BuildContext context, EmbySession session) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final nowPlaying = session.nowPlayingItem;
    final playState = session.playState;
    final isPaused = playState?.isPaused ?? false;
    final isMuted = playState?.isMuted ?? false;
    final totalTicks = nowPlaying?.runTimeTicks ?? 0;
    final posTicks = playState?.positionTicks ?? 0;
    final liveFraction = totalTicks > 0
        ? (posTicks / totalTicks).clamp(0.0, 1.0)
        : 0.0;
    final shownFraction = _scrubFraction ?? liveFraction;
    final shownTicks = totalTicks > 0
        ? (shownFraction * totalTicks).round()
        : posTicks;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '切换设备',
                onPressed: _backToDeviceList,
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: session.isPlaying
                                ? context.appColors.success
                                : cs.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            session.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      session.client.isNotEmpty ? session.client : 'Emby 远程遥控',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 正在播放卡片
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: AppRadius.lgR,
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nowPlaying != null ? '正在播放' : '等待设备响应',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.primary,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  nowPlaying?.displayTitle ??
                      widget.itemToCast?.name ??
                      '暂无播放内容',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (nowPlaying?.episodeSubtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    nowPlaying!.episodeSubtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Slider(
                  value: shownFraction,
                  onChanged: totalTicks > 0 && (playState?.canSeek ?? true)
                      ? (v) => setState(() => _scrubFraction = v)
                      : null,
                  onChangeEnd: totalTicks > 0 && (playState?.canSeek ?? true)
                      ? (v) {
                          final target = (v * totalTicks).round();
                          setState(() => _scrubFraction = null);
                          _runCommand(
                            () => widget.emby.sendPlaystateCommand(
                              session.id,
                              'Seek',
                              seekPositionTicks: target,
                            ),
                          );
                        }
                      : null,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatEmbyTicks(shownTicks),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      formatEmbyTicks(totalTicks),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // 核心播放传输控制（上一集 / -15s / 播放暂停 / +15s / 下一集）
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _RemoteCircleButton(
                icon: Icons.skip_previous_rounded,
                tooltip: '上一集',
                onTap: () => _runCommand(
                  () => widget.emby
                      .sendPlaystateCommand(session.id, 'PreviousTrack'),
                ),
              ),
              _RemoteCircleButton(
                icon: Icons.replay_10_rounded,
                tooltip: '快退 15 秒',
                onTap: () => _seekRelativeSeconds(-15),
              ),
              _RemoteCircleButton(
                icon: isPaused
                    ? Icons.play_arrow_rounded
                    : Icons.pause_rounded,
                tooltip: isPaused ? '继续播放' : '暂停',
                primary: true,
                size: 62,
                iconSize: 32,
                onTap: () => _runCommand(
                  () => widget.emby
                      .sendPlaystateCommand(session.id, 'PlayPause'),
                ),
              ),
              _RemoteCircleButton(
                icon: Icons.forward_10_rounded,
                tooltip: '快进 15 秒',
                onTap: () => _seekRelativeSeconds(15),
              ),
              _RemoteCircleButton(
                icon: Icons.skip_next_rounded,
                tooltip: '下一集',
                onTap: () => _runCommand(
                  () => widget.emby
                      .sendPlaystateCommand(session.id, 'NextTrack'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          // 音轨 / 字幕 / 静音 / 停止
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              _RemoteActionPill(
                icon: Icons.audiotrack_rounded,
                label: '音轨',
                onTap: () => _pickAudioStream(session),
              ),
              _RemoteActionPill(
                icon: Icons.subtitles_rounded,
                label: '字幕',
                onTap: () => _pickSubtitleStream(session),
              ),
              _RemoteActionPill(
                icon: isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                label: isMuted ? '取消静音' : '静音',
                active: isMuted,
                onTap: () => _runCommand(
                  () => widget.emby
                      .sendGeneralCommand(session.id, 'ToggleMute'),
                ),
              ),
              _RemoteActionPill(
                icon: Icons.stop_rounded,
                label: '停止',
                destructive: true,
                onTap: () => _runCommand(
                  () => widget.emby.sendPlaystateCommand(session.id, 'Stop'),
                  toast: '已停止电视端播放',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SessionDeviceTile extends StatelessWidget {
  const _SessionDeviceTile({
    required this.session,
    required this.busy,
    required this.hasItemToCast,
    required this.onCast,
    required this.onOpenRemote,
  });

  final EmbySession session;
  final bool busy;
  final bool hasItemToCast;
  final VoidCallback onCast;
  final VoidCallback onOpenRemote;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final playing = session.nowPlayingItem?.displayTitle;

    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: AppRadius.mdR,
      child: InkWell(
        onTap: busy ? null : onCast,
        borderRadius: AppRadius.mdR,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: AppRadius.mdR,
            border: Border.all(
              color: session.isLikelyTv
                  ? cs.primary.withValues(alpha: 0.36)
                  : cs.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: session.isLikelyTv
                      ? cs.primary.withValues(alpha: 0.16)
                      : cs.surfaceContainerHighest,
                  borderRadius: AppRadius.smR,
                ),
                child: Icon(
                  session.isLikelyTv
                      ? Icons.tv_rounded
                      : Icons.devices_rounded,
                  color: session.isLikelyTv ? cs.primary : cs.onSurfaceVariant,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      playing != null
                          ? '正在播放：$playing'
                          : (session.client.isNotEmpty
                              ? session.client
                              : '在线待命'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasItemToCast) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '仅打开遥控器',
                  onPressed: busy ? null : onOpenRemote,
                  icon: Icon(
                    Icons.settings_remote_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(width: 4),
              if (busy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  hasItemToCast
                      ? Icons.play_circle_filled_rounded
                      : Icons.chevron_right_rounded,
                  color: cs.primary,
                  size: 24,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RemoteCircleButton extends StatelessWidget {
  const _RemoteCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.primary = false,
    this.size = 46,
    this.iconSize = 24,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool primary;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: primary ? cs.primary : cs.surfaceContainerHigh,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: primary ? cs.onPrimary : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _RemoteActionPill extends StatelessWidget {
  const _RemoteActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = destructive
        ? cs.error
        : (active ? cs.primary : cs.onSurfaceVariant);
    return Material(
      color: active
          ? cs.primary.withValues(alpha: 0.14)
          : cs.surfaceContainerHigh,
      borderRadius: AppRadius.pillR,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.pillR,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: AppRadius.pillR,
            border: Border.all(
              color: destructive
                  ? cs.error.withValues(alpha: 0.35)
                  : (active
                      ? cs.primary.withValues(alpha: 0.45)
                      : cs.outlineVariant.withValues(alpha: 0.4)),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: destructive ? cs.error : cs.onSurface,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StreamPickerSheet extends StatelessWidget {
  const _StreamPickerSheet({
    required this.title,
    required this.streams,
    required this.selectedIndex,
    required this.allowDisable,
  });

  final String title;
  final List<EmbySessionMediaStream> streams;
  final int? selectedIndex;
  final bool allowDisable;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (allowDisable)
              ListTile(
                dense: true,
                leading: Icon(
                  selectedIndex == null || selectedIndex! < 0
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: cs.primary,
                ),
                title: const Text('关闭字幕'),
                onTap: () => Navigator.of(context).pop(-1),
              ),
            for (final s in streams)
              ListTile(
                dense: true,
                leading: Icon(
                  selectedIndex == s.index
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: cs.primary,
                ),
                title: Text(
                  s.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: s.language != null || s.codec != null
                    ? Text(
                        [
                          if (s.language != null) s.language!,
                          if (s.codec != null) s.codec!.toUpperCase(),
                          if (s.isExternal) '外挂',
                        ].join(' · '),
                      )
                    : null,
                onTap: () => Navigator.of(context).pop(s.index),
              ),
          ],
        ),
      ),
    );
  }
}
