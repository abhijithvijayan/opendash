import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/licenses_screen.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/gallery_state.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';
import '../theme_pack/gallery_fixtures.dart';

Uint8List packBytes() {
  final j = jsonDecode(File('test/theme_pack/fixtures/minimal.odtheme').readAsStringSync()) as Map<String, dynamic>;
  j.remove('background');
  j['backgrounds'] = [
    {'id': 'deep', 'name': 'Deep', 'color': 'ink'},
    {'id': 'lifted', 'name': 'Lifted', 'color': 'inkLift'},
  ];
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

/// A button of the remove card, as the theme's settings look spells it.
Finder answer(String label) => find.descendant(
    of: find.byKey(const ValueKey('theme-remove-confirm')),
    matching: find.byWidgetPredicate((w) => w is Text && w.data?.toLowerCase() == label));

void main() {
  late ProviderContainer c;
  late Directory files;
  Finder k(String id) => find.byKey(ValueKey(id));
  const id = 'pack:local/dusk';

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('grid');
    final store = PackStore(files);
    store.write(id, packBytes(), const {}, const {}, name: 'Dusk', version: 1, origin: 'Yours', build: 1);
    PackRegistry.clear();
    PackRegistry.add(PackRegistry.load(store, store.index().single)!);
  });
  tearDown(() {
    PackRegistry.clear();
    files.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester, {bool gallery = true}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      packStoreProvider.overrideWithValue(PackStore(files)),
      // A fork's build with no gallery of its own.
      if (!gallery) galleryConfigProvider.overrideWithValue((url: '', key: '')),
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

  Future<void> show(WidgetTester tester, String key) async {
    Scrollable.ensureVisible(tester.element(k(key)), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
  }

  // One grid: "Installed" was a second list of the same thing (owner, 2026-12-22).
  testWidgets('an installed pack is in the one grid with the rider\'s other themes, saying where it came from', (tester) async {
    await open(tester);
    await show(tester, 'theme-family-$id');
    expect(k('theme-group-installed'), findsNothing);
    expect(find.descendant(of: k('theme-list'), matching: k('theme-family-$id')), findsOneWidget);
    expect(find.descendant(of: k('theme-family-$id'), matching: find.text('Yours · Dark only')), findsOneWidget);
  });

  testWidgets('kept, a pack made for one side says the appearance switch changes nothing, and is credited in Licences', (tester) async {
    ThemeChoice.load().switchTo(id).save();
    await open(tester);
    expect(find.text('Dusk is dark only: it looks the same by day and by night.', skipOffstage: false), findsOneWidget);
    expect(themeCredits().map((e) => e.$1), contains('Dusk theme'));
  });

  testWidgets('installed pack actions remove it; Classic takes its place when it was kept', (tester) async {
    ThemeChoice.load().switchTo(id).save();
    await open(tester);
    expect(c.read(storedThemeIdProvider), id);
    await show(tester, 'theme-family-$id');
    await tester.tap(k('pack-menu-$id'));
    await tester.pumpAndSettle();
    await tester.tap(k('pack-remove-$id'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('theme-remove-confirm'), findsOneWidget);
    expect(find.text('Remove Dusk?'), findsOneWidget);
    expect(PackStore(files).index(), hasLength(1), reason: 'nothing goes before the answer');
    await tester.tap(answer('remove'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('theme-remove-confirm'), findsNothing);
    expect(k('theme-family-$id'), findsNothing);
    expect(c.read(storedThemeIdProvider), 'classic');
    expect(PackStore(files).index(), isEmpty);
  });

  testWidgets('Cancel on the remove card keeps the theme, and its rider on it', (tester) async {
    ThemeChoice.load().switchTo(id).save();
    await open(tester);
    await show(tester, 'theme-family-$id');
    await tester.tap(k('pack-menu-$id'));
    await tester.pumpAndSettle();
    await tester.tap(k('pack-remove-$id'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(answer('cancel'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('theme-remove-confirm'), findsNothing);
    expect(c.read(storedThemeIdProvider), id);
    expect(PackStore(files).index(), hasLength(1));
  });

  testWidgets('system Classic has no pack remove menu; its picture keeps its own remove control', (tester) async {
    final picture = File('${files.path}/own/classic-dash.png')..createSync(recursive: true);
    picture.writeAsBytesSync([0x89, 0x50, 0x4E, 0x47]);
    ThemeChoice.setGroundsFor('classic', {
      'dash': {'file': picture.path, 'scrims': <String, double>{}, 'side': 'dark'},
    });

    await open(tester);

    expect(k('theme-family-classic'), findsOneWidget);
    expect(k('pack-menu-classic'), findsNothing);
    await show(tester, 'own-picture-dash');
    expect(k('own-picture-dash-remove'), findsOneWidget);
  });

  testWidgets('a kept gallery theme is removed, and its rider goes to Classic', (tester) async {
    final j = GalleryFixtures.json('apex')
      ..['version'] = 2
      ..['name'] = 'Apex 2';
    final store = PackStore(files);
    expect(store.write('apex', Uint8List.fromList(utf8.encode(jsonEncode(j))), const {}, const {},
        name: 'Apex 2', version: 2, origin: 'Gallery', build: 1, gallery: true), isNull);
    PackRegistry.add(PackRegistry.load(store, store.index().firstWhere((p) => p.storedId == 'apex'))!);
    ThemeChoice.load().switchTo('apex').save();
    await open(tester);
    await show(tester, 'theme-family-apex');
    expect(find.descendant(of: k('theme-family-apex'), matching: find.text('Apex 2')), findsOneWidget);
    expect(find.descendant(of: k('theme-family-apex'), matching: find.text('Gallery')), findsOneWidget);
    expect(find.descendant(of: k('theme-group-installed'), matching: k('theme-family-apex')), findsNothing);
    await tester.tap(k('pack-menu-apex'));
    await tester.pumpAndSettle();
    await tester.tap(k('pack-remove-apex'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Remove Apex 2?'), findsOneWidget);
    await tester.tap(answer('remove'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('theme-family-apex'), findsNothing);
    expect(c.read(storedThemeIdProvider), 'classic');
    expect(c.read(activeSkinProvider).name, 'Classic');
    expect(PackStore(files).index().map((p) => p.storedId), [id]);
  });

  testWidgets('a pack set aside is still listed, with a Remove that frees its room', (tester) async {
    PackStore(files).setAside(id, true);
    PackRegistry.clear();
    await open(tester);
    expect(k('theme-family-$id'), findsNothing);
    await show(tester, 'theme-group-aside');
    expect(find.descendant(of: k('pack-aside-$id'), matching: find.text('Dusk')), findsOneWidget);
    await tester.tap(k('pack-aside-remove-$id'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Remove Dusk?'), findsOneWidget);
    await tester.tap(answer('remove'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(k('theme-group-aside'), findsNothing);
    expect(PackStore(files).index(), isEmpty);
  });

  testWidgets('with no pack and no gallery: the kept theme\'s styles under its card, then the themes; more themes on Get themes', (tester) async {
    PackStore(files).remove(id);
    PackRegistry.clear();
    await open(tester, gallery: false);
    await show(tester, 'styles-day');
    final card = tester.getRect(k('current-theme-card'));
    final customise = tester.getRect(k('theme-customise'));
    final styles = tester.getRect(k('styles-day'));
    final list = tester.getRect(k('theme-list'));
    expect(customise.top, greaterThanOrEqualTo(card.bottom));
    expect(styles.top, greaterThan(customise.top));
    expect(list.top, greaterThanOrEqualTo(customise.bottom));
    c.read(themesTabProvider.notifier).select(ThemesTab.get);
    await tester.pump(const Duration(milliseconds: 300));
    expect(k('more-themes'), findsOneWidget);
  });

  testWidgets('a kept pack with two backgrounds lets the rider pick one', (tester) async {
    ThemeChoice.load().switchTo(id).save();
    await open(tester);
    expect((c.read(groundProvider) as SolidBackground).color, c.read(activeSkinProvider).defaultNight.palette.ink);
    await show(tester, 'pack-background-lifted');
    await tester.tap(k('pack-background-lifted'));
    await tester.pump(const Duration(milliseconds: 300));
    expect((c.read(groundProvider) as SolidBackground).color, c.read(activeSkinProvider).defaultNight.palette.inkLift);
    expect(ThemeChoice.groundsFor(id)['choice'], 'lifted');
  });

  testWidgets('the rider\'s own picture can be taken away again', (tester) async {
    final f = File('${files.path}/own/classic-dash.png')..createSync(recursive: true);
    f.writeAsBytesSync([0x89, 0x50, 0x4E, 0x47]);
    ThemeChoice.setGroundsFor('classic', {
      'dash': {'file': f.path, 'scrims': <String, double>{}, 'side': 'dark'},
    });
    await open(tester);
    await show(tester, 'own-picture-dash');
    await tester.tap(k('own-picture-dash-remove'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ThemeChoice.groundsFor('classic'), isEmpty);
    expect(f.existsSync(), isFalse);
    expect(k('own-picture-dash'), findsNothing);
  });

}
