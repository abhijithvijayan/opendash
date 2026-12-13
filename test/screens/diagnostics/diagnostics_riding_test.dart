import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/state/crash_recovery.dart';

/// Diagnostics rides: the status bar comes back, the island floats over
/// its top band (88 px deep), and the page carries its own way back.
void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> ride(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(diagnosticsOpenProvider.notifier).open();
    await settle(tester);
    container.read(vehicleProvider.notifier).setSpeed(25);
    await settle(tester);
  }

  testWidgets('riding: a back arrow leads the tab row, all of it under the island band', (tester) async {
    await ride(tester);
    expect(container.read(diagnosticsOpenProvider), isTrue);
    expect(k('diag-back'), findsOneWidget);
    expect(tester.getRect(k('diag-back')).top, greaterThanOrEqualTo(88));
    for (final t in DiagTab.values) {
      expect(tester.getRect(k('diag-tab-${t.name}')).top, greaterThanOrEqualTo(88), reason: t.name);
    }
    expect(tester.getRect(k('diag-tab-system')).right, lessThan(1280 - 72));
    container.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('riding: every page that would ask the scooter says to stop first', (tester) async {
    await ride(tester);
    expect(find.descendant(of: k('diag-overview-check'), matching: find.text('Stop to check')), findsOneWidget);
    await tester.tap(k('diag-tab-faultCodes'));
    await settle(tester);
    expect(find.descendant(of: k('diag-read-faults'), matching: find.text('Stop to check')), findsOneWidget);
    await tester.tap(k('diag-tab-battery'));
    await settle(tester);
    await tester.ensureVisible(k('diag-open-cells'));
    await settle(tester);
    await tester.tap(k('diag-open-cells'));
    await settle(tester);
    await tester.ensureVisible(k('diag-cell-report'));
    await settle(tester);
    expect(find.descendant(of: k('diag-cell-report'), matching: find.text('Stop to save')), findsOneWidget);
    await tester.tap(k('diag-tab-system'));
    await settle(tester);
    expect(k('diag-service-mode'), findsNothing, reason: 'service mode is not for the move');
    await tester.tap(k('diag-back'));
    await settle(tester);
    expect(container.read(diagnosticsOpenProvider), isFalse);
    container.read(vehicleProvider.notifier).setSpeed(0);
    await tester.pump(const Duration(seconds: 3));
  });
}
