import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> prefs(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  await PrefsService.init();
}

Map<String, Object?> stored() => jsonDecode(PrefsService.getString(PrefsKeys.themeChoice, '{}')) as Map<String, Object?>;

void main() {
  tearDown(PrefsService.resetForTest);

  group('a rider updating from a build before themes', () {
    test('a legacy Wild Mood selection becomes the registered skin', () async {
      await prefs({
        PrefsKeys.theme: 'Wild Mood',
        PrefsKeys.themeLastLight: 'Glacier Light',
        PrefsKeys.customAccent: jsonEncode({'SPORT': 0xFF112233}),
      });
      final choice = ThemeChoice.load();
      expect(choice.skin.id, 'wild-mood');
      expect(choice.shownPalette.sport, const Color(0xFF112233));
      expect(choice.switchTo('classic').day, 'glacier-light');
    });

    test('keeps their palette, accents and day and night choices', () async {
      await prefs({
        PrefsKeys.theme: 'Carbon GT',
        PrefsKeys.customAccent: jsonEncode({'SPORT': 0xFF112233, 'BOGUS': 1}),
        PrefsKeys.themeLastLight: 'Glacier Light',
        PrefsKeys.themeLastDark: 'Midnight',
      });
      final c = ProviderContainer();
      addTearDown(c.dispose);

      final shown = c.read(themeProvider);
      expect(shown.name, 'Carbon GT');
      expect(shown.sport, const Color(0xFF112233));
      expect(shown.eco, DashTheme.carbonGt.eco);
      final styles = c.read(dayNightStylesProvider);
      // The palette on screen is its side's choice, as it always was.
      expect(styles.night.name, 'Carbon GT');
      expect(styles.day.name, 'Glacier Light');

      expect(stored(), {
        'v': 1,
        'theme': 'classic',
        'palette': 'carbon-gt',
        'day': 'glacier-light',
        'night': 'carbon-gt',
        'overrides': {
          'accents': {'SPORT': 0xFF112233},
        },
      });
    });

    test('a fresh install starts on Light, as before', () async {
      await prefs({});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(themeProvider), DashTheme.light);
      expect(c.read(dayNightStylesProvider).night, DashTheme.dark);
      expect(stored()['palette'], 'light');
    });

    test('a name no palette has falls back to Light, and the old keys are left alone', () async {
      await prefs({PrefsKeys.theme: 'Gone', PrefsKeys.customAccent: 'not json'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(themeProvider), DashTheme.light);
      expect(PrefsService.getString(PrefsKeys.theme, ''), 'Gone');
    });
  });

  test('once stored, the choice is what is read, not the old keys', () async {
    await prefs({PrefsKeys.theme: 'Ember'});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(themeProvider.notifier).setTheme(DashTheme.neonPulse);
    c.read(themeProvider.notifier).setAccent('ECO', const Color(0xFF00FF00));
    expect(PrefsService.getString(PrefsKeys.theme, ''), 'Ember');

    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(themeProvider).name, 'Neon Pulse');
    expect(again.read(themeProvider).eco, const Color(0xFF00FF00));
  });

  test('switching palettes drops the accents', () async {
    await prefs({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(themeProvider.notifier).setAccent('ECO', const Color(0xFF00FF00));
    c.read(themeProvider.notifier).setTheme(DashTheme.ember);
    expect((stored()['overrides'] as Map)['accents'], isEmpty);
  });

  test('an automatic switch keeps each style\'s accents for when it comes back', () async {
    await prefs({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(themeProvider.notifier).setAccent('ECO', const Color(0xFF00FF00));
    c.read(themeProvider.notifier).setTheme(DashTheme.dark, toast: false);
    c.read(themeProvider.notifier).setAccent('SPORT', const Color(0xFF0000FF));
    c.read(themeProvider.notifier).setTheme(DashTheme.light, toast: false);
    expect(c.read(themeProvider).eco, const Color(0xFF00FF00));
    expect(c.read(themeProvider).sport, DashTheme.light.sport);
    c.read(themeProvider.notifier).setTheme(DashTheme.dark, toast: false);
    expect(c.read(themeProvider).sport, const Color(0xFF0000FF));
    expect(c.read(themeProvider).eco, DashTheme.dark.eco);

    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(themeProvider).sport, const Color(0xFF0000FF));
  });

  test('the DIY accent is stored and kept per style like the stock modes', () async {
    await prefs({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(themeProvider.notifier).setAccent('DIY', const Color(0xFF00FF00));
    expect((stored()['overrides'] as Map)['accents'], {'DIY': 0xFF00FF00});
    c.read(themeProvider.notifier).setTheme(DashTheme.dark, toast: false);
    expect(c.read(themeProvider).diy, DashTheme.dark.diy);
    c.read(themeProvider.notifier).setTheme(DashTheme.light, toast: false);
    expect(c.read(themeProvider).diy, const Color(0xFF00FF00));

    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(themeProvider).diy, const Color(0xFF00FF00));
  });

  test('a stored choice naming an unknown theme or palette reads as defaults', () {
    final c = ThemeChoice.fromJson({'v': 1, 'theme': 'nope', 'palette': 'x', 'day': 'dark', 'night': 'light'})!;
    expect(c.theme, 'classic');
    expect(c.palette, 'dark');
    expect(c.day, 'light');
    expect(c.night, 'dark');
    expect(ThemeChoice.fromJson({'theme': 'classic'}), isNull);
  });

  test('an official gallery choice survives while its pack is unavailable', () {
    final id = PackCore.galleryThemeIds.first;
    final skin = themeById(id);
    unregisterGalleryTheme(id);
    try {
      final choice = ThemeChoice.fromJson({
        'v': 1,
        'theme': id,
        'palette': 'saved-palette',
        'day': 'saved-day',
        'night': 'saved-night',
      })!;
      expect(choice.theme, id);
      expect(choice.isAvailable, isFalse);
      expect(choice.palette, 'saved-palette');
    } finally {
      registerGalleryTheme(skin);
    }
  });

  test('Android\'s keyboard is told light or dark, at start and on each switch, as stock', () async {
    await prefs({});
    final platform = MockPlatformService();
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
    c.listen(keyboardThemeProvider, (_, _) {});
    expect(platform.keyboardThemes, [false], reason: 'a fresh install starts on Light');
    c.read(themeProvider.notifier).setTheme(DashTheme.dark, toast: false);
    await Future<void>.delayed(Duration.zero);
    c.read(themeProvider.notifier).setTheme(DashTheme.ember, toast: false);
    await Future<void>.delayed(Duration.zero);
    expect(platform.keyboardThemes, [false, true], reason: 'once per change of side');
  });
}
