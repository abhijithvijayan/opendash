import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/state/crash_recovery.dart';

void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openOverview(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(diagnosticsOpenProvider.notifier).open();
    await settle(tester);
  }

  testWidgets('a headline, then six cards, each opening its page', (tester) async {
    await openOverview(tester);
    expect(k('diag-overview-status'), findsOneWidget);
    for (final (id, tab) in [
      ('battery', DiagTab.battery),
      ('motor', DiagTab.liveData),
      ('faults', DiagTab.faultCodes),
      ('switches', DiagTab.liveData),
      ('links', DiagTab.system),
      ('headUnit', DiagTab.system),
    ]) {
      container.read(diagTabProvider.notifier).set(DiagTab.overview);
      await settle(tester);
      expect(tester.getSize(k('diag-card-$id')).height, greaterThanOrEqualTo(80), reason: id);
      await tester.tap(k('diag-card-$id'));
      await settle(tester);
      expect(container.read(diagTabProvider), tab, reason: id);
    }
  });

  testWidgets('an active fault turns the headline and the faults card', (tester) async {
    await openOverview(tester);
    container.read(vehicleProvider.notifier).setFaultCode('E042');
    container.read(vehicleProvider.notifier).setFault(true);
    await settle(tester);
    expect(find.descendant(of: k('diag-overview-status'), matching: find.textContaining('to look at')), findsOneWidget);
    expect(find.descendant(of: k('diag-card-faults'), matching: find.text('E042')), findsOneWidget);
    expect(find.descendant(of: k('diag-overview-see'), matching: find.text('See faults')), findsOneWidget);
    expect(k('diag-overview-check'), findsNothing, reason: 'the way to what needs a look takes its place');
    await tester.tap(k('diag-overview-see'));
    await settle(tester);
    expect(container.read(diagTabProvider), DiagTab.faultCodes);
  });

  testWidgets('the motor card draws its heat against the scooter\'s own limit', (tester) async {
    await openOverview(tester);
    expect(find.descendant(of: k('diag-card-motor'), matching: k('diag-motor-heat')), findsOneWidget);
  });

  testWidgets('Check every module goes to Faults; riding, it waits for a stop', (tester) async {
    await openOverview(tester);
    expect(find.descendant(of: k('diag-overview-check'), matching: find.text('Check every module')), findsOneWidget);
    container.read(vehicleProvider.notifier).setSpeed(20);
    await settle(tester);
    expect(find.descendant(of: k('diag-overview-check'), matching: find.text('Stop to check')), findsOneWidget);
    container.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    await tester.tap(k('diag-overview-check'));
    await settle(tester);
    expect(container.read(diagTabProvider), DiagTab.faultCodes);
    // The read itself: each module's call times out against no diagnostics service.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 6));
    }
    await settle(tester);
  });
}
