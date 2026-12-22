import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/sections/cell_firewall_panel.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/diagnostics_methods.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/cell_firewall_state.dart';
import 'package:opendash/state/diagnostics_absent.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kotlin's side as a map, as `CellFirewall.status` sends it.
class _FakeBridge extends CellFirewallBridge {
  bool on = true;
  String stateName = 'applied';
  bool absentKnown = false;
  final writes = <bool>[];
  int absentCalls = 0;

  Map<Object?, Object?> _status() => {'on': on, 'state': absentKnown ? 'unavailable' : stateName, 'interfaces': 4, 'absent': absentKnown};

  @override
  Future<Map<Object?, Object?>?> status() async => _status();

  @override
  Future<Map<Object?, Object?>?> setOn(bool on) async {
    writes.add(on);
    this.on = on;
    stateName = 'applying';
    return _status();
  }

  @override
  Future<Map<Object?, Object?>?> absent() async {
    absentCalls++;
    absentKnown = true;
    return _status();
  }
}

void main() {
  late _FakeBridge bridge;
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    bridge = _FakeBridge();
    CellFirewallNotifier.watching = true;
  });
  tearDown(() {
    CellFirewallNotifier.watching = false;
    PrefsService.resetForTest();
  });

  Future<void> pumpPanel(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [cellFirewallBridgeProvider.overrideWithValue(bridge)],
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CellFirewallPanel()))),
    ));
    container = ProviderScope.containerOf(tester.element(find.byType(CellFirewallPanel)));
    await tester.pump();
    await tester.pump();
  }

  String line(WidgetTester tester) => tester.widget<Text>(k('cell-firewall-line')).data!;

  test('on by default: read as on before Android has answered, and nothing is sent', () async {
    final c = ProviderContainer(overrides: [cellFirewallBridgeProvider.overrideWithValue(bridge)]);
    addTearDown(c.dispose);
    expect(c.read(cellFirewallProvider).on, isTrue);
    expect(c.read(cellFirewallProvider).status, CellFirewallStatus.unknown);
    await Future<void>.delayed(Duration.zero);
    expect(bridge.writes, isEmpty);
    expect(c.read(cellFirewallProvider).status, CellFirewallStatus.applied);
  });

  testWidgets('the switch asks the passcode first; nothing changes before it', (tester) async {
    await pumpPanel(tester);
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump();
    expect(line(tester), startsWith('On.'));
    await tester.tap(find.descendant(of: k('cell-firewall-switch'), matching: find.text('Off')));
    await tester.pump();
    expect(container.read(passcodeGateProvider).open, isTrue, reason: 'the passcode first');
    expect(container.read(passcodeGateProvider).purpose, 'Enter passcode to allow connections over mobile data');
    expect(bridge.writes, isEmpty);
    expect(container.read(cellFirewallProvider).on, isTrue);
    for (final d in '123456'.split('')) {
      container.read(passcodeGateProvider.notifier).enterDigit(int.parse(d));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(bridge.writes, [false], reason: 'the right code sends it');
    expect(container.read(cellFirewallProvider).on, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('after the passcode the switch reaches Android and the line follows', (tester) async {
    await pumpPanel(tester);
    await container.read(cellFirewallProvider.notifier).setOn(false, from: 'test');
    await tester.pump();
    expect(bridge.writes, [false]);
    expect(line(tester), 'Turning off…');
    bridge.stateName = 'off';
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(line(tester), startsWith('Off.'));
    expect(AnalyticsLogger.instance.recent('cell_firewall', 'switch'), isNotEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a diagnostics service that runs no commands: said so, no switch, DiagnosticsAbsent told', (tester) async {
    bridge.absentKnown = true;
    await pumpPanel(tester);
    expect(line(tester), "This scooter's diagnostics service cannot do this.");
    expect(k('cell-firewall-switch'), findsNothing);
    expect(container.read(diagnosticsAbsentProvider), contains(DiagMethod.execute));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('UNIMPLEMENTED learnt by Dart first is passed to Android', (tester) async {
    await pumpPanel(tester);
    expect(bridge.absentCalls, 0);
    container.read(diagnosticsAbsentProvider.notifier).markAbsent(DiagMethod.execute);
    await tester.pump();
    await tester.pump();
    expect(bridge.absentCalls, 1);
    expect(line(tester), "This scooter's diagnostics service cannot do this.");
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('no service answering yet: said so, and tried again', (tester) async {
    bridge.stateName = 'unreachable';
    await pumpPanel(tester);
    expect(line(tester), contains('tries again every minute'));
    expect(k('cell-firewall-switch'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
