import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 遥控器 / D-Pad 媒体键意图。方向键交给 Flutter 默认的
/// [DirectionalFocusIntent] 焦点遍历；此处只补媒体专用键。
class TvBackIntent extends Intent {
  const TvBackIntent();
}

class TvPlayPauseIntent extends Intent {
  const TvPlayPauseIntent();
}

class TvPlayIntent extends Intent {
  const TvPlayIntent();
}

class TvPauseIntent extends Intent {
  const TvPauseIntent();
}

class TvFastForwardIntent extends Intent {
  const TvFastForwardIntent();
}

class TvRewindIntent extends Intent {
  const TvRewindIntent();
}

/// OK / Select keys on Android TV remotes.
abstract final class TvRemoteSelectKeys {
  static bool isSelect(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButton1 ||
      key == LogicalKeyboardKey.gameButtonA ||
      key == LogicalKeyboardKey.space;
}

/// 方向键集合，供 [TvKeyboardHandler] 长按重复滚动使用。
abstract final class TvRemoteArrowKeys {
  static bool isArrow(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;
}

/// TV 遥控键到意图的标准映射，供 [Shortcuts] 使用。
///
/// 注意：方向键（上下左右）与 OK（select/enter）由 Flutter 焦点系统默认处理，
/// 因此 TV 上只需保证可聚焦控件（已由 [TvFocusRing] 等提供）。
const Map<ShortcutActivator, Intent> tvRemoteShortcuts = {
  SingleActivator(LogicalKeyboardKey.goBack): TvBackIntent(),
  SingleActivator(LogicalKeyboardKey.escape): TvBackIntent(),
  SingleActivator(LogicalKeyboardKey.mediaPlayPause): TvPlayPauseIntent(),
  SingleActivator(LogicalKeyboardKey.mediaPlay): TvPlayIntent(),
  SingleActivator(LogicalKeyboardKey.mediaPause): TvPauseIntent(),
  SingleActivator(LogicalKeyboardKey.mediaFastForward): TvFastForwardIntent(),
  SingleActivator(LogicalKeyboardKey.mediaRewind): TvRewindIntent(),
};

/// 便捷包裹：为子树注册遥控媒体键意图与处理回调。
///
/// 仅对非空回调注册对应的 Shortcut / Action，避免吞掉未处理的按键。
class TvRemoteActions extends StatelessWidget {
  const TvRemoteActions({
    super.key,
    required this.child,
    this.onBack,
    this.onPlayPause,
    this.onPlay,
    this.onPause,
    this.onFastForward,
    this.onRewind,
  });

  final Widget child;
  final VoidCallback? onBack;
  final VoidCallback? onPlayPause;
  final VoidCallback? onPlay;
  final VoidCallback? onPause;
  final VoidCallback? onFastForward;
  final VoidCallback? onRewind;

  static bool _isEditingText() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context) {
    final shortcuts = <ShortcutActivator, Intent>{
      if (onBack != null) ...const {
        SingleActivator(LogicalKeyboardKey.goBack): TvBackIntent(),
        SingleActivator(LogicalKeyboardKey.escape): TvBackIntent(),
      },
      if (onPlayPause != null)
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
            const TvPlayPauseIntent(),
      if (onPlay != null || onPlayPause != null)
        const SingleActivator(LogicalKeyboardKey.mediaPlay):
            const TvPlayIntent(),
      if (onPause != null || onPlayPause != null)
        const SingleActivator(LogicalKeyboardKey.mediaPause):
            const TvPauseIntent(),
      if (onFastForward != null)
        const SingleActivator(LogicalKeyboardKey.mediaFastForward):
            const TvFastForwardIntent(),
      if (onRewind != null)
        const SingleActivator(LogicalKeyboardKey.mediaRewind):
            const TvRewindIntent(),
    };
    if (shortcuts.isEmpty) return child;

    final actions = <Type, Action<Intent>>{
      if (onBack != null)
        TvBackIntent: CallbackAction<TvBackIntent>(
          onInvoke: (_) {
            if (_isEditingText()) {
              FocusManager.instance.primaryFocus?.unfocus();
              return null;
            }
            onBack!.call();
            return null;
          },
        ),
      if (onPlayPause != null)
        TvPlayPauseIntent: CallbackAction<TvPlayPauseIntent>(
          onInvoke: (_) {
            onPlayPause!.call();
            return null;
          },
        ),
      if (onPlay != null || onPlayPause != null)
        TvPlayIntent: CallbackAction<TvPlayIntent>(
          onInvoke: (_) {
            (onPlay ?? onPlayPause)!.call();
            return null;
          },
        ),
      if (onPause != null || onPlayPause != null)
        TvPauseIntent: CallbackAction<TvPauseIntent>(
          onInvoke: (_) {
            (onPause ?? onPlayPause)!.call();
            return null;
          },
        ),
      if (onFastForward != null)
        TvFastForwardIntent: CallbackAction<TvFastForwardIntent>(
          onInvoke: (_) {
            onFastForward!.call();
            return null;
          },
        ),
      if (onRewind != null)
        TvRewindIntent: CallbackAction<TvRewindIntent>(
          onInvoke: (_) {
            onRewind!.call();
            return null;
          },
        ),
    };

    return Shortcuts(
      shortcuts: shortcuts,
      child: Actions(
        actions: actions,
        child: child,
      ),
    );
  }
}
