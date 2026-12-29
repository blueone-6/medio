import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/layout/platform_layout.dart';
import '../core/network/emby_tls_pinning.dart';
import '../core/network/server_endpoint_switcher.dart';
import '../core/player/playback_prewarm.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_text.dart';
import '../core/tv/tv_remote_actions.dart';
import '../providers/emby_provider.dart';
import '../providers/home_recommendation_provider.dart';
import '../providers/settings_provider.dart';
import '../utils/user_facing_error.dart';
import '../widgets/tv/tv_focus_ring.dart';
import '../widgets/tv/tv_home_layout.dart';
import '../widgets/tv/tv_keyboard_handler.dart';
import '../widgets/tv/tv_text_field.dart';

class ServerConfigScreen extends ConsumerStatefulWidget {
  const ServerConfigScreen({super.key});

  @override
  ConsumerState<ServerConfigScreen> createState() => _ServerConfigScreenState();
}

class _ServerConfigScreenState extends ConsumerState<ServerConfigScreen> {
  final _embyUrl = TextEditingController();
  final _embyLanUrl = TextEditingController();
  final _embyUser = TextEditingController();
  final _embyPass = TextEditingController();
  final _embyApiKey = TextEditingController();

  final _urlFocus = FocusNode();
  final _userFocus = FocusNode();
  final _passFocus = FocusNode();
  final _loginFocus = FocusNode();

  bool _busy = false;
  bool _probingRoute = false;
  String? _embyError;
  final _embyErrorKey = GlobalKey();
  bool _apiKeyVisible = false;
  bool _embyApiKeySaved = false;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsServiceProvider);
    _embyUrl.text = _displayServerUrl(s.embyServerUrlWan ?? s.embyServerUrl);
    _embyLanUrl.text = _displayServerUrl(s.embyServerUrlLan);
    _embyUser.text = s.embyUserName ?? '';
    _embyApiKeySaved = (s.embyApiKey ?? '').isNotEmpty;
  }

  /// 已保存 URL 去掉协议前缀，方便 TV 端显示与编辑。
  String _displayServerUrl(String? saved) {
    if (saved == null || saved.isEmpty) return '';
    final uri = Uri.tryParse(saved.trim());
    if (uri == null || uri.host.isEmpty) return saved;
    final port = uri.hasPort ? ':${uri.port}' : '';
    final path = uri.path == '/' ? '' : uri.path;
    return '${uri.host}$port$path';
  }

  @override
  void dispose() {
    _embyUrl.dispose();
    _embyLanUrl.dispose();
    _embyUser.dispose();
    _embyPass.dispose();
    _embyApiKey.dispose();
    _urlFocus.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    _loginFocus.dispose();
    super.dispose();
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  void _showErrorSnackBar(String text, {GlobalKey? anchorKey}) {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: cs.errorContainer,
          duration: const Duration(seconds: 5),
          content: Row(
            children: [
              Icon(
                Icons.error_outline_rounded,
                color: cs.onErrorContainer,
                size: 18,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: cs.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      );
    if (anchorKey != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = anchorKey.currentContext;
        if (ctx != null && mounted) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 220),
            alignment: 0.5,
          );
        }
      });
    }
  }

  void _setEmbyError(String text) {
    if (!mounted) return;
    setState(() => _embyError = text);
    _showErrorSnackBar(text, anchorKey: _embyErrorKey);
  }

  Widget _buildInlineErrorBanner(
    BuildContext context,
    String text, {
    required GlobalKey anchorKey,
    bool isTv = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      key: anchorKey,
      padding: EdgeInsets.symmetric(
        horizontal: isTv ? AppSpacing.lg : AppSpacing.md,
        vertical: isTv ? AppSpacing.md : AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: AppRadius.smR,
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: isTv ? 22 : 18,
            color: cs.onErrorContainer,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: (isTv ? tt.bodyLarge : tt.bodySmall)?.copyWith(
                color: cs.onErrorContainer,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _probeEndpointsNow() async {
    if (_probingRoute) return;
    final s = ref.read(settingsServiceProvider);
    setState(() => _probingRoute = true);
    try {
      final wanEmby = _embyUrl.text.trim();
      final lanEmby = _embyLanUrl.text.trim();
      if (wanEmby.isNotEmpty) await s.setEmbyServerUrlWan(wanEmby);
      await s.setEmbyServerUrlLan(lanEmby.isEmpty ? null : lanEmby);
      final summary = await ServerEndpointSwitcher.probeAndApply(s);
      if (!mounted) return;
      if (summary.emby?.switched ?? false) {
        ref.invalidate(embyServiceProvider);
        ref.invalidate(embyLibrariesProvider);
        ref.invalidate(embyResumeProvider);
        ref.invalidate(embyLatestProvider);
        ref.invalidate(homeRecommendationProvider);
      }
      setState(() {});
      if (summary.emby != null) {
        final ms = summary.emby!.latency?.inMilliseconds;
        _showMessage(
          'Emby → ${summary.emby!.kind.label}${ms != null ? ' (${ms}ms)' : ''}',
        );
      } else {
        _showMessage('请同时填写局域网地址与公网地址后再探测');
      }
    } finally {
      if (mounted) setState(() => _probingRoute = false);
    }
  }

  Future<void> _loginEmby() async {
    if (_busy) return;
    final wanUrl = _embyUrl.text.trim();
    final lanUrl = _embyLanUrl.text.trim();
    final username = _embyUser.text.trim();
    final password = _embyPass.text;
    final apiKey = _embyApiKey.text.trim();
    final s = ref.read(settingsServiceProvider);
    final emby = ref.read(embyServiceProvider);
    setState(() {
      _busy = true;
      _embyError = null;
    });
    try {
      await s.setEmbyServerUrlWan(wanUrl.isEmpty ? null : wanUrl);
      await s.setEmbyServerUrlLan(lanUrl.isEmpty ? null : lanUrl);
      var loginTarget = wanUrl.isNotEmpty ? wanUrl : lanUrl;
      if (lanUrl.isNotEmpty && wanUrl.isNotEmpty) {
        final probed = await ServerEndpointSwitcher.probeAndApply(s);
        if (probed.emby != null && probed.emby!.activeUrl.isNotEmpty) {
          loginTarget = probed.emby!.activeUrl;
        }
      }
      await emby.authenticate(
        serverUrl: loginTarget,
        username: username,
        password: password,
      );
      if (apiKey.isNotEmpty) {
        await s.setEmbyApiKey(apiKey);
        _embyApiKey.clear();
        _embyApiKeySaved = true;
      }
      if (mounted) {
        ref.invalidate(embyServiceProvider);
        ref.invalidate(embyLibrariesProvider);
        ref.invalidate(embyResumeProvider);
        ref.invalidate(embyLatestProvider);
        ref.invalidate(homeRecommendationProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Emby 登录成功')),
        );
        context.go('/home');
      }
    } on EmbyUntrustedCertException catch (e) {
      if (mounted) setState(() => _busy = false);
      final trusted = await _confirmUntrustedCert(e);
      if (trusted && mounted) {
        await s.setEmbyTlsCertSha256(e.fingerprint);
        // Ensure Dio uses a fresh connection pool after pinning the cert.
        ref.invalidate(embyServiceProvider);
        if (mounted) {
          setState(() {});
          await _loginEmby();
        }
      } else if (mounted) {
        _setEmbyError(e.toString());
      }
      return;
    } catch (e) {
      _setEmbyError(userFacingMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmUntrustedCert(EmbyUntrustedCertException err) async {
    if (!mounted) return false;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              err.mismatch
                  ? Icons.gpp_maybe_rounded
                  : Icons.verified_user_outlined,
              color: err.mismatch ? cs.error : cs.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(err.mismatch ? '服务器证书已变更' : '验证服务器证书'),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  err.mismatch
                      ? '该服务器返回的证书与之前信任的指纹不一致。若非你本人更换证书，请取消连接。'
                      : '服务器 ${err.host}:${err.port} 使用自签 HTTPS 证书。请核对以下 SHA-256 指纹无误后再信任：',
                  style: tt.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: AppRadius.smR,
                    border: Border.all(
                      color: (err.mismatch ? cs.error : cs.outlineVariant)
                          .withValues(alpha: 0.6),
                    ),
                  ),
                  child: SelectableText(
                    err.fingerprint,
                    style: tt.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
                ),
                if (err.mismatch && err.pinnedFingerprint != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '此前信任的指纹：',
                    style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    err.pinnedFingerprint!,
                    style: tt.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(err.mismatch ? '重新信任并继续' : '信任并继续'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _clearPinnedCert() async {
    final s = ref.read(settingsServiceProvider);
    await s.setEmbyTlsCertSha256(null);
    ref.invalidate(embyServiceProvider);
    if (!mounted) return;
    setState(() {});
    _showMessage('已移除固定的服务器证书');
  }

  Future<void> _logout() async {
    final s = ref.read(settingsServiceProvider);
    await s.clearEmbySession();
    await s.setEmbyApiKey(null);
    PlaybackPrewarm.clear();
    if (!mounted) return;
    _embyPass.clear();
    _embyApiKey.clear();
    ref.invalidate(embyServiceProvider);
    ref.invalidate(embyLibrariesProvider);
    ref.invalidate(embyResumeProvider);
    ref.invalidate(embyLatestProvider);
    ref.invalidate(homeRecommendationProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清除 Emby 会话')),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (context.isTvUi) {
      return _buildTv(context);
    }
    return _buildMobile(context);
  }

  Widget _buildTv(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return TvRemoteActions(
      onBack: () {
        if (context.canPop()) context.pop();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        body: SafeArea(
          minimum: const EdgeInsets.all(kTvSafeArea),
          child: TvKeyboardHandler(
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '连接 Emby 服务器',
                          style: textTheme.headlineMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '无需输入 http:// 或 https://，直接填写 IP 或域名即可',
                          style: textTheme.bodyLarge?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.7),
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 40),
                        TvTextField(
                          controller: _embyUrl,
                          focusNode: _urlFocus,
                          autofocus: true,
                          traversalOrder: 1,
                          labelText: '服务器地址',
                          hintText: '192.168.1.10',
                          keyboardType: TextInputType.text,
                          onSubmitted: (_) => _userFocus.requestFocus(),
                        ),
                        const SizedBox(height: 20),
                        TvTextField(
                          controller: _embyUser,
                          focusNode: _userFocus,
                          traversalOrder: 2,
                          labelText: '用户名',
                          onSubmitted: (_) => _passFocus.requestFocus(),
                        ),
                        const SizedBox(height: 20),
                        TvTextField(
                          controller: _embyPass,
                          focusNode: _passFocus,
                          traversalOrder: 3,
                          labelText: '密码',
                          obscureText: true,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) {
                            if (!_busy) _loginEmby();
                          },
                        ),
                        if (_embyError != null) ...[
                          const SizedBox(height: 20),
                          _buildInlineErrorBanner(
                            context,
                            _embyError!,
                            anchorKey: _embyErrorKey,
                            isTv: true,
                          ),
                        ],
                        const SizedBox(height: 24),
                        if (_busy)
                          const Center(child: CircularProgressIndicator())
                        else
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(4),
                            child: TvFocusRing(
                              focusNode: _loginFocus,
                              onActivate: _loginEmby,
                              borderRadius: TvHomeLayout.cardRadius,
                              child: Material(
                                color: cs.primary,
                                borderRadius: BorderRadius.circular(
                                  TvHomeLayout.cardRadius,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 18,
                                  ),
                                  child: Text(
                                    '连接并登录',
                                    style: textTheme.titleMedium?.copyWith(
                                      color: cs.onPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobile(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget groupCard(Widget child) => DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
            borderRadius: AppRadius.mdR,
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.6),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: child,
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('服务器配置')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.xxl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('Emby', style: AppTextStyles.sectionTitle(context)),
                    if (ref.watch(settingsServiceProvider).activeEmbyRouteLabel
                        case final routeLabel?) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: AppRadius.pillR,
                        ),
                        child: Text(
                          routeLabel,
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(
                                color: cs.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _probingRoute ? null : _probeEndpointsNow,
                      icon: _probingRoute
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child:
                                  CircularProgressIndicator(strokeWidth: 1.8),
                            )
                          : const Icon(Icons.wifi_find_rounded, size: 17),
                      label: const Text('测试连接'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                groupCard(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _embyUrl,
                        decoration: const InputDecoration(
                          labelText: '公网 / 默认地址',
                          hintText: 'emby.example.com',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextField(
                        controller: _embyLanUrl,
                        decoration: const InputDecoration(
                          labelText: '局域网地址（可选）',
                          hintText: '192.168.1.10:8096',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextField(
                        controller: _embyUser,
                        decoration: const InputDecoration(labelText: '用户名'),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextField(
                        controller: _embyPass,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: '密码'),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextField(
                        controller: _embyApiKey,
                        obscureText: !_apiKeyVisible,
                        decoration: InputDecoration(
                          labelText: 'API Key（可选）',
                          helperText: _embyApiKeySaved ? '已配置，留空保持不变' : null,
                          suffixIcon: IconButton(
                            tooltip:
                                _apiKeyVisible ? '隐藏 API Key' : '显示 API Key',
                            icon: Icon(
                              _apiKeyVisible
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                            onPressed: () => setState(
                              () => _apiKeyVisible = !_apiKeyVisible,
                            ),
                          ),
                        ),
                      ),
                      if (_embyError != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        _buildInlineErrorBanner(
                          context,
                          _embyError!,
                          anchorKey: _embyErrorKey,
                        ),
                      ],
                      const SizedBox(height: AppSpacing.lg),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: _busy ? null : _loginEmby,
                              child: _busy
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('登录并保存'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          TextButton(
                            onPressed: _logout,
                            child: const Text('退出 Emby 登录'),
                          ),
                        ],
                      ),
                      if ((ref.watch(settingsServiceProvider).embyTlsCertSha256 ??
                              '')
                          .isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.md),
                        Divider(
                          height: 1,
                          color: cs.outlineVariant.withValues(alpha: 0.35),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            Icon(
                              Icons.verified_user_outlined,
                              size: 16,
                              color: cs.primary,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Expanded(
                              child: Text(
                                '已信任自签证书 · ${_shortFingerprint(ref.watch(settingsServiceProvider).embyTlsCertSha256!)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            ),
                            TextButton(
                              onPressed: _clearPinnedCert,
                              child: const Text('移除'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _shortFingerprint(String raw) {
    final t = raw.trim();
    if (t.length <= 23) return t;
    return '${t.substring(0, 23)}…';
  }
}
