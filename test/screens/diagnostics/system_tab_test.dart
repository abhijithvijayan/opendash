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
  Finder within(String id, Finder f) => find.descendant(of: k(id), matching: f);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openSystem(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(diagnosticsOpenProvider.notifier).open();
    container.read(diagTabProvider.notifier).set(DiagTab.system);
    await settle(tester);
  }

  testWidgets('three link cards say in words how each link is, with its own reconnect', (tester) async {
    await openSystem(tester);
    expect(within('diag-link-scooter', find.text('Scooter data')), findsOneWidget);
    expect(within('diag-link-bus', find.text('Bus')), findsOneWidget);
    expect(within('diag-link-app', find.text('OpenDash')), findsOneWidget);
    expect(within('diag-link-scooter', find.text('Mock data')), findsOneWidget);
    expect(within('diag-link-scooter', k('conn-reattach')), findsOneWidget);
    expect(within('diag-link-bus', k('conn-reconnect')), findsOneWidget);
    expect(find.text('VEHICLE DATA (HHMIS)'), findsNothing, reason: 'the technical lines wait in Details');
    await tester.ensureVisible(k('fold-diag-links-details'));
    await tester.tap(k('fold-diag-links-details'));
    await settle(tester);
    expect(find.text('VEHICLE DATA (HHMIS)'), findsOneWidget);
  });

  testWidgets('memory, storage and service mode sit in cards of their own', (tester) async {
    await openSystem(tester);
    expect(within('diag-system-memory', k('diag-memory')), findsOneWidget);
    expect(within('diag-system-storage', k('diag-storage')), findsOneWidget);
    expect(within('diag-system-service', k('diag-service-mode')), findsOneWidget);
    expect(tester.getTopLeft(k('diag-system-memory')).dy, greaterThan(tester.getBottomLeft(k('diag-link-scooter')).dy));
  });
}
