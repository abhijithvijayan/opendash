import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/state/usage_ping.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/accepted_terms.dart';
import '../helpers/apex.dart';

/// The mock with HHMIS as its declared source, so its data can go stale.
class _Backed extends VehicleNotifier {
  @override
  VehicleData build() => super.build().copyWith(hhmisBacked: true, hhmisConnected: true);
  void stale(bool on) => state = state.copyWith(hhmisStale: on);
}

Future<ProviderContainer> boot(WidgetTester tester, {List<Map<String, Object?>>? themes}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [if (themes != null) catalogThemesProvider.overrideWithValue(themes)],
    child: const OpenDashApp(),
  ));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier)
    ..setLocked(false)
    ..setVehicleState(VehicleState.ready);
  await tester.pump(const Duration(seconds: 6));
  return c;
}

String storedTheme() => jsonDecode(PrefsService.getString(PrefsKeys.themeChoice, '{}'))['theme'] as String;

Map<String, Object?> lastReverted() => AnalyticsLogger.instance.recent('theme', 'reverted').last['data']! as Map<String, Object?>;

void main() {
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  testWidgets('no answer goes back after 30 s, and nothing was stored', (tester) async {
    expect(ThemeTrialNotifier.length, 30);
    final c = await boot(tester);
    c.read(themeProvider.notifier).setTheme(DashTheme.ember);
    expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isTrue);
    await tester.pump();
    expect(c.read(activeSkinProvider).id, 'apex');
    expect(c.read(shownThemeProvider), apexNight);
    expect(find.byKey(const ValueKey('theme-trial-bar')), findsOneWidget);
    await tester.pump(const Duration(seconds: 29));
    expect(c.read(activeSkinProvider).id, 'apex');
    expect(find.text('Keep saves it. Otherwise Classic returns in 1 s.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(c.read(activeSkinProvider).id, 'classic');
    expect(c.read(shownThemeProvider), DashTheme.ember);
    expect(storedTheme(), 'classic');
    expect(lastReverted(), {'theme': 'apex', 'reason': 'timeout'});
  });

  group('the bar drains as a timer', () {
    final progress = find.byKey(const ValueKey('theme-trial-progress'));
    double left(WidgetTester tester) => tester.widget<FractionallySizedBox>(progress).widthFactor!;

    testWidgets('smoothly, between the seconds, and with the seconds still shown', (tester) async {
      final c = await boot(tester);
      c.read(themeTrialProvider.notifier).start('apex', source: 'test');
      await tester.pump();
      expect(left(tester), closeTo(1, 0.01));
      expect(find.text('Keep saves it. Otherwise Classic returns in 30 s.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 7500));
      expect(left(tester), closeTo(0.75, 0.01));
      await tester.pump(const Duration(milliseconds: 7500));
      expect(left(tester), closeTo(0.5, 0.01));
      expect(find.text('Keep saves it. Otherwise Classic returns in 15 s.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 14500));
      expect(left(tester), closeTo(1 / 60, 0.01));
    });

    for (final (end, how) in [
      ('kept', (WidgetTester t, ProviderContainer c) => t.tap(find.byKey(const ValueKey('theme-trial-keep')))),
      ('sent back', (WidgetTester t, ProviderContainer c) => t.tap(find.byKey(const ValueKey('theme-trial-back')))),
      ('ended by a lock', (WidgetTester t, ProviderContainer c) async => c.read(vehicleProvider.notifier).setLocked(true)),
      ('ended on the move', (WidgetTester t, ProviderContainer c) async => c.read(vehicleProvider.notifier)
        ..setSideStand(false)
        ..setSpeed(4)),
    ]) {
      testWidgets('and stops when $end', (tester) async {
        final c = await boot(tester);
        c.read(themeTrialProvider.notifier).start('apex', source: 'test');
        await tester.pump(const Duration(seconds: 5));
        final before = left(tester);
        expect(before, lessThan(1));
        await how(tester, c);
        await tester.pump();
        expect(c.read(themeTrialProvider), isNull);
        expect(progress, findsNothing);
        // A new trial starts full, not where the last one stopped.
        if (end == 'ended on the move') {
          c.read(vehicleProvider.notifier).setSpeed(0);
          c.read(vehicleProvider.notifier).setSideStand(true);
        } else if (end == 'ended by a lock') {
          c.read(vehicleProvider.notifier).setLocked(false);
        }
        await tester.pump(const Duration(seconds: 6));
        final again = end == 'kept' ? 'classic' : 'apex';
        expect(c.read(themeTrialProvider.notifier).start(again, source: 'test'), isTrue, reason: end);
        await tester.pump();
        expect(left(tester), closeTo(1, 0.01));
      });
    }
  });

  testWidgets('setting off goes back at once', (tester) async {
    final c = await boot(tester);
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    c.read(vehicleProvider.notifier)
      ..setSideStand(false)
      ..setSpeed(4);
    await tester.pump();
    expect(c.read(themeTrialProvider), isNull);
    expect(c.read(activeSkinProvider).id, 'classic');
    expect(lastReverted()['reason'], 'moving');
    final said = <String>[];
    c.listen(toastProvider, (_, t) {
      if (t != null) said.add(t.message);
    });
    await tester.pump(const Duration(seconds: 1));
    expect(said, isNot(contains('Theme trial ended: Classic is back')), reason: 'not said on the move');
    c.read(vehicleProvider.notifier)
      ..setSpeed(0)
      ..setSideStand(true);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(said, contains('Theme trial ended: Classic is back'), reason: 'said at the next stop');
  });

  // The owner's log, 2026-12-22: four trials of six ended within 25 ms of
  // starting, standing still, because the scooter's data read as stale for
  // a few milliseconds after an install had held the dashboard.
  test('a speed that is only unvouched for a moment does not end a trial; one that stays so does', () {
    fakeAsync((async) {
      final v = _Backed();
      final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(() => v)]);
      addTearDown(c.dispose);
      c.listen(themeTrialProvider, (_, _) {});
      c.listen(toastProvider, (_, _) {});
      v
        ..setLocked(false)
        ..setVehicleState(VehicleState.parked);
      async.elapse(const Duration(seconds: 3));
      expect(c.read(vehicleProvider).provenStopped, isTrue);
      expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isTrue);

      v.stale(true);
      async.elapse(const Duration(milliseconds: 10));
      expect(c.read(vehicleProvider).provenStopped, isFalse);
      expect(c.read(themeTrialProvider)?.to, 'apex', reason: 'not ended on the instant');
      v.stale(false);
      async.elapse(ThemeTrialNotifier.unsureFor + const Duration(seconds: 1));
      expect(c.read(themeTrialProvider)?.to, 'apex', reason: 'it came back in time');
      expect(AnalyticsLogger.instance.recent('theme', 'reverted'), isEmpty);

      v.stale(true);
      async.elapse(ThemeTrialNotifier.unsureFor - const Duration(milliseconds: 100));
      expect(c.read(themeTrialProvider)?.to, 'apex');
      async.elapse(const Duration(milliseconds: 200));
      expect(c.read(themeTrialProvider), isNull, reason: 'unknown for that long is taken as moving');
      expect(lastReverted()['reason'], 'moving');
    });
  });

  test('a speed above zero ends a trial at once, vouched for or not', () {
    fakeAsync((async) {
      final v = _Backed();
      final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(() => v)]);
      addTearDown(c.dispose);
      c.listen(themeTrialProvider, (_, _) {});
      c.listen(toastProvider, (_, _) {});
      v
        ..setLocked(false)
        ..setVehicleState(VehicleState.parked);
      async.elapse(const Duration(seconds: 3));
      c.read(themeTrialProvider.notifier).start('apex', source: 'test');
      v
        ..setSideStand(false)
        ..setSpeed(4);
      async.flushMicrotasks();
      expect(c.read(themeTrialProvider), isNull);
      expect(lastReverted()['reason'], 'moving');
    });
  });

  testWidgets('locking goes back at once', (tester) async {
    final c = await boot(tester);
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    c.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump();
    expect(c.read(themeTrialProvider), isNull);
    expect(lastReverted()['reason'], 'locked');
  });

  testWidgets('a trial cannot start on the move', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier)
      ..setSideStand(false)
      ..setSpeed(20);
    await tester.pump();
    expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isFalse);
    expect(c.read(activeSkinProvider).id, 'classic');
  });

  testWidgets('Keep stores it; it survives a restart; going back to Classic finds the palette as it was', (tester) async {
    // Under Auto a kept theme takes the sun's side: these run at night.
    final night = DateTime(2026, 1, 1, 21);
    final clock = AutoThemeScheduler.clock;
    TrustedClock.wall = () => night;
    AutoThemeScheduler.clock = () => night;
    addTearDown(TrustedClock.resetForTest);
    // Back to the suite's noon, not the wall clock: the tests after this
    // one failed after sunset.
    addTearDown(() => AutoThemeScheduler.clock = clock);
    final c = await boot(tester);
    c.read(themeProvider.notifier).setTheme(DashTheme.neonPulse);
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('theme-trial-keep')));
    await tester.pump();
    expect(storedTheme(), 'apex');
    expect(c.read(activeSkinProvider).id, 'apex');
    expect(c.read(themeProvider), apexNight);
    expect(AnalyticsLogger.instance.recent('theme', 'kept').single['data'], {'theme': 'apex', 'from': 'classic'});

    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(activeSkinProvider).id, 'apex');
    expect(again.read(shownThemeProvider), apexNight);

    c.read(themeTrialProvider.notifier).start('classic', source: 'test');
    await tester.pump();
    c.read(themeTrialProvider.notifier).keep();
    await tester.pump();
    expect(c.read(themeProvider), DashTheme.neonPulse);
  });

  testWidgets('Apex is light by day and dark at night, as Classic is', (tester) async {
    // Under Auto a kept theme takes the sun's side: these run at night.
    final night = DateTime(2026, 1, 1, 21);
    final clock = AutoThemeScheduler.clock;
    TrustedClock.wall = () => night;
    AutoThemeScheduler.clock = () => night;
    addTearDown(TrustedClock.resetForTest);
    // Back to the suite's noon, not the wall clock: the tests after this
    // one failed after sunset.
    addTearDown(() => AutoThemeScheduler.clock = clock);
    final c = await boot(tester);
    // Parked: an automatic switch waits for the motor to be off.
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await tester.pump();
    final auto = c.read(autoThemeProvider.notifier);
    auto.evaluate(const TimeOfDay(hour: 21, minute: 0));
    await tester.pump();
    expect(c.read(themeProvider).isLight, isFalse);
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    c.read(themeTrialProvider.notifier).keep();
    await tester.pump();
    expect(c.read(themeProvider), apexNight);
    expect(c.read(dayNightStylesProvider), (day: apexDay, night: apexNight));
    auto.evaluate(const TimeOfDay(hour: 9, minute: 0));
    await tester.pump();
    expect(c.read(themeProvider), apexDay);
    expect(c.read(shownThemeProvider), apexDay);
    auto.evaluate(const TimeOfDay(hour: 21, minute: 0));
    await tester.pump();
    expect(c.read(themeProvider), apexNight);
    auto.evaluate(const TimeOfDay(hour: 9, minute: 0));
    await tester.pump();
    expect(c.read(themeProvider), apexDay);
  });

  testWidgets('by day a trial and a Keep show Apex light, not Apex at night', (tester) async {
    final c = await boot(tester);
    expect(c.read(themeProvider).isLight, isTrue, reason: 'a fresh install starts on Light');
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    await tester.pump();
    expect(c.read(shownThemeProvider), apexDay);
    c.read(themeTrialProvider.notifier).keep();
    await tester.pump();
    expect(c.read(themeProvider), apexDay);
    expect(c.read(shownThemeProvider), apexDay);
    expect(c.read(dayNightStylesProvider), (day: apexDay, night: apexNight));
  });

  testWidgets('Apex kept before it had a day palette reads its day palette now', (tester) async {
    SharedPreferences.setMockInitialValues({...acceptedTerms, 
      PrefsKeys.themeChoice: jsonEncode({
        'v': 1,
        'theme': 'apex',
        'palette': 'apex',
        'day': null,
        'night': 'apex',
        'overrides': {'accents': {}},
        'others': {
          'classic': {'v': 1, 'theme': 'classic', 'palette': 'light', 'day': 'light', 'night': 'dark', 'overrides': {'accents': {}}},
        },
      }),
    });
    await PrefsService.init();
    final c = await boot(tester);
    expect(c.read(dayNightStylesProvider), (day: apexDay, night: apexNight));
    c.read(autoThemeProvider.notifier).evaluate(const TimeOfDay(hour: 9, minute: 0));
    await tester.pump();
    expect(c.read(themeProvider), apexDay);
  });

  testWidgets('on the charger by day Apex keeps its day palette, as Classic does', (tester) async {
    final c = await boot(tester);
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    c.read(themeTrialProvider.notifier).keep();
    await tester.pump();
    expect(c.read(themeProvider), apexDay);
    c.read(vehicleProvider.notifier)
      ..setBattery(42)
      ..setCharging(true);
    await tester.pump(const Duration(seconds: 2));
    expect(c.read(shownThemeProvider), apexDay);
  });

  testWidgets('the weekly count names the kept theme, never one on trial', (tester) async {
    final c = await boot(tester);
    String sent() => (c.read(usagePingProvider.notifier).companionConfig()['payload']! as Map)['theme'] as String;
    c.read(themeTrialProvider.notifier).start('apex', source: 'test');
    await tester.pump();
    expect(sent(), 'classic');
    c.read(themeTrialProvider.notifier).keep();
    await tester.pump();
    expect(sent(), 'apex');
  });

  group('refused: a withdrawn theme, or one off the rider\'s channel', () {
    List<Object?> refused() => [for (final e in AnalyticsLogger.instance.recent('theme', 'refused')) e['data']];

    testWidgets('off the channel', (tester) async {
      final c = await boot(tester, themes: const [
        {'id': 'apex', 'name': 'Apex', 'channel': 'beta', 'minOpenDash': 40001},
      ]);
      expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isFalse);
      expect(c.read(themeTrialProvider), isNull);
      expect(refused(), [
        {'theme': 'apex', 'reason': 'channel'},
      ]);
      c.read(otaProvider.notifier).setBeta(true);
      expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isTrue);
    });

    testWidgets('on a channel this build does not know, even for a beta rider', (tester) async {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      final c = await boot(tester, themes: const [
        {'id': 'apex', 'name': 'Apex', 'channel': 'nightly'},
      ]);
      expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isFalse);
      expect(refused(), [
        {'theme': 'apex', 'reason': 'channel'},
      ]);
    });

    testWidgets('withdrawn', (tester) async {
      final c = await boot(tester, themes: const [
        {'id': 'apex', 'name': 'Apex', 'withdrawn': true},
      ]);
      expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isFalse);
      expect(c.read(themeTrialProvider), isNull);
      expect(refused(), [
        {'theme': 'apex', 'reason': 'withdrawn'},
      ]);
    });

    testWidgets('for a newer OpenDash', (tester) async {
      BuildInfo.number = 40000;
      addTearDown(() => BuildInfo.number = null);
      final c = await boot(tester, themes: const [
        {'id': 'apex', 'name': 'Apex', 'minOpenDash': 40001},
      ]);
      expect(c.read(themeTrialProvider.notifier).start('apex', source: 'test'), isFalse);
      expect(refused(), [
        {'theme': 'apex', 'reason': 'build'},
      ]);
    });

    testWidgets('a rider who left beta on a beta theme can still try Classic', (tester) async {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      final c = await boot(tester, themes: const [
        {'id': 'apex', 'name': 'Apex', 'channel': 'beta', 'minOpenDash': 40001},
      ]);
      c.read(themeTrialProvider.notifier).start('apex', source: 'test');
      c.read(themeTrialProvider.notifier).keep();
      c.read(otaProvider.notifier).setBeta(false);
      expect(c.read(themeTrialProvider.notifier).start('classic', source: 'test'), isTrue);
      expect(refused(), isEmpty);
    });
  });
}
