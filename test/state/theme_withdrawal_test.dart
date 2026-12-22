import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/theme_states.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/accepted_terms.dart';

/// The catalogue's theme entries, changed as a fetched copy would change them.
final _themes = NotifierProvider<_Themes, List<Map<String, Object?>>>(_Themes.new);

class _Themes extends Notifier<List<Map<String, Object?>>> {
  _Themes([this.initial = const []]);
  final List<Map<String, Object?>> initial;
  @override
  List<Map<String, Object?>> build() => initial;
  void set(List<Map<String, Object?>> t) => state = t;
}

const apexWithdrawn = {'id': 'apex', 'name': 'Apex', 'withdrawn': true, 'message': 'Gauges drift; a fix is coming.'};

final card = find.byKey(const ValueKey('theme-withdrawn-card'));
final ok = find.byKey(const ValueKey('theme-withdrawn-ok'));

Future<ProviderContainer> boot(WidgetTester tester, {bool catalogue = true, List<Map<String, Object?>> themes = const []}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      if (catalogue) catalogThemesProvider.overrideWith((ref) => ref.watch(_themes)),
      if (themes.isNotEmpty) _themes.overrideWith(() => _Themes(themes)),
    ],
    child: const OpenDashApp(),
  ));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier)
    ..setLocked(false)
    ..setVehicleState(VehicleState.parked);
  await tester.pump(const Duration(seconds: 6));
  return c;
}

Future<void> ride(WidgetTester tester, ProviderContainer c) async {
  c.read(vehicleProvider.notifier)
    ..setSideStand(false)
    ..setSpeed(20);
  await tester.pump(const Duration(seconds: 1));
}

Future<void> stop(WidgetTester tester, ProviderContainer c) async {
  c.read(vehicleProvider.notifier)
    ..setSpeed(0)
    ..setVehicleState(VehicleState.parked);
  await tester.pump(const Duration(seconds: 3));
}

String? pendingId() {
  final raw = PrefsService.getString(PrefsKeys.themeWithdrawnPending, '');
  return raw.isEmpty ? null : (jsonDecode(raw) as Map)['theme'] as String?;
}

Set<String> list(String key) => PrefsService.getString(key, '').split(',').where((s) => s.isNotEmpty).toSet();

/// A classic palette other than its default, so keeping it can be seen.
String classicOther() => classicTheme.palettes.firstWhere((p) => !p.palette.isLight && p.id != classicTheme.defaultNight.id).id;

/// The rider on Apex, Classic's choices kept from before with an accent.
void keptApex() {
  final classic = ThemeChoice.defaultsFor(classicTheme).copyWith(palette: classicOther(), night: classicOther(), accents: {'ECO': 0xFF00FF00});
  classic.switchTo('apex').save();
  // Every theme seen: these tests are about Apex being taken off and back.
  PrefsService.setString(PrefsKeys.themeSeen, themeRegistry.map((t) => t.id).join(','));
}

/// What is left seen once Apex is taken off.
Set<String> seenButApex() => {for (final t in themeRegistry) if (t.id != 'apex') t.id};

void main() {
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  testWidgets('withdrawal waits for a stop', (tester) async {
    keptApex();
    final c = await boot(tester);
    expect(c.read(activeSkinProvider).id, 'apex');
    await ride(tester, c);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(activeSkinProvider).id, 'apex', reason: 'never mid-ride');
    expect(ThemeChoice.load().theme, 'apex');
    expect(card, findsNothing);
    final classicKept = ThemeChoice.load().others['classic']!;

    await stop(tester, c);
    expect(c.read(activeSkinProvider).id, 'classic');
    final choice = ThemeChoice.load();
    expect(choice.theme, 'classic');
    expect((choice.toJson()..remove('v')..remove('theme')..remove('others')..remove('palette')),
        (Map.of(classicKept)..remove('v')..remove('theme')..remove('palette')), reason: "Classic's choices are kept as stored");
    expect(choice.palette, c.read(themeProvider).isLight ? choice.day : choice.night, reason: 'on the side of the day shown');
    expect(choice.accents, {'ECO': 0xFF00FF00});
    expect(list(PrefsKeys.themeSeen), seenButApex());
    expect(list(PrefsKeys.themeWithdrawnShown), {'apex'});
    expect(card, findsOneWidget);
    expect(find.text('Apex was taken off'), findsOneWidget);
    expect(find.text('Gauges drift; a fix is coming.'), findsOneWidget);
  });

  // On the scooter: taken off while locked, the switch came during the build
  // after the unlock, as the first widget to watch the catalogue's states
  // flushed them, and Riverpod refused it ("Tried to modify a provider while
  // the widget tree was building").
  testWidgets('taken off while locked: at the unlock, switched after the build, not during it', (tester) async {
    keptApex();
    final c = await boot(tester);
    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 3));
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier)
      ..setLocked(false)
      ..setVehicleState(VehicleState.parked);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(c.read(activeSkinProvider).id, 'classic');
    expect(ThemeChoice.load().theme, 'classic');
    await tester.pump(const Duration(seconds: 6));
    expect(card, findsOneWidget);
  });

  testWidgets('the dialog stays pending across rides until OK, then never again', (tester) async {
    keptApex();
    final c = await boot(tester);
    c.read(_themes.notifier).set([{...apexWithdrawn, 'message': ''}]);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("It's being fixed. Your dashboard is back on Classic."), findsOneWidget);

    await ride(tester, c);
    expect(card, findsNothing, reason: 'never over the ride screen');
    await stop(tester, c);
    expect(card, findsOneWidget);

    await tester.tap(ok);
    await tester.pump();
    expect(card, findsNothing);
    expect(PrefsService.getString(PrefsKeys.themeWithdrawnPending, ''), '');
    await ride(tester, c);
    await stop(tester, c);
    expect(card, findsNothing);
  });

  testWidgets('the dialog shows once per withdrawal: picked again and taken off again, it is told again', (tester) async {
    keptApex();
    final c = await boot(tester);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(ok);
    await tester.pump();

    // Back in the catalogue, but nothing picked: still told about once.
    c.read(_themes.notifier).set([]);
    await tester.pump();
    expect(list(PrefsKeys.themeWithdrawnShown), {'apex'});

    // Kept again, then taken off again: switched, and told again.
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    c.read(themeTrialProvider.notifier).keep();
    await tester.pump(const Duration(seconds: 1));
    if (find.byKey(const ValueKey('theme-guide-done')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('theme-guide-done')));
      await tester.pump();
    }
    expect(c.read(storedThemeIdProvider), 'apex');
    expect(list(PrefsKeys.themeWithdrawnShown), isEmpty);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(storedThemeIdProvider), 'classic');
    expect(card, findsOneWidget);
    expect(find.text('Apex was taken off'), findsOneWidget);
  });

  testWidgets('the live switch keeps the side of the day shown: Apex by day goes to Classic by day', (tester) async {
    keptApex();
    final apexDay = ThemeChoice.load();
    apexDay.copyWith(palette: apexDay.day).save();
    final c = await boot(tester);
    expect(c.read(themeProvider).isLight, isTrue);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    final choice = ThemeChoice.load();
    expect(choice.theme, 'classic');
    expect(choice.palette, choice.day);
    expect(c.read(themeProvider).isLight, isTrue);
    expect(choice.night, classicOther(), reason: "Classic's other choices are kept");
    expect(choice.accents, {'ECO': 0xFF00FF00});
  });

  testWidgets('the dialog waiting at a restart names the theme and says its message, as when it was taken off', (tester) async {
    keptApex();
    final c = await boot(tester);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsOneWidget);

    // A restart into a catalogue that still takes Apex off, with nothing to say.
    await tester.pumpWidget(const SizedBox());
    final again = await boot(tester, themes: [{'id': 'apex', 'withdrawn': true}]);
    expect(again.read(themeWithdrawalProvider)?.theme, 'apex');
    expect(find.text('Apex was taken off'), findsOneWidget);
    expect(find.text('Gauges drift; a fix is coming.'), findsOneWidget);
  });

  testWidgets('a waiting dialog for a theme this build no longer has names it, not Classic', (tester) async {
    PrefsService.setString(PrefsKeys.themeWithdrawnPending, jsonEncode({'theme': 'neon', 'name': 'Neon', 'message': ''}));
    await boot(tester);
    expect(find.text('Neon was taken off'), findsOneWidget);
    expect(find.text("It's being fixed. Your dashboard is back on Classic."), findsOneWidget);
  });

  testWidgets('un-withdrawing does not switch back, but offers the theme again', (tester) async {
    keptApex();
    final c = await boot(tester);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(ok);
    await tester.pump();
    expect(c.read(themeOfferProvider), isNull, reason: 'not while it is withdrawn');

    c.read(_themes.notifier).set([]);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(storedThemeIdProvider), 'classic');
    expect(ThemeChoice.load().theme, 'classic');
    expect(c.read(themeOfferProvider), 'apex');
    expect(find.byKey(const ValueKey('theme-offer-card')), findsOneWidget);
    expect(find.text('Apex is back'), findsOneWidget, reason: 'it was on this dash: not new');
  });

  testWidgets('back before the rider saw its dialog: the dialog goes, and the offer says it is back', (tester) async {
    keptApex();
    final c = await boot(tester);
    await ride(tester, c);
    c.read(_themes.notifier).set([apexWithdrawn]);
    await stop(tester, c);
    expect(card, findsOneWidget);
    await ride(tester, c);

    c.read(_themes.notifier).set([]);
    await tester.pump(const Duration(seconds: 1));
    await stop(tester, c);
    expect(c.read(themeWithdrawalProvider), isNull);
    expect(PrefsService.getString(PrefsKeys.themeWithdrawnPending, ''), '');
    expect(card, findsNothing);
    expect(find.text('Apex is back'), findsOneWidget);
    expect(find.textContaining('New theme'), findsNothing);
    expect(AnalyticsLogger.instance.recent('theme', 'withdrawn_back'), hasLength(1));
  });

  group('a theme for a newer OpenDash than this one is taken off', () {
    tearDown(() => BuildInfo.number = null);

    testWidgets('at a stop, with its dialog', (tester) async {
      BuildInfo.number = 40000;
      keptApex();
      final c = await boot(tester);
      await ride(tester, c);
      c.read(_themes.notifier).set([
        {'id': 'apex', 'name': 'Apex', 'minOpenDash': 40001, 'message': 'Apex needs OpenDash 0.5.'},
      ]);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(activeSkinProvider).id, 'apex', reason: 'never mid-ride');
      await stop(tester, c);
      expect(c.read(activeSkinProvider).id, 'classic');
      expect(ThemeChoice.load().theme, 'classic');
      expect(find.text('Apex was taken off'), findsOneWidget);
      expect(find.text('Apex needs OpenDash 0.5.'), findsOneWidget);
    });

    testWidgets('not while the build is not known', (tester) async {
      BuildInfo.number = null;
      keptApex();
      final c = await boot(tester);
      c.read(_themes.notifier).set([
        {'id': 'apex', 'name': 'Apex', 'minOpenDash': 40001},
      ]);
      await tester.pump(const Duration(seconds: 1));
      expect(c.read(activeSkinProvider).id, 'apex');
      expect(card, findsNothing);
    });

    test('at boot', () {
      BuildInfo.number = 40000;
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      final bundled = jsonEncode({
        ...doc,
        'themes': [
          {'id': 'apex', 'name': 'Apex', 'minOpenDash': 40001},
        ],
      });
      keptApex();
      ThemeWithdrawal.atBoot(bundledJson: bundled);
      expect(ThemeChoice.load().theme, 'classic');
      expect(pendingId(), 'apex');
    });
  });

  testWidgets('Classic is never switched', (tester) async {
    final c = await boot(tester);
    final before = PrefsService.getString(PrefsKeys.themeChoice, '');
    c.read(_themes.notifier).set([
      {'id': 'classic', 'name': 'Classic', 'withdrawn': true},
    ]);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(storedThemeIdProvider), 'classic');
    expect(PrefsService.getString(PrefsKeys.themeChoice, ''), before);
    expect(PrefsService.has(PrefsKeys.themeWithdrawnShown), isFalse);
    expect(card, findsNothing);
  });

  testWidgets('a trial of a theme taken off ends at once, with no dialog', (tester) async {
    final c = await boot(tester);
    expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isTrue);
    await tester.pump();
    c.read(_themes.notifier).set([apexWithdrawn]);
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(themeTrialProvider), isNull);
    expect(c.read(activeSkinProvider).id, 'classic');
    expect(AnalyticsLogger.instance.recent('theme', 'reverted').last['data'], {'theme': 'apex', 'reason': 'withdrawn'});
    expect(card, findsNothing);
  });

  group('boot applies withdrawal before first frame', () {
    // The bundled copy, issued no older, with Apex taken off: as a fetched
    // copy kept on a previous run.
    String fetched() {
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      return jsonEncode({
        ...doc,
        'themes': [
          for (final t in (doc['themes']! as List).cast<Map<String, Object?>>())
            t['id'] == 'apex' ? {...t, 'withdrawn': true, 'message': 'Gauges drift; a fix is coming.'} : t,
        ],
      });
    }

    testWidgets('from the kept copy that verified on a previous run', (tester) async {
      keptApex();
      final json = fetched();
      PrefsService.setString(PrefsKeys.catalogJson, json);
      PrefsService.setString(PrefsKeys.catalogVerified, catalogDigest(json));
      ThemeWithdrawal.atBoot();
      expect(ThemeChoice.load().theme, 'classic');
      expect(ThemeChoice.load().palette, classicOther());
      expect(list(PrefsKeys.themeSeen), seenButApex());
      expect(list(PrefsKeys.themeWithdrawnShown), {'apex'});
      expect(pendingId(), 'apex');

      // The first frame draws Classic; the dialog waits for a calm stop.
      final c = await boot(tester, catalogue: false);
      expect(c.read(activeSkinProvider).id, 'classic');
      expect(find.text('Apex was taken off'), findsOneWidget);
      await tester.tap(ok);
      await tester.pump();
      expect(PrefsService.getString(PrefsKeys.themeWithdrawnPending, ''), '');
    });

    test('a theme back in the kept copy is not taken off by a bundled copy that still has it withdrawn', () async {
      // The release carries the catalogue from when Apex was taken off; the
      // copy fetched since, signed and verified on an earlier run, has it back.
      const dir = 'test/fixtures/catalog';
      final bundled = jsonDecode(File('$dir/bundled.json').readAsStringSync()) as Map<String, Object?>;
      final withdrawnJson = jsonEncode({
        ...bundled,
        'themes': [
          for (final t in (bundled['themes']! as List).cast<Map<String, Object?>>())
            t['id'] == 'apex' ? {...t, 'withdrawn': true} : t,
        ],
      });
      final kept = File('$dir/v2.json').readAsStringSync();
      PrefsService.setString(PrefsKeys.catalogJson, kept);
      PrefsService.setString(PrefsKeys.catalogSig, File('$dir/v2.json.sig').readAsStringSync());
      PrefsService.setString(PrefsKeys.catalogVerified, catalogDigest(kept));
      keptApex();
      ThemeWithdrawal.atBoot(bundledJson: withdrawnJson);
      expect(ThemeChoice.load().theme, 'apex');

      // As main.dart starts it: the withdrawal first, before the catalogue
      // has checked the kept copy's signature.
      final c = ProviderContainer(overrides: [
        bundledCatalogProvider.overrideWithValue(withdrawnJson),
        catalogPublicKeyProvider.overrideWithValue(File('$dir/test_key.pub.b64').readAsStringSync().trim()),
        platformServiceProvider.overrideWithValue(MockPlatformService()),
      ]);
      addTearDown(c.dispose);
      c.read(themeWithdrawalProvider);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.read(catalogThemesProvider).any((t) => t['id'] == 'apex'), isFalse, reason: 'the kept copy is in use');
      expect(ThemeChoice.load().theme, 'apex');
      expect(c.read(storedThemeIdProvider), 'apex');
      expect(c.read(themeWithdrawalProvider), isNull);
      expect(AnalyticsLogger.instance.recent('theme', 'withdrawn'), isEmpty);
    });

    test('not from a kept copy never verified, nor one older than the bundled copy', () {
      keptApex();
      final json = fetched();
      PrefsService.setString(PrefsKeys.catalogJson, json);
      ThemeWithdrawal.atBoot();
      expect(ThemeChoice.load().theme, 'apex', reason: 'no mark');
      PrefsService.setString(PrefsKeys.catalogVerified, catalogDigest('$json '));
      ThemeWithdrawal.atBoot();
      expect(ThemeChoice.load().theme, 'apex', reason: 'the mark is for other bytes');
      final older = jsonEncode({...jsonDecode(json) as Map<String, Object?>, 'issued': 0});
      PrefsService.setString(PrefsKeys.catalogJson, older);
      PrefsService.setString(PrefsKeys.catalogVerified, catalogDigest(older));
      ThemeWithdrawal.atBoot();
      expect(ThemeChoice.load().theme, 'apex', reason: 'older than the bundled copy');
      expect(PrefsService.has(PrefsKeys.themeWithdrawnShown), isFalse);
    });

    test('from the bundled copy, and never for Classic', () {
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      final bundled = jsonEncode({
        ...doc,
        'themes': [
          {'id': 'classic', 'name': 'Classic', 'withdrawn': true},
          {'id': 'apex', 'name': 'Apex', 'withdrawn': true, 'minOpenDash': 40000},
        ],
      });
      ThemeChoice.defaultsFor(classicTheme).save();
      ThemeWithdrawal.atBoot(bundledJson: bundled);
      expect(PrefsService.has(PrefsKeys.themeWithdrawnShown), isFalse);
      keptApex();
      ThemeWithdrawal.atBoot(bundledJson: bundled);
      expect(ThemeChoice.load().theme, 'classic');
      expect(pendingId(), 'apex');
    });
  });
}
