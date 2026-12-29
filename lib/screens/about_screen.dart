import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../config/app_features.dart';
import '../core/layout/platform_layout.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_typography.dart';
import '../widgets/settings/settings_list_tile.dart';
import '../widgets/tv/tv_keyboard_handler.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _description = AppFeatures.appDescription;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isTv = context.isTvUi;

    final emblem = Container(
      width: isTv ? 84 : 72,
      height: isTv ? 84 : 72,
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: AppRadius.xlR,
        border: Border.all(color: cs.primary.withValues(alpha: 0.28)),
      ),
      child: Icon(
        Icons.play_arrow_rounded,
        size: isTv ? 48 : 42,
        color: cs.onPrimaryContainer,
      ),
    );

    if (isTv) {
      return TvScreenShell(
        title: '关于',
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                emblem,
                const SizedBox(height: AppSpacing.lg),
                Text(
                  AppConfig.appName,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _description,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  '版本 ${AppConfig.embyClientVersion}',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
            children: [
              const SizedBox(height: AppSpacing.xxxl),
              Center(child: emblem),
              const SizedBox(height: AppSpacing.lg),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
                child: Text(
                  AppConfig.appName,
                  textAlign: TextAlign.center,
                  style: AppTypography.displayLg(cs.onSurface),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
                child: Text(
                  _description,
                  textAlign: TextAlign.center,
                  style: AppTypography.cardMeta(cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: AppSpacing.xxl),
              const SettingsListGroup(
                children: [
                  SettingsListTile(
                    icon: Icons.tag_outlined,
                    title: '版本',
                    subtitle: AppConfig.embyClientVersion,
                    showChevron: false,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
