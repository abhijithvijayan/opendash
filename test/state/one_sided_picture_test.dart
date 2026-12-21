import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// A picture set where one picture, Ember, has only its night palette: a
/// night sky that is not to be lit up by day.
void main() {
  late ProviderContainer c;
  late Directory files;
  const id = 'pack:local/picture-set';

  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('one-sided');
    final j = jsonDecode(File('test/theme_pack/fixtures/pictures.odtheme').readAsStringSync()) as Map<String, dynamic>;
    (j['palettes'] as List).removeWhere((p) => (p as Map)['id'] == 'ember-day');
    ((j['backgrounds'] as List).firstWhere((b) => (b as Map)['id'] == 'ember') as Map)['palette'] = 'ember-night';
    final bytes = utf8.encode(jsonEncode(j));
    expect(parsePack(bytes).refusals, isEmpty);
    final assets = j['assets'] as Map;
    final store = PackStore(files);
    store.write(
      id,
      bytes,
      {for (final MapEntry(:key, :value) in assets.entries) key as String: base64.decode((value as Map)['data'] as String)},
      {for (final r in PackCore.lockRegions) 'lock.${r.id}': r.id.startsWith('keypad-') ? 0.4 : 0.0},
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

  Future<void> boot(WidgetTester tester) async {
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
    await tester.pump(const Duration(seconds: 2));
  }

  Future<void> choose(WidgetTester tester, String picture) async {
    c.read(packInboxProvider.notifier).chooseBackground(id, picture);
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('on Auto at noon a night-only picture stays dark, and the next picture comes back in its day style', (tester) async {
    await boot(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.auto, source: 'test');
    await choose(tester, 'fern');
    expect(c.read(activePaletteProvider).name, 'Fern day', reason: 'the suite clock is noon');

    await choose(tester, 'ember');
    expect(c.read(activePaletteProvider).name, 'Ember night');
    final styles = c.read(dayNightStylesProvider);
    expect(styles.day, styles.night, reason: 'nothing for auto theme to switch to');
    expect(c.read(appearanceProvider), Appearance.auto, reason: 'the rider is still on Auto');
    expect(styleName(c.read(activeSkinProvider), c.read(activePaletteProvider)), 'Ember', reason: 'one side: no day or night in its name');

    await choose(tester, 'fern');
    expect(c.read(activePaletteProvider).name, 'Fern day', reason: 'day again, by auto theme\'s decision, not by what Ember left on screen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Light is refused over a night-only picture, by the picture\'s name', (tester) async {
    await boot(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.dark, source: 'test');
    await choose(tester, 'ember');
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.light, source: 'test');
    await tester.pump();
    expect(c.read(toastProvider)?.message, 'Ember has no light style');
    expect(c.read(activePaletteProvider).name, 'Ember night');
  });

  testWidgets('it is kept across a restart', (tester) async {
    await boot(tester);
    c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.auto, source: 'test');
    await choose(tester, 'ember');
    await tester.pumpWidget(const SizedBox.shrink());
    await boot(tester);
    expect(c.read(activePaletteProvider).name, 'Ember night');
    expect(c.read(dayNightStylesProvider).day.name, c.read(dayNightStylesProvider).night.name, reason: PrefsService.getString(PrefsKeys.themeChoice, ''));
  });
}
