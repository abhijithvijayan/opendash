import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/battery_health.dart';
import 'package:opendash/state/battery_health_state.dart';
import 'package:opendash/state/range_readout.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/charge_energy_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/theme/dash_theme.dart';

void main() {
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Classic charging content is centered like the home dial', (tester) async {
    await pumpApp(tester);
    v().setCharging(true);
    await settle(tester);

    final canvas = tester.getRect(find.byWidgetPredicate((w) => w is SizedBox && w.width == 1280 && w.height == 768).first);
    final scale = canvas.height / 768;
    Rect design(Finder finder) {
      final rect = tester.getRect(finder);
      return Rect.fromLTWH((rect.left - canvas.left) / scale, (rect.top - canvas.top) / scale, rect.width / scale, rect.height / scale);
    }

    expect(design(k('classic-charge-center-group')).center.dy, closeTo(372, 1));
    expect(design(k('classic-charge-left-column')).center.dy, closeTo(326, 1));
    expect(design(k('classic-charge-range-column')).center.dy, closeTo(384, 1));
  });

  testWidgets('energy stats accumulate while charging', (tester) async {
    await pumpApp(tester);
    v().setBattery(40);
    v().setCharging(true);
    await settle(tester);
    expect(find.text('energy added'), findsOneWidget);
    // No power until something goes in: "0.00 kW" read as a fault.
    if (container.read(chargeEnergyProvider).chargingPowerKw <= 0) expect(find.text('charging power'), findsNothing);
    expect(find.descendant(of: k('charge-energy'), matching: find.text('0.00 kWh'), matchRoot: true), findsOneWidget);
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    final kwh = container.read(chargeEnergyProvider).currentKwh;
    expect(kwh, greaterThan(0));
    expect(find.descendant(of: k('charge-energy'), matching: find.text('${kwh.toStringAsFixed(2)} kWh'), matchRoot: true), findsOneWidget);
    final power = container.read(chargeEnergyProvider).chargingPowerKw;
    expect(find.descendant(of: k('charge-power'), matching: find.text('${power.toStringAsFixed(2)} kW'), matchRoot: true), findsOneWidget);
  });

  testWidgets('balancing caption shows only while the BMS balances', (tester) async {
    await pumpApp(tester);
    v().setCharging(true);
    await settle(tester);
    expect(find.text('Cell balancing in progress'), findsNothing);
    container.read(batteryDiagnosticsProvider.notifier).setBalancing(true);
    await settle(tester);
    expect(find.text('Cell balancing in progress'), findsOneWidget);
    container.read(batteryDiagnosticsProvider.notifier).setBalancing(false);
    await settle(tester);
    expect(find.text('Cell balancing in progress'), findsNothing);
  });

  testWidgets('charge history expands to the last five sessions', (tester) async {
    await pumpApp(tester);
    v().setCharging(true);
    await settle(tester);
    expect(k('charge-history-toggle'), findsOneWidget);
    expect(k('charge-history-row-0'), findsNothing);
    await tester.tap(k('charge-history-toggle'));
    await settle(tester);
    expect(k('charge-history-row-0'), findsOneWidget);
    expect(k('charge-history-row-2'), findsOneWidget);
    expect(k('charge-history-row-3'), findsNothing, reason: 'only three seeded sessions');
    expect(find.textContaining('32→98%'), findsOneWidget);
    expect(find.textContaining('1.84 kWh'), findsOneWidget);
    expect(find.textContaining('48 min'), findsOneWidget);
    // At the 20 px floor every row stays on one line and clear of the ring
    // (2026-12-05: "82→82 %" and "48 min" wrapped at 18 px widths).
    final ring = tester.getRect(k('classic-charge-center-group'));
    for (var i = 0; i < 3; i++) {
      final row = tester.getRect(k('charge-history-row-$i'));
      expect(row.height, lessThan(34), reason: 'row $i wrapped');
      expect(row.left, greaterThan(ring.right), reason: 'row $i under the ring');
    }
    await tester.tap(k('charge-history-toggle'));
    await settle(tester);
    expect(k('charge-history-row-0'), findsNothing);
  });

  // The charging screen follows the rider's Light, Dark or Auto, as stock
  // follows the mood (it was once always dark, 2026-12-07).
  testWidgets('the charging screen keeps the Light theme, and Dark stays dark', (tester) async {
    await pumpApp(tester);
    container.read(themeProvider.notifier).setTheme(DashTheme.light);
    await settle(tester);
    v().setCharging(true);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(shownThemeProvider).isLight, isTrue);
    expect(DashColors.current.isLight, isTrue);
    container.read(themeProvider.notifier).setTheme(DashTheme.dark);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(DashColors.current.isLight, isFalse);
    v().setCharging(false);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
  });

  group('True Range on the charging screen', () {
    const learned = TrueRange(stockRangeKm: 100, trueRangeKm: 80, confidencePercent: 80, kmPerPercent: 1, ridesUsed: 8, ratio: 0.8);

    Future<void> pumpLearned(WidgetTester tester) async {
      await tester.pumpWidget(ProviderScope(overrides: [trueRangeProvider.overrideWithValue(learned)], child: const OpenDashApp()));
      await tester.pump();
      container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      v().setLocked(false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
      v().setCharging(true);
      await settle(tester);
    }

    testWidgets('the modes take the learned range\'s correction, and a tap on the range shows the scooter\'s own', (tester) async {
      await pumpLearned(tester);
      expect(container.read(rangeReadoutProvider).kind, RangeKind.trueRange);
      final eco = container.read(vehicleProvider).rangeEco;
      final ecoText = find.descendant(of: k('range-eco'), matching: find.byType(Text)).at(1);
      expect((tester.widget(ecoText) as Text).data, '${(eco * 0.8).round()}');
      expect(find.descendant(of: k('charge-range'), matching: find.text('80'), matchRoot: true), findsOneWidget);
      expect(k('charge-range-caption'), findsOneWidget);

      final hit = tester.getRect(k('charge-range-peek'));
      final scale = tester.getRect(find.byWidgetPredicate((w) => w is SizedBox && w.width == 1280 && w.height == 768).first).height / 768;
      expect(hit.width / scale, greaterThanOrEqualTo(DashTouch.min - 1));
      expect(hit.height / scale, greaterThanOrEqualTo(DashTouch.min - 1));

      await tester.tap(k('charge-range-peek'));
      await settle(tester);
      expect(container.read(rangePeekProvider), isTrue);
      expect(find.descendant(of: k('charge-range'), matching: find.text('100'), matchRoot: true), findsOneWidget);
      expect(k('charge-range-by-scooter'), findsOneWidget);
      expect((tester.widget(ecoText) as Text).data, '$eco', reason: 'the scooter\'s own figures while peeking');

      await tester.pump(RangePeek.showFor);
      await settle(tester);
      expect(container.read(rangePeekProvider), isFalse);
      expect((tester.widget(ecoText) as Text).data, '${(eco * 0.8).round()}');
      expect(k('charge-range-caption'), findsOneWidget);
    });
  });

  testWidgets('the boot opens from the charging screen', (tester) async {
    await pumpApp(tester);
    v().setCharging(true);
    await settle(tester);
    expect(container.read(vehicleProvider).trunkOpen, isFalse);
    await tester.tap(k('dash-trunk'));
    await settle(tester);
    expect(container.read(vehicleProvider).trunkOpen, isTrue);
  });
}
