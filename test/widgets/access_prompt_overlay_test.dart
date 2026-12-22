import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/helper_status.dart';
import 'package:opendash/widgets/overlays/access_prompt_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.accessWelcomed: true});
    await PrefsService.init();
  });

  tearDown(PrefsService.resetForTest);

  Future<ProviderContainer> mount(
    WidgetTester tester,
    MockPlatformService platform, {
    int installed = -1,
    int bundled = 2,
  }) async {
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
    c.read(vehicleProvider.notifier)
      ..setConnected(true)
      ..setVehicleState(VehicleState.parked)
      ..setLocked(false);
    c.read(helperStatusProvider.notifier).report({
      'connected': false,
      'a11y': false,
      'installed': installed,
      'bundled': bundled,
    });
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Stack(children: [SizedBox(width: 1280, height: 768), AccessPromptOverlay()])),
    ));
    await c.read(accessProvider.notifier).ask(
          title: 'Add Dashboard and Back over every app',
          accesses: const [Access.helper],
          all: true,
          scope: AccessNotifier.helperScope,
        );
    await tester.pump();
    return c;
  }

  testWidgets('helper prompt shows busy state, retry copy on cancelled install, and Open Accessibility after grant failure', (tester) async {
    final platform = MockPlatformService()..grantsRefused = true;
    final installGate = Completer<HelperInstall>();
    platform.onInstallHelper = () => installGate.future;

    final c = await mount(tester, platform);
    expect(find.text('Install helper'), findsOneWidget);
    expect(find.textContaining('Android will ask you to install OpenDash Helper'), findsOneWidget);
    expect(find.byKey(const ValueKey('access-done')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('access-allow')));
    await tester.pump();
    expect(find.text('Setting up…'), findsOneWidget);
    expect(find.byKey(const ValueKey('access-done')), findsNothing, reason: 'Not now is hidden while installing');

    // User cancels at Android confirmation.
    installGate.complete(HelperInstall.cancelled);
    await tester.pump();
    await tester.pump();
    expect(find.text('Install helper'), findsOneWidget);
    expect(find.textContaining('Installation did not finish.'), findsOneWidget);
    expect(find.byKey(const ValueKey('access-done')), findsOneWidget);

    // Next attempt installs successfully, then command grant fails -> Open Accessibility.
    platform.onInstallHelper = () async {
      c.read(helperStatusProvider.notifier).report({
        'connected': false,
        'a11y': false,
        'installed': 2,
        'bundled': 2,
      });
      return HelperInstall.installed;
    };
    await tester.tap(find.byKey(const ValueKey('access-allow')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Open Accessibility'), findsOneWidget);
    expect(find.textContaining('In Android Accessibility, select OpenDash Helper'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('access-allow')));
    await tester.pump();
    expect(platform.systemPages, contains('accessibility'));
  });

  testWidgets('helper prompt shows Enable helper when already installed but off', (tester) async {
    final platform = MockPlatformService();
    await mount(tester, platform, installed: 2, bundled: 2);
    expect(find.text('Enable helper'), findsOneWidget);
    expect(find.textContaining('Enable OpenDash Helper to use Dashboard and Back'), findsOneWidget);
  });

  testWidgets("helper prompt says Android's screen was closed, and Install helper opens it again", (tester) async {
    final platform = MockPlatformService()..onInstallHelper = () async => HelperInstall.waiting;
    await mount(tester, platform);
    await tester.tap(find.byKey(const ValueKey('access-allow')));
    await tester.pump();
    await tester.pump();
    expect(find.text("Android's install screen was closed. Tap Install helper to open it again."), findsOneWidget);
    expect(find.text('Install helper'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('access-allow')));
    await tester.pump();
    expect(platform.helperInstalls, 2);
  });
}
