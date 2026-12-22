import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/unfold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/models/version_text.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/screens/settings/sections/profile_section.dart';
import 'package:opendash/screens/settings/sections/vehicle_info_section.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/widgets/overlays/soh_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'helpers/stock.dart';
import 'support/accepted_terms.dart';

/// What Settings says about the scooter itself, against what six real
/// scooters sent (logs read 2026-11-29): values that come once, never, as
/// zeroes, or garbled.
void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    TrustedClock.resetForTest();
  });
  tearDown(() {
    debugUseAidlVehicle = null;
    PrefsService.resetForTest();
    TrustedClock.resetForTest();
  });

  Future<void> prefs([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues({...acceptedTerms, ...saved});
    await PrefsService.init();
  }

  AidlVehicleNotifier scooterNotifier(String software) =>
      AidlVehicleNotifier(identity: stockIdentity(software), events: const Stream.empty(), invoke: (_, _) async => true);

  ProviderContainer scooter([String software = 'gen1-moveos4-4.6.14']) =>
      ProviderContainer(overrides: [vehicleProvider.overrideWith(() => scooterNotifier(software))]);

  AidlVehicleNotifier live(ProviderContainer c) => c.read(vehicleProvider.notifier) as AidlVehicleNotifier;

  Future<void> send(WidgetTester tester, Map<String, Object?> batch) async {
    live(container).onEvent(batch);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// The head unit's variant of one Settings page, fed through [send].
  Future<void> pump(WidgetTester tester, Widget child, {String software = 'gen1-moveos4-4.6.14'}) async {
    debugUseAidlVehicle = true;
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [vehicleProvider.overrideWith(() => scooterNotifier(software))],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [SingleChildScrollView(child: child), const SohDialog()]),
      ),
    ));
    container = ProviderScope.containerOf(tester.element(find.byType(SingleChildScrollView)));
    await send(tester, {'_unlocked': true, 'INT_VEHICLE_SPEED': 0});

    await unfoldAll(tester);
  }

  String logText() => jsonEncode([
        for (final cat in const ['hhmis', 'vehicle', 'survey', 'fw', 'ui'])
          ...AnalyticsLogger.instance.recent(cat),
      ]);

  group('the rider\'s name never came on any of six scooters', () {
    testWidgets('no avatar stands over an empty name; the rest of the page stays', (tester) async {
      await pump(tester, const ProfileSection());
      expect(k('profile-live'), findsOneWidget);
      expect(k('profile-avatar'), findsNothing);
      expect(k('profile-name'), findsNothing);
      await send(tester, {'STR_PROFILE_SCOOTER_NAME': 'bluebird', 'INT_PROFILE_VEHICLE_TYPE': 3});
      expect(find.text('bluebird'), findsOneWidget);
      expect(find.text('S1 Pro'), findsOneWidget);
      expect(k('profile-avatar'), findsNothing);
      await send(tester, {'STR_PROFILE_USER_NAME': 'Asha'});
      expect(k('profile-avatar'), findsOneWidget);
      expect(tester.widget<Text>(k('profile-name')).data, 'Asha');
    });

    test('the greeting has no name to wait for and no placeholder', () {
      debugUseAidlVehicle = true;
      final c = scooter();
      c.read(greetingProvider.notifier).show(now: DateTime(2026, 11, 29, 19));
      expect(c.read(greetingProvider), 'Good evening');
      TrustedClock.configure(firmwareBuildMs: DateTime(2026, 6).millisecondsSinceEpoch, elapsedRealtimeMs: 0);
      TrustedClock.wall = () => DateTime(2026, 1, 3);
      c.read(greetingProvider.notifier).show();
      expect(c.read(greetingProvider), 'Hello');
      c.dispose();
    });
  });

  group('a model number nobody has put a name to', () {
    test('says the generation it was matched to and the number, never "not checked"', () {
      expect(ScooterModel.label(3, stockIdentity()), 'S1 Pro');
      expect(ScooterModel.label(24, stockIdentity('gen3-moveos5-7.1.30')), 'Gen 3 · type 24');
      expect(ScooterModel.label(25, stockIdentity('gen3-moveos5-7.1.30')), 'Gen 3 · type 25');
      expect(ScooterModel.label(null, stockIdentity('gen3-moveos5-7.1.30')), '');
    });

    test('with no recorded build to go by, the number alone', () {
      expect(ScooterModel.label(24, null), 'Type 24');
      expect(ScooterModel.label(24, const StockIdentity(version: '7.1.90', source: StockIdentity.sourceRead)), 'Type 24');
      // A stand-in's name is not this scooter's generation.
      final assumed = StockIdentity.fromEvent(stockContract('gen1-moveos4-4.6.14', source: StockIdentity.sourceAssumed));
      expect(ScooterModel.label(24, assumed), 'Type 24');
    });

    testWidgets('Profile on a Gen 3', (tester) async {
      await pump(tester, const ProfileSection(), software: 'gen3-moveos5-7.1.30');
      await send(tester, {'INT_PROFILE_VEHICLE_TYPE': 24});
      expect(find.text('Gen 3 · type 24'), findsOneWidget);
      expect(find.textContaining('Not checked'), findsNothing);
    });
  });

  group('the profile is pushed once; one Gen 3 missed it in 8 of 16 sessions', () {
    const vin = 'MD9TEST0000012345';

    test('the VIN and model number outlive a restart; an empty VIN never clears them', () async {
      await prefs();
      final first = scooter('gen3-moveos5-7.1.30');
      live(first).onEvent({'_hwInfo_6': ''});
      expect(first.read(vehicleProvider).vin, '');
      live(first).onEvent({'_hwInfo_6': vin, 'INT_PROFILE_VEHICLE_TYPE': 24});
      first.dispose();

      final next = scooter('gen3-moveos5-7.1.30');
      expect(next.read(vehicleProvider).vin, vin);
      expect(next.read(vehicleProvider).vehicleType, 24);
      live(next).onEvent({'_hwInfo_6': ''});
      expect(next.read(vehicleProvider).vin, vin);
      live(next).onEvent({'_hwInfo_6': 'MD9TEST0000054321', 'INT_PROFILE_VEHICLE_TYPE': 25});
      next.dispose();

      final third = scooter('gen3-moveos5-7.1.30');
      expect(third.read(vehicleProvider).vin, 'MD9TEST0000054321');
      expect(third.read(vehicleProvider).vehicleType, 25);
      third.dispose();
      expect(logText(), isNot(contains('MD9TEST')));
    });

    testWidgets('Settings shows the saved VIN and model before the scooter sends them', (tester) async {
      await prefs({'scooterVin': vin, 'scooterVehicleType': 24});
      await pump(tester, const VehicleInfoSection(), software: 'gen3-moveos5-7.1.30');
      expect(find.text(MaskedValueRow.mask(vin)), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, const ProfileSection(), software: 'gen3-moveos5-7.1.30');
      expect(find.text('Gen 3 · type 24'), findsOneWidget);
    });
  });

  group('a version of only zeroes is not a version', () {
    test('empty, zeroes and separators are absent; anything else is not', () {
      for (final v in ['', '0.00.00', '0.0.0.0', '0', ' 0-0 ']) {
        expect(versionAbsent(v), isTrue, reason: v);
      }
      for (final v in ['9.0.4', '0.0.1', 'v0.0', '2.2.4.1']) {
        expect(versionAbsent(v), isFalse, reason: v);
      }
    });

    testWidgets('the rest of stock\'s About page: the bootloaders and the stock services', (tester) async {
      await pump(tester, const VehicleInfoSection());
      await send(tester, {
        '_hwInfo_20': '1.0.3',
        '_hwInfo_22': '',
        '_stockVersions': {'Vehicle State Manager': '4.6.2', 'Navigation': '', 'Android': '10'},
      });
      expect(find.text('BCM Bootloader'), findsOneWidget);
      expect(find.text('1.0.3'), findsOneWidget);
      expect(find.text('Head Unit Bootloader'), findsNothing);
      expect(find.text('Vehicle State Manager'), findsOneWidget);
      expect(find.text('Navigation'), findsNothing);
      expect(find.text('Android'), findsOneWidget);
    });

    testWidgets('the Gen 3 head unit\'s "0.00.00" gets no row', (tester) async {
      await pump(tester, const VehicleInfoSection(), software: 'gen3-moveos5-7.1.30');
      await send(tester, {'_hwInfo_3': '0.00.00', '_hwInfo_1': '0.0.0.0', '_hwInfo_5': '3.1.0'});
      expect(find.text('Head Unit'), findsNothing);
      expect(find.text('0.00.00'), findsNothing);
      expect(find.text('Battery Management'), findsNothing);
      expect(find.text('Motor Controller'), findsOneWidget);
      expect(find.text('3.1.0'), findsOneWidget);
    });
  });

  group('the handlebar controllers are two, sent as one string', () {
    test('the stock string splits into its two sides', () {
      expect(handlebarSides('L- 2.2.4.1 R- 2.2.4.1'), ('2.2.4.1', '2.2.4.1'));
      expect(handlebarSides('L- 0.0.0.0 R- 2.2.4.1'), ('0.0.0.0', '2.2.4.1'));
      expect(handlebarSides('1.3.2'), isNull);
      expect(const VehicleData(hbcVersion: 'L- 1.0.0.2 R- 2.2.4.1').firmwareVersions,
          containsAll([('Left Handlebar', '1.0.0.2'), ('Right Handlebar', '2.2.4.1')]));
      expect(const VehicleData(hbcVersion: '1.3.2').firmwareVersions, contains(('Handlebar Controller', '1.3.2')));
    });

    testWidgets('a side reading zeroes has no row and never hides one that came before it', (tester) async {
      await pump(tester, const VehicleInfoSection());
      await send(tester, {'_hwInfo_4': 'L- 0.0.0.0 R- 2.2.4.1'});
      expect(find.text('Left Handlebar'), findsNothing);
      expect(find.text('Right Handlebar'), findsOneWidget);
      await send(tester, {'_hwInfo_4': 'L- 2.2.4.1 R- 2.2.4.1'});
      expect(find.text('Left Handlebar'), findsOneWidget);
      // The flip the owner's scooter makes: the left goes back to zeroes.
      await send(tester, {'_hwInfo_4': 'L- 0.0.0.0 R- 2.2.4.1'});
      expect(find.text('Left Handlebar'), findsOneWidget);
      expect(find.text('2.2.4.1'), findsNWidgets(2));
      expect(find.text('Hub Controller'), findsNothing);
    });

    testWidgets('all zeroes on a Gen 3: no handlebar row at all', (tester) async {
      await pump(tester, const VehicleInfoSection(), software: 'gen3-moveos5-7.1.30');
      await send(tester, {'_hwInfo_4': 'L- 0.0.0.0 R- 0.0.0.0'});
      expect(find.textContaining('Handlebar'), findsNothing);
    });
  });

  group('versions are resent all the time, some of them garbled', () {
    test('the one seen most often this session is shown', () {
      final t = VersionTally();
      expect(t.add('2', '41.0.4'), '41.0.4');
      expect(t.add('2', '9.0.4'), '41.0.4');
      expect(t.add('2', '9.0.4'), '9.0.4');
      expect(t.add('2', '9.136.15'), '9.0.4');
      expect(t.add('2', '0.0.0'), '9.0.4');
      expect(t.add('5', '3.1.0'), '3.1.0');
    });

    test('a flood of distinct garbage stops being counted', () {
      final t = VersionTally();
      t.add('2', '9.0.4');
      t.add('2', '9.0.4');
      for (var i = 0; i < 100; i++) {
        t.add('2', '$i.1.1');
        t.add('2', '$i.1.1');
        t.add('2', '$i.1.1');
      }
      expect(t.add('2', '9.0.4'), isNot('9.0.4'), reason: 'a counted value with three beats two');
      expect(t.add('2', '99.1.1'), isNot('99.1.1'), reason: 'never counted');
    });

    testWidgets('the Bluetooth row keeps the owner\'s 9.0.4 through the corrupt resends', (tester) async {
      await pump(tester, const VehicleInfoSection());
      for (final v in ['9.0.4', '9.0.4', '41.0.4', '9.0.4', '9.0.15', '9.136.15']) {
        await send(tester, {'_hwInfo_2': v});
      }
      expect(find.text('9.0.4'), findsOneWidget);
      for (final v in ['41.0.4', '9.0.15', '9.136.15']) {
        expect(find.text(v), findsNothing);
      }
    });
  });

  group('a Gen 3 sold as MoveOS 5 reports its software as 7.1.16', () {
    testWidgets('that row is "Software" there', (tester) async {
      await pump(tester, const VehicleInfoSection(), software: 'gen3-moveos5-7.1.30');
      await send(tester, {'_moveOs': '7.1.16'});
      expect(find.text('Software'), findsOneWidget);
      expect(find.text('MoveOS'), findsNothing);
      expect(find.text('7.1.16'), findsOneWidget);
    });

    testWidgets('and "MoveOS" on the builds that report MoveOS', (tester) async {
      for (final software in ['gen1-moveos4-4.6.14', 'gen1-moveos5-5.0.2']) {
        await pump(tester, const VehicleInfoSection(), software: software);
        await send(tester, {'_moveOs': '5.0.2'});
        expect(find.text('MoveOS'), findsOneWidget, reason: software);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('a Gen 3 sends its ABS controller\'s version', () {
    testWidgets('an ABS row once it has come, and none before', (tester) async {
      await pump(tester, const VehicleInfoSection(), software: 'gen3-moveos5-7.1.30');
      expect(find.text('ABS'), findsNothing);
      await send(tester, {'STR_ABS_VERSION': 'ABS_1.2.03'});
      expect(find.text('ABS'), findsOneWidget);
      expect(find.text('ABS_1.2.03'), findsOneWidget);
      await send(tester, {'STR_ABS_VERSION': 'ABS_1.2.03', 'BOOL_ABS_STATUS': true});
      await send(tester, {'STR_ABS_VERSION': 'ABS_9.9.99'});
      expect(find.text('ABS_1.2.03'), findsOneWidget);
    });

    testWidgets('never on a scooter that does not send it', (tester) async {
      await pump(tester, const VehicleInfoSection());
      expect(find.text('ABS'), findsNothing);
    });
  });

  group('battery health is sent only when it changes', () {
    test('the last report and its date outlive a restart', () async {
      await prefs();
      TrustedClock.wall = () => DateTime(2026, 11, 26, 18, 30);
      final first = scooter();
      expect(first.read(vehicleProvider).batteryHealthKnown, isFalse);
      live(first).onEvent({'BOOL_PACK_SOH_STAT': true});
      first.dispose();

      TrustedClock.wall = () => DateTime(2026, 11, 29, 9);
      final next = scooter();
      final v = next.read(vehicleProvider);
      expect(v.batteryHealthKnown, isTrue);
      expect(v.batteryHealthGood, isFalse);
      expect(healthSummary(false, v.batteryHealthReportedMs), 'Reading changed · reported 26 Nov');

      live(next).onEvent({'BOOL_PACK_SOH_STAT': false});
      final later = next.read(vehicleProvider);
      expect(healthSummary(later.batteryHealthGood, later.batteryHealthReportedMs), 'Good · reported 29 Nov');
      next.dispose();
    });

    test('a report under a clock that cannot be right keeps the value and no date', () async {
      await prefs();
      // Before the firmware build date: the head unit before the network.
      TrustedClock.configure(firmwareBuildMs: DateTime(2026, 6).millisecondsSinceEpoch, elapsedRealtimeMs: 0);
      TrustedClock.wall = () => DateTime(2026, 1, 3);
      final c = scooter();
      live(c).onEvent({'BOOL_PACK_SOH_STAT': true});
      c.dispose();
      final v = scooter().read(vehicleProvider);
      expect(v.batteryHealthKnown, isTrue);
      expect(healthSummary(v.batteryHealthGood, v.batteryHealthReportedMs), 'Reading changed');
    });

    test('a report from another year says which', () {
      TrustedClock.wall = () => DateTime(2027, 1, 4);
      expect(healthSummary(true, DateTime(2026, 11, 26).millisecondsSinceEpoch), 'Good · reported 26 Nov 2026');
    });

    testWidgets('never reported is said in words, on the row and in the popup', (tester) async {
      await pump(tester, const VehicleInfoSection());
      expect(tester.widget<Text>(k('soh-status')).data, 'Not reported by the scooter');
      container.read(sohPopupOpenProvider.notifier).open();
      await tester.pump();
      expect(tester.widget<Text>(k('soh-value')).data, 'Not reported by the scooter');
      expect(find.text('—'), findsNothing);
      expect(find.descendant(of: k('soh-popup'), matching: find.textContaining(RegExp(r'^\d+ ?%'))), findsNothing);
    });

    testWidgets('the popup says what the scooter reported and when', (tester) async {
      TrustedClock.wall = () => DateTime(2026, 11, 26, 18, 30);
      await pump(tester, const VehicleInfoSection());
      await send(tester, {'BOOL_PACK_SOH_STAT': true});
      expect(tester.widget<Text>(k('soh-status')).data, 'Reading changed · reported 26 Nov');
      container.read(sohPopupOpenProvider.notifier).open();
      await tester.pump();
      expect(tester.widget<Text>(k('soh-value')).data, 'Reading changed');
      expect(tester.widget<Text>(k('soh-description')).data, contains('26 Nov'));
      expect(find.descendant(of: k('soh-popup'), matching: find.textContaining(RegExp(r'^\d+ ?%'))), findsNothing);
    });
  });
}
