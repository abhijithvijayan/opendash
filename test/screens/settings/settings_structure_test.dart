import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/rider_state.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/crash_recovery.dart' show diagnosticsOpenProvider;
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';

/// Wave 1 of the 2026-12-06 rider UX audit: the rail, the confirms before a
/// safety feature goes off, and the word when Settings will not open.
void main() {
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openSection(WidgetTester tester, SettingsSection s) async {
    container.read(settingsScreenOpenProvider.notifier).open();
    container.read(settingsSectionProvider.notifier).set(s);
    await settle(tester);
  }

  testWidgets('the rail: nine rider pages, a divider, then Diagnostics › and Advanced', (tester) async {
    await pumpApp(tester);
    await openSection(tester, SettingsSection.opensOn);
    final ids = [
      'riding', 'safety', 'lights', 'display', 'sound', 'connectivity', 'general', 'myScooter', 'help', //
      'diagnostics', 'developer',
    ];
    final tops = [for (final id in ids) tester.getTopLeft(k('section-$id')).dy];
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]), reason: '${ids[i]} under ${ids[i - 1]}');
    }
    expect(
      [for (final s in SettingsSection.values) s.label],
      ['Riding', 'Safety & security', 'Lights', 'Display', 'Sound', 'Connections', 'General', 'My scooter', 'Help & updates', 'Advanced'],
    );
    expect(find.descendant(of: k('section-diagnostics'), matching: find.text('Diagnostics ›')), findsOneWidget);
    expect(k('section-apps'), findsNothing, reason: 'Apps is a launcher, not a setting');
    expect(k('section-updates'), findsNothing, reason: 'Updates is in Help & updates');
    container.read(settingsScreenOpenProvider.notifier).close();
    expect(container.read(settingsSectionProvider), SettingsSection.display, reason: 'it opens where riders go most');
  });

  group('turning a safety feature off asks first', () {
    for (final (f, section) in [
      (RidingFeature.motorCutOff, SettingsSection.safety),
      (RidingFeature.fallDetection, SettingsSection.safety),
      (RidingFeature.tamper, SettingsSection.safety),
    ]) {
      testWidgets(f.name, (tester) async {
        await pumpApp(tester);
        await openSection(tester, section);
        expect(container.read(ridingSettingsProvider).isOn(f), isTrue);
        await tester.ensureVisible(k('riding-${f.name}'));
        await settle(tester);
        final sw = find.descendant(of: k('riding-${f.name}'), matching: find.byType(DashSwitch));
        await tester.tap(sw);
        await settle(tester);
        expect(k('feature-off-prompt'), findsOneWidget);
        expect(find.text('Turn off ${f.label.toLowerCase()}?'), findsOneWidget);
        expect(container.read(ridingSettingsProvider).isOn(f), isTrue, reason: 'nothing changes before the answer');

        await tester.tap(find.text('Keep it on'));
        await settle(tester);
        expect(k('feature-off-prompt'), findsNothing);
        expect(container.read(ridingSettingsProvider).isOn(f), isTrue);

        await tester.tap(sw);
        await settle(tester);
        await tester.tap(find.text('Turn off'));
        await settle(tester);
        expect(container.read(ridingSettingsProvider).isOn(f), isFalse);

        // Back on needs no confirm.
        await tester.tap(sw);
        await settle(tester);
        expect(k('feature-off-prompt'), findsNothing);
        expect(container.read(ridingSettingsProvider).isOn(f), isTrue);
      });
    }

    testWidgets('the motor cut-off card says what it means, and a ride drops it', (tester) async {
      await pumpApp(tester);
      await openSection(tester, SettingsSection.safety);
      container.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.motorCutOff, false);
      await settle(tester);
      expect(find.text('If the throttle sticks, the motor keeps driving.'), findsOneWidget);
      v().setSpeed(20);
      await settle(tester);
      expect(container.read(ridingSettingsProvider).offPrompt, isNull);
      expect(container.read(ridingSettingsProvider).isOn(RidingFeature.motorCutOff), isTrue);
    });
  });

  group('Settings says why it will not open', () {
    testWidgets('refused while riding', (tester) async {
      await pumpApp(tester);
      v().setSpeed(20);
      await tester.pump();
      container.read(settingsScreenOpenProvider.notifier).open();
      await tester.pump();
      expect(container.read(settingsScreenOpenProvider), isFalse);
      expect(container.read(toastProvider)?.message, settingsStoppedMessage);
      expect(settingsStoppedMessage, 'Settings opens when the scooter is stopped');
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('closed by a ride', (tester) async {
      await pumpApp(tester);
      await openSection(tester, SettingsSection.display);
      expect(container.read(toastProvider), isNull);
      v().setSpeed(20);
      await tester.pump();
      expect(container.read(settingsScreenOpenProvider), isFalse);
      expect(container.read(toastProvider)?.message, settingsStoppedMessage);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('closed by a ride under Diagnostics, which stays open: no toast', (tester) async {
      await pumpApp(tester);
      await openSection(tester, SettingsSection.display);
      container.read(diagnosticsOpenProvider.notifier).open();
      await tester.pump();
      v().setSpeed(20);
      await tester.pump();
      expect(container.read(settingsScreenOpenProvider), isFalse);
      expect(container.read(diagnosticsOpenProvider), isTrue);
      expect(container.read(toastProvider), isNull);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('locked: no toast, the lock screen says enough', (tester) async {
      await pumpApp(tester);
      v().setLocked(true);
      await tester.pump();
      container.read(settingsScreenOpenProvider.notifier).open();
      await tester.pump();
      expect(container.read(settingsScreenOpenProvider), isFalse);
      expect(container.read(toastProvider)?.message, isNot(settingsStoppedMessage));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('closed with the rider stopped: no toast', (tester) async {
      await pumpApp(tester);
      await openSection(tester, SettingsSection.display);
      container.read(settingsScreenOpenProvider.notifier).close();
      await tester.pump();
      expect(container.read(toastProvider)?.message, isNot(settingsStoppedMessage));
    });
  });
  group('My scooter: reset my dashboard settings', () {
    testWidgets('asks first, then resets for this rider and says so', (tester) async {
      AnalyticsLogger.instance.resetForTest();
      await pumpApp(tester);
      await openSection(tester, SettingsSection.myScooter);
      await tester.ensureVisible(k('recovery-rider-reset'));
      await settle(tester);
      await tester.tap(k('recovery-rider-reset'));
      await settle(tester);
      expect(k('rider-reset-confirm'), findsOneWidget);
      expect(find.text('Reset your dashboard settings?'), findsOneWidget);
      Finder inConfirm(String t) => find.descendant(of: k('rider-reset-confirm'), matching: find.textContaining(t));
      expect(inConfirm('shortcut key and tips go back to how OpenDash came'), findsOneWidget);
      expect(inConfirm("the scooter's own settings stay"), findsOneWidget);
      await tester.tap(find.descendant(of: k('rider-reset-confirm'), matching: find.text('Cancel')));
      await settle(tester);
      expect(k('rider-reset-confirm'), findsNothing);
      expect(AnalyticsLogger.instance.recent('rider', 'reset'), isEmpty);

      await tester.tap(k('recovery-rider-reset'));
      await settle(tester);
      await tester.tap(find.descendant(of: k('rider-reset-confirm'), matching: find.text('Reset')));
      await settle(tester);
      expect(k('rider-reset-confirm'), findsNothing);
      expect(AnalyticsLogger.instance.recent('rider', 'reset'), hasLength(1));
      expect(container.read(toastProvider)?.message, 'Your dashboard settings are reset');
    });

    testWidgets('not on the move', (tester) async {
      await pumpApp(tester);
      await openSection(tester, SettingsSection.myScooter);
      v().setSpeed(20);
      await settle(tester);
      container.read(riderResetPromptProvider.notifier).ask();
      await settle(tester);
      expect(container.read(riderResetPromptProvider), isFalse);
    });
  });
}
