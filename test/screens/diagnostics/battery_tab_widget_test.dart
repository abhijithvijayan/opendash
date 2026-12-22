import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/battery_diagnostics.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/screens/diagnostics/battery_tab.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/services/diagnostics_methods.dart';
import 'package:opendash/state/charge_energy_state.dart';
import 'package:opendash/state/diagnostics_absent.dart';

class _Fixed extends BatteryDiagnosticsNotifier {
  _Fixed(this.d);
  final BatteryDiagnostics d;
  @override
  BatteryDiagnostics build() => d;
}

/// The battery tab over a pack the test states, not the mock's.
void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));
  bool has(Finder of, String text) => find.descendant(of: of, matching: find.textContaining(text)).evaluate().isNotEmpty;

  Future<void> pumpTab(WidgetTester tester, BatteryDiagnostics d, {bool measured = true}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        batteryDiagnosticsProvider.overrideWith(() => _Fixed(d)),
        if (!measured) measuredCapacityProvider.overrideWithValue(null),
      ],
      child: const MaterialApp(home: Scaffold(body: BatteryTab())),
    ));
    container = ProviderScope.containerOf(tester.element(find.byType(BatteryTab)));
    // The peaks are learned from a state as it is set, not from the first one built.
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump();
  }

  BatteryDiagnostics pack({int? rate, int? etaFast, int? etaSlow, int? fast80, int? slow80, int? cycles, double? usableAh}) => BatteryDiagnostics.compute(
        cellVoltages: List.filled(14, 3.9),
        temps: const [],
        chargingRatePercent: rate,
        etaFastToFullMin: etaFast,
        etaSlowToFullMin: etaSlow,
        etaFastTo80Min: fast80,
        etaSlowTo80Min: slow80,
        cycleCount: cycles,
        usableAh: usableAh,
        cellsInSeries: usableAh == null ? null : 14,
        cellsInParallel: usableAh == null ? null : 16,
      );

  group('capacity tile', () {
    testWidgets('the battery\'s own figure is the design capacity, and says so', (tester) async {
      await pumpTab(tester, pack(usableAh: 69.12), measured: false);
      expect(has(k('diag-capacity'), 'Usable'), isTrue);
      expect(has(k('diag-capacity'), '14S16P'), isTrue);
      expect(has(k('diag-capacity'), '69 Ah') && has(k('diag-capacity'), '≈ 3.5 kWh'), isTrue, reason: "the battery's amp-hours, the kWh an estimate");
      expect(find.textContaining('Capacity (BMS)'), findsNothing);
      await tester.tap(k('diag-capacity'));
      await tester.pumpAndSettle();
      expect(find.textContaining('does not change as the pack ages'), findsOneWidget);
    });

    testWidgets('a measured capacity takes its place', (tester) async {
      await pumpTab(tester, pack(usableAh: 69.12));
      expect(has(k('diag-capacity'), 'from your charges · 14S16P'), isTrue);
      expect(has(k('diag-capacity'), '69 Ah'), isFalse);
      await tester.tap(k('diag-capacity'));
      await tester.pumpAndSettle();
      expect(find.textContaining('measured over your own charges'), findsOneWidget);
    });
  });

  group('charge cycles tile', () {
    // The mock: 12,408 km, 180 km of range.
    testWidgets('shown when the odometer allows the count', (tester) async {
      await pumpTab(tester, pack(cycles: 312));
      expect(has(k('diag-cycles'), '312'), isTrue);
    });

    testWidgets('gone when it does not', (tester) async {
      await pumpTab(tester, pack(cycles: 9));
      expect(k('diag-cycles'), findsNothing, reason: '1,379 km a cycle');
    });
  });

  // A rider, 2026-12: "12%" here under a status bar at "11.3%".
  testWidgets('Charge shows the tenth when the rider asked for tenths, as every other battery figure', (tester) async {
    await pumpTab(tester, pack());
    container.read(vehicleProvider.notifier)
      ..setBattery(12)
      ..setConnected(true);
    await tester.pump();
    expect(has(k('diag-charge'), '12%'), isTrue);
    container.read(chargingPercentDecimalProvider.notifier).set(true);
    await tester.pump();
    expect(has(k('diag-charge'), '11.3%'), isTrue);
    expect(has(k('diag-charge'), '12%'), isFalse);
  });

  group('charge rate row', () {
    testWidgets('no rate tile for a zero rate; the times for the charger plugged in stay', (tester) async {
      await pumpTab(tester, pack(rate: 0, etaFast: 95, etaSlow: 210, fast80: 40, slow80: 140));
      container.read(vehicleProvider.notifier)
        ..setBattery(60)
        ..setCharging(true);
      await tester.pump();
      expect(k('diag-charge-rate'), findsNothing);
      expect(has(k('diag-eta-80'), '2h 20m'), isTrue, reason: 'a home charger: the slow estimates');
      expect(has(k('diag-eta-full'), '3h 30m'), isTrue);
      container.read(vehicleProvider.notifier).setHyperCharger(true);
      await tester.pump();
      expect(has(k('diag-eta-80'), '40m'), isTrue, reason: 'a hypercharger: the fast ones');
      expect(has(k('diag-eta-full'), '1h 35m'), isTrue);
    });

    testWidgets('no time to 80 % once past it', (tester) async {
      await pumpTab(tester, pack(rate: 0, etaFast: 95, etaSlow: 210, fast80: 0, slow80: 0));
      container.read(vehicleProvider.notifier)
        ..setBattery(86)
        ..setCharging(true);
      await tester.pump();
      expect(k('diag-eta-80'), findsNothing);
      expect(has(k('diag-eta-full'), '3h 30m'), isTrue);
    });

    testWidgets('the rate shows while charging and goes when the charger does', (tester) async {
      await pumpTab(tester, pack(rate: 45, etaFast: 95, etaSlow: 210));
      expect(k('diag-charge-rate'), findsNothing, reason: 'not charging');
      container.read(vehicleProvider.notifier).setCharging(true);
      await tester.pump();
      expect(has(k('diag-charge-rate'), '45%'), isTrue);
    });

    testWidgets('times only while charging', (tester) async {
      await pumpTab(tester, pack(rate: 0, etaFast: 31, etaSlow: 46, slow80: 20));
      expect(k('diag-eta-full'), findsNothing, reason: 'an idle pack still estimates one');
      expect(k('diag-eta-80'), findsNothing);
      container.read(vehicleProvider.notifier)
        ..setBattery(60)
        ..setCharging(true);
      await tester.pump();
      expect(has(k('diag-eta-full'), '46m'), isTrue);
    });

    testWidgets('no row at all with no rate and no time', (tester) async {
      await pumpTab(tester, pack(rate: 0, etaFast: 0, etaSlow: 0));
      expect(k('diag-charge-rate'), findsNothing);
      expect(k('diag-eta-full'), findsNothing);
      expect(k('diag-eta-80'), findsNothing);
    });
  });

  group('cells card', () {
    BatteryDiagnostics cells(List<double> v) => BatteryDiagnostics.compute(cellVoltages: v, temps: const []);

    testWidgets('says the verdict in words: balanced', (tester) async {
      await pumpTab(tester, cells(List.filled(14, 3.9)));
      expect(tester.widget<Text>(k('diag-cells-verdict')).data, 'Balanced');
    });

    testWidgets('says the verdict in words: uneven', (tester) async {
      await pumpTab(tester, cells([...List.filled(13, 3.9), 3.82]));
      expect(tester.widget<Text>(k('diag-cells-verdict')).data, 'Uneven');
    });

    testWidgets('Every cell opens the cells page', (tester) async {
      await pumpTab(tester, cells(List.filled(14, 3.9)));
      await tester.ensureVisible(k('diag-open-cells'));
      await tester.tap(k('diag-open-cells'));
      await tester.pump();
      expect(container.read(diagCellsOpenProvider), isTrue);
      expect(tester.getSize(k('diag-open-cells')).height, greaterThanOrEqualTo(64));
    });

    testWidgets('a scooter that does not share the bus gets a card that says so, and no cells page', (tester) async {
      await pumpTab(tester, cells(List.filled(14, 3.9)));
      container.read(diagnosticsAbsentProvider.notifier).markAbsent(DiagMethod.init);
      await tester.pump();
      expect(k('diag-battery-no-bus'), findsOneWidget);
      expect(find.textContaining("doesn't share its cells"), findsOneWidget);
      expect(k('diag-open-cells'), findsNothing);
      expect(k('diag-cells-verdict'), findsNothing);
    });
  
    testWidgets('cells still coming in: waiting, with no green summary under it', (tester) async {
      await pumpTab(tester, cells([...List.filled(13, 3.9), 0]));
      expect(tester.widget<Text>(k('diag-cells-verdict')).data, 'Waiting for the battery');
      expect(k('diag-cells-summary'), findsNothing);
    });
  });
}
