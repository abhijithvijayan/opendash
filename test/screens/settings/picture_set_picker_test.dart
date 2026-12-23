import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/sections/theme_picker.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/rider_prefs.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/accepted_terms.dart';

void main() {
  late ProviderContainer c;
  late Directory files;
  Finder k(String id) => find.byKey(ValueKey(id));
  const id = 'pack:local/picture-set';

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('pictures');
    final bytes = File('test/theme_pack/fixtures/pictures.odtheme').readAsBytesSync();
    final assets = (jsonDecode(utf8.decode(bytes)) as Map)['assets'] as Map;
    final store = PackStore(files);
    store.write(
      id,
      bytes,
      {for (final MapEntry(:key, :value) in assets.entries) key as String: base64.decode((value as Map)['data'] as String)},
      const {},
      name: 'Picture set',
      version: 1,
      origin: 'Yours',
      build: 1,
    );
    PackRegistry.clear();
    PackRegistry.add(PackRegistry.load(store, store.index().single)!);
    ThemeChoice.load().switchTo(id).save();
  });
  tearDown(() {
    PackRegistry.clear();
    files.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      packStoreProvider.overrideWithValue(PackStore(files)),
    ], child: const OpenDashApp()));
    await tester.pump();
    c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
    c.read(themeLibraryOpenProvider.notifier).open();
    // The kept theme's styles and pictures are in its Customise panel.
    c.read(themeCustomiseOpenProvider.notifier).open();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> tap(WidgetTester tester, String key) async {
    Scrollable.ensureVisible(tester.element(k(key)), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(k(key));
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('one choice, the picture: thumbnails with names, no style cards', (tester) async {
    await open(tester);
    expect(c.read(activeSkinProvider).id, id);
    for (final b in ['harbour', 'fern', 'ember']) {
      expect(k('pack-background-$b'), findsOneWidget);
    }
    expect(find.text('PICTURE'), findsOneWidget);
    expect(find.text('Fern'), findsOneWidget);
    expect(k('styles-all'), findsNothing);
    expect(k('styles-day'), findsNothing);
    expect(k('styles-night'), findsNothing);

    final tiles = find.byType(GroundTile);
    expect(tiles, findsNWidgets(3));
    for (final t in tester.widgetList<GroundTile>(tiles)) {
      expect(t.ground, isA<ImageBackground>());
    }
    // Small, and decoded small: never the whole picture.
    final images = tester.widgetList<Image>(find.descendant(of: tiles, matching: find.byType(Image)));
    expect(images, hasLength(3));
    for (final i in images) {
      expect((i.image as ResizeImage).width, GroundTile.width.round());
    }
    for (final t in tester.widgetList(tiles)) {
      final r = tester.getRect(find.byWidget(t));
      expect(r.width, greaterThanOrEqualTo(80));
      expect(r.height, greaterThanOrEqualTo(80));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('picking a picture puts on its palettes, kept for the rider', (tester) async {
    await open(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.dark, source: 'test');
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(themeProvider).name, 'Harbour night');
    expect(tester.widget<GroundTile>(k('pack-background-harbour')).selected, isTrue);
    await tap(tester, 'pack-background-fern');
    expect(c.read(themeProvider).name, 'Fern night');
    expect(tester.widget<GroundTile>(k('pack-background-fern')).selected, isTrue);
    expect(tester.widget<GroundTile>(k('pack-background-harbour')).selected, isFalse);
    final ground = c.read(groundProvider) as ImageBackground;
    expect(ground.path, endsWith('fernDark.png'));
    final kept = ThemeChoice.load();
    expect((kept.theme, kept.palette, kept.night, kept.day), (id, 'fern-night', 'fern-night', 'fern-day'));
    expect(ThemeChoice.groundsFor(id)['choice'], 'fern');
    expect(RiderPrefs.isPerRider(PrefsKeys.themeChoice), isTrue);

    await tap(tester, 'pack-background-ember');
    expect(c.read(themeProvider).name, 'Ember night');
    expect(ThemeChoice.load().day, 'ember-day');
  });

  testWidgets('by day the light palette of the picture comes with it', (tester) async {
    await open(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.light, source: 'test');
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(themeProvider).name, 'Harbour day');
    await tap(tester, 'pack-background-ember');
    expect(c.read(themeProvider).name, 'Ember day');
    expect((c.read(groundProvider) as ImageBackground).path, endsWith('emberLight.png'));
    expect(ThemeChoice.load().night, 'ember-night');
  });

  testWidgets('a trial shows the picture the rider chose in it, from its first frame, not the first picture', (tester) async {
    ThemeChoice.load().switchTo('classic').save();
    ThemeChoice.setGroundsFor(id, {'choice': 'fern'});
    await open(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.dark, source: 'test');
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(activeSkinProvider).id, 'classic');
    expect(c.read(themeTrialProvider.notifier).start(id, source: 'test'), isTrue);
    expect(c.read(activePaletteProvider).name, 'Fern night', reason: 'the palette the trial eases to is the chosen picture\'s');
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final g = c.read(groundProvider);
      if (g is ImageBackground) expect(g.path, endsWith('fernDark.png'), reason: 'never another picture on the way');
    }
    expect((c.read(groundProvider) as ImageBackground).path, endsWith('fernDark.png'));

    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.light, source: 'test');
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.read(activePaletteProvider).name, 'Fern day');
    expect((c.read(groundProvider) as ImageBackground).path, endsWith('fernLight.png'));
    c.read(themeTrialProvider.notifier).revert('test');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a start on the kept picture set draws the chosen picture from its first frame', (tester) async {
    ThemeChoice.load().copyWith(palette: 'fern-night', night: 'fern-night', day: 'fern-day').withGrounds({'choice': 'fern'}).save();
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      packStoreProvider.overrideWithValue(PackStore(files)),
    ], child: const OpenDashApp()));
    c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    expect((c.read(groundProvider) as ImageBackground).path, endsWith('fernDark.png'));
    expect((c.read(lockGroundProvider) as ImageBackground?)?.path ?? 'fernDark.png', endsWith('fernDark.png'));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a trial where the rider chose nothing shows the first picture', (tester) async {
    ThemeChoice.load().switchTo('classic').save();
    await open(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.dark, source: 'test');
    await tester.pump(const Duration(milliseconds: 600));
    c.read(themeTrialProvider.notifier).start(id, source: 'test');
    expect(c.read(activePaletteProvider).name, 'Harbour night');
    c.read(themeTrialProvider.notifier).revert('test');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('its card among the themes says how many pictures', (tester) async {
    await open(tester);
    expect(find.descendant(of: k('theme-family-$id'), matching: find.textContaining('3 pictures')), findsOneWidget);
  });
}
