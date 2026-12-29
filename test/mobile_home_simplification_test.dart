import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/home_android_shell.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:media_client/widgets/home/continue_watching_section.dart';

void main() {
  testWidgets('mobile ContinueWatchingSection shows carousel without duplicate recent rail',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.open();
    final settings = SettingsService(storage);
    final emby = EmbyService(settings);

    final items = [
      const EmbyMediaItem(id: '1', name: '第一部影片', type: 'Movie'),
      const EmbyMediaItem(id: '2', name: '第二部影片', type: 'Movie'),
      const EmbyMediaItem(id: '3', name: '第三部影片', type: 'Movie'),
    ];

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ContinueWatchingSection(
              items: items,
              emby: emby,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第一部影片'), findsOneWidget);
    expect(find.text('继续播放'), findsOneWidget);
    expect(find.text('最近播放'), findsNothing);
  });

  testWidgets('HomeAndroidShell more drawer includes 播放历史 entry', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.open();

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [localStorageProvider.overrideWithValue(storage)],
        child: MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.warmPaper),
          home: const HomeAndroidShell(
            homeTab: ColoredBox(color: Color(0xFFF7F3EB)),
            titlesTab: ColoredBox(color: Color(0xFFF7F3EB)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('更多'));
    await tester.pumpAndSettle();

    expect(find.text('媒体库'), findsOneWidget);
    expect(find.text('播放历史'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });
}
