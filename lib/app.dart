import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'config/app_config.dart';
import 'core/network/server_endpoint_switcher.dart';
import 'core/theme/app_theme.dart';
import 'integrations/mp_facade.dart';
import 'providers/emby_provider.dart';
import 'providers/home_recommendation_provider.dart';
import 'providers/settings_provider.dart';
import 'router/app_router.dart';
import 'widgets/ambient_background.dart';

class MediaClientApp extends ConsumerStatefulWidget {
  const MediaClientApp({super.key});

  @override
  ConsumerState<MediaClientApp> createState() => _MediaClientAppState();
}

class _MediaClientAppState extends ConsumerState<MediaClientApp>
    with WidgetsBindingObserver {
  DateTime? _lastAutoProbeAt;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        MpFacade.instance.onAppForegrounded(ref);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _maybeAutoSwitchNetwork();
      MpFacade.instance.onAppForegrounded(ref);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      MpFacade.instance.onAppBackgrounded(ref);
    }
  }

  Future<void> _maybeAutoSwitchNetwork() async {
    if (_probing) return;
    final now = DateTime.now();
    if (_lastAutoProbeAt != null &&
        now.difference(_lastAutoProbeAt!) < const Duration(seconds: 10)) {
      return;
    }
    final settings = ref.read(settingsServiceProvider);
    if (!settings.hasDualEmbyEndpoints) {
      return;
    }
    _probing = true;
    _lastAutoProbeAt = now;
    try {
      final summary = await ServerEndpointSwitcher.probeAndApply(settings);
      if (!mounted) return;
      if (summary.emby?.switched ?? false) {
        ref.invalidate(embyServiceProvider);
        ref.invalidate(embyLibrariesProvider);
        ref.invalidate(embyResumeProvider);
        ref.invalidate(embyLatestProvider);
        ref.invalidate(homeRecommendationProvider);
      }
    } catch (_) {
      // 切网静默探测失败不影响当前会话
    } finally {
      _probing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(goRouterProvider);
    final themeSettings = ref.watch(themeSettingsProvider);

    final ThemeData lightTheme;
    final ThemeData darkTheme;
    final ThemeMode themeMode;

    if (themeSettings.followSystem) {
      lightTheme = AppTheme.fromPreset(themeSettings.lightPreset);
      darkTheme = AppTheme.fromPreset(themeSettings.darkPreset);
      themeMode = ThemeMode.system;
    } else {
      final active = AppTheme.fromPreset(themeSettings.preset);
      lightTheme = active;
      darkTheme = active;
      themeMode =
          themeSettings.preset.isDark ? ThemeMode.dark : ThemeMode.light;
    }

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: AppConfig.appName,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      routerConfig: router,
      builder: (context, child) => MpFacade.instance.wrapNotificationOverlay(
        context,
        ListenableBuilder(
          listenable: router.routeInformationProvider,
          builder: (context, _) => AmbientBackground(
            enabled: _grainEnabledFor(router),
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        router,
      ),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('zh'),
        Locale('en'),
      ],
    );
  }
}

/// [GoRouter.state] throws before the first route match — use [routeInformationProvider].
bool _grainEnabledFor(GoRouter router) {
  final path = router.routeInformationProvider.value.uri.path;
  return !path.startsWith('/player');
}
