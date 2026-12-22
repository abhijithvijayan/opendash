import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/fault_history_state.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/services/uds_dtc.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/dtc_state.dart';

class _Read extends DtcReadNotifier {
  _Read(this.s);
  final DtcReadState s;
  @override
  DtcReadState build() => s;
}

const _checked = DtcReadState(ran: true, results: {
  DtcEcu.bms: EcuFaultResult(true, []),
  DtcEcu.mcu: EcuFaultResult(true, [Dtc(DtcEcu.mcu, 'P0A2F', 'Drive motor temperature too high', false)]),
  DtcEcu.vcu: EcuFaultResult(false, []),
});

void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));
  Finder text(String id, String t) => find.descendant(of: k(id), matching: find.text(t));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openFaults(WidgetTester tester, {DtcReadState read = const DtcReadState()}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [dtcReadProvider.overrideWith(() => _Read(read))],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(diagnosticsOpenProvider.notifier).open();
    container.read(diagTabProvider.notifier).set(DiagTab.faultCodes);
    await settle(tester);
  }

  testWidgets('no fault: says so, and Check every module leads', (tester) async {
    await openFaults(tester);
    expect(text('diag-fault-status', 'No fault active now'), findsOneWidget);
    expect(text('diag-read-faults', 'Check every module'), findsOneWidget);
    expect(tester.getSize(k('diag-read-faults')).height, greaterThanOrEqualTo(64));
    for (final m in ['bms', 'mcu', 'vcu']) {
      expect(text('diag-ecu-$m', 'Not checked yet'), findsOneWidget, reason: m);
    }
  });

  testWidgets('an active fault leads the page with its code', (tester) async {
    await openFaults(tester);
    container.read(vehicleProvider.notifier).setFaultCode('E042');
    container.read(vehicleProvider.notifier).setFault(true);
    await settle(tester);
    expect(find.descendant(of: k('diag-fault-status'), matching: find.text('E042')), findsOneWidget);
    expect(k('diag-active-fault'), findsOneWidget);
  });

  testWidgets('after a check, each module says clean, its codes, or no answer', (tester) async {
    await openFaults(tester, read: _checked);
    expect(text('diag-ecu-bms', 'Clean'), findsOneWidget);
    expect(text('diag-ecu-mcu', '1 code stored'), findsOneWidget);
    expect(text('diag-ecu-mcu', 'P0A2F'), findsOneWidget);
    expect(text('diag-ecu-mcu', 'Stored'), findsOneWidget);
    expect(text('diag-ecu-vcu', 'No answer'), findsOneWidget);
  });

  // Issue #17: a Gen 3 in READY was told to power on.
  testWidgets('a module that did not answer: asleep when parked, not readable yet when the scooter is on', (tester) async {
    await openFaults(tester, read: _checked);
    expect(find.descendant(of: k('diag-ecu-silent-vcu'), matching: find.textContaining('power the scooter on')), findsNothing);
    expect(tester.widget<Text>(k('diag-ecu-silent-vcu')).data, 'Asleep or off: power the scooter on and check again.');
    container.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await settle(tester);
    expect(tester.widget<Text>(k('diag-ecu-silent-vcu')).data, contains('did not answer with the scooter on'));
  });

  test('a history row says what its code means now, with what to do; an unknown code keeps its stored title', () {
    expect(FaultHistoryNotifier.lineFor(const FaultRecord(code: 'C75', title: 'Scooter issue', raisedAt: 1)), 'Scooter fault · Restart to clear it');
    expect(FaultHistoryNotifier.lineFor(const FaultRecord(code: 'C74', title: 'Scooter issue', raisedAt: 1)), isNot(FaultHistoryNotifier.lineFor(const FaultRecord(code: 'C75', title: 'Scooter issue', raisedAt: 1))));
    expect(FaultHistoryNotifier.lineFor(const FaultRecord(code: 'C9999', title: 'Kept', raisedAt: 1)), 'Kept');
    expect(FaultHistoryNotifier.lineFor(const FaultRecord(code: '', title: 'Fault', raisedAt: 1)), 'Fault');
  });

  testWidgets('riding, the check waits for a stop', (tester) async {
    await openFaults(tester);
    container.read(vehicleProvider.notifier).setSpeed(20);
    await settle(tester);
    expect(text('diag-read-faults', 'Stop to check'), findsOneWidget);
    container.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('riding, the last check stays for reference, dimmed', (tester) async {
    await openFaults(tester, read: _checked);
    container.read(vehicleProvider.notifier).setSpeed(20);
    await settle(tester);
    expect(find.textContaining('kept for reference'), findsOneWidget);
    final dim = tester.widget<Opacity>(find.ancestor(of: k('diag-ecu-mcu'), matching: find.byType(Opacity)).first);
    expect(dim.opacity, lessThan(1));
    container.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 3));
  });
}
