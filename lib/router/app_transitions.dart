import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_motion.dart';

/// 路由转场工厂（go_router `pageBuilder` 使用）。
abstract final class AppTransitions {
  static final _decelerateCurve = CurveTween(curve: AppMotion.decelerate);
  static final _standardCurve = CurveTween(curve: AppMotion.standard);
  static final _enterSlideTween = Tween<Offset>(
    begin: const Offset(0.06, 0),
    end: Offset.zero,
  ).chain(_standardCurve);
  static final _exitSlideTween = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.04, 0),
  ).chain(_standardCurve);
  static final _fadeScaleTween = Tween<double>(
    begin: 1.02,
    end: 1.0,
  ).chain(_decelerateCurve);
  static final _cinemaZoomInTween = Tween<double>(
    begin: 0.965,
    end: 1.0,
  ).chain(_decelerateCurve);

  /// Fade-through：用于顶层/同级切换（淡出旧、淡入新）。
  static Page<T> fadeThrough<T>(GoRouterState state, Widget child) {
    return CustomTransitionPage<T>(
      key: state.pageKey,
      transitionDuration: AppMotion.page,
      reverseTransitionDuration: AppMotion.base,
      transitionsBuilder: (context, animation, secondary, child) {
        if (!AppMotion.animationsEnabled(context)) return child;
        return FadeTransition(
          opacity: animation.drive(_decelerateCurve),
          child: child,
        );
      },
      child: child,
    );
  }

  /// Shared-axis（水平）：用于前进进入下一层（详情/播放等）。
  /// 新页从右侧轻微滑入 + 淡入，旧页向左轻微位移 + 淡出。
  static Page<T> sharedAxis<T>(GoRouterState state, Widget child) {
    return CustomTransitionPage<T>(
      key: state.pageKey,
      transitionDuration: AppMotion.page,
      reverseTransitionDuration: AppMotion.base,
      transitionsBuilder: (context, animation, secondary, child) {
        if (!AppMotion.animationsEnabled(context)) return child;
        return SlideTransition(
          position: animation.drive(_enterSlideTween),
          child: FadeTransition(
            opacity: animation.drive(_standardCurve),
            child: SlideTransition(
              position: secondary.drive(_exitSlideTween),
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }

  /// Fade-up：用于全屏沉浸页（播放器）——黑场淡入，避免生硬跳切。
  static Page<T> fadeScale<T>(GoRouterState state, Widget child) {
    return CustomTransitionPage<T>(
      key: state.pageKey,
      transitionDuration: AppMotion.base,
      reverseTransitionDuration: AppMotion.base,
      transitionsBuilder: (context, animation, secondary, child) {
        if (!AppMotion.animationsEnabled(context)) return child;
        return FadeTransition(
          opacity: animation.drive(_decelerateCurve),
          child: ScaleTransition(
            scale: animation.drive(_fadeScaleTween),
            child: child,
          ),
        );
      },
      child: child,
    );
  }

  /// 影院详情柔和缩放淡入：用于卡片→影片详情页（0.965 → 1.0 + 柔和淡入）。
  /// 遵循系统「减少动态效果」，TV 端关闭缩放以免二级动画挤压底层首页。
  static Page<T> cinemaDetailZoom<T>(
    GoRouterState state,
    Widget child, {
    bool disableScale = false,
  }) {
    return CustomTransitionPage<T>(
      key: state.pageKey,
      transitionDuration: AppMotion.page,
      reverseTransitionDuration: AppMotion.base,
      transitionsBuilder: (context, animation, secondary, child) {
        if (!AppMotion.animationsEnabled(context)) return child;
        final fade = FadeTransition(
          opacity: animation.drive(_decelerateCurve),
          child: child,
        );
        if (disableScale) return fade;
        return ScaleTransition(
          scale: animation.drive(_cinemaZoomInTween),
          child: fade,
        );
      },
      child: child,
    );
  }
}
