import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/about_screen.dart';
import 'package:media_client/screens/server_config_screen.dart';
import 'package:media_client/screens/settings_screen.dart';
import 'package:media_client/screens/theme_settings_screen.dart';
import 'package:media_client/widgets/empty_state_view.dart';
import 'package:media_client/widgets/error_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late LocalStorage storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorage.open();
  });

  group('R8 Settings, Theme Previews, Server Config, About & Empty/Error UI', () {
    testWidgets(
        'SettingsScreen renders flat groups cleanly on mobile 1.3x and desktop embedded',
        (tester) async {
      // Mobile 360x800 at 1.3x
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
            home: const MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: SettingsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('连接'), findsOneWidget);
      expect(find.text('播放'), findsOneWidget);
      expect(find.textContaining('Emby 继续观看接口'), findsNothing);

      // Desktop embedded 1440x900 light theme
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
            home: const Scaffold(body: SettingsScreen(embedded: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('设置'), findsOneWidget);
    });

    testWidgets(
        'ThemeSettingsScreen upgraded cinema previews render cleanly at 1.3x light & dark',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
            home: const MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: ThemeSettingsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('主题设置'), findsOneWidget);
      expect(find.text('浅色主题'), findsOneWidget);
    });

    testWidgets(
        'ServerConfigScreen renders flat Operate groups at 1.3x mobile and desktop',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
            home: const MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: ServerConfigScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('服务器配置'), findsOneWidget);
      expect(find.text('Emby'), findsOneWidget);

      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
            home: const ServerConfigScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AboutScreen, EmptyStateView, and ErrorView render consistently without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: AboutScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('版本'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                EmptyStateView(
                  title: '暂无影片',
                  subtitle: '稍后刷新查看',
                  actionLabel: '刷新',
                  onAction: () {},
                ),
                ErrorView(
                  title: '连接失败',
                  message: '无法访问服务器',
                  hint: '请检查网络后重试',
                  error: Exception('Connection refused'),
                  onRetry: () {},
                  compact: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('暂无影片'), findsOneWidget);
      expect(find.text('连接失败'), findsOneWidget);
    });
  });
}
