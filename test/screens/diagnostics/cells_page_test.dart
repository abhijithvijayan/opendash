import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/battery_diagnostics.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/cell_deviation_chart.dart';
import 'package:opendash/screens/diagnostics/cells_page.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/cell_verdict.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/qr_card.dart';

class _Fixed extends BatteryDiagnosticsNotifier {
  _Fixed(this.d);
  final BatteryDiagnostics d;
  @override
  BatteryDiagnostics build() => d;
}

const _weak = [3.868, 3.876, 3.870, 3.871, 3.867, 3.869, 3.788, 3.873, 3.868, 3.865, 3.879, 3.871, 3.866, 3.872];

BatteryDiagnostics pack(List<double> v) => BatteryDiagnostics.compute(
      cellVoltages: v,
      temps: const [],
      cellsInSeries: 14,
      cellsInParallel: 12,
      packVoltage: 54.1,
      batteryCurrent: 0.4,
      chargeEndCellMv: 4150,
      balancingCells: const [2, 11],
    );

void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(AnalyticsLogger.instance.resetForTest);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openCells(WidgetTester tester, BatteryDiagnostics d) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [batteryDiagnosticsProvider.overrideWith(() => _Fixed(d))],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(diagnosticsOpenProvider.notifier).open();
    container.read(diagTabProvider.notifier).set(DiagTab.battery);
    await settle(tester);
    container.read(diagCellsOpenProvider.notifier).open();
    await settle(tester);
  }

  testWidgets('a balanced pack says so', (tester) async {
    await openCells(tester, pack(List.filled(14, 3.9)));
    expect(k('diag-cells'), findsOneWidget);
    expect(find.descendant(of: k('diag-cell-verdict'), matching: find.text('Balanced')), findsOneWidget);
    expect(k('diag-cell-chart'), findsOneWidget);
  });

  testWidgets('a weak cell is named, and the list puts it first', (tester) async {
    await openCells(tester, pack(_weak));
    expect(find.descendant(of: k('diag-cell-verdict'), matching: find.text('Uneven')), findsOneWidget);
    final tops = {for (var i = 1; i <= 14; i++) i: tester.getTopLeft(k('diag-cell-row-$i')).dy};
    final order = tops.keys.toList()..sort((a, b) => tops[a]!.compareTo(tops[b]!));
    expect(order.first, 7);
    expect(order.last, 11);
    expect(find.descendant(of: k('diag-cell-row-7'), matching: find.text('3.788 V')), findsOneWidget);
    expect(find.descendant(of: k('diag-cell-row-2'), matching: find.textContaining('balancing')), findsOneWidget);
  });

  testWidgets('back returns to Battery, and so does any change of page', (tester) async {
    await openCells(tester, pack(_weak));
    await tester.tap(k('diag-cells-back'));
    await settle(tester);
    expect(container.read(diagCellsOpenProvider), isFalse);
    expect(k('diag-battery'), findsOneWidget);
    container.read(diagCellsOpenProvider.notifier).open();
    await settle(tester);
    expect(k('diag-cells'), findsOneWidget);
    await tester.tap(k('diag-tab-liveData'));
    await settle(tester);
    await tester.tap(k('diag-tab-battery'));
    await settle(tester);
    expect(k('diag-battery'), findsOneWidget);
    expect(k('diag-cells'), findsNothing);
  });

  testWidgets('Save report shows every cell as a code for a phone, and logs it', (tester) async {
    await openCells(tester, pack(_weak));
    await tester.ensureVisible(k('diag-cell-report'));
    await settle(tester);
    await tester.tap(k('diag-cell-report'));
    await settle(tester);
    expect(k('qr-card'), findsOneWidget);
    final text = container.read(qrCardProvider)!.url;
    for (var i = 1; i <= 14; i++) {
      expect(text, contains('\n$i '), reason: 'cell $i');
    }
    expect(text, contains('3.788 V'));
    expect(AnalyticsLogger.instance.recent('battery', 'cell_report'), isNotEmpty);
  });

  testWidgets('riding, the report waits for a stop', (tester) async {
    await openCells(tester, pack(_weak));
    container.read(vehicleProvider.notifier).setSpeed(20);
    await settle(tester);
    await tester.ensureVisible(k('diag-cell-report'));
    await settle(tester);
    expect(find.descendant(of: k('diag-cell-report'), matching: find.textContaining('Stop to')), findsOneWidget);
    await tester.tap(k('diag-cell-report'));
    await settle(tester);
    expect(container.read(qrCardProvider), isNull);
    container.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the Battery tab, tapped on Cells, goes back to Battery', (tester) async {
    await openCells(tester, pack(_weak));
    await tester.tap(k('diag-tab-battery'));
    await settle(tester);
    expect(k('diag-battery'), findsOneWidget);
    expect(container.read(diagCellsOpenProvider), isFalse);
  });

  test('a cell is red only when it is the one the verdict names, or over-voltage', () {
    final d = pack(_weak);
    final seven = d.cells[6];
    expect(CellDeviationChart.colorFor(seven), isNot(CellDeviationChart.colorFor(seven, named: 7)));
    expect(CellDeviationChart.colorFor(d.cells[0]), CellDeviationChart.colorFor(d.cells[0], named: 7));
  });

  test('the chart reaches down to -190 mV only when a cell or its riding fall needs it', () {
    expect(CellDeviationChart.depthFor(pack(List.filled(14, 3.9)).cells), 90);
    expect(CellDeviationChart.depthFor(pack(_weak).cells), 90);
    expect(CellDeviationChart.depthFor(pack(_weak).cells, ridingDevMv: -162), 190);
    expect(CellDeviationChart.depthFor(pack([...List.filled(13, 3.9), 3.75]).cells), 190);
  });

  testWidgets('cells still coming in: the report says what it waits for', (tester) async {
    await openCells(tester, pack([...List.filled(13, 3.9), 0]));
    await tester.ensureVisible(k('diag-cell-report'));
    await settle(tester);
    expect(find.descendant(of: k('diag-cell-report'), matching: find.text('Waiting for cells')), findsOneWidget);
  });

  test('the report fits a code a phone can read', () {
    final d = pack(_weak);
    final r = cellReport(d, cellVerdict(d, busReadable: true), DateTime(2026, 12, 14, 9, 30));
    expect(r.length, lessThan(400));
    expect(r, startsWith('OpenDash cell report · 2026-12-14 09:30'));
    expect(r, contains('\n7 3.788 V -'));
  });
}
