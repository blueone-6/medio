import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_colors.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/providers/settings_provider.dart';
import 'package:media_client/screens/theme_settings_screen.dart';
import 'package:media_client/services/settings_service.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final light = math.max(la, lb);
  final dark = math.min(la, lb);
  return (light + 0.05) / (dark + 0.05);
}

Color _opaqueOnBlack(Color color) => Color.alphaBlend(color, Colors.black);

void main() {
  group('Curated 8-theme WCAG AA contrast & cinema lock contract', () {
    for (final preset in AppThemePreset.values) {
      test('${preset.name} satisfies WCAG AA contrast and cinema player lock', () {
        final theme = AppTheme.fromPreset(preset);
        final cs = theme.colorScheme;
        final appColors = theme.extension<AppColors>()!;
        final playerColors = theme.extension<PlayerColors>()!;

        // 1. Primary & secondary ink over all key surfaces >= 4.5:1
        final surfaces = <String, Color>{
          'surface': cs.surface,
          'surfaceContainerLow': cs.surfaceContainerLow,
          'surfaceContainer': cs.surfaceContainer,
          'surfaceContainerHigh': cs.surfaceContainerHigh,
          'surfaceContainerHighest': cs.surfaceContainerHighest,
        };
        for (final entry in surfaces.entries) {
          expect(
            _contrastRatio(cs.onSurface, entry.value),
            greaterThanOrEqualTo(4.5),
            reason: '${preset.name}: onSurface on ${entry.key}',
          );
          expect(
            _contrastRatio(cs.onSurfaceVariant, entry.value),
            greaterThanOrEqualTo(4.5),
            reason: '${preset.name}: onSurfaceVariant on ${entry.key}',
          );
        }

        // 2. Accent & accent container pairs >= 4.5:1
        expect(
          _contrastRatio(cs.onPrimary, cs.primary),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onPrimary on primary',
        );
        expect(
          _contrastRatio(cs.onPrimaryContainer, cs.primaryContainer),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onPrimaryContainer on primaryContainer',
        );
        expect(
          _contrastRatio(cs.primary, cs.surface),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: primary on surface',
        );
        expect(
          _contrastRatio(cs.primary, cs.surfaceContainerHigh),
          greaterThanOrEqualTo(3.0),
          reason: '${preset.name}: primary on surfaceContainerHigh (UI/focus)',
        );

        // 3. Error & semantic status pairs >= 4.5:1
        expect(
          _contrastRatio(cs.onError, cs.error),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onError on error',
        );
        expect(
          _contrastRatio(cs.onErrorContainer, cs.errorContainer),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onErrorContainer on errorContainer',
        );
        expect(
          _contrastRatio(appColors.onSuccess, appColors.success),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onSuccess on success',
        );
        expect(
          _contrastRatio(appColors.onWarning, appColors.warning),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onWarning on warning',
        );
        expect(
          _contrastRatio(appColors.onDanger, appColors.danger),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onDanger on danger',
        );
        expect(
          _contrastRatio(appColors.onPlayAction, appColors.playAction),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name}: onPlayAction on playAction',
        );

        // 4. Spec badges with AppColors.contrastForeground >= 4.5:1
        for (final badge in <String, Color>{
          '4K': appColors.badge4k,
          'HDR': appColors.badgeHdr,
          'DV': appColors.badgeDolbyVision,
          'ATMOS': appColors.badgeAtmos,
        }.entries) {
          final fg = AppColors.contrastForeground(badge.value);
          expect(
            _contrastRatio(fg, badge.value),
            greaterThanOrEqualTo(4.5),
            reason: '${preset.name}: spec badge ${badge.key}',
          );
        }

        // 5. Cinema player lock: always dark panel + high contrast foreground & accent
        final opaquePanel = _opaqueOnBlack(playerColors.panel);
        expect(
          opaquePanel.computeLuminance(),
          lessThan(0.05),
          reason: '${preset.name}: player HUD must stay dark cinema even in light theme',
        );
        expect(
          _contrastRatio(playerColors.foreground, opaquePanel),
          greaterThanOrEqualTo(7.0),
          reason: '${preset.name}: player foreground on panel',
        );
        expect(
          _contrastRatio(playerColors.accent, opaquePanel),
          greaterThanOrEqualTo(7.0),
          reason: '${preset.name}: player accent on panel',
        );
      });
    }

    test('trueOled uses genuine pure black #000000 canvas', () {
      final theme = AppTheme.fromPreset(AppThemePreset.trueOled);
      expect(theme.colorScheme.surface, equals(const Color(0xFF000000)));
      expect(theme.scaffoldBackgroundColor, equals(const Color(0xFF000000)));
    });

    test('v2.1 design rules: playAction harmonizes with primary, monochrome badges, zero CJK body tracking', () {
      for (final preset in AppThemePreset.values) {
        final theme = AppTheme.fromPreset(preset);
        final cs = theme.colorScheme;
        final appColors = theme.extension<AppColors>()!;

        expect(appColors.playAction, equals(cs.primary),
            reason: '${preset.name}: playAction follows theme primary');
        expect(appColors.onPlayAction, equals(cs.onPrimary),
            reason: '${preset.name}: onPlayAction follows theme onPrimary');

        // De-rainbowed monochrome spec badges share a unified neutral base.
        expect(appColors.badgeHdr, equals(appColors.badge4k),
            reason: '${preset.name}: monochrome spec badges');
        expect(appColors.badgeDolbyVision, equals(appColors.badge4k),
            reason: '${preset.name}: monochrome spec badges');
        expect(appColors.badgeAtmos, equals(appColors.badge4k),
            reason: '${preset.name}: monochrome spec badges');

        // CJK body text uses zero positive letterSpacing.
        expect(theme.textTheme.bodyLarge?.letterSpacing, equals(0));
        expect(theme.textTheme.bodyMedium?.letterSpacing, equals(0));
        expect(theme.textTheme.bodySmall?.letterSpacing, equals(0));
      }
    });
  });

  group('SettingsService legacy theme migration', () {
    Future<SettingsService> openWith(Map<String, Object> initial) async {
      final prefixed = <String, Object>{
        for (final entry in initial.entries)
          '${LocalStorage.defaultKeyPrefix}${entry.key}': entry.value,
      };
      SharedPreferences.setMockInitialValues(prefixed);
      final storage = await LocalStorage.open();
      return SettingsService(storage);
    }

    test('fresh install defaults to warmPaper (light) and manual mode', () async {
      final svc = await openWith({});
      expect(svc.themePreset, AppThemePreset.warmPaper);
      expect(svc.themeFollowSystem, isFalse);
      expect(svc.themeDarkPreset, AppThemePreset.obsidianGold);
      expect(svc.themeLightPreset, AppThemePreset.warmPaper);
    });

    test('legacy pureDark migrates to trueOled', () async {
      final svc = await openWith({
        StorageKeys.themeVariant: 'pureDark',
        StorageKeys.themeBrightness: 'dark',
      });
      expect(svc.themePreset, AppThemePreset.trueOled);
      expect(svc.themeFollowSystem, isFalse);
    });

    test('legacy indigo/deepOrange migrate to midnightSlate/vintageEspresso', () async {
      final slate = await openWith({
        StorageKeys.themeVariant: 'indigo',
        StorageKeys.themeBrightness: 'dark',
      });
      expect(slate.themePreset, AppThemePreset.midnightSlate);

      final espresso = await openWith({
        StorageKeys.themeVariant: 'deepOrange',
        StorageKeys.themeBrightness: 'dark',
      });
      expect(espresso.themePreset, AppThemePreset.vintageEspresso);
    });

    test('legacy light brightness migrates to warm/sage/daylight/blossom light presets', () async {
      final warm = await openWith({
        StorageKeys.themeVariant: 'amber',
        StorageKeys.themeBrightness: 'light',
      });
      expect(warm.themePreset, AppThemePreset.warmPaper);
      expect(warm.themeFollowSystem, isFalse);

      final sage = await openWith({
        StorageKeys.themeVariant: 'teal',
        StorageKeys.themeBrightness: 'light',
      });
      expect(sage.themePreset, AppThemePreset.sageMeadow);

      final blossom = await openWith({
        StorageKeys.themeVariant: 'rose',
        StorageKeys.themeBrightness: 'light',
      });
      expect(blossom.themePreset, AppThemePreset.blossomCream);
    });

    test('legacy system brightness enables followSystem with mapped dark preset', () async {
      final svc = await openWith({
        StorageKeys.themeVariant: 'pureDark',
        StorageKeys.themeBrightness: 'system',
      });
      expect(svc.themeFollowSystem, isTrue);
      expect(svc.themeDarkPreset, AppThemePreset.trueOled);
      expect(svc.themeLightPreset, AppThemePreset.warmPaper);
    });
  });

  group('ThemeSettingsScreen interaction', () {
    testWidgets('displays 8 curated themes (light first) and supports manual & follow-system switching',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.open();

      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(storage)],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              final settings = ref.watch(themeSettingsProvider);
              final active = settings.followSystem
                  ? settings.lightPreset
                  : settings.preset;
              return MaterialApp(
                theme: AppTheme.fromPreset(active),
                home: const ThemeSettingsScreen(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default light theme is warmPaper; scroll to confirm all 8 themes exist.
      expect(container.read(themeSettingsProvider).preset, AppThemePreset.warmPaper);
      for (final preset in AppThemePreset.values) {
        await tester.scrollUntilVisible(find.text(preset.label), 180);
        expect(find.text(preset.label), findsOneWidget);
      }

      // Tap True OLED preset (dark group)
      await tester.scrollUntilVisible(find.text(AppThemePreset.trueOled.label), 180);
      await tester.tap(find.text(AppThemePreset.trueOled.label));
      await tester.pumpAndSettle();
      expect(container.read(themeSettingsProvider).preset, AppThemePreset.trueOled);

      // Scroll up and tap Sage Meadow preset (immediately switches to light preset)
      await tester.scrollUntilVisible(find.text(AppThemePreset.sageMeadow.label), -180);
      await tester.tap(find.text(AppThemePreset.sageMeadow.label));
      await tester.pumpAndSettle();
      expect(
        container.read(themeSettingsProvider).preset,
        AppThemePreset.sageMeadow,
      );

      // Scroll back up and enable Follow System
      await tester.scrollUntilVisible(find.text('跟随系统'), -180);
      await tester.tap(find.text('跟随系统'));
      await tester.pumpAndSettle();
      expect(container.read(themeSettingsProvider).followSystem, isTrue);

      // Select Blossom Cream as paired light preset while Follow System is active
      await tester.scrollUntilVisible(find.text(AppThemePreset.blossomCream.label), 180);
      await tester.tap(find.text(AppThemePreset.blossomCream.label));
      await tester.pumpAndSettle();
      final state = container.read(themeSettingsProvider);
      expect(state.lightPreset, AppThemePreset.blossomCream);
      expect(state.darkPreset, AppThemePreset.trueOled);
    });
  });
}
