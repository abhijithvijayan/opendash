import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/locked/emergency_sheet.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/engine/core_kit.dart';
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
    files = Directory.systemTemp.createTempSync('lock-pictures');
    final bytes = File('test/theme_pack/fixtures/pictures.odtheme').readAsBytesSync();
    final assets = (jsonDecode(utf8.decode(bytes)) as Map)['assets'] as Map;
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
  }

  Future<void> show(WidgetTester tester, String picture, Appearance appearance) async {
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 2));
    c.read(packInboxProvider.notifier).chooseBackground(id, picture);
    c.read(dayNightStylesProvider.notifier).setAppearance(appearance, source: 'test');
    await tester.pump(const Duration(milliseconds: 600));
    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(LockedScreen), findsOneWidget);
  }

  ImageBackground lockGround(WidgetTester tester) =>
      tester.widget<BackgroundLayer>(find.descendant(of: k('lock-ground'), matching: find.byType(BackgroundLayer))).spec as ImageBackground;

  for (final (picture, appearance, file) in [
    ('fern', Appearance.dark, 'fernDark.png'),
    ('fern', Appearance.light, 'fernLight.png'),
    ('ember', Appearance.dark, 'emberDark.png'),
    ('ember', Appearance.light, 'emberLight.png'),
  ]) {
    testWidgets('the lock shows the chosen picture, $picture, ${appearance.name}', (tester) async {
      await boot(tester);
      await show(tester, picture, appearance);
      final g = lockGround(tester);
      expect(g.path, endsWith(file));
      expect(g.ink, c.read(uiThemeProvider).ink);
      expect({for (final s in g.scrims) s.id}, containsAll(['keypad-0-0', 'keypad-3-2']));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('over the picture, Emergency stays on top and opens', (tester) async {
    await boot(tester);
    await show(tester, 'ember', Appearance.dark);
    expect(lockGround(tester).path, endsWith('emberDark.png'));
    final stack = tester.widget<Stack>(find.ancestor(of: k('lock-ground'), matching: find.byType(Stack)).first);
    expect(stack.children.first.key, const ValueKey('lock-ground'));
    expect(k('lock-emergency').hitTestable(), findsOneWidget);
    await tester.tap(k('lock-emergency'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(EmergencySheet), findsOneWidget);
  });
}
