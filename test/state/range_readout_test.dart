import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/battery_health.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/safe_mode/safe_mode_screen.dart';
import 'package:opendash/state/battery_health_state.dart' show customRangeBasisKey;
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/range_readout.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/widgets/gauges/battery_ring.dart';
import 'package:opendash/widgets/overlays/nav_overlay.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';
import 'package:opendash/widgets/status_bar/overlay_toolbar.dart';

class _Vehicle extends VehicleNotifier {
  void put(VehicleData Function(VehicleData v) f) => state = f(state);
}

TrueRange _tr({int stock = 100, int learned = 80, int conf = 80}) => TrueRange(
      stockRangeKm: stock,
      trueRangeKm: learned,
      confidencePercent: conf,
      kmPerPercent: 1,
      ridesUsed: conf ~/ 10,
    );

void main() {
  group('rangeReadout', () {
    RangeReadout r({bool known = true, bool limp = false, bool on = true, TrueRange? tr}) =>
        rangeReadout(known: known, limp: limp, trueRangeOn: on, trueRange: tr ?? _tr());

    test('setting off: the stock figure', () {
      expect(r(on: false), const RangeReadout(km: 100, kind: RangeKind.stock));
    });

    test('confidence gates the learned figure at 30 and the ~ at 70', () {
      expect(r(tr: _tr(conf: 29)), const RangeReadout(km: 100, kind: RangeKind.stock));
      expect(r(tr: _tr(conf: 30)), const RangeReadout(km: 80, kind: RangeKind.trueRange, approx: true, stockKm: 100));
      expect(r(tr: _tr(conf: 69)).approx, isTrue);
      expect(r(tr: _tr(conf: 70)), const RangeReadout(km: 80, kind: RangeKind.trueRange, stockKm: 100));
    });

    test('stock figure rides along only past a 10 % disagreement', () {
      expect(r(tr: _tr(learned: 90)).stockKm, isNull);
      expect(r(tr: _tr(learned: 89)).stockKm, 100);
      expect(r(tr: _tr(learned: 111)).stockKm, 100);
      expect(r(tr: _tr(stock: 0, learned: 40)).stockKm, isNull);
    });

    test('limp: the VCU figure, whatever the learned one says', () {
      expect(r(limp: true), const RangeReadout(km: 100, kind: RangeKind.limp));
      expect(r(limp: true, on: false), const RangeReadout(km: 100, kind: RangeKind.limp));
    });

    test('unknown: no figure, no ~, no stock line, caption kept', () {
      expect(r(known: false), const RangeReadout(km: null, kind: RangeKind.trueRange));
      expect(r(known: false, on: false), const RangeReadout(km: null, kind: RangeKind.stock));
      expect(r(known: false, limp: true), const RangeReadout(km: null, kind: RangeKind.limp));
    });
  });

  // The charging screen's per-mode figures take each mode's own learned
  // ratio, and the mode in use reads what the range above it reads.
  group('modeRangeScale', () {
    RangeReadout r({bool known = true, bool limp = false, bool on = true, TrueRange? tr}) =>
        rangeReadout(known: known, limp: limp, trueRangeOn: on, trueRange: tr ?? _tr());
    const ratios = {6: 0.9, 2: 0.8, 3: 0.7, 7: 1.0};
    TrueRange tr({int conf = 80}) => TrueRange(
        stockRangeKm: 100, trueRangeKm: 70, confidencePercent: conf, kmPerPercent: 1, ridesUsed: 8, ratio: 0.7, modeRatios: ratios);
    ModeRangeScale? scale({TrueRange? t, Map<int, double> basis = const {}, double soc = 0, bool peeking = false}) =>
        modeRangeScale(r(tr: t ?? tr()), trueRange: t ?? tr(), peeking: peeking, mode: DriveMode.sport, basis: basis, soc: soc);

    test('each mode takes its own ratio; the custom mode the one of the mode in use', () {
      final s = scale()!;
      expect(s.approx, isFalse);
      expect(s.shown(DriveMode.eco, 150, false), 135);
      expect(s.shown(DriveMode.normal, 133, false), 106);
      expect(s.shown(DriveMode.sport, 100, false), 70, reason: 'the range above it');
      expect(s.shown(DriveMode.hyper, 90, false), 90);
      expect(s.shown(null, 100, false), 70);
    });

    test('a stock mode reads the estimate\'s own figure for it; the custom mode the charge times its riding basis', () {
      final t = TrueRange(
          stockRangeKm: 100, trueRangeKm: 42, confidencePercent: 80, kmPerPercent: 1, ridesUsed: 8, ratio: 0.7, modeRatios: ratios, modeKm: const {3: 42});
      final s = modeRangeScale(r(tr: t), trueRange: t, peeking: false, mode: DriveMode.sport, basis: {3: 9, customRangeBasisKey: 1.0}, soc: 50)!;
      expect(s.shown(DriveMode.sport, 140, false), 42);
      expect(s.shown(null, 999, false), 35);
      expect(s.shown(DriveMode.eco, 150, false), 135, reason: 'no figure from the estimate: the scooter\'s, scaled');
    });

    test('rough: to the nearest 5 and marked', () {
      final s = scale(t: tr(conf: 40))!;
      expect(s.approx, isTrue);
      expect(s.shown(DriveMode.normal, 133, false), 105);
      expect(s.shown(DriveMode.eco, 150, false), 135);
    });

    test('miles: scaled in km, converted, rounded in miles', () {
      expect(scale()!.shown(DriveMode.normal, 150, true), 75);
      expect(scale(t: tr(conf: 40))!.shown(DriveMode.normal, 133, true), 65);
    });

    test('the VCU figures stand: off, too young, limp, unknown, no stock figure, peeking', () {
      ModeRangeScale? of(RangeReadout readout, {TrueRange? t}) =>
          modeRangeScale(readout, trueRange: t ?? tr(), peeking: false, mode: DriveMode.sport);
      expect(of(r(on: false)), isNull);
      expect(of(r(tr: _tr(conf: 29))), isNull);
      expect(of(r(limp: true)), isNull);
      expect(of(r(known: false)), isNull);
      expect(of(r(tr: _tr(stock: 0, learned: 40)), t: _tr(stock: 0, learned: 40)), isNull);
      expect(scale(peeking: true), isNull);
    });
  });

  group('VehicleData known getters', () {
    test('defaults (the mock) are known once connected', () {
      const v = VehicleData(hhmisConnected: true);
      expect([v.hhmisKnown, v.socKnown, v.rangeKnown, v.motorTempKnown, v.batteryTempKnown], everyElement(isTrue));
    });

    test('not connected or stale: nothing is known', () {
      for (final v in const [VehicleData(), VehicleData(hhmisConnected: true, hhmisStale: true)]) {
        expect([v.hhmisKnown, v.socKnown, v.rangeKnown, v.motorTempKnown, v.batteryTempKnown], everyElement(isFalse));
      }
    });

    test('each value waits for its own first arrival', () {
      const v = VehicleData(hhmisConnected: true, socSeen: false, rangeSeen: false, motorTempSeen: false, batteryTempSeen: false);
      expect(v.hhmisKnown, isTrue);
      expect(v.copyWith(socSeen: true).socKnown, isTrue);
      expect(v.copyWith(socSeen: true).rangeKnown, isFalse);
      expect(v.copyWith(rangeSeen: true).rangeKnown, isTrue);
      expect(v.copyWith(motorTempSeen: true).motorTempKnown, isTrue);
      expect(v.copyWith(motorTempSeen: true).batteryTempKnown, isFalse);
      expect(v.copyWith(batteryTempSeen: true).batteryTempKnown, isTrue);
      expect(v.copyWith(socSeen: true), isNot(v), reason: 'the flags are part of equality');
    });

    // 2026-11-29: motor temp read exactly 0 in 23,058 of 33,194 heartbeats on
    // the owner's scooter, mostly locked, and for about an hour unlocked on a
    // Gen 3: the motor controller asleep, not a 0 degC motor.
    test('a motor or MCU temperature of exactly 0 with the motor off is unknown', () {
      const v = VehicleData(hhmisConnected: true, motorTemp: 0, mcuTemp: 0, mcuTempSeen: true);
      expect((v.motorTempKnown, v.mcuTempKnown), (false, false));
      expect(v.copyWith(vehicleState: VehicleState.charging).motorTempKnown, isFalse);
      for (final s in [VehicleState.ready, VehicleState.riding]) {
        final on = v.copyWith(vehicleState: s);
        expect((on.motorTempKnown, on.mcuTempKnown), (true, true), reason: 'a real 0 degC with the motor on');
      }
      final warm = v.copyWith(motorTemp: 1, mcuTemp: 1);
      expect((warm.motorTempKnown, warm.mcuTempKnown), (true, true));
    });

    test('the sleeping placeholder raises no thermal warning, even against zero limits', () {
      const v = VehicleData(
        hhmisConnected: true, motorTemp: 0, mcuTemp: 0, mcuTempSeen: true, batteryTemp: 25,
        thermalLimits: ThermalLimits(motorWarn: 0, motorError: 0, mcuWarn: 0, mcuError: 0),
      );
      expect((v.thermalWarm, v.thermalHot), (false, false));
      final riding = v.copyWith(vehicleState: VehicleState.riding);
      expect(riding.thermalWarm, isTrue, reason: 'with the motor on the reading counts');
    });
  });

  // The seeds (100 %, 180 km, 30°, 28°) were on screen
  // until HHMIS sent the value.
  group('"—" before the value arrives', () {
    late ProviderContainer container;
    _Vehicle v() => container.read(vehicleProvider.notifier) as _Vehicle;
    Finder k(String id) => find.byKey(ValueKey(id));
    Finder dashIn(Finder f) => find.descendant(of: f, matching: find.text('—'));

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
    }

    Future<void> pumpApp(WidgetTester tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [vehicleProvider.overrideWith(_Vehicle.new)],
        child: const OpenDashApp(),
      ));
      await tester.pump();
      container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      v().setLocked(false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
    }

    void unseen() =>
        v().put((s) => s.copyWith(socSeen: false, rangeSeen: false, motorTempSeen: false, batteryTempSeen: false));
    void seen() =>
        v().put((s) => s.copyWith(socSeen: true, rangeSeen: true, motorTempSeen: true, batteryTempSeen: true));

    testWidgets('battery page: ring and range', (tester) async {
      await pumpApp(tester);
      expect(k('range-unknown'), findsNothing, reason: 'the mock shows values');
      expect(dashIn(find.byType(BatteryRing)), findsNothing);
      unseen();
      await settle(tester);
      expect(dashIn(find.byType(BatteryRing)), findsOneWidget);
      expect(k('range-unknown'), findsOneWidget);
      expect(k('battery-hot'), findsNothing);
      seen();
      await settle(tester);
      expect(k('range-unknown'), findsNothing);
      expect(dashIn(find.byType(BatteryRing)), findsNothing);
    });

    testWidgets('battery page blanks while stale too', (tester) async {
      await pumpApp(tester);
      v().put((s) => s.copyWith(hhmisStale: true));
      await settle(tester);
      expect(dashIn(find.byType(BatteryRing)), findsOneWidget);
      expect(k('range-unknown'), findsOneWidget);
    });

    testWidgets('a hot seed never tints an unknown battery temperature', (tester) async {
      await pumpApp(tester);
      v().put((s) => s.copyWith(batteryTemp: 58, batteryTempSeen: false));
      await settle(tester);
      expect(k('battery-hot'), findsNothing);
    });

    testWidgets('performance page: motor temperature', (tester) async {
      await pumpApp(tester);
      container.read(widgetPageProvider.notifier).set(1);
      await settle(tester);
      expect(dashIn(k('motor-temp')), findsNothing);
      v().put((s) => s.copyWith(motorTempSeen: false));
      await settle(tester);
      expect(dashIn(k('motor-temp')), findsOneWidget);
      expect(find.descendant(of: k('motor-temp'), matching: find.text('HOT')), findsNothing);
    });

    testWidgets('performance page: 0 degrees from a sleeping motor controller is "—"', (tester) async {
      await pumpApp(tester);
      container.read(widgetPageProvider.notifier).set(1);
      v().put((s) => s.copyWith(vehicleState: VehicleState.parked, motorTemp: 0, mcuTemp: 0, mcuTempSeen: true));
      await settle(tester);
      expect(dashIn(k('motor-temp')), findsOneWidget);
      expect(dashIn(k('mcu-temp')), findsOneWidget);
      v().put((s) => s.copyWith(vehicleState: VehicleState.ready));
      await settle(tester);
      expect(dashIn(k('motor-temp')), findsNothing);
      expect(dashIn(k('mcu-temp')), findsNothing);
    });

    testWidgets('overlay toolbar battery', (tester) async {
      await pumpApp(tester);
      container.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      expect(find.byType(OverlayToolbar), findsOneWidget);
      expect(tester.widget<Text>(k('toolbar-battery')).data, '${container.read(vehicleProvider).batterySoc}%');
      unseen();
      await settle(tester);
      expect(tester.widget<Text>(k('toolbar-battery')).data, '—');
    });

    testWidgets('diagnostics live data: SoC, range and both temperatures', (tester) async {
      await pumpApp(tester);
      container.read(settingsScreenOpenProvider.notifier).open();
      container.read(diagnosticsOpenProvider.notifier).open();
      await settle(tester);
      await tester.tap(k('diag-tab-liveData'));
      await settle(tester);
      for (final label in ['Battery SoC', 'Battery Temp', 'Range', 'Motor Temp']) {
        expect(dashIn(k('diag-$label')), findsNothing, reason: label);
      }
      unseen();
      await settle(tester);
      for (final label in ['Battery SoC', 'Battery Temp', 'Range', 'Motor Temp']) {
        expect(dashIn(k('diag-$label')), findsOneWidget, reason: label);
      }
      expect(dashIn(k('diag-Speed')), findsNothing);
    });

    testWidgets('diagnostics live data: no motor frequency row until it has read other than 0', (tester) async {
      await pumpApp(tester);
      v().put((s) => s.copyWith(liveInputs: const LiveInputs(motorCurrent: 0)));
      container.read(settingsScreenOpenProvider.notifier).open();
      container.read(diagnosticsOpenProvider.notifier).open();
      await settle(tester);
      await tester.tap(k('diag-tab-liveData'));
      await settle(tester);
      expect(find.byKey(const ValueKey('diag-Motor Current'), skipOffstage: false), findsOneWidget);
      expect(find.byKey(const ValueKey('diag-Motor Freq.'), skipOffstage: false), findsNothing);
      v().put((s) => s.copyWith(liveInputs: const LiveInputs(motorCurrent: 0, motorFrequency: 0)));
      await settle(tester);
      expect(find.byKey(const ValueKey('diag-Motor Freq.'), skipOffstage: false), findsOneWidget);
    });

    Future<void> pumpAlone(WidgetTester tester, Widget child) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [vehicleProvider.overrideWith(_Vehicle.new)],
        child: Directionality(textDirection: TextDirection.ltr, child: Center(key: const ValueKey('alone'), child: child)),
      ));
      container = ProviderScope.containerOf(tester.element(k('alone')));
      v().setConnected(true);
      await settle(tester);
    }

    testWidgets('nav overlay battery', (tester) async {
      await pumpAlone(tester, const NavOverlay());
      expect(tester.widget<Text>(k('nav-battery')).data, '${container.read(vehicleProvider).batterySoc}%');
      unseen();
      await settle(tester);
      expect(tester.widget<Text>(k('nav-battery')).data, '—');
    });

    testWidgets('safe-mode screen battery', (tester) async {
      await pumpAlone(tester, const SizedBox(width: 1280, height: 768, child: SafeModeScreen()));
      expect(find.text('${container.read(vehicleProvider).batterySoc}%'), findsOneWidget);
      unseen();
      await settle(tester);
      expect(find.text('${container.read(vehicleProvider).batterySoc}%'), findsNothing);
      expect(find.text('—'), findsOneWidget);
    });

    testWidgets('BatteryRing with no SOC is an empty ring', (tester) async {
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: BatteryRing(soc: null, accent: Color(0xFF00FF00))),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('—'), findsOneWidget);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('DataCard with known: false shows a dash, not the value', (tester) async {
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: DataCard(label: 'Motor temp', value: 30, unit: '°C', known: false)),
      ));
      expect(find.text('—'), findsOneWidget);
      expect(find.text('30'), findsNothing);
    });
  });
}
