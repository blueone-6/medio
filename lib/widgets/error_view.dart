import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/logging/app_log.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../utils/user_facing_error.dart';

class ErrorView extends StatefulWidget {
  const ErrorView({
    super.key,
    this.error,
    this.message,
    this.title,
    this.hint,
    this.onRetry,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.compact = false,
    this.aligned = true,
    this.section,
  }) : assert(error != null || message != null);

  /// Builds copy from [homeSectionErrorInfo] when [section] is set.
  factory ErrorView.forHomeSection({
    Key? key,
    required Object error,
    required HomeLoadSection section,
    VoidCallback? onRetry,
    VoidCallback? onOpenSettings,
    bool compact = false,
    bool aligned = false,
  }) {
    final info = homeSectionErrorInfo(error, section);
    // 始终提供「去设置」入口：不仅限于未配置/未授权错误。
    // 媒体库因网络或服务器问题无法访问时，用户同样需要能进入设置
    // 检查/修改服务器地址与密钥，否则会被困在错误界面无法自救。
    return ErrorView(
      key: key,
      error: error,
      title: info.title,
      message: info.message,
      hint: info.hint,
      onRetry: onRetry,
      secondaryActionLabel: onOpenSettings != null ? '去设置' : null,
      onSecondaryAction: onOpenSettings,
      compact: compact,
      aligned: aligned,
      section: section,
    );
  }

  final Object? error;
  final String? message;
  final String? title;
  final String? hint;
  final VoidCallback? onRetry;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final bool compact;
  final bool aligned;
  final HomeLoadSection? section;

  @override
  State<ErrorView> createState() => _ErrorViewState();
}

class _ErrorViewState extends State<ErrorView> {
  bool _showTechnical = false;
  bool _retryPending = false;

  UserFacingErrorInfo? get _info {
    final error = widget.error;
    if (error == null) return null;
    if (widget.section != null) {
      return homeSectionErrorInfo(error, widget.section!);
    }
    return userFacingErrorInfo(error);
  }

  String get _userMessage {
    if (widget.message != null && widget.message!.trim().isNotEmpty) {
      return widget.message!.trim();
    }
    return _info!.message;
  }

  String? get _resolvedHint {
    if (widget.hint != null && widget.hint!.trim().isNotEmpty) {
      return widget.hint!.trim();
    }
    return _info?.hint;
  }

  String? get _technicalDetail {
    final error = widget.error;
    if (error == null) return null;
    final raw = AppLog.redactText(error.toString().trim());
    if (raw.isEmpty || raw == _userMessage) return null;
    return raw;
  }

  Future<void> _handleRetry() async {
    if (_retryPending || widget.onRetry == null) return;
    setState(() => _retryPending = true);
    widget.onRetry!();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (mounted) setState(() => _retryPending = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final danger = context.appColors.danger;
    final iconSize = widget.compact ? 28.0 : 38.0;
    final technical = _technicalDetail;
    final hint = _resolvedHint;
    final titleStyle = widget.compact
        ? Theme.of(context).textTheme.titleSmall
        : Theme.of(context).textTheme.titleMedium;

    final textAlign = widget.aligned ? TextAlign.center : TextAlign.start;
    final crossAlign =
        widget.aligned ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final wrapAlign =
        widget.aligned ? WrapAlignment.center : WrapAlignment.start;

    final isTv = context.isTvUi;
    Widget displayText(String text, {TextStyle? style}) => isTv
        ? Text(text, textAlign: textAlign, style: style)
        : SelectableText(text, textAlign: textAlign, style: style);

    final body = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.compact ? 420 : 440),
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: widget.compact ? AppSpacing.md : AppSpacing.xl,
          horizontal: widget.aligned
              ? (widget.compact ? AppSpacing.md : AppSpacing.xl)
              : 0,
        ),
        child: Semantics(
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: crossAlign,
            children: [
              if (widget.compact)
                Icon(Icons.error_outline_rounded, size: iconSize, color: danger)
              else
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: danger.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.error_outline_rounded,
                    size: iconSize,
                    color: danger,
                  ),
                ),
              SizedBox(height: widget.compact ? AppSpacing.sm : AppSpacing.lg),
              if (widget.title != null) ...[
                displayText(
                  widget.title!,
                  style: titleStyle?.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: widget.compact ? AppSpacing.xs : AppSpacing.sm),
              ],
              displayText(
                _userMessage,
                style: widget.compact
                    ? Theme.of(context).textTheme.bodyMedium
                    : Theme.of(context).textTheme.bodyLarge,
              ),
              if (hint != null) ...[
                SizedBox(height: widget.compact ? AppSpacing.xs : AppSpacing.sm),
                displayText(
                  hint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.45,
                      ),
                ),
              ],
              if (technical != null) ...[
                SizedBox(height: widget.compact ? AppSpacing.xs : AppSpacing.sm),
                TextButton(
                  onPressed: () =>
                      setState(() => _showTechnical = !_showTechnical),
                  child: Text(_showTechnical ? '隐藏详情' : '查看详情'),
                ),
                if (_showTechnical) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: AppRadius.smR,
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                    child: displayText(
                      technical,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFamily: 'monospace',
                          ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: technical));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制错误详情')),
                      );
                    },
                    child: const Text('复制详情'),
                  ),
                ],
              ],
              if (widget.onRetry != null ||
                  (widget.secondaryActionLabel != null &&
                      widget.onSecondaryAction != null)) ...[
                SizedBox(height: widget.compact ? AppSpacing.sm : AppSpacing.lg),
                Wrap(
                  alignment: wrapAlign,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    if (widget.onRetry != null)
                      widget.compact
                          ? TextButton.icon(
                              onPressed: _retryPending ? null : _handleRetry,
                              icon: _retryPending
                                  ? SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: cs.primary,
                                      ),
                                    )
                                  : const Icon(Icons.refresh_rounded, size: 18),
                              label: Text(_retryPending ? '重试中…' : '重试'),
                            )
                          : FilledButton.icon(
                              onPressed: _retryPending ? null : _handleRetry,
                              icon: _retryPending
                                  ? SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: cs.onPrimary,
                                      ),
                                    )
                                  : const Icon(Icons.refresh_rounded),
                              label: Text(_retryPending ? '重试中…' : '重试'),
                            ),
                    if (widget.secondaryActionLabel != null &&
                        widget.onSecondaryAction != null)
                      TextButton(
                        onPressed: widget.onSecondaryAction,
                        child: Text(widget.secondaryActionLabel!),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (widget.aligned) {
      return Center(child: body);
    }
    return Align(alignment: Alignment.centerLeft, child: body);
  }
}
