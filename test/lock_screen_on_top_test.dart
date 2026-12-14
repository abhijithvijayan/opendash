import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/apps/apps_sheet.dart';
import 'package:opendash/screens/apps/app_placeholder_screen.dart';
import 'package:opendash/screens/bluetooth/bt_devices_screen.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/screens/ota/ota_screen.dart';
import 'package:opendash/screens/service/service_mode_screen.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/screens/settings/settings_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/passcode_state.dart';
import 'package:opendash/widgets/overlays/access_prompt_overlay.dart';
import 'package:opendash/widgets/overlays/alert_overlay.dart';
import 'package:opendash/widgets/overlays/bt_pairing_overlay.dart';
import 'package:opendash/widgets/overlays/error_overlay.dart';
import 'package:opendash/widgets/overlays/firmware_overlays.dart';
import 'package:opendash/widgets/overlays/passcode_gate_overlay.dart';
import 'package:opendash/widgets/overlays/phone_pairing_overlay.dart';
import 'package:opendash/widgets/overlays/restart_confirm_overlay.dart';
import 'package:opendash/widgets/overlays/soh_dialog.dart';
import 'package:opendash/widgets/overlays/toast_overlay.dart';
import 'package:opendash/widgets/overlays/trip_reset_dialog.dart';
import 'package:opendash/widgets/overlays/terms_prompt.dart';
import 'package:opendash/widgets/overlays/unchecked_scooter_dialog.dart';
import 'package:opendash/widgets/overlays/volume_overlay.dart';
import 'package:opendash/screens/safety/safety_overlay.dart';

void main() {
  late ProviderContainer container;
  late MockPlatformService platform;
  final terminal = appCatalog.firstWhere((a) => a.id == 'terminal');
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String key) => find.byKey(ValueKey(key));
  Finder lockKey(int digit) => find.descendant(of: find.byType(LockedScreen), matching: find.text('$digit'));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> pumpUnlocked(WidgetTester tester) async {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService()..setInstalled(terminal.package);
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform)],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    v().setLocked(false);
    await settle(tester);
  }

  // 2026-11-28, the owner's scooter: Apps, a passcode app's tile (OTA Shield then), its passcode
  // prompt left unanswered; the idle lock came 63 s later. Apps closed, the
  // prompt did not, and the next key press on the lock screen went to it.
  testWidgets('a passcode prompt left up at an idle lock is gone, and the lock screen has the keys', (tester) async {
    await pumpUnlocked(tester);
    container.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    await tester.ensureVisible(k('apps-tile-${terminal.id}'));
    await tester.tap(k('apps-tile-${terminal.id}'));
    await settle(tester);
    expect(k('passcode-gate'), findsOneWidget);
    expect(find.text('Enter passcode to open ${terminal.name}'), findsOneWidget);

    v().setLocked(true);
    await settle(tester);
    expect(find.byType(LockedScreen), findsOneWidget);
    expect(k('passcode-gate'), findsNothing);
    expect(find.byType(PasscodeGateOverlay), findsNothing);
    expect(k('apps-sheet'), findsNothing);
    expect(find.byType(Keypad), findsOneWidget, reason: 'the lock screen\'s own, and only that');

    await tester.tap(lockKey(1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(passcodeProvider).enteredDigits, [1]);
    expect(container.read(passcodeGateProvider).enteredDigits, isEmpty);
    expect(AnalyticsLogger.instance.recent('ui', 'tap').last['data'], containsPair('screen', 'lock'));

    for (final d in [2, 3, 4, 5, 6]) {
      await tester.tap(lockKey(d));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await settle(tester);
    expect(find.byType(LockedScreen), findsNothing, reason: 'unlocked');
    expect(k('passcode-gate'), findsNothing, reason: 'the prompt does not come back');
    expect(platform.launched, isEmpty, reason: 'and what it was for did not run');
  });

  testWidgets('nothing the rider can open is mounted over the lock screen', (tester) async {
    await pumpUnlocked(tester);
    Set<Type> root() => {
          for (final w in tester
              .widget<Stack>(find.ancestor(of: find.byType(ErrorOverlay), matching: find.byType(Stack)).first)
              .children)
            // A page in the theme's SettingsStyle is that page.
            w is SettingsLookScope ? w.child.runtimeType : w.runtimeType,
        };
    const optional = <Type>{
      SettingsScreen, OtaScreen, DashAppsSheet, DiagnosticsScreen, BtDevicesScreen, AppPlaceholderScreen,
      VolumeOverlay, TripResetDialog, SohDialog, FirmwareChangeDialog, BtPairingOverlay,
      ServiceModeScreen, AccessPromptOverlay, PasscodeGateOverlay, RestartConfirmOverlay, TermsPrompt,
    };
    expect(root().containsAll(optional), isTrue, reason: 'unlocked: all there');
    v().setLocked(true);
    await settle(tester);
    expect(root().intersection(optional), isEmpty);
    expect(root().containsAll({ErrorOverlay, AlertOverlay, SafetyOverlay, ToastOverlay}), isTrue,
        reason: 'the warnings and emergency screens stay');
    expect(root().containsAll({UncheckedScooterDialog, PhonePairingOverlay}), isTrue,
        reason: 'answered at the lock screen: the unchecked-scooter question, a failed pairing\'s OK');
  });

  testWidgets('a dialog route is closed by the lock', (tester) async {
    await pumpUnlocked(tester);
    showDialog<void>(context: tester.element(find.byType(DesignCanvas)), builder: (_) => const Text('a dialog route'));
    await settle(tester);
    expect(find.text('a dialog route'), findsOneWidget);
    v().setLocked(true);
    await settle(tester);
    expect(find.text('a dialog route'), findsNothing);
    expect(find.byType(LockedScreen), findsOneWidget);
  });
}
