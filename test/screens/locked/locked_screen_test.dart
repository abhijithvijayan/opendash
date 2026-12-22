import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/backup_controls.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/battery_health.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/state/battery_health_state.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/last_known.dart';
import 'package:opendash/state/passcode_state.dart';
import 'package:opendash/state/range_readout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';

class _Seen extends LastKnownNotifier {
  @override
  LastKnown build() => const LastKnown(soc: 66, rangeKm: 81, odometer: 1234);
}

class _Vehicle extends VehicleNotifier {
  void put(VehicleData Function(VehicleData v) f) => state = f(state);
}

void main() {
  late ProviderContainer container;
  _Vehicle v() => container.read(vehicleProvider.notifier) as _Vehicle;
  Finder k(String id) => find.byKey(ValueKey(id));
  String text(WidgetTester tester, String id) => tester.widget<Text>(k(id)).data!;
  Color? color(WidgetTester tester, String id) => tester.widget<Text>(k(id)).style!.color;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> pumpLocked(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [vehicleProvider.overrideWith(_Vehicle.new)],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LockedScreen), findsOneWidget);
  }

  testWidgets('delete takes one digit on a tap and the whole entry on a hold', (tester) async {
    await pumpLocked(tester);
    final keypad = find.byType(Keypad);
    Finder key(Finder matching) => find.descendant(of: keypad, matching: matching);
    final delete = key(find.byIcon(Icons.backspace_outlined));
    int filled() => tester.widget<PinDots>(find.byType(PinDots)).filled;
    final attempts = container.read(passcodeProvider).attemptsRemaining;

    for (final digit in ['1', '2', '3', '4']) {
      await tester.tap(key(find.text(digit)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(filled(), 4);
    await tester.tap(delete);
    await tester.pump(const Duration(milliseconds: 100));
    expect(filled(), 3);

    final hold = await tester.startGesture(tester.getCenter(delete));
    await tester.pump(const Duration(milliseconds: 600));
    expect(filled(), 0);
    await hold.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(filled(), 0);
    await tester.tap(key(find.text('5')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(filled(), 1);
    expect(container.read(passcodeProvider).attemptsRemaining, attempts);
  });

  void setTrueRange(bool on) =>
      container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.predictedRange, on);

  // 0.5 km per percent where the scooter predicted 0.625: the learned range
  // is 0.8 of the scooter's. Four rides are past the evidence floor (20 km),
  // two are not.
  void seed(int rides) => container.read(batteryHealthProvider.notifier).seedSegments([
        for (var i = 0; i < rides; i++)
          RideSegment(
            startSoc: 90,
            endSoc: 72,
            startOdometer: i * 9,
            endOdometer: i * 9 + 9,
            driveMode: 2,
            avgTempC: 30,
            timestamp: i,
            stockKmPerPercent: 0.625,
          ),
      ]);

  group('the handlebar left free at a lock', () {
    testWidgets('said, with Lock handlebar, while the handlebar lock check is on (the default)', (tester) async {
      await pumpLocked(tester);
      expect(container.read(handlebarLockCheckProvider), isTrue);
      v().put((d) => d.copyWith(handlebarFree: true, hhmisConnected: true));
      await settle(tester);
      expect(k('lock-handlebar-key'), findsOneWidget);
      expect(find.textContaining('Turn it fully left'), findsOneWidget);
    });

    testWidgets('neither line nor key with the check off, for a broken handlebar lock', (tester) async {
      await pumpLocked(tester);
      container.read(handlebarLockCheckProvider.notifier).set(false);
      v().put((d) => d.copyWith(handlebarFree: true, hhmisConnected: true));
      await settle(tester);
      expect(k('lock-handlebar-key'), findsNothing);
      expect(find.textContaining('Turn it fully left'), findsNothing);
      expect(find.byType(Keypad), findsOneWidget, reason: 'the lock screen is otherwise the same');
    });
  });

  // A display woken while the scooter sleeps: stock shows nothing to press.
  testWidgets('asleep: black, no keypad, a touch shows how to get out', (tester) async {
    await pumpLocked(tester);
    v().put((d) => d.copyWith(scooterAsleep: true));
    await settle(tester);
    expect(k('lock-asleep'), findsOneWidget);
    expect(k('lock-soc'), findsNothing);
    final hint = find.text('The scooter is asleep');
    double opacity() => tester.widget<AnimatedOpacity>(find.ancestor(of: hint, matching: find.byType(AnimatedOpacity))).opacity;
    expect(opacity(), 0);
    await tester.tap(k('lock-asleep'));
    await settle(tester);
    expect(opacity(), greaterThan(0));
    await tester.pump(AsleepLockView.hintFor);
    expect(opacity(), 0);
    v().put((d) => d.copyWith(scooterAsleep: false));
    await settle(tester);
    expect(k('lock-soc'), findsOneWidget);
  });

  // 2026-11-28: the VCU in standby with the display still on. The keypad
  // would take a PIN that unlocks nothing, so the rest view stands in, and
  // says what to do without waiting for a touch.
  for (final theme in [DashTheme.light, DashTheme.dark]) {
    testWidgets('standby with the display on (${theme.name}): no keypad, the way out is on screen', (tester) async {
      await pumpLocked(tester);
      container.read(themeProvider.notifier).setTheme(theme);
      await settle(tester);
      v().lockRest.value = LockRest.standby;
      v().put((d) => d.copyWith(scooterAsleep: true));
      await settle(tester);
      expect(k('lock-asleep'), findsOneWidget);
      expect(find.byType(Keypad), findsNothing);
      final title = find.text('The scooter is asleep');
      final how = find.text('Wake it, or touch to enter your passcode');
      expect(tester.widget<AnimatedOpacity>(find.ancestor(of: title, matching: find.byType(AnimatedOpacity))).opacity, 1);
      for (final f in [title, how]) {
        expect(tester.widget<Text>(f).style!.fontSize, greaterThanOrEqualTo(18));
      }

      v().lockRest.value = LockRest.chargeDone;
      await settle(tester);
      const done = 'Charging finished · the scooter is resting';
      expect(find.text(done), findsOneWidget);
      expect(how, findsOneWidget);
      expect(tester.widget<Text>(find.text(done)).style!.fontSize, greaterThanOrEqualTo(18));

      // Never a dead end: a touch brings the keypad back.
      await tester.tap(k('lock-asleep'));
      await settle(tester);
      expect(k('lock-asleep'), findsNothing);
      expect(find.byType(Keypad), findsOneWidget);
      expect(container.read(vehicleProvider).scooterAsleep, isFalse);
      expect(v().lockRest.value, isNull);
    });
  }

  group('lock-screen range', () {
    testWidgets('setting off: stock range, "km range"', (tester) async {
      await pumpLocked(tester);
      seed(8);
      setTrueRange(false);
      await settle(tester);
      expect(text(tester, 'lock-range'), '${container.read(vehicleProvider).range}');
      expect(text(tester, 'lock-range-caption'), 'km range');
    });

    testWidgets('setting on, confidence >= 70: the learned range, exact, captioned "range"', (tester) async {
      await pumpLocked(tester);
      seed(8);
      await settle(tester);
      final tr = container.read(trueRangeProvider);
      expect(tr.confidencePercent, 100);
      expect(tr.trueRangeKm, isNot(tr.stockRangeKm));
      expect(text(tester, 'lock-range'), '${tr.trueRangeKm}');
      expect(text(tester, 'lock-range-caption'), 'km range');
      expect(color(tester, 'lock-range'), DashColors.bone);
    });

    testWidgets('confidence 30-69: the learned range, rounded to 5 and dimmed, no symbol', (tester) async {
      await pumpLocked(tester);
      seed(4);
      await settle(tester);
      final tr = container.read(trueRangeProvider);
      expect(tr.confidencePercent, 54);
      expect(text(tester, 'lock-range'), '${(tr.trueRangeKm / 5).round() * 5}');
      expect(color(tester, 'lock-range'), DashColors.ash);
      expect(find.text('~'), findsNothing);
      expect(text(tester, 'lock-range-caption'), 'km range');
    });

    testWidgets('confidence < 30: stock range', (tester) async {
      await pumpLocked(tester);
      seed(2);
      await settle(tester);
      expect(container.read(trueRangeProvider).confidencePercent, 27);
      expect(text(tester, 'lock-range'), '${container.read(vehicleProvider).range}');
      expect(text(tester, 'lock-range-caption'), 'km range');
    });

    // 0x6F4 word 0 is the Eco range, so limp shows the VCU's
    // own figure, never the learned one and never the Eco word.
    testWidgets('limp: the VCU range in critical, "km limp"', (tester) async {
      await pumpLocked(tester);
      seed(8);
      v().setLimpMode(true);
      v().put((s) => s.copyWith(rangeEcoCan: 7));
      await settle(tester);
      expect(text(tester, 'lock-range'), '${container.read(vehicleProvider).range}');
      expect(text(tester, 'lock-range-caption'), 'km limp');
      expect(color(tester, 'lock-range'), DashColors.critical);
      expect(color(tester, 'lock-range-caption'), DashColors.critical);
    });

    testWidgets('no "Stock:" sub-line, even when true and stock disagree', (tester) async {
      await pumpLocked(tester);
      seed(8);
      await settle(tester);
      expect(container.read(rangeReadoutProvider).stockKm, isNotNull);
      expect(find.textContaining('Stock:'), findsNothing);
    });

    testWidgets('unlocking shows the same figure on the home battery page', (tester) async {
      await pumpLocked(tester);
      seed(4);
      await settle(tester);
      final onLock = text(tester, 'lock-range');
      v().setLocked(false);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(find.byType(LockedScreen), findsNothing);
      expect(find.descendant(of: find.byType(BatteryPage), matching: find.text(onLock)), findsOneWidget);
      expect(tester.widget<Text>(k('range-caption')).data, 'range');
    });

    testWidgets('miles: converted figure and "mi" caption', (tester) async {
      await pumpLocked(tester);
      setTrueRange(false);
      v().put((s) => s.copyWith(range: 161));
      container.read(useMilesProvider.notifier).set(true);
      await settle(tester);
      expect(text(tester, 'lock-range'), '100');
      expect(text(tester, 'lock-range-caption'), 'mi range');
    });
  });

  group('lock-screen "—"', () {
    testWidgets('stale data blanks SOC and range, and they return with data', (tester) async {
      await pumpLocked(tester);
      await settle(tester);
      expect(text(tester, 'lock-soc'), '${container.read(vehicleProvider).batterySoc}');
      v().put((s) => s.copyWith(hhmisStale: true));
      await settle(tester);
      expect(text(tester, 'lock-soc'), '—');
      expect(text(tester, 'lock-range'), '—');
      v().put((s) => s.copyWith(hhmisStale: false));
      await settle(tester);
      expect(text(tester, 'lock-soc'), '${container.read(vehicleProvider).batterySoc}');
      expect(text(tester, 'lock-range'), isNot('—'));
    });

    testWidgets('connected but SOC / range not received yet: each blank on its own', (tester) async {
      await pumpLocked(tester);
      v().put((s) => s.copyWith(socSeen: false, rangeSeen: false));
      await settle(tester);
      expect(text(tester, 'lock-soc'), '—');
      expect(text(tester, 'lock-range'), '—');
      v().put((s) => s.copyWith(socSeen: true));
      await settle(tester);
      expect(text(tester, 'lock-soc'), '${container.read(vehicleProvider).batterySoc}');
      expect(text(tester, 'lock-range'), '—', reason: 'range has still not arrived');
    });
  });

  group('passcode connection readiness', () {
    testWidgets('disconnected HHMIS disables the keypad until it reconnects', (tester) async {
      await pumpLocked(tester);
      v().put((d) => d.copyWith(hhmisBacked: true, hhmisConnected: false));
      await settle(tester);

      expect(tester.widget<Keypad>(find.byType(Keypad)).enabled, isFalse);
      expect(find.text('Wake or connect the scooter'), findsOneWidget);

      v().put((d) => d.copyWith(hhmisConnected: true));
      await settle(tester);
      expect(tester.widget<Keypad>(find.byType(Keypad)).enabled, isTrue);
      expect(find.text('Wake or connect the scooter'), findsNothing);
    });

    testWidgets('stale HHMIS clears entered digits and disables the keypad', (tester) async {
      await pumpLocked(tester);
      v().put((d) => d.copyWith(hhmisBacked: true, hhmisConnected: true));
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(Keypad), matching: find.text('1')));
      await settle(tester);
      expect(container.read(passcodeProvider).enteredDigits, [1]);

      v().put((d) => d.copyWith(hhmisStale: true));
      await settle(tester);
      expect(tester.widget<Keypad>(find.byType(Keypad)).enabled, isFalse);
      expect(find.text('Wake or connect the scooter'), findsOneWidget);
      expect(container.read(passcodeProvider).enteredDigits, isEmpty);

      v().put((d) => d.copyWith(hhmisStale: false));
      await settle(tester);
      expect(tester.widget<Keypad>(find.byType(Keypad)).enabled, isTrue);
    });
  });

  testWidgets('charging decimals are opt-in on the lock screen', (tester) async {
    await pumpLocked(tester);
    v().put((s) => s.copyWith(
          isCharging: true,
          vehicleState: VehicleState.charging,
          chargingState: ChargingState.charging,
          batterySoc: 83,
          rawBatterySoc: 82.6,
          socSeen: true,
          hhmisConnected: true,
        ));
    await settle(tester);
    expect(text(tester, 'lock-soc'), '83');
    expect(find.text('.6'), findsNothing);

    container.read(chargingPercentDecimalProvider.notifier).set(true);
    await settle(tester);
    expect(text(tester, 'lock-soc'), '82');
    expect(find.text('.6'), findsOneWidget);
  });

  // Audit 2026-11-29: "—" for 45 and 66 minutes after a restart while the
  // scooter slept. The last values seen stand in, dimmed.
  group('last values seen', () {
    Future<void> pumpWithSeen(WidgetTester tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [vehicleProvider.overrideWith(_Vehicle.new), lastKnownProvider.overrideWith(_Seen.new)],
        child: const OpenDashApp(),
      ));
      await tester.pump();
      container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('lock screen shows them dimmed until live data lands', (tester) async {
      await pumpWithSeen(tester);
      setTrueRange(false);
      v().put((s) => s.copyWith(socSeen: false, rangeSeen: false, batterySoc: 40, range: 50));
      await settle(tester);
      expect(text(tester, 'lock-soc'), '66');
      expect(color(tester, 'lock-soc'), DashColors.ash);
      expect(text(tester, 'lock-range'), '81');
      expect(color(tester, 'lock-range'), DashColors.ash);
      expect(container.read(vehicleProvider).socKnown, isFalse, reason: 'shown, never a reading');
      v().put((s) => s.copyWith(socSeen: true, rangeSeen: true));
      await settle(tester);
      expect(text(tester, 'lock-soc'), '40');
      expect(color(tester, 'lock-soc'), DashColors.bone);
      expect(text(tester, 'lock-range'), '50');
      expect(color(tester, 'lock-range'), DashColors.bone);
    });
  });
}
