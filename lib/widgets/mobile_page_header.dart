import 'package:flutter/material.dart';

import '../core/layout/platform_layout.dart';
import '../core/theme/app_spacing.dart';
import 'home/home_typography.dart';

/// 手机主 Tab 的统一页头：页面标题 + 全局动作（通知）。
///
/// 替代原来的 AppBar，让首页 / 影视 / 发现从同一基线开始，通知入口不再
/// 随 Tab 出现或消失。桌面与 TV 不使用该组件。
class MobilePageHeader extends StatelessWidget {
  const MobilePageHeader({
    super.key,
    required this.title,
    this.actions = const <Widget>[],
  });

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      // 右侧留 8dp，让 48dp 图标按钮自带的内边距贴齐 16dp 视觉边。
      padding: const EdgeInsets.fromLTRB(
        kMobileHorizontalPadding,
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HomeTypography.headlineLg(cs.onSurface).copyWith(
                  fontSize: 26,
                  height: 32 / 26,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
