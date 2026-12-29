import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/layout/platform_layout.dart';
import '../core/logging/app_log.dart';
import '../core/logging/crash_reporter.dart';
import '../core/logging/log_session.dart';
import '../core/logging/perf.dart';
import '../core/logging/perf_report.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_text.dart';
import '../integrations/mp_facade.dart';
import '../utils/user_facing_error.dart';
import '../widgets/tv/tv_keyboard_handler.dart';

/// Diagnostics screen — flat Operate-mode session info, log export, latency
/// percentiles, bootstrap timelines, HTTP timings, and crash logs.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  int _refreshTick = 0;
  Future<List<CrashRecord>>? _crashesFuture;

  @override
  void initState() {
    super.initState();
    _crashesFuture = CrashReporter.instance.recent(limit: 5);
  }

  void _bumpRefresh() {
    setState(() {
      _refreshTick++;
      _crashesFuture = CrashReporter.instance.recent(limit: 5);
    });
  }

  Future<int?> _pickLogShareRange() {
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('选择分享范围'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('最近 1 天'),
              subtitle: const Text('推荐，体积小'),
              onTap: () => Navigator.pop(ctx, 1),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('全部日志'),
              subtitle: const Text('最多 7 天'),
              onTap: () => Navigator.pop(ctx, 0),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  Future<void> _shareLogs() async {
    if (kIsWeb) return;
    final maxDays = await _pickLogShareRange();
    if (!mounted || maxDays == null) return;

    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      final report = PerfReport.build();
      final file = await AppLog.instance.buildShareBundle(
        perfReport: report,
        maxDays: maxDays == 1 ? 1 : null,
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/plain')],
          subject: 'Media Client diagnostics',
          text: 'Media Client 诊断日志导出',
          sharePositionOrigin: origin,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已打开分享面板')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('分享失败：${userFacingMessage(e)}')),
      );
    }
  }

  Future<void> _shareCrashes() async {
    if (kIsWeb) return;
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      final file = await CrashReporter.instance.buildShareFile();
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/plain')],
          subject: 'Media Client crash logs',
          text: 'Media Client 崩溃日志导出',
          sharePositionOrigin: origin,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已打开崩溃日志分享面板')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('分享失败：${userFacingMessage(e)}')),
      );
    }
  }

  Future<void> _copyReport() async {
    final report = PerfReport.build();
    await Clipboard.setData(ClipboardData(text: report));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('诊断报告已复制到剪贴板')),
    );
  }

  Future<void> _clearLogs() async {
    if (kIsWeb) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除全部日志'),
        content: const Text(
          '将删除本地全部日志文件，且不可撤销。\n\n建议：清除日志 → 复现问题 → 分享日志。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await AppLog.instance.clearAll();
      if (!mounted) return;
      _bumpRefresh();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('日志已清除')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('清除失败：${userFacingMessage(e)}')),
      );
    }
  }

  Future<void> _openLogDirectory() async {
    final path = AppLog.instance.logDirectoryPath;
    if (path == null || kIsWeb) return;
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [path]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [path]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [path]);
      } else {
        await Clipboard.setData(ClipboardData(text: path));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('日志路径已复制到剪贴板')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('打开失败：${userFacingMessage(e)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    assert(_refreshTick >= 0);

    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;
    final session = LogSession.instance;
    final logPath = AppLog.instance.logDirectoryPath;
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final canOpenLogDir = !kIsWeb &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final boots = PerfTracer.recentMatching('player.bootstrap');
    final startupStats = PerfTracer.statsFor('app_startup');
    final firstFrameStats = PerfTracer.statsFor('player_first_frame');
    final apiCalls = PerfTracer.recent()
        .where((r) => r.name.startsWith('http.'))
        .take(20)
        .toList();

    final hPad = isTv ? AppSpacing.tvSafe : AppSpacing.lg;

    final list = ListView(
      padding: EdgeInsets.fromLTRB(hPad, AppSpacing.md, hPad, AppSpacing.xxl),
      children: [
        if (isTv) ...[
          TvFocusListTile(
            autofocus: true,
            icon: Icons.refresh_rounded,
            title: '刷新数据',
            onActivate: _bumpRefresh,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        const _DiagSectionHeader(title: '会话信息'),
        const SizedBox(height: AppSpacing.sm),
        _DiagGroup(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _kv(context, 'Session', session.sessionId),
              _kv(context, 'App 版本', session.appVersion),
              _kv(
                context,
                '平台',
                '${session.platform}${kIsWeb ? '' : ' (${Platform.operatingSystemVersion})'}',
              ),
              _kv(context, '启动时间', session.startedAt.toIso8601String()),
              _kv(context, '日志路径', logPath ?? '(未初始化)', showDivider: false),
              if (isMobile)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Text(
                    '日志位于应用私有目录，请使用下方「分享日志」导出。',
                    style: AppTextStyles.cardMeta(context),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            _DiagActionButton(
              icon: Icons.copy_all_outlined,
              label: '复制诊断报告',
              primary: true,
              onTap: _copyReport,
            ),
            if (!kIsWeb)
              _DiagActionButton(
                icon: Icons.share_outlined,
                label: '分享日志',
                onTap: _shareLogs,
              ),
            if (!kIsWeb)
              _DiagActionButton(
                icon: Icons.cleaning_services_outlined,
                label: '清除日志',
                onTap: _clearLogs,
              ),
            if (canOpenLogDir && logPath != null)
              _DiagActionButton(
                icon: Icons.folder_open_outlined,
                label: '打开目录',
                onTap: _openLogDirectory,
              ),
            _DiagActionButton(
              icon: Icons.delete_sweep_outlined,
              label: '清空缓冲',
              onTap: () {
                PerfTracer.clear();
                _bumpRefresh();
              },
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        _DiagSectionHeader(
          title: '启动 / 首帧耗时统计',
          meta: '最近 ${startupStats.count.clamp(0, 10)} 次启动 · '
              '${firstFrameStats.count.clamp(0, 10)} 次首帧',
        ),
        const SizedBox(height: AppSpacing.sm),
        _StartupStatsGroup(
          startup: startupStats,
          firstFrame: firstFrameStats,
        ),
        const SizedBox(height: AppSpacing.xl),
        _DiagSectionHeader(
          title: '最近播放启动',
          meta: '${boots.length} 条',
        ),
        const SizedBox(height: AppSpacing.sm),
        if (boots.isEmpty)
          const _DiagEmptyGroup(text: '尚无播放记录，启动一次播放后回到此页查看')
        else
          _DiagGroup(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < boots.take(5).length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: AppSpacing.lg,
                      endIndent: AppSpacing.lg,
                      color: cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                  _buildBootstrapRow(context, boots[i]),
                ],
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.xl),
        _DiagSectionHeader(
          title: '最近 HTTP 调用',
          meta: '${MpFacade.instance.appSubtitle} · ${apiCalls.length} 条',
        ),
        const SizedBox(height: AppSpacing.sm),
        if (apiCalls.isEmpty)
          const _DiagEmptyGroup(text: '尚无 HTTP 记录')
        else
          _DiagGroup(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < apiCalls.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: AppSpacing.lg,
                      endIndent: AppSpacing.lg,
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                    ),
                  _buildApiRow(context, apiCalls[i]),
                ],
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.xl),
        const _DiagSectionHeader(
          title: '最近崩溃',
          meta: '最多 5 条',
        ),
        const SizedBox(height: AppSpacing.sm),
        FutureBuilder<List<CrashRecord>>(
          future: _crashesFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.all(AppSpacing.lg),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            final crashes = snapshot.data ?? [];
            if (crashes.isEmpty) {
              return const _DiagEmptyGroup(text: '尚无崩溃记录');
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _DiagActionButton(
                    icon: Icons.share_outlined,
                    label: '分享崩溃日志',
                    onTap: _shareCrashes,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                _DiagGroup(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < crashes.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            color: cs.outlineVariant.withValues(alpha: 0.4),
                          ),
                        _buildCrashTile(context, crashes[i]),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );

    final body = isTv
        ? list
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: list,
            ),
          );

    if (isTv) {
      return TvScreenShell(title: '诊断', body: body);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('诊断'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _bumpRefresh,
          ),
        ],
      ),
      body: body,
    );
  }

  Widget _kv(
    BuildContext context,
    String k,
    String v, {
    bool showDivider = true,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: 10,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 88,
                child: Text(
                  k,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: SelectableText(
                  v,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: cs.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            indent: AppSpacing.lg,
            endIndent: AppSpacing.lg,
            color: cs.outlineVariant.withValues(alpha: 0.35),
          ),
      ],
    );
  }

  Widget _buildCrashTile(BuildContext context, CrashRecord r) {
    final cs = Theme.of(context).colorScheme;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: 4,
        ),
        title: Text(
          r.preview,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${r.timestamp.toLocal().toIso8601String()} · ${r.source} · sess=${r.sessionId}',
          style: AppTextStyles.cardMeta(context).copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _crashMeta(context, '平台', r.platform),
                _crashMeta(context, '版本', r.appVersion),
                _crashMeta(context, '设备', r.device),
                _crashMeta(context, 'Session', r.sessionId),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '堆栈',
                  style: AppTextStyles.cardMeta(context),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  r.stackTrace.isEmpty ? '(无堆栈)' : r.stackTrace,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _crashMeta(BuildContext context, String label, String value) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: cs.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBootstrapRow(BuildContext context, PerfRecord r) {
    final cs = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    final color = r.success ? appColors.success : appColors.danger;
    final firstFrameVia = r.context['first_frame_via']?.toString() ?? '?';
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${r.durationMs} ms',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
              const Spacer(),
              Text(
                'trace=${r.traceId}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${r.startedAt.toIso8601String()}  ·  via=$firstFrameVia',
            style: AppTextStyles.cardMeta(context).copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (r.errorMessage != null) ...[
            const SizedBox(height: 6),
            Text(
              r.errorMessage!,
              style: TextStyle(color: appColors.danger, fontSize: 12),
            ),
          ],
          if (r.stages.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            _StageBars(stages: r.stages, total: r.durationMs),
          ],
        ],
      ),
    );
  }

  Widget _buildApiRow(BuildContext context, PerfRecord r) {
    final cs = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    final host = r.context['host'] ?? '?';
    final path = r.context['path'] ?? '?';
    final status =
        r.context['status']?.toString() ?? (r.success ? 'ok' : 'err');
    final method = r.name.split('.').last.toUpperCase();
    final slow = r.durationMs > 1000;
    final msColor = !r.success
        ? appColors.danger
        : (slow ? appColors.warning : cs.onSurface);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: 10,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 62,
            child: Text(
              '${r.durationMs} ms',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: msColor,
                fontWeight: slow || !r.success ? FontWeight.w700 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$method $path',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$host · $status',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.cardMeta(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StartupStatsGroup extends StatelessWidget {
  const _StartupStatsGroup({
    required this.startup,
    required this.firstFrame,
  });

  final PerfLatencyStats startup;
  final PerfLatencyStats firstFrame;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _DiagGroup(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _metricRow(context, 'app_startup', startup),
          const SizedBox(height: AppSpacing.md),
          Divider(
            height: 1,
            color: cs.outlineVariant.withValues(alpha: 0.35),
          ),
          const SizedBox(height: AppSpacing.md),
          _metricRow(context, 'player_first_frame', firstFrame),
          const SizedBox(height: AppSpacing.md),
          Text(
            'P50/P90 基于最近 10 次成功记录，重启后从日志恢复。',
            style: AppTextStyles.cardMeta(context),
          ),
        ],
      ),
    );
  }

  Widget _metricRow(BuildContext context, String label, PerfLatencyStats stats) {
    final cs = Theme.of(context).colorScheme;
    final sample = stats.count;
    final value = sample == 0
        ? '尚无数据'
        : 'P50 ${stats.p50Ms} ms · P90 ${stats.p90Ms} ms · n=$sample';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 148,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              fontWeight: sample == 0 ? FontWeight.w400 : FontWeight.w600,
              color: sample == 0 ? cs.onSurfaceVariant : cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _DiagSectionHeader extends StatelessWidget {
  const _DiagSectionHeader({required this.title, this.meta});
  final String title;
  final String? meta;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(title, style: AppTextStyles.sectionTitle(context)),
        if (meta != null && meta!.isNotEmpty)
          Text(
            meta!,
            style: AppTextStyles.cardMeta(context).copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}

class _DiagGroup extends StatelessWidget {
  const _DiagGroup({
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
        borderRadius: AppRadius.mdR,
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.6),
        ),
      ),
      child: Padding(
        padding: padding,
        child: child,
      ),
    );
  }
}

class _DiagEmptyGroup extends StatelessWidget {
  const _DiagEmptyGroup({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return _DiagGroup(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: 14,
      ),
      child: Text(text, style: AppTextStyles.cardMeta(context)),
    );
  }
}

class _DiagActionButton extends StatelessWidget {
  const _DiagActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (primary) {
      return FilledButton.tonalIcon(
        onPressed: onTap,
        icon: Icon(icon, size: 17),
        label: Text(label),
      );
    }
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor:
            isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
        side: BorderSide(
          color: cs.outlineVariant.withValues(alpha: isDark ? 0.45 : 0.65),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 10,
        ),
      ),
      icon: Icon(icon, size: 17),
      label: Text(label),
    );
  }
}

/// Theme-harmonized restrained horizontal stage bar breakdown (no rainbow toy bars).
class _StageBars extends StatelessWidget {
  const _StageBars({required this.stages, required this.total});
  final List<PerfStage> stages;
  final int total;

  @override
  Widget build(BuildContext context) {
    if (total <= 0 || stages.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    final palette = <Color>[
      cs.primary,
      appColors.info,
      appColors.success,
      cs.secondary,
      cs.tertiary,
      cs.onSurfaceVariant.withValues(alpha: 0.65),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: AppRadius.xsR,
          child: Row(
            children: List.generate(stages.length, (i) {
              final s = stages[i];
              final flex = s.elapsedMs <= 0 ? 1 : s.elapsedMs;
              return Expanded(
                flex: flex,
                child: Tooltip(
                  message: '${s.name}: ${s.elapsedMs}ms',
                  child: Container(
                    height: 8,
                    color: palette[i % palette.length],
                  ),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: List.generate(stages.length, (i) {
            final s = stages[i];
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: palette[i % palette.length],
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '${s.name}: ${s.elapsedMs}ms',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }
}
