import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/settings/sections/custom_ride_card.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_commands.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/services/analytics_logger.dart';

import '../../helpers/stock.dart';

/// The mock with a way to feed it what HHMIS would report.
class _Vehicle extends VehicleNotifier {
  final features = <(RidingFeature, bool)>[];
  var vacationEntered = 0;

  void put(VehicleData Function(VehicleData v) change) => state = change(state);

  @override
  void setFeature(RidingFeature feature, bool on) => features.add((feature, on));

  @override
  void enterVacationMode() => vacationEntered++;

  final bbw = <int>[];
  bool? bbwAnswer = true;

  @override
  Future<bool?> setBrakeByWire(int strength) async {
    bbw.add(strength);
    if (bbwAnswer == true) state = state.copyWith(bbwStrength: () => strength);
    return bbwAnswer;
  }
}

void main() {
  late ProviderContainer container;
  _Vehicle v() => container.read(vehicleProvider.notifier) as _Vehicle;
  Finder k(String id) => find.byKey(ValueKey(id), skipOffstage: false);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpApp(WidgetTester tester, {String? software}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        vehicleProvider.overrideWith(_Vehicle.new),
        if (software != null) scooterCapabilitiesProvider.overrideWithValue(ScooterCapabilities(software: stockIdentity(software))),
      ],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openRiding(WidgetTester tester, {String? software, SettingsSection section = SettingsSection.riding}) async {
    await pumpApp(tester, software: software);
    container.read(settingsScreenOpenProvider.notifier).open();
    container.read(settingsSectionProvider.notifier).set(section);
    await settle(tester);
  }

  /// Riding's toggles live on three pages now.
  SettingsSection pageOf(String id) => switch (id) {
        'tamper' || 'motorCutOff' || 'proximityUnlock' || 'fallDetection' || 'vacationMode' || 'sideStandCutOff' || 'sensitivity' || 'alarmSound' => SettingsSection.safety,
        'smartHeadlight' || 'smartDrl' || 'takeMeHome' || 'autoHeadlight' || 'autoTurnOff' => SettingsSection.lights,
        _ => SettingsSection.riding,
      };

  Future<Finder> on(WidgetTester tester, String id) async {
    container.read(settingsSectionProvider.notifier).set(pageOf(id));
    await settle(tester);
    return k('riding-$id');
  }

  testWidgets('with the motor on, even stopped, riding settings say Park and take no tap', (tester) async {
    await openRiding(tester, software: 'gen3-moveos5-7.1.30');
    v().setVehicleState(VehicleState.ready);
    await settle(tester);
    expect(k('riding-park-only'), findsOneWidget);
    final before = container.read(ridingSettingsProvider).regenMode;
    await tester.ensureVisible(k('riding-regenMode'));
    await settle(tester);
    // The mode furthest from the current one.
    await tester.tap(find.descendant(of: k('riding-regenMode'), matching: find.text(RegenMode.city.label)), warnIfMissed: false);
    await tester.tap(find.descendant(of: k('riding-regenMode'), matching: find.text(RegenMode.off.label)), warnIfMissed: false);
    await settle(tester);
    expect(container.read(ridingSettingsProvider).regenMode, before);
    expect(container.read(ridingSettingsProvider).regenPending, isNull);

    v().setVehicleState(VehicleState.parked);
    await settle(tester);
    expect(k('riding-park-only'), findsNothing);
  });

  testWidgets('tyre pressure: the estimate and its switch on MoveOS 5 only', (tester) async {
    await openRiding(tester, software: 'gen1-moveos4-4.6.14', section: SettingsSection.safety);
    expect(k('riding-tyrePressure'), findsNothing);
    await openRiding(tester, software: 'gen3-moveos5-7.1.30', section: SettingsSection.safety);
    expect(k('riding-tyrePressure'), findsOneWidget);
    expect((tester.widget(k('riding-tyrePressure-status')) as Text).data, 'No estimate yet');
    v().put((d) => d.copyWith(tyrePressureLow: () => true));
    await settle(tester);
    expect((tester.widget(k('riding-tyrePressure-status')) as Text).data, 'Looks low');
    await tester.ensureVisible(k('riding-tyrePressureAlerts'));
    await tester.tapAt(tester.getRect(k('riding-tyrePressureAlerts')).centerRight - const Offset(30, 0));
    await settle(tester);
    expect(container.read(vehicleProvider).tpmsOn, isFalse);
  });

  testWidgets('calibration: what to do first, one Calibrate, then the scooter\'s answer in place', (tester) async {
    await openRiding(tester);
    if (!container.read(ridingSettingsProvider).isOn(RidingFeature.hillHold)) {
      container.read(ridingSettingsProvider.notifier).acknowledgeHillHold();
      await settle(tester);
    }
    await tester.ensureVisible(k('riding-hillHoldCalibrate'));
    await tester.tap(k('riding-hillHoldCalibrate'));
    await settle(tester);
    expect(k('riding-calibration-steps'), findsOneWidget);
    await tester.tap(k('riding-calibration-go'));
    await tester.pump();
    expect(find.textContaining('Calibrating'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('Calibrated'), findsOneWidget);
    await tester.tap(k('riding-calibration-ok'));
    await settle(tester);
    expect(k('riding-hillHoldCalibrate'), findsOneWidget);
  });

  testWidgets('a feature the scooter reports as not available drops out; unknown ones stay', (tester) async {
    await openRiding(tester);
    for (final id in ['adaptivePowerBoost', 'tamper', 'motorCutOff', 'smartHeadlight', 'proximityUnlock', 'hillHold']) {
      expect(await on(tester, id), findsOneWidget, reason: '$id before HHMIS has said anything');
    }
    // What a Gen 1 scooter on 4.6.14 reports.
    v().put((d) => d.copyWith(featureAvailable: const {
          'adaptivePowerBoost': false,
          'tamper': false,
          'motorCutOff': false,
          'smartHeadlight': false,
          'proximityUnlock': false,
          'hillHold': true,
          'fallDetection': true,
          'smartDrl': true,
          'takeMeHome': true,
        }));
    await settle(tester);
    for (final id in ['adaptivePowerBoost', 'tamper', 'motorCutOff', 'proximityUnlock']) {
      expect(await on(tester, id), findsNothing, reason: id);
    }
    expect(await on(tester, 'smartHeadlight'), findsOneWidget, reason: 'the VCU acts on it whatever the flag says');
    for (final id in ['hillHold', 'fallDetection', 'smartDrl', 'takeMeHome', 'autoHeadlight', 'vacationMode']) {
      expect(await on(tester, id), findsOneWidget, reason: id);
    }
    expect(await on(tester, 'sensitivity'), findsNothing, reason: 'rides with tow/tamper');
    expect(await on(tester, 'alarmSound'), findsOneWidget);
    expect(k('riding-autoLock'), findsNothing, reason: 'hidden for the public beta');
    expect(await on(tester, 'regenMode'), findsOneWidget);

    v().put((d) => d.copyWith(featureAvailable: {...d.featureAvailable, 'regen': false}));
    await settle(tester);
    expect(k('riding-regenMode'), findsNothing, reason: 'no regen tech pack: stock holds Default');
  });

  testWidgets('alarm sound is a two-way picker; sensitivity sits under tow/tamper', (tester) async {
    await openRiding(tester, section: SettingsSection.safety);
    expect(find.text('Alert 1', skipOffstage: false), findsOneWidget);
    expect(find.text('Alert 2', skipOffstage: false), findsOneWidget);
    expect(find.text('Silent', skipOffstage: false), findsNothing);
    expect(k('riding-sensitivity'), findsOneWidget);
    await tester.ensureVisible(find.text('Alert 2', skipOffstage: false));
    await settle(tester);
    await tester.tap(find.text('Alert 2'));
    await settle(tester);
    expect(container.read(ridingSettingsProvider).alarmSound, AlarmSound.alert2);
    await tester.pump(RidingSettingsNotifier.alarmPreview);
  });

  testWidgets('vacation mode asks first: cancel sends nothing, confirm enters', (tester) async {
    await openRiding(tester);
    final n = container.read(ridingSettingsProvider.notifier);
    n.setFeature(RidingFeature.vacationMode, true);
    await settle(tester);
    expect(k('vacation-prompt'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(k('vacation-prompt'), findsNothing);
    expect(v().vacationEntered, 0);
    expect(container.read(ridingSettingsProvider).isOn(RidingFeature.vacationMode), isFalse);

    n.setFeature(RidingFeature.vacationMode, true);
    await settle(tester);
    expect(find.text('Turn on vacation mode?'), findsOneWidget, reason: "stock's popup");
    await tester.tap(find.text('Lock now'));
    await settle(tester);
    expect(k('vacation-prompt'), findsNothing);
    expect(v().vacationEntered, 1);
    expect(v().features, isEmpty, reason: 'the notifier runs the sequence, not the plain toggle');
    expect(container.read(ridingSettingsProvider).isOn(RidingFeature.vacationMode), isTrue);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('with a charger plugged the vacation row is greyed and says why', (tester) async {
    await openRiding(tester, section: SettingsSection.safety);
    v().put((d) => d.copyWith(vacationAllowed: () => false));
    await settle(tester);
    final row = tester.widget<ToggleRow>(k('riding-vacationMode'));
    expect(row.enabled, isFalse);
    expect(row.caption, RidingSettingsNotifier.vacationChargerMessage);
    v().put((d) => d.copyWith(vacationAllowed: () => true));
    await settle(tester);
    expect(tester.widget<ToggleRow>(k('riding-vacationMode')).enabled, isTrue);
  });

  testWidgets('diagnostics: pack min / max on the battery tab, incline in live data', (tester) async {
    await pumpApp(tester);
    container.read(settingsScreenOpenProvider.notifier).open();
    container.read(diagnosticsOpenProvider.notifier).open();
    container.read(diagTabProvider.notifier).set(DiagTab.battery);
    await settle(tester);
    Text valueOf(String id) => tester.widget<Text>(find.descendant(of: k(id), matching: find.byType(Text, skipOffstage: false)).last);
    expect(valueOf('diag-pack-min').data, '—');
    expect(valueOf('diag-pack-max').data, '—');
    v().put((d) => d.copyWith(batteryMinTemp: () => 27.5, batteryMaxTemp: () => 31.0, inclinationDegrees: () => -1));
    await settle(tester);
    expect(valueOf('diag-pack-min').data, '27.5 °C');
    expect(valueOf('diag-pack-max').data, '31.0 °C');

    container.read(diagTabProvider.notifier).set(DiagTab.liveData);
    await settle(tester);
    expect(k('diag-Incline'), findsOneWidget);
    expect(find.descendant(of: k('diag-Incline'), matching: find.text('-1', skipOffstage: false)), findsOneWidget);
  });

  testWidgets('the speed limit lands on a number: − and + move it by one, and a touch on the track moves nothing', (tester) async {
    await openRiding(tester);
    container.read(ridingSettingsProvider.notifier).setSpeedLimitEnabled(true);
    container.read(ridingSettingsProvider.notifier).setSpeedLimit(60);
    await settle(tester);
    await tester.ensureVisible(k('slider-plus-Speed limit'));
    await settle(tester);
    await tester.tap(k('slider-plus-Speed limit'));
    await settle(tester);
    expect(container.read(ridingSettingsProvider).speedLimit, 61);
    await tester.tap(k('slider-minus-Speed limit'));
    await settle(tester);
    await tester.tap(k('slider-minus-Speed limit'));
    await settle(tester);
    expect(container.read(ridingSettingsProvider).speedLimit, 59);

    final track = find.byWidgetPredicate((w) => w is Slider && w.max == 120);
    await tester.tapAt(tester.getTopRight(track) + const Offset(-40, 28));
    await settle(tester);
    expect(container.read(ridingSettingsProvider).speedLimit, 59,
        reason: 'one touch beside the + button took the limit from 58 to 105');
  });

  // 7.1.30 Settings → Riding: "Brake by Wire Strength", Off / Low / Medium /
  // High with the range each gains, shown in PARK only and not while a regen
  // pick is waiting; the result popup's words.
  testWidgets('Gen 3: brake by wire strength, in PARK, with stock\'s answers', (tester) async {
    AnalyticsLogger.instance.resetForTest();
    await openRiding(tester, software: 'gen3-moveos5-7.1.30');
    v().put((d) => d.copyWith(vehicleState: VehicleState.parked, bbwStrength: () => 2));
    await settle(tester);
    expect(k('riding-brakeByWire'), findsOneWidget);
    expect(find.text('Brake by wire strength', skipOffstage: false), findsOneWidget);
    expect(find.text('Medium motor braking, up to 10% more range', skipOffstage: false), findsOneWidget);
    final shown = <String>[];
    container.listen(toastProvider, (_, t) {
      if (t != null) shown.add(t.message);
    });
    await tester.ensureVisible(find.descendant(of: k('riding-brakeByWire'), matching: find.text('Off')));
    await settle(tester);
    await tester.tap(find.descendant(of: k('riding-brakeByWire'), matching: find.text('Off')));
    await settle(tester);
    expect(v().bbw, [0]);
    expect(shown.last, 'Brake by wire set to Off');
    expect(find.text('No motor braking, no extra range', skipOffstage: false), findsOneWidget);
    expect(AnalyticsLogger.instance.recent('ui', 'tap').map((e) => (e['data']! as Map)['target']), contains('riding-brakeByWire'));
    v().bbwAnswer = false;
    await tester.tap(find.descendant(of: k('riding-brakeByWire'), matching: find.text('High')));
    await settle(tester);
    expect(shown.last, "Couldn't set brake by wire. Try again");
    v().put((d) => d.copyWith(vehicleState: VehicleState.ready));
    await settle(tester);
    expect(k('riding-brakeByWire'), findsOneWidget, reason: 'out of PARK it stays, disabled, and says why');
    expect(find.text('Change this in Park.', skipOffstage: false), findsOneWidget);
    v().bbw.clear();
    await tester.tap(find.descendant(of: k('riding-brakeByWire'), matching: find.text('Low')), warnIfMissed: false);
    await settle(tester);
    expect(v().bbw, isEmpty, reason: 'stock changes it in PARK only');
  });

  testWidgets('no brake by wire row where the software has no command for it', (tester) async {
    await openRiding(tester, software: 'gen1-moveos5-5.0.2');
    v().put((d) => d.copyWith(vehicleState: VehicleState.parked));
    await settle(tester);
    expect(k('riding-brakeByWire'), findsNothing);
  });

  // 7.1.30 `BBWStrengthPopup`: "Open Settings" (`ACTION_BRAKEBYWIRE_OPEN_SETTINGS`).
  testWidgets('the brake system notice opens Settings at brake by wire', (tester) async {
    await pumpApp(tester, software: 'gen3-moveos5-7.1.30');
    v().put((d) => d.copyWith(vehicleState: VehicleState.parked, bbwStrength: () => 2));
    expect(vehicleCommands[191]!.action, AlertAction.openBrakeByWire);
    v().setNotice(vehicleCommands[191]!.notice(191));
    await settle(tester);
    expect(find.text('Open settings'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('alert-action')));
    await settle(tester);
    expect(container.read(settingsScreenOpenProvider), isTrue);
    expect(container.read(settingsSectionProvider), SettingsSection.riding);
    expect(k('riding-brakeByWire'), findsOneWidget);
  });

  testWidgets('regen reads from none to the most, as on the DIY card', (tester) async {
    await openRiding(tester);
    Offset at(RegenMode m) => tester.getTopLeft(find.descendant(of: k('riding-regenMode'), matching: find.text(m.label)));
    // In reading order: the chips may wrap.
    final byPlace = [for (final m in RegenMode.values) m]
      ..sort((a, b) => at(a).dy != at(b).dy ? at(a).dy.compareTo(at(b).dy) : at(a).dx.compareTo(at(b).dx));
    expect([for (final m in byPlace) m.label], [for (final i in [0, 1, 2, 3]) CustomRideCard.regenLabels[i]]);
  });
}
