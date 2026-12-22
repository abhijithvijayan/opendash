import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/helper_status.dart';
import 'package:opendash/state/settings_state.dart';

/// Settings → Updates → OpenDash Helper: always there on a build that
/// carries it, whatever the rider said to its prompt.
void main() {
  late ProviderContainer container;
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() => AnalyticsLogger.instance.resetForTest());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openUpdates(WidgetTester tester, {int installed = -1, int bundled = 2, bool a11y = false, bool connected = false}) async {
    platform = MockPlatformService();
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform)],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    container.read(vehicleProvider.notifier).setLocked(false);
    container
        .read(helperStatusProvider.notifier)
        .report({'connected': connected, 'a11y': a11y, 'installed': installed, 'bundled': bundled});
    await settle(tester);
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
    await tester.tap(k('section-help'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.ensureVisible(k('help-updates'));
    await tester.pump();
    await tester.tap(k('help-updates'));
    await settle(tester);
  }

  String status(WidgetTester tester) => tester.widget<Text>(k('helper-status')).data!;

  Future<void> tapAction(WidgetTester tester) async {
    await tester.ensureVisible(k('helper-action'));
    await settle(tester);
    await tester.tap(k('helper-action'));
    await settle(tester);
  }

  testWidgets('a build that carries none: no card', (tester) async {
    await openUpdates(tester, bundled: -1);
    expect(k('opendash-card'), findsOneWidget);
    expect(k('helper-card'), findsNothing);
  });

  testWidgets('not installed: Install goes to Android\'s confirmation, then switches it on', (tester) async {
    await openUpdates(tester);
    expect(status(tester), 'Not installed');
    expect(find.descendant(of: k('helper-action'), matching: find.text('Install')), findsOneWidget);
    await tapAction(tester);
    expect(platform.helperInstalls, 1);
    expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], ['helper']);
  });

  testWidgets('older than the one carried: Update', (tester) async {
    await openUpdates(tester, installed: 1, a11y: true, connected: true);
    expect(status(tester), 'Update available');
    expect(tester.widget<Text>(k('helper-version')).data, 'Installed: build 1 · this OpenDash carries build 2');
    expect(find.descendant(of: k('helper-action'), matching: find.text('Update')), findsOneWidget);
    await tapAction(tester);
    expect(platform.helperInstalls, 1);
  });

  testWidgets('installed and off in Accessibility: Turn on, nothing installed', (tester) async {
    await openUpdates(tester, installed: 2);
    expect(status(tester), 'Off in Accessibility');
    expect(find.descendant(of: k('helper-action'), matching: find.text('Turn on')), findsOneWidget);
    await tapAction(tester);
    expect(platform.helperInstalls, 0);
    expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], ['helper']);
  });

  testWidgets('on: its build, and no button', (tester) async {
    await openUpdates(tester, installed: 2, a11y: true, connected: true);
    expect(status(tester), 'On');
    expect(tester.widget<Text>(k('helper-version')).data, 'Installed: build 2');
    expect(k('helper-action'), findsNothing);
  });
}
