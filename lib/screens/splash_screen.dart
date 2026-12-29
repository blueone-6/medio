import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../core/network/server_endpoint_switcher.dart';
import '../core/theme/app_radius.dart';
import '../core/theme/app_typography.dart';
import '../providers/emby_provider.dart';
import '../providers/settings_provider.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    final settings = ref.read(settingsServiceProvider);
    final token = settings.embyAccessToken;
    // 若配置了局域网/公网双地址，在启动阶段并发探测并自动选路（未配置时 0ms 直接跳过）。
    await Future.wait([
      Future<void>.delayed(const Duration(milliseconds: 400)),
      if (token != null &&
          token.isNotEmpty &&
          settings.hasDualEmbyEndpoints)
        ServerEndpointSwitcher.probeAndApply(settings)
            .timeout(
              const Duration(milliseconds: 2200),
              onTimeout: () => const ServerSwitchSummary(),
            )
            .catchError((_) => const ServerSwitchSummary()),
    ]);
    if (!mounted) return;
    if (token != null && token.isNotEmpty) {
      ref.read(embyLibrariesProvider.future).ignore();
      ref.read(embyResumeProvider.future).ignore();
      context.go('/home');
    } else {
      context.go('/settings/servers');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.25),
            radius: 1.15,
            colors: [
              cs.primary.withValues(alpha: isDark ? 0.12 : 0.09),
              cs.surface,
              cs.surface,
            ],
            stops: const [0.0, 0.52, 1.0],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: AppRadius.xlR,
                    border: Border.all(
                      color: cs.primary.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Icon(
                    Icons.play_arrow_rounded,
                    size: 44,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  AppConfig.appName,
                  style: AppTypography.displayLg(cs.onSurface),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: 120,
                  child: ClipRRect(
                    borderRadius: AppRadius.pillR,
                    child: LinearProgressIndicator(
                      minHeight: 2.5,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: cs.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
