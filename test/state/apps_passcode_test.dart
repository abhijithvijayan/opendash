import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_passcode.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

void main() {
  late ProviderContainer c;
  late MockPlatformService platform;
  final terminal = appCatalog.firstWhere((a) => a.id == 'terminal');
  Finder k(String key) => find.byKey(ValueKey(key));

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> boot(WidgetTester tester) async {
    platform = MockPlatformService()..setInstalled(terminal.package);
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform)],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    c.read(vehicleProvider.notifier).setLocked(false);
    await settle(tester);
  }

  Future<void> typePasscode(WidgetTester tester) async {
    for (final d in [1, 2, 3, 4, 5, 6]) {
      c.read(passcodeGateProvider.notifier).enterDigit(d);
    }
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
  }

  testWidgets('on by default; turning it off asks for the passcode, then protected apps open without it', (tester) async {
    await boot(tester);
    expect(c.read(appsPasscodeProvider), isTrue);
    expect(islandSwitchable(terminal, askPasscode: true), isFalse);

    c.read(appsPasscodeProvider.notifier).request(false);
    await settle(tester);
    expect(k('passcode-gate'), findsOneWidget);
    expect(c.read(appsPasscodeProvider), isTrue, reason: 'nothing changes before the passcode');
    await typePasscode(tester);
    expect(c.read(appsPasscodeProvider), isFalse);
    expect(PrefsService.getBool(PrefsKeys.appsPasscode, true), isFalse);
    expect(islandSwitchable(terminal, askPasscode: false), isTrue);

    // Terminal opens at once: no prompt.
    c.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    await c.read(appManagerProvider.notifier).launch(terminal);
    await settle(tester);
    expect(k('passcode-gate'), findsNothing);
    expect(
      AnalyticsLogger.instance.recent('apps', 'opened').map((e) => (e['data'] as Map)['id']),
      contains(terminal.id),
    );
  });

  testWidgets('a cancelled prompt changes nothing', (tester) async {
    await boot(tester);
    c.read(appsPasscodeProvider.notifier).request(false);
    await settle(tester);
    c.read(passcodeGateProvider.notifier).cancel();
    await settle(tester);
    expect(c.read(appsPasscodeProvider), isTrue);
  });
}
