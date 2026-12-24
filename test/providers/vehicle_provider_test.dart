import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_commands.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/ambient_health.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/services/can_link.dart' show CanLink, CanLockResult;
import 'package:opendash/services/can_session.dart' show canWriteTimeout;
import 'package:opendash/state/app_surface.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/alert_state.dart';
import 'package:opendash/state/backup_controls.dart';
import 'package:opendash/state/passcode_state.dart';
import 'package:opendash/state/riding_lockout.dart' show lockHeldProvider;
import 'package:opendash/state/projection_link.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/speed_over_read_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash/services/bt_bridge.dart';
import '../helpers/stock.dart';

class _Hpms extends BtBridge {
  _Hpms(this.profileType);
  final String? profileType;

  @override
  Stream<dynamic> events() => const Stream.empty();

  @override
  Future<Object?> invoke(String method, [Object? args]) async => method == 'profileType' ? profileType : true;
}

class _Harness {
  _Harness({bool sendOk = true, String software = 'gen1-moveos4-4.6.14', BtBridge? bridge}) {
    container = ProviderContainer(overrides: [
      if (bridge != null) btBridgeProvider.overrideWithValue(bridge),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(identity: stockIdentity(software), 
            events: events.stream,
            invoke: (method, args) async {
              // The boot handshake and the 1 Hz touch heartbeat get their
              // own lists so command-order tests stay about commands.
              if (args is Map && method == 'sendVoidCmd' && args['cmd'] == HhmisCmd.projectLoaded) {
                projectLoaded++;
              } else if (args is Map && method == 'sendBoolCmd' && args['cmd'] == HhmisCmd.touchStatus) {
                touches.add(args['value'] as bool);
              } else if (method == 'hyperChargePaymentStatus' || method == 'sendHyperChargerDueStatus') {
                // hypercharger_dues_test.dart
                return null;
              } else {
                calls.add('$method $args');
              }
              return sendOk;
            },
          )),
    ]);
  }

  final events = StreamController<dynamic>();
  final calls = <String>[];
  final touches = <bool>[];
  var projectLoaded = 0;
  late final ProviderContainer container;

  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  VehicleData get state => container.read(vehicleProvider);

  void dispose() {
    container.dispose();
    events.close();
  }
}

void main() {
  test('starts disconnected and locked, keeps the dashboard honest', () {
    final h = _Harness();
    expect(h.state.hhmisConnected, isFalse);
    expect(h.state.locked, isTrue);
    expect(h.state.wifiConnected, isFalse);
    expect(h.state.vin, '');
    h.dispose();
  });

  test('applies batches and flags the connection', () {
    final h = _Harness();
    h.notifier.onEvent({'_connected': true});
    expect(h.state.hhmisConnected, isTrue);
    h.notifier.onEvent({'INT_VEHICLE_SPEED': 37, 'INT_VEHICLE_STATE': 4});
    expect(h.state.speed, 37);
    expect(h.state.vehicleState, VehicleState.riding);
    h.dispose();
  });

  group('the rpm per km/h is learned from this scooter', () {
    setUp(() async {
      AnalyticsLogger.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
    });
    tearDown(PrefsService.resetForTest);

    void ride(_Harness h, double ratio) {
      for (var lap = 0; lap < 4; lap++) {
        for (var speed = 16; speed <= 60; speed++) {
          h.notifier.onEvent({'INT_VEHICLE_SPEED': speed, 'INT_VEHICLE_MOTOR_RPM': (speed * ratio).round()});
          expect(h.state.speedTrusted, isTrue, reason: 'a consistent pair at any ratio is trusted, $speed km/h');
        }
      }
    }

    test('an unknown scooter at 36 rpm per km/h rides trusted, then adopts its ratio and keeps it', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      expect(h.state.rpmPerKmh, 0);
      ride(h, 36.24);
      expect(h.state.rpmPerKmh, closeTo(36.24, 0.5));
      final logged = AnalyticsLogger.instance.recent('vehicle', 'rpm_ratio');
      expect(logged, hasLength(1));
      expect(logged.single['data'], containsPair('previous', 0));
      expect(PrefsService.getString(PrefsKeys.rpmPerKmh, ''), startsWith('1|'));
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 10, 'INT_VEHICLE_MOTOR_RPM': 1450});
      expect(h.state.speedUntrustedReason, 'speed_rpm_mismatch', reason: 'a learned ratio rejects a pair it does not fit');
      h.dispose();

      final again = _Harness();
      again.notifier.onEvent({'_connected': true});
      expect(again.state.rpmPerKmh, closeTo(36.24, 0.5), reason: 'kept across starts');
      again.dispose();
    });

    test('a frozen 0 under a turning motor is untrusted and teaches nothing', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      for (var rpm = 300; rpm < 2500; rpm += 5) {
        h.notifier.onEvent({'INT_VEHICLE_SPEED': 0, 'INT_VEHICLE_MOTOR_RPM': rpm});
        expect(h.state.speedUntrustedReason, 'speed_rpm_mismatch');
        expect(h.state.provenStopped, isFalse);
      }
      expect(h.state.rpmPerKmh, 0);
      expect(AnalyticsLogger.instance.recent('vehicle', 'rpm_ratio'), isEmpty);
      h.dispose();
    });

    test('stale data teaches nothing', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      h.container.read(vehicleProvider.notifier).state = h.state.copyWith(hhmisStale: true);
      for (var lap = 0; lap < 4; lap++) {
        for (var speed = 16; speed <= 60; speed++) {
          h.container.read(vehicleProvider.notifier).state = h.state.copyWith(speed: speed, rpm: speed * 36);
        }
      }
      expect(h.state.rpmPerKmh, 0);
      h.dispose();
    });
  });

  group('the speedometer over-read is learned from the head unit GPS', () {
    setUp(() async {
      AnalyticsLogger.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
    });
    tearDown(PrefsService.resetForTest);

    void ride(_Harness h, {int dash = 44, double ratio = 1.10, int seconds = 120, int startMs = 0}) {
      for (var i = 0; i < seconds; i++) {
        h.notifier.onEvent({'INT_VEHICLE_SPEED': dash});
        h.notifier.onEvent({
          '_gpsSpeed': {'kmh': dash / ratio, 'acc': 4.0, 'sacc': 0.4, 'brg': 180.0, 'ms': startMs + i * 1000},
        });
      }
    }

    test('phones get true speed once learned, the dash keeps its reading, kept across starts', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      h.notifier.onEvent({'_gpsSource': 'listening'});
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 44});
      expect(h.container.read(projectionSnapshotProvider)[ProjectionKeys.speedKmh], 44.0, reason: 'the dash reading until learned');
      ride(h);
      expect(h.container.read(speedOverReadProvider), closeTo(1.10, 0.005));
      expect(h.state.speed, 44, reason: 'the dash is never corrected');
      expect(h.container.read(projectionSnapshotProvider)[ProjectionKeys.speedKmh], 40.0);
      expect(PrefsService.getString(PrefsKeys.speedOverRead, ''), startsWith('1|'));
      final logged = AnalyticsLogger.instance.recent('vehicle', 'speed_over_read');
      expect(logged, hasLength(1));
      expect((logged.single['data'] as Map).keys.toSet(), {'ratio', 'previous', 'samples', 'spread'});
      expect(AnalyticsLogger.instance.recent('vehicle', 'gps_speed_source').single['data'], containsPair('state', 'listening'));
      expect(AnalyticsLogger.instance.recent('vehicle', 'gps_speed_first'), hasLength(1));
      h.dispose();

      final again = _Harness();
      again.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 44});
      expect(again.container.read(projectionSnapshotProvider)[ProjectionKeys.speedKmh], 40.0);
      again.dispose();
    });

    test('a GPS fix is not a scooter value and nothing about it reaches the log but quality', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      ride(h, seconds: 10);
      expect(AnalyticsLogger.instance.recent('hhmis', 'unknown_key_seen'), isEmpty);
      final all = jsonEncode(AnalyticsLogger.instance.recentDump().toList());
      expect(all, isNot(contains('"kmh"')));
      expect(all, isNot(contains('_gpsSpeed')));
      h.dispose();
    });

    test('untrusted or stale dash speed teaches nothing', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 44});
      h.notifier.state = h.state.copyWith(hhmisStale: true);
      for (var i = 0; i < 200; i++) {
        h.notifier.onEvent({
          '_gpsSpeed': {'kmh': 40.0, 'acc': 4.0, 'sacc': 0.4, 'brg': 180.0, 'ms': i * 1000},
        });
      }
      expect(h.container.read(speedOverReadProvider), 0);
      h.dispose();
    });
  });

  group('a speed that has never been reported', () {
    // Gen 3 (7.1.30) does not replay the speed at bind and sends it only
    // once the wheel turns: one process saw none in a day and 8 unlocks.
    test('parked, locked or at the passcode it is a standstill: Gen 3 never sends one there', () {
      for (final state in [0, 1, 2, 3]) {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': state, 'INT_BATTERY_SOC': 61});
        expect(h.state.speedSeen, isFalse);
        expect(h.state.speedUntrustedReason, isNull, reason: 'state $state');
        expect(h.state.provenStopped, isTrue, reason: 'state $state');
        h.dispose();
      }
    });

    test('with the motor on the default 0 proves nothing', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_BATTERY_SOC': 61});
      expect(h.state.vehicleState.motorOn, isTrue);
      expect(h.state.speed, 0);
      expect(h.state.speedUntrustedReason, 'speed_never_reported');
      expect(h.state.provenStopped, isFalse);
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
      expect(h.state.provenStopped, isTrue, reason: 'the key is the proof (4.6.14 and 5.0.2 replay it at bind)');
      h.dispose();
    });

    test('with the motor on, a motor reported at rest stands in for it; a turning one does not', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      h.notifier.onEvent({'INT_VEHICLE_MOTOR_RPM': 0});
      expect(h.state.provenStopped, isTrue);
      h.notifier.onEvent({'INT_VEHICLE_MOTOR_RPM': 2});
      expect(h.state.speedUntrustedReason, 'speed_never_reported', reason: 'inside the mismatch tolerance, but not at rest');
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 6});
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
      expect(h.state.provenStopped, isTrue, reason: 'a reported speed is believed as before');
      h.dispose();
    });

    test('a new connection has to prove it again', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 0, 'INT_VEHICLE_MOTOR_RPM': 0});
      expect(h.state.provenStopped, isTrue);
      h.notifier.onEvent({'_connected': false});
      h.notifier.onEvent({'_connected': true});
      expect(h.state.speedUntrustedReason, 'speed_never_reported');
      h.notifier.onEvent({'INT_VEHICLE_MOTOR_RPM': 0});
      expect(h.state.provenStopped, isTrue);
      h.dispose();
    });
  });

  // Seen at a cold boot: ESCL 1 (handlebar free) came with the vehicle
  // in PASSCODE and the dashboard showed for 129 ms.
  test('a free handlebar does not unlock while the vehicle says LOCK, ALARM or PASSCODE', () {
    for (final locked in [0, 1, 2]) {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': locked, 'INT_VEHICLE_ESCL_STATUS': 1});
      expect(h.state.locked, isTrue, reason: 'state $locked, same batch');
      h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
      h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
      expect(h.state.locked, isTrue, reason: 'state $locked, later batch');
      h.dispose();
    }
    final h = _Harness();
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_VEHICLE_ESCL_STATUS': 3});
    expect(h.state.locked, isTrue);
    h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
    expect(h.state.locked, isFalse, reason: 'on the charger the state stays 6 and ESCL is the unlock');
    h.dispose();
  });

  test('losing HHMIS keeps the last data on screen', () {
    final h = _Harness();
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 37, 'INT_BATTERY_SOC': 61});
    h.notifier.onEvent({'_connected': false});
    expect(h.state.hhmisConnected, isFalse);
    expect(h.state.speed, 37);
    expect(h.state.batterySoc, 61);
    h.notifier.onEvent({'INT_VEHICLE_SPEED': 12});
    expect(h.state.hhmisConnected, isTrue, reason: 'data flowing again means HHMIS is back');
    h.dispose();
  });

  test('stream events reach the notifier', () async {
    final h = _Harness();
    h.notifier;
    h.events.add({'INT_VEHICLE_SPEED': 9});
    await Future<void>.delayed(Duration.zero);
    expect(h.state.speed, 9);
    h.dispose();
  });

  test('commands go out as ClientCmds', () async {
    final h = _Harness();
    // Unlock so the openTrunk guard doesn't swallow it.
    h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
    h.notifier.lockScooter();
    // toggleLeftIndicator is a no-op; the test verifies the
    // other commands still go out.
    h.notifier.openTrunk();
    h.notifier.resetTrip();
    h.notifier.setFeature(RidingFeature.hillHold, true);
    h.notifier.setBrightness(40);
    h.notifier.setVolume(30, announce: false);
    h.notifier.mediaNext();
    await Future<void>.delayed(Duration.zero);
    expect(h.calls, containsAll([
      'sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}',
      'sendVoidCmd {cmd: VOID_UNLOCK_SEAT}',
      'sendVoidCmd {cmd: VOID_RESET_TRIPO_METER_B}',
      'sendIntCmd {cmd: HILL_HOLD_TOGGLE, value: 1}',
      'setBrightness {value: 40, persist: true}',
      // 30 % of the 15 STREAM_MUSIC steps.
      'setVolume 5',
      'mediaKey next',
    ]));
    expect(h.state.volume, 30);
    h.dispose();
  });

  void beamBackup(_Harness h, bool on) => h.container.read(backupControlsProvider.notifier).set(BackupControl.highBeam, on);

  group('high beam (PARTY_MODE 29/30, never echoed)', () {
    test('a second tap sends Off even though HHMIS never reported the beam on', () async {
      final h = _Harness();
      beamBackup(h, true);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'BOOL_HIGH_BEAM_STATUS': false});
      h.notifier.toggleHighBeam();
      expect(h.state.highBeam, isTrue);
      h.notifier.onEvent({'INT_VEHICLE_SPEED': 30, 'BOOL_HIGH_BEAM_STATUS': false});
      expect(h.state.highBeam, isTrue, reason: 'a later false echo must not hide the override');
      h.notifier.toggleHighBeam();
      expect(h.state.highBeam, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, ['sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_ON}', 'sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_OFF}']);
      h.dispose();
    });

    test('the handlebar switching the beam off ends an override', () async {
      final h = _Harness();
      beamBackup(h, true);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'BOOL_HIGH_BEAM_STATUS': false});
      h.notifier.toggleHighBeam();
      h.notifier.onEvent({'BOOL_HIGH_BEAM_STATUS': true});
      expect(h.state.highBeam, isTrue);
      h.notifier.onEvent({'BOOL_HIGH_BEAM_STATUS': false});
      expect(h.state.highBeam, isFalse);
      expect(AnalyticsLogger.instance.recent('hhmis', 'high_beam_override').last['data'], {'on': false, 'source': 'handlebar'});
      await Future<void>.delayed(Duration.zero);
      h.dispose();
    });

    test('LOCK switches an override off', () async {
      final h = _Harness();
      beamBackup(h, true);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 4});
      h.notifier.toggleHighBeam();
      h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
      expect(h.state.highBeam, isTrue);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
      expect(h.state.highBeam, isFalse);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, ['sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_ON}', 'sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_OFF}'], reason: 'Off goes out once');
      h.dispose();
    });
  });

  group('the high beam is a backup control, off by default', () {
    setUp(() async {
      AnalyticsLogger.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
    });
    tearDown(PrefsService.resetForTest);

    test('with it off a tap sends nothing and the beam is what the scooter says', () async {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'BOOL_HIGH_BEAM_STATUS': false});
      h.notifier.toggleHighBeam();
      expect(h.state.highBeam, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(h.calls.where((c) => c.contains('HIGH_BEAM')), isEmpty);
      h.dispose();
    });

    test('with it off the send site refuses both beam commands', () async {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      expect(await h.notifier.debugSend('sendVoidCmd', {'cmd': HhmisCmd.highBeamOn}), isFalse);
      expect(await h.notifier.debugSend('sendVoidCmd', {'cmd': HhmisCmd.highBeamOff}), isFalse);
      expect(h.calls, isEmpty);
      expect(AnalyticsLogger.instance.recent('hhmis', 'cmd_refused').map((e) => (e['data']! as Map)['why']), ['backup_off', 'backup_off']);
      beamBackup(h, true);
      expect(await h.notifier.debugSend('sendVoidCmd', {'cmd': HhmisCmd.highBeamOn}), isTrue);
      expect(h.calls, ['sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_ON}']);
      h.dispose();
    });

    test('with it off a tap on a beam the smart headlight holds sends nothing either', () async {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'BOOL_HIGH_BEAM_STATUS': true});
      h.notifier.setSmartHeadlightMode(SmartHeadlight.auto);
      h.calls.clear();
      h.notifier.toggleHighBeam();
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, isEmpty);
      expect(h.state.smartHeadlight, SmartHeadlight.auto);
      h.dispose();
    });

    test('turned off with our beam lit: Off goes out once, then nothing', () async {
      final h = _Harness();
      beamBackup(h, true);
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'BOOL_HIGH_BEAM_STATUS': false});
      h.notifier.toggleHighBeam();
      expect(h.state.highBeam, isTrue);
      beamBackup(h, false);
      expect(h.state.highBeam, isFalse);
      expect(AnalyticsLogger.instance.recent('hhmis', 'high_beam_override').last['data'], {'on': false, 'source': 'backup_off'});
      h.notifier.toggleHighBeam();
      h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
      await Future<void>.delayed(Duration.zero);
      expect(h.calls.where((c) => c.contains('HIGH_BEAM')), ['sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_ON}', 'sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_OFF}']);
      h.dispose();
    });

    test('turned off with no beam of ours lit: nothing is sent', () async {
      final h = _Harness();
      beamBackup(h, true);
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      beamBackup(h, false);
      await Future<void>.delayed(Duration.zero);
      expect(h.calls.where((c) => c.contains('HIGH_BEAM')), isEmpty);
      h.dispose();
    });

    test('a beam an older dashboard lit is put out once at the bind, the backup being off', () async {
      SharedPreferences.setMockInitialValues({PrefsKeys.highBeamOverride: true});
      await PrefsService.init();
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'BOOL_HIGH_BEAM_STATUS': false});
      expect(h.state.highBeam, isFalse);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
      await Future<void>.delayed(Duration.zero);
      expect(h.calls.where((c) => c.contains('HIGH_BEAM')), ['sendVoidCmd {cmd: PARTY_MODE_HIGH_BEAM_OFF}']);
      expect(PrefsService.getBool(PrefsKeys.highBeamOverride, true), isFalse);
      h.dispose();
    });
  });

  test('ignored HHMIS keys are not reported unknown; others log their first value', () {
    AnalyticsLogger.instance.resetForTest();
    final h = _Harness();
    h.notifier.onEvent({'FLOAT_VEHICLE_GYRO_X': 0.4, 'INT_SOMETHING_NEW': 7});
    final seen = AnalyticsLogger.instance.recent('hhmis', 'unknown_key_seen').map((e) => e['data']! as Map).toList();
    expect(seen.map((d) => d['key']), ['INT_SOMETHING_NEW']);
    expect(seen.single['value'], 7);
    h.dispose();
  });

  test('restart is stock\'s VOID_REBOOT_ON_FAULT_ACK (23)', () async {
    final h = _Harness();
    expect(await h.notifier.rebootScooter(), isTrue);
    expect(h.calls, ['sendVoidCmd {cmd: VOID_REBOOT_ON_FAULT_ACK}']);
    h.dispose();
  });

  group('INT_VEHICLE_COMMAND (CommandFromVehicle ordinals)', () {
    test('side stand (59) and no brake (62) flash their hint banners; 0 and 148 do nothing', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 59});
        expect(h.state.hintStandToRide, isTrue);
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 62});
        expect(h.state.hintBrakeToStart, isTrue);
        async.elapse(VehicleNotifier.hintDuration);
        expect(h.state.hintStandToRide, isFalse);
        expect(h.state.hintBrakeToStart, isFalse);
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 148});
        expect(h.state.alerts, isEmpty);
        expect(AnalyticsLogger.instance.recent('hhmis', 'vehicle_command'), hasLength(4));
        h.dispose();
      });
    });

    // 2026-11-26: back from the stock dashboard, HHMIS resent no stand and
    // ours read "up" while the VCU refused twice over the stand.
    test('a stand refusal (59 / 160) means the stand is down, whatever we last heard', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': false});
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 160});
        expect(h.state.sideStand, isTrue);
        expect(AnalyticsLogger.instance.recent('hhmis', 'stand_inferred'), hasLength(1));
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 59});
        expect(AnalyticsLogger.instance.recent('hhmis', 'stand_inferred'), hasLength(1), reason: 'already down');
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': false});
        expect(h.state.sideStand, isFalse, reason: 'the next real report wins');
        h.dispose();
      });
    });

    // A refused start reaches us as a vehicle command (59 / 62), as a TX 14
    // popup (3 / 6), or as both: one banner, never a toast as well.
    test('a ride refusal is one surface: its banner, no toast and no notice', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.container.listen(toastProvider, (_, _) {});
        const refusals = <(Map<String, Object?>, AlertKind)>[
          ({'INT_VEHICLE_COMMAND': 59}, AlertKind.standToRide),
          ({'INT_VEHICLE_COMMAND': 62}, AlertKind.brakeToStart),
          ({'_notificationPopup': {'id': 3, 'type': 0, 'status': true}}, AlertKind.driveModeInPark),
          ({'_notificationPopup': {'id': 6, 'type': 0, 'status': true}}, AlertKind.unplugChargerToRide),
          // Both callbacks for the one refusal.
          ({'INT_VEHICLE_COMMAND': 130, '_notificationPopup': {'id': 6, 'type': 0, 'status': true}}, AlertKind.unplugChargerToRide),
        ];
        for (final (batch, kind) in refusals) {
          h.notifier.onEvent(batch);
          expect(h.state.alerts.map((a) => a.kind), [kind], reason: '$batch');
          expect(h.state.notice, isNull, reason: '$batch');
          async.elapse(VehicleNotifier.hintDuration);
          expect(h.state.alerts, isEmpty);
        }
        expect(AnalyticsLogger.instance.recent('ui', 'toast'), isEmpty);
        h.dispose();
      });
    });

    test('a derate holds its notice until 0, latches derating until a rerate', () {
      final h = _Harness();
      final shown = <String>[];
      h.container.listen(toastProvider, (_, t) {
        if (t != null) shown.add(t.message);
      });
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 13});
      expect(h.state.notice?.title, 'Overheating');
      expect(h.state.alerts.map((a) => a.kind), [AlertKind.vehicleNotice]);
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
      expect(h.state.notice, isNull);
      expect(h.state.deratingActive, isTrue);
      expect(h.state.alerts, isEmpty, reason: 'the status strip says it, no banner');
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 51});
      expect(h.state.deratingActive, isFalse);
      expect(shown, ['Full performance restored']);
      h.dispose();
    });

    group('touchDisabled release path', () {
      test('first-ever false is ignored (no true seen yet)', () {
        final h = _Harness();
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false});
        expect(h.state.touchDisabled, isFalse,
            reason: 'first false after bind: pin pad must stay alive');
        h.dispose();
      });

      test('a false after a true disables touch and clears digits', () {
        final h = _Harness();
        // Prime: see a true.
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_SPEED': 30, 'INT_VEHICLE_STATE': 4});
        // Fill some passcode digits.
        final p = h.container.read(passcodeProvider.notifier);
        p.enterDigit(1);
        p.enterDigit(2);
        p.enterDigit(3);
        expect(h.container.read(passcodeProvider).enteredDigits, [1, 2, 3]);
        // Now power drops: touch disabled, digits wiped.
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_SPEED': 30, 'INT_VEHICLE_STATE': 4});
        expect(h.state.touchDisabled, isTrue);
        expect(h.container.read(passcodeProvider).enteredDigits, isEmpty);
        h.dispose();
      });

      // At the lock screen the scooter is parked, the gate is
      // released in the same batch, and two typed digits survived the
      // screen timing out.
      test('screen off at the lock screen clears typed digits though the gate stays open', () {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 2});
        final p = h.container.read(passcodeProvider.notifier);
        p.enterDigit(1);
        p.enterDigit(2);
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false});
        expect(h.state.touchDisabled, isFalse);
        expect(h.container.read(passcodeProvider).enteredDigits, isEmpty);
        expect(AnalyticsLogger.instance.recent('safety', 'passcode_cleared').single['data'], {'reason': 'screen_off', 'digits': 2});
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true});
        p.enterDigit(3);
        expect(h.container.read(passcodeProvider).enteredDigits, [3]);
        h.dispose();
      });

      test('PARK or low speed releases the gate', () {
        final h = _Harness();
        // Set up a 'touch disabled' state.
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_SPEED': 30, 'INT_VEHICLE_STATE': 4});
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_SPEED': 30, 'INT_VEHICLE_STATE': 4});
        expect(h.state.touchDisabled, isTrue);
        // Slowing down below 2 km/h clears it.
        h.notifier.onEvent({'INT_VEHICLE_SPEED': 1});
        expect(h.state.touchDisabled, isFalse);
        h.dispose();
      });
    });

    // 2026-11-21 and 2026-11-25, Gen 3: the display was woken (adb) after the
    // scooter had locked and gone to sleep. HHMIS answered the right PIN with
    // success after ~3 s, the VCU never left LOCK, and the pad stayed green
    // and dead, even once the scooter woke.
    group('scooter asleep at the lock screen', () {
      void lockAndCut(_Harness h) {
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
      }

      test('the display going off after the power flag drops while locked means asleep', () {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        lockAndCut(h);
        expect(h.state.scooterAsleep, isFalse, reason: 'the VCU is still up until it cuts the display');
        h.notifier.onLifecyclePause();
        expect(h.state.scooterAsleep, isTrue);
        h.notifier.onLifecycleResume();
        expect(h.state.scooterAsleep, isTrue, reason: 'a woken display does not wake the scooter');
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true});
        expect(h.state.scooterAsleep, isFalse);
        expect(AnalyticsLogger.instance.recent('safety', 'scooter_asleep').map((e) => e['data']).toList(), [
          {'on': true},
          {'on': false, 'by': 'power_flag'},
        ]);
        h.dispose();
      });

      test('not asleep when unlocked or the flag is up', () {
        final h = _Harness();
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 0});
        h.notifier.onLifecyclePause();
        expect(h.state.scooterAsleep, isFalse, reason: 'flag up');
        h.notifier.onLifecycleResume();
        h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 3});
        h.notifier.onLifecyclePause();
        expect(h.state.scooterAsleep, isFalse, reason: 'unlocked: another app in front');
        h.dispose();
      });

      test('a live state other than LOCK wakes it (PASSCODE on wake)', () {
        final h = _Harness();
        lockAndCut(h);
        h.notifier.onLifecyclePause();
        h.notifier.onEvent({'INT_VEHICLE_STATE': 2});
        expect(h.state.scooterAsleep, isFalse);
        h.dispose();
      });

      test('asleep wipes typed digits', () {
        final h = _Harness();
        lockAndCut(h);
        final p = h.container.read(passcodeProvider.notifier);
        p.enterDigit(1);
        p.enterDigit(2);
        h.notifier.onLifecyclePause();
        expect(h.container.read(passcodeProvider).enteredDigits, isEmpty);
        h.dispose();
      });

      test('a right PIN the VCU never acts on frees the pad after a while', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          final h = _Harness();
          final toasts = <String>[];
          h.container.listen(toastProvider, (_, t) {
            if (t != null) toasts.add(t.message);
          });
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 0});
          final p = h.container.read(passcodeProvider.notifier);
          for (final d in [1, 2, 3, 4, 5, 6]) {
            p.enterDigit(d);
          }
          async.flushMicrotasks();
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
          async.flushMicrotasks();
          expect(h.container.read(passcodeProvider).lastResult, PasscodeResult.success);
          async.elapse(PasscodeNotifier.unlockWait - const Duration(milliseconds: 100));
          expect(h.container.read(passcodeProvider).lastResult, PasscodeResult.success);
          async.elapse(const Duration(milliseconds: 200));
          final pass = h.container.read(passcodeProvider);
          expect(pass.lastResult, isNull);
          expect(pass.enteredDigits, isEmpty);
          expect(toasts, ["The scooter didn't unlock. Wake it and try again"]);
          expect(AnalyticsLogger.instance.recent('safety', 'unlock_not_followed'), hasLength(1));
          p.enterDigit(7);
          expect(h.container.read(passcodeProvider).enteredDigits, [7], reason: 'the pad takes digits again');
          h.dispose();
        });
      });

      test('a right PIN that unlocks leaves no timer behind', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          final h = _Harness();
          h.container.listen(toastProvider, (_, _) {});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 0});
          final p = h.container.read(passcodeProvider.notifier);
          for (final d in [1, 2, 3, 4, 5, 6]) {
            p.enterDigit(d);
          }
          async.flushMicrotasks();
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}, 'INT_VEHICLE_STATE': 3});
          async.elapse(const Duration(seconds: 10));
          expect(AnalyticsLogger.instance.recent('safety', 'unlock_not_followed'), isEmpty);
          h.dispose();
        });
      });
    });

    // 2026-11-28, Gen 1 / MoveOS 5: a charge finished, the VCU went to standby
    // within 2 s (state 0, power flag down) and the display stayed on for
    // minutes with a live keypad. A PIN then came back "right" after 3.08 s
    // (HHMIS's 30 x 100 ms wait for the VCU ran out) and nothing unlocked.
    group('standby with the display still on', () {
      void standby(void Function(FakeAsync async, _Harness h, List<String> toasts) body) {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness();
          final toasts = <String>[];
          h.container.listen(toastProvider, (_, t) {
            if (t != null) toasts.add(t.message);
          });
          h.container.listen(passcodeProvider, (_, _) {});
          try {
            body(async, h, toasts);
          } finally {
            h.dispose();
            AnalyticsLogger.instance.monoOverride = null;
          }
        });
      }

      List<Object?> asleepLog() =>
          AnalyticsLogger.instance.recent('safety', 'scooter_asleep').map((e) => e['data']).toList();

      void typePin(FakeAsync async, _Harness h) {
        for (final d in [1, 2, 3, 4, 5, 6]) {
          h.container.read(passcodeProvider.notifier).enterDigit(d);
        }
        async.flushMicrotasks();
      }

      // Gen 3 (7.1.30): the flag drops with every lock and the VCU stays up
      // about a minute; PINs typed 6 to 59 s after a lock unlocked at once.
      test('a PIN 30 s after a lock with the flag down has its keypad and unlocks', () {
        standby((async, h, toasts) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(const Duration(seconds: 30));
          expect(h.state.scooterAsleep, isFalse);
          expect(h.notifier.lockRest.value, isNull);
          typePin(async, h);
          async.elapse(const Duration(milliseconds: 200));
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
          async.flushMicrotasks();
          expect(h.container.read(passcodeProvider).lastResult, PasscodeResult.success);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          expect(h.state.locked, isFalse);
          async.elapse(const Duration(minutes: 5));
          expect(h.state.scooterAsleep, isFalse);
          expect(toasts, isEmpty);
          expect(asleepLog(), isEmpty);
        });
      });

      // The same scooter, 315 s after a lock: a wake (stand or wheel moved)
      // took the state to PASSCODE without raising the flag, and the PIN worked.
      test('a wake that moves the state and leaves the flag down keeps the keypad', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(const Duration(seconds: 60));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 2});
          async.elapse(const Duration(minutes: 10));
          expect(h.state.scooterAsleep, isFalse, reason: 'PASSCODE: awake, however long');
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          async.elapse(AidlVehicleNotifier.standbyAfter - const Duration(seconds: 1));
          expect(h.state.scooterAsleep, isFalse, reason: 'the count started again at the wake\'s end');
          async.elapse(const Duration(seconds: 2));
          expect(h.state.scooterAsleep, isTrue);
        });
        // A wake once the rest is showing ends it.
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(AidlVehicleNotifier.standbyAfter + const Duration(seconds: 1));
          expect(h.state.scooterAsleep, isTrue);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 2});
          expect(h.state.scooterAsleep, isFalse);
          expect(h.notifier.lockRest.value, isNull);
        });
      });

      test('a touch on the rest brings the keypad back, and the count starts again', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(AidlVehicleNotifier.standbyAfter + const Duration(seconds: 1));
          expect(h.notifier.lockRest.value, LockRest.standby);
          h.notifier.keypadBack();
          expect(h.state.scooterAsleep, isFalse);
          expect(h.notifier.lockRest.value, isNull);
          expect(asleepLog().last, {'on': false, 'by': 'touch'});
          h.container.read(passcodeProvider.notifier).enterDigit(1);
          expect(h.container.read(passcodeProvider).enteredDigits, [1]);
          async.elapse(AidlVehicleNotifier.standbyAfter + const Duration(seconds: 1));
          expect(h.state.scooterAsleep, isTrue, reason: 'left alone, it rests again');
        });
      });

      test('locked with the flag down and no wake for longer than the window rests the lock screen', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(AidlVehicleNotifier.standbyAfter - const Duration(milliseconds: 100));
          expect(h.state.scooterAsleep, isFalse, reason: 'the VCU stays up about a minute after a lock');
          expect(h.notifier.lockRest.value, isNull);
          async.elapse(const Duration(milliseconds: 200));
          expect(h.state.scooterAsleep, isTrue);
          expect(h.notifier.lockRest.value, LockRest.standby);
          expect(asleepLog(), [
            {'on': true, 'by': 'standby', 'charge_done': false},
          ]);
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true});
          expect(h.state.scooterAsleep, isFalse);
          expect(h.notifier.lockRest.value, isNull);
        });
      });

      test('a charge that has just finished is what the rest says', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 6, 'INT_CHARGE_STATUS': 2});
          expect(h.state.chargingState, ChargingState.complete);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0, 'INT_CHARGE_STATUS': 0});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false});
          async.elapse(AidlVehicleNotifier.standbyAfter + const Duration(milliseconds: 100));
          expect(h.state.locked, isTrue);
          expect(h.notifier.lockRest.value, LockRest.chargeDone);
          expect(asleepLog().single, {'on': true, 'by': 'standby', 'charge_done': true});
        });
      });

      test('a flag that comes back inside the window, or was never sent, changes nothing', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(const Duration(seconds: 2));
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 2});
          async.elapse(const Duration(minutes: 1));
          expect(h.state.scooterAsleep, isFalse, reason: 'woken inside the window');
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false});
          async.elapse(const Duration(minutes: 1));
          expect(h.state.scooterAsleep, isFalse, reason: 'PASSCODE, not LOCK: the VCU is up and waiting for the PIN');
        });
        standby((async, h, _) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          async.elapse(const Duration(minutes: 10));
          expect(h.state.locked, isTrue);
          expect(h.state.scooterAsleep, isFalse, reason: 'a build that never reports the flag keeps its keypad');
          expect(h.notifier.lockRest.value, isNull);
        });
      });

      test('unlocked, the flag down never rests anything', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false});
          async.elapse(const Duration(minutes: 1));
          expect(h.state.scooterAsleep, isFalse);
        });
      });

      test('the display going off while resting is the black, touch-for-a-hint sleep', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(AidlVehicleNotifier.standbyAfter + const Duration(milliseconds: 100));
          h.notifier.onLifecyclePause();
          expect(h.state.scooterAsleep, isTrue);
          expect(h.notifier.lockRest.value, isNull);
        });
      });

      test('a "right" PIN that took the no-acknowledgement 3 s with the flag down is not delivered', () {
        standby((async, h, toasts) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(const Duration(seconds: 1));
          typePin(async, h);
          async.elapse(const Duration(milliseconds: 3080));
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
          async.flushMicrotasks();
          final pass = h.container.read(passcodeProvider);
          expect(pass.lastResult, isNull, reason: 'never the green "unlocking" state');
          expect(pass.enteredDigits, isEmpty);
          expect(toasts, ["The scooter didn't unlock. Wake it and try again"]);
          expect(h.notifier.passcodeUnanswered.value, isFalse, reason: 'HHMIS answered; the stock way out is not offered');
          expect(h.state.scooterAsleep, isTrue, reason: 'and the keypad makes way at once');
          expect(h.notifier.lockRest.value, LockRest.standby);
          expect(AnalyticsLogger.instance.recent('safety', 'passcode_not_delivered').single['data'],
              {'round_trip_ms': 3080, 'power_flag_s': 4});
          expect(asleepLog().single, {'on': true, 'by': 'no_ack', 'charge_done': false});
          async.elapse(const Duration(seconds: 30));
          expect(toasts, hasLength(1), reason: 'no second toast 5 s later');
          expect(AnalyticsLogger.instance.recent('safety', 'unlock_not_followed'), isEmpty);
        });
      });

      test('a quick answer with the flag down, and a slow one with it up, stay a success', () {
        standby((async, h, toasts) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          typePin(async, h);
          async.elapse(const Duration(milliseconds: 300));
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
          async.flushMicrotasks();
          expect(h.container.read(passcodeProvider).lastResult, PasscodeResult.success);
          expect(toasts, isEmpty);
        });
        standby((async, h, toasts) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 0});
          typePin(async, h);
          async.elapse(const Duration(milliseconds: 3080));
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
          async.flushMicrotasks();
          expect(h.container.read(passcodeProvider).lastResult, PasscodeResult.success);
          expect(AnalyticsLogger.instance.recent('safety', 'passcode_not_delivered'), isEmpty);
        });
      });

      test('each PIN sent to unlock logs the power flag, its age and the charge state; never the PIN', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 6, 'INT_CHARGE_STATUS': 2});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false, 'INT_VEHICLE_STATE': 0});
          async.elapse(const Duration(seconds: 3));
          typePin(async, h);
          final sent = AnalyticsLogger.instance.recent('safety', 'passcode_sent').single['data']! as Map;
          expect(sent, {'head_unit_power': false, 'power_flag_s': 3, 'state': 0, 'charging_state': 'complete', 'charge_mode': 0});
          expect('${AnalyticsLogger.instance.recent('safety', 'passcode_sent')}', isNot(contains('123456')));
          h.notifier.checkPasscode('123456');
          async.flushMicrotasks();
          expect(AnalyticsLogger.instance.recent('safety', 'passcode_sent'), hasLength(1), reason: 'not for a verify-only check');
        });
      });

      test('LOCK with no steering-lock change is logged as standby, a real lock is not', () {
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 6, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_CHARGE_STATUS': 2});
          async.elapse(const Duration(minutes: 5));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': false});
          async.elapse(AidlVehicleNotifier.standbyNotLockAfter + const Duration(milliseconds: 100));
          expect(AnalyticsLogger.instance.recent('safety', 'standby_not_lock').single['data'],
              {'from': 6, 'escl': 3, 'head_unit_power': false, 'charging_state': 'complete', 'charge_mode': 0, 'charger': true});
        });
        standby((async, h, _) {
          h.notifier.onEvent({'BOOL_HEAD_UNIT_POWER_FLAG': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          async.elapse(const Duration(minutes: 5));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3});
          async.elapse(const Duration(seconds: 10));
          expect(AnalyticsLogger.instance.recent('safety', 'standby_not_lock'), isEmpty);
        });
      });
    });

    // An unknown INT_VEHICLE_COMMAND ordinal
    // must not clear the current notice. Only a 0 close or a new known
    // ordinal replaces it. knownUnmappedCommands log as known but also
    // do not clear.
    test('unknown or knownUnmapped ordinal does not clear the current notice', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
        expect(h.state.notice?.command, 162);
        // An unknown ordinal (999 is not in any table) leaves the notice.
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 999});
        expect(h.state.notice?.command, 162, reason: 'unknown must not clear');
        // A knownUnmapped ordinal (148) also leaves the notice.
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 148});
        expect(h.state.notice?.command, 162, reason: 'knownUnmapped must not clear');
        async.elapse(AidlVehicleNotifier.noticeMinDisplay);
        expect(h.state.notice?.command, 162, reason: 'nothing asked to close it');
        // 0 clears, as stock does.
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
        expect(h.state.notice, isNull);
        h.dispose();
      });
    });

    // CAN_FAIL (93) latches faultActive; the matching
    // rerate (98 _readyAgain) must clear it. Without this the fault
    // stays shown even after the vehicle reports normal again.
    test('rerate (98) clears a latched fault (CAN_FAIL 93)', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 93});
      expect(h.state.faultActive, isTrue);
      expect(h.state.faultCode, 'C93');
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 98});
      expect(h.state.faultActive, isFalse);
      expect(h.state.faultCode, '');
      expect(h.state.deratingActive, isFalse);
      h.dispose();
    });

    test('a fault latches until LOCK; a new command replaces the notice', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
        expect(h.state.notice?.priority, AlertPriority.critical);
        expect(h.state.faultActive, isTrue);
        expect(h.state.faultCode, 'C162');
        async.elapse(AidlVehicleNotifier.noticeMinDisplay);
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 58});
        expect(h.state.notice?.command, 58);
        async.elapse(AidlVehicleNotifier.noticeMinDisplay);
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
        expect(h.state.notice, isNull);
        expect(h.state.faultActive, isTrue, reason: '0 closes the popup, not the fault');
        h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
        h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
        expect(h.state.faultActive, isFalse);
        h.dispose();
      });
    });

    group('minimum display time of a held notice', () {
      List<Object?> banners(String evt) => [
            for (final e in AnalyticsLogger.instance.recent('modal', evt))
              if ((e['data']! as Map)['name'] == 'alert_banner') (e['data']! as Map)['command'],
          ];

      // Seen on a ride: 134 / 0 about 400 ms apart, three times.
      test('134 / 0 three times in three seconds is one notice, up for 4 s', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          final h = _Harness();
          h.container.listen(dismissedAlertsProvider, (_, _) {});
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
          var changes = 0;
          h.container.listen(vehicleProvider.select((v) => v.notice), (_, _) => changes++);
          const ms = Duration(milliseconds: 1);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 134});
          async.elapse(ms * 384);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice?.command, 134, reason: 'the close waits');
          async.elapse(ms * 617);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 134});
          async.elapse(ms * 375);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          async.elapse(ms * 718);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 134});
          async.elapse(ms * 379);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice?.title, 'Hill hold');
          expect(changes, 1, reason: 'a repeat does not re-trigger the banner');
          async.elapse(AidlVehicleNotifier.noticeMinDisplay - ms * 2473 - ms);
          expect(h.state.notice?.command, 134);
          async.elapse(ms);
          expect(h.state.notice, isNull, reason: '4 s after it first appeared');
          expect(banners('show'), [134]);
          expect(banners('dismiss'), [134]);
          expect(AnalyticsLogger.instance.recent('hhmis', 'notice_deferred'), hasLength(3));
          h.dispose();
        });
      });

      test('a repeat after the close was deferred keeps the notice up', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 134});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 134});
          async.elapse(AidlVehicleNotifier.noticeMinDisplay * 2);
          expect(h.state.notice?.command, 134, reason: 'the condition came back and was not closed again');
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice, isNull, reason: 'past the minimum a close is immediate');
          h.dispose();
        });
      });

      test('equal or higher priority replaces at once; lower priority waits', () {
        fakeAsync((async) {
          final h = _Harness();
          // info -> info
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 134});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 58});
          expect(h.state.notice?.command, 58);
          // info -> critical
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
          expect(h.state.notice?.command, 162);
          expect(h.state.faultActive, isTrue);
          // critical -> warning waits, but its latch does not
          async.elapse(const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 3});
          expect(h.state.notice?.command, 162);
          expect(h.state.deratingActive, isTrue);
          async.elapse(const Duration(seconds: 3));
          expect(h.state.notice?.command, 3, reason: 'shown once the fault notice had its 4 s');
          async.elapse(const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice?.command, 3, reason: 'the waiting notice gets its own minimum');
          async.elapse(const Duration(seconds: 3));
          expect(h.state.notice, isNull);
          h.dispose();
        });
      });

      test('countdowns and the hill-hold release keep their own timing', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 9});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice, isNull, reason: 'a countdown closes on 0 at once');
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 9});
          expect(h.state.notice?.body, 'Switching to Park in 10 s', reason: 'a countdown does not wait its turn');
          async.elapse(const Duration(seconds: 10));
          expect(h.state.notice, isNull);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
          h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 4});
          expect(h.state.notice?.command, hillHoldNoticeId, reason: 'not held back by the minimum');
          async.elapse(const Duration(seconds: 3));
          expect(h.state.notice, isNull);
          h.dispose();
        });
      });

      test('LOCK clears a notice inside its minimum, and a waiting one is dropped', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 3});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.notice, isNull);
          async.elapse(AidlVehicleNotifier.noticeMinDisplay);
          expect(h.state.notice, isNull);
          h.dispose();
        });
      });
    });

    // Text read from stock HHMIC
    // `VehicleInfoManager.handleDerateEvents` + `NotificationText`.
    test('the 16 once-parked ordinals now show stock\'s message', () => fakeAsync((async) {
      AnalyticsLogger.instance.resetForTest();
      final h = _Harness();
      final shown = <String>[];
      h.container.listen(toastProvider, (_, t) {
        if (t != null) shown.add(t.message);
      });
      const held = {
        108: 'Charging not started',
        109: 'Charging not started',
        125: 'Riding access withdrawn',
        134: 'Hill hold',
        138: 'Access withdrawn',
        139: 'Scooter fault',
        140: 'Scooter fault',
        180: 'Not delivered yet',
        181: 'Ready for delivery',
        182: 'Service mode',
        183: 'Service mode',
        184: "Parts don't match",
        185: 'Drive blocked',
      };
      for (final MapEntry(key: ordinal, value: title) in held.entries) {
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': ordinal});
        async.elapse(AidlVehicleNotifier.noticeMinDisplay);
        expect(h.state.notice?.command, ordinal);
        expect(h.state.notice?.title, title);
        expect(h.state.notice?.body, isNotEmpty);
      }
      // Red in stock, but a refusal: critical banner, no fault latch.
      for (final ordinal in [125, 138, 180, 182, 184, 185]) {
        expect(vehicleCommands[ordinal]!.priority, AlertPriority.critical, reason: '$ordinal');
        expect(vehicleCommands[ordinal]!.effect, CommandEffect.info, reason: '$ordinal');
      }
      expect(vehicleCommands[181]!.priority, AlertPriority.warning);
      expect(vehicleCommands[139]!.effect, CommandEffect.fault, reason: 'stock reuses the text of 73');
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
      expect(h.state.notice, isNull);
      // 3 s popups in stock: toasts.
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 146});
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 147});
      expect(shown, ['Sport and Hyper blocked by the owner', 'Hyper blocked by the owner']);
      expect(h.state.notice, isNull);
      // 160 is 59's popup.
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 160});
      expect(h.state.hintStandToRide, isTrue);
      expect(knownUnmappedCommands, {60, 111, 148, 192, 208}, reason: '60, 148, 192 and 208: stock shows nothing of its own; 111: the charge status says it once');
      final logged = AnalyticsLogger.instance.recent('hhmis', 'vehicle_command').map((e) => e['data']! as Map);
      expect(logged.where((d) => d['value'] != 0).every((d) => d['known'] == true), isTrue);
      expect(logged.any((d) => d['unmapped'] == true), isFalse);
      h.dispose();
    }));

    // MoveOS 5 HHMIC `handleDerateEvents` and `COTAConfigurationManager`'s
    // default texts: refusals that say why a press did nothing.
    group('MoveOS 5 refusal and restriction notices', () {
      List<String> appCommands() {
        final kt = File('android/app/src/main/kotlin/in/abhijithvijayan/opendash/hhmis/StockFixtures.kt').readAsStringSync();
        final list = kt.substring(kt.indexOf('APP_VEHICLE_COMMANDS'), kt.indexOf('val ALL'));
        return [for (final m in RegExp(r'"(\w+)"').allMatches(list)) m.group(1)!];
      }

      const named = {
        152: 'Accident_Detected',
        176: 'UPGRADE_FOR_BOOSTCHARGER',
        177: 'UPGRADE_FOR_FASTCHARGER',
        178: 'UPGRADE_FOR_HILLHOLD',
        187: 'ENABLE_RIDE_TO_REVERSE',
        194: 'PM_SCHEME_NOTIF_1',
        198: 'PM_SCHEME_NOTIF_5',
        201: 'ENABLE_RIDE_TO_SWITCH_MODE',
        202: 'COME_TO_HALT_TO_TURNOFF',
        203: 'TP_HYPER_NA',
        204: 'TP_SPORT_NA',
        205: 'TP_ECO_NA',
        206: 'TP_REVERSE_NA',
        207: 'TP_CRUISE_NA',
        208: 'TP_CHARGING_NA',
        211: 'JOB_OPEN_RANGE_EXHAUST',
        212: 'NOT_DELIVERED_RANGE_EXHAUST',
        213: 'NOT_DELIVER_RESTRICTED_ECO',
        214: 'NOT_DELIVER_RESTRICTED_NORMAL',
        215: 'JOB_OPEN_RESTRICTED_ECO',
        216: 'JOB_OPEN_RESTRICTED_NORMAL',
      };

      test('the app numbers them by their stock names', () {
        final app = appCommands();
        for (final MapEntry(key: ordinal, value: name) in named.entries) {
          expect(app[ordinal], name, reason: '$ordinal');
        }
      });

      test('held refusals and restrictions show until the next command', () => fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        const held = {
          201: "Can't change mode",
          202: "Can't switch off",
          203: 'Hyper not included',
          204: 'Sport not included',
          205: 'Eco not included',
          206: 'Reverse not included',
          207: 'Cruise not included',
          211: 'Service mode',
          212: 'Pre-delivery',
          213: 'Pre-delivery',
          214: 'Pre-delivery',
          215: 'Service mode',
          216: 'Service mode',
          194: 'PM e-drive incomplete',
          198: 'PM e-drive incomplete',
        };
        for (final MapEntry(key: ordinal, value: title) in held.entries) {
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': ordinal});
          async.elapse(AidlVehicleNotifier.noticeMinDisplay);
          expect(h.state.notice?.command, ordinal);
          expect(h.state.notice?.title, title);
          expect(vehicleCommands[ordinal]!.effect, CommandEffect.info, reason: '$ordinal');
        }
        expect(vehicleCommands[194]!.priority, AlertPriority.critical, reason: 'red in stock');
        expect(vehicleCommands[207]!.body, 'Needs MoveOS+');
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
        expect(h.state.notice, isNull);
        expect(knownUnmappedCommands, contains(208), reason: 'stock has no popup for TP_CHARGING_NA');
        final logged = AnalyticsLogger.instance.recent('hhmis', 'vehicle_command').map((e) => e['data']! as Map);
        expect(logged.every((d) => d['known'] == true), isTrue);
        h.dispose();
      }));

      test('the brake hint for reverse is a toast, the MoveOS+ upsells close by themselves', () => fakeAsync((async) {
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        final shown = <String>[];
        h.container.listen(toastProvider, (_, t) {
          if (t != null) shown.add(t.message);
        });
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 187});
        expect(shown, ['Press Reverse with the brake held']);
        expect(h.state.notice, isNull);
        for (final ordinal in [176, 177, 178]) {
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': ordinal});
          expect(h.state.notice?.command, ordinal);
          expect(h.state.notice?.body, 'Needs MoveOS+');
          async.elapse(const Duration(seconds: 5));
          expect(h.state.notice, isNull, reason: 'stock closes it after 5 s');
        }
        h.dispose();
      }));

      // 7.1.30 `handleDerateEvents` 142/143, `BBW_DRIVE_POPUP` / `BBW_PARK_POPUP`.
      test('Gen 3 brake-by-wire failures are held until the scooter clears them', () {
        AnalyticsLogger.instance.resetForTest();
        final app = appCommands();
        expect([app[190], app[191], app[192]], ['BBW_BRAKE_FAILURE_DRIVE', 'BBW_BRAKE_FAILURE_PARK', 'BBW_BREAKSENSOR_FAULT']);
        final h = _Harness(software: 'gen3-moveos5-7.1.30');
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 190});
        expect(h.state.notice?.body, 'Disabling brake by wire');
        expect(h.state.notice?.priority, AlertPriority.warning);
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 191});
        expect(h.state.notice?.body, 'Switch brake by wire off');
        expect(h.state.notice?.priority, AlertPriority.critical);
        expect(h.state.faultActive, isFalse, reason: 'closed by 0, latches nothing');
        expect(knownUnmappedCommands, contains(192), reason: 'no case in the 7.1.30 dashboard');
        final logged = AnalyticsLogger.instance.recent('hhmis', 'vehicle_command').map((e) => e['data']! as Map);
        expect(logged.every((d) => d['known'] == true), isTrue);
        h.dispose();
      });

      test('Accident_Detected is a 3 s line on 4.6.14 only; MoveOS 5 shows the screen alone', () {
        for (final (software, line) in [('gen1-moveos4-4.6.14', true), ('gen1-moveos5-5.0.2', false)]) {
          AnalyticsLogger.instance.resetForTest();
          final h = _Harness(software: software);
          final shown = <String>[];
          h.container.listen(toastProvider, (_, t) {
            if (t != null) shown.add(t.message);
          });
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 152});
          expect(shown, line ? ['Fall detected. Now in Park'] : isEmpty, reason: software);
          final logged = AnalyticsLogger.instance.recent('hhmis', 'vehicle_command').map((e) => e['data']! as Map);
          expect(logged.last['known'], isTrue, reason: software);
          h.dispose();
        }
      });
    });

    // MoveOS 5 `NotificationInfoManager.onNotificationMessageReceived`:
    // PARK, MOTOR_ON and PARK_ASSIST only, 5 s, chime 2.
    group('phone-app notifications', () {
      const message = '{"applicationId":1,"messageType":0,"senderName":"Asha","senderMessage":"On my way"}';

      test('shown for 5 s with the success chime, the text never logged', () => fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
        h.calls.clear();
        h.notifier.onEvent({'STR_APP_NOTIFICATION_MESSAGE': message});
        async.flushMicrotasks();
        final t = h.container.read(toastProvider)!;
        expect(t.message, 'WhatsApp · Asha: On my way');
        expect(t.duration, const Duration(seconds: 5));
        expect(h.calls, contains('sendIntCmd {cmd: ${HhmisCmd.playChime}, value: ${HhmisCmd.chimeSuccess}}'));
        expect(AnalyticsLogger.instance.recent('hhmis', 'app_notification').single['data'], {'app': 1, 'type': 0, 'shown': true});
        final logged = [for (final cat in ['ui', 'hhmis', 'survey']) ...AnalyticsLogger.instance.recent(cat)].map((e) => '${e['data']}').join();
        expect(logged, isNot(contains('Asha')));
        expect(logged, isNot(contains('On my way')));
        expect(AnalyticsLogger.instance.recent('hhmis', 'unknown_key_seen'), isEmpty);
        h.dispose();
      }));

      test('not while locked, charging or reversing, and nothing from a message it cannot read', () => fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        for (final state in [0, 5, 6]) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': state});
          h.notifier.onEvent({'STR_APP_NOTIFICATION_MESSAGE': message});
        }
        h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
        h.notifier.onEvent({'STR_APP_NOTIFICATION_MESSAGE': 'not json'});
        async.flushMicrotasks();
        expect(h.container.read(toastProvider), isNull);
        expect(h.calls.where((c) => c.contains(HhmisCmd.playChime)), isEmpty);
        expect(AnalyticsLogger.instance.recent('hhmis', 'app_notification').map((e) => (e['data']! as Map)['shown']),
            [false, false, false, false]);
        h.dispose();
      }));
    });

    // Whether 7.1.30's ABS lamp means a fault or ABS at work is not settled:
    // a Gen 3 log should say.
    test('the ABS lamp is logged when it changes', () {
      AnalyticsLogger.instance.resetForTest();
      final h = _Harness(software: 'gen3-moveos5-7.1.30');
      h.notifier.onEvent({'_connected': true, 'BOOL_ABS_STATUS': true});
      h.notifier.onEvent({'BOOL_ABS_STATUS': true});
      h.notifier.onEvent({'BOOL_ABS_STATUS': false});
      expect(h.state.absLamp, isFalse);
      expect(AnalyticsLogger.instance.recent('hhmis', 'abs_lamp').map((e) => e['data']), [
        {'on': true},
        {'on': false},
      ]);
      h.dispose();
    });

    // HHMIS `cruiseControlAvailability`: 2 / 3 come with the refusal beep.
    test('a cruise refusal from the service says why, without the CAN link', () {
      AnalyticsLogger.instance.resetForTest();
      final h = _Harness();
      final shown = <String>[];
      h.container.listen(toastProvider, (_, t) {
        if (t != null) shown.add(t.message);
      });
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_CRUISE_MODE_STATUS': 0});
      h.notifier.onEvent({'INT_VEHICLE_CRUISE_MODE_STATUS': 2});
      expect(shown, ['Cruise not available in this mode']);
      expect(h.state.cruiseMode, CruiseMode.off);
      h.notifier.onEvent({'INT_VEHICLE_CRUISE_MODE_STATUS': 2});
      expect(shown, hasLength(1), reason: 'a repeat is no new refusal');
      expect(AnalyticsLogger.instance.recent('hhmis', 'cruise_refused').single['data'], {'status': 2});
      h.dispose();
    });

    test('a cruise status replayed while parked is no refusal', () {
      final h = _Harness();
      final shown = <String>[];
      h.container.listen(toastProvider, (_, t) {
        if (t != null) shown.add(t.message);
      });
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_CRUISE_MODE_STATUS': 3});
      expect(shown, isEmpty);
      h.dispose();
    });

    // The VCU's own low-battery message.
    test('GENERAL_LOW_BATTERY (34) is a held warning that latches nothing', () {
      final h = _Harness();
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 34});
      expect(h.state.notice?.title, 'Battery low');
      expect(h.state.notice?.priority, AlertPriority.warning);
      expect(h.state.deratingActive, isFalse);
      h.dispose();
    });

    // MoveOS 5 SOC_DERATION_DRIVE_TO_PARK / SOC_DERATION_UNLOCK: the VCU
    // waits for the rider's "Got it", which stock sends by name.
    group('low-battery derations', () {
      const acks = {
        188: 'VOID_CLOSE_DERATION_DRIVE_TO_PARK',
        189: 'VOID_CLOSE_DERATION_UNLOCK',
      };
      for (final software in ['gen1-moveos5-5.0.2', 'gen2-moveos5-5.0.4', 'gen3-moveos5-7.1.30']) {
        for (final e in acks.entries) {
          test('${e.key} on $software: Got it sends ${e.value} and closes it', () async {
            AnalyticsLogger.instance.resetForTest();
            final h = _Harness(software: software);
            h.notifier.onEvent({'INT_VEHICLE_COMMAND': e.key});
            expect(h.state.notice?.action, AlertAction.ackLowBattery);
            expect(h.state.notice?.priority, AlertPriority.warning);
            expect(h.state.deratingActive, isFalse);
            await h.notifier.ackLowBattery();
            expect(h.calls, ['sendVoidCmd {cmd: ${e.value}}']);
            expect(h.state.notice, isNull);
            expect(AnalyticsLogger.instance.recent('hhmis', 'deration_ack').single['data'], {'command': e.key, 'sent': true});
            h.dispose();
          });
        }
      }

      test('the VCU closing it sends nothing', () {
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 188});
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 189});
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
        expect(h.calls, isEmpty);
        h.dispose();
      });

      test('Got it on a notice the VCU already closed only closes it', () {
        fakeAsync((async) {
          final h = _Harness(software: 'gen1-moveos5-5.0.2');
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 188});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice?.command, 188, reason: 'held a moment so it can be read');
          h.notifier.ackLowBattery();
          async.flushMicrotasks();
          expect(h.calls, isEmpty);
          expect(h.state.notice, isNull);
          h.dispose();
        });
      });

      test('another notice is never answered with it', () async {
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 34});
        await h.notifier.ackLowBattery();
        expect(h.calls, isEmpty);
        expect(h.state.notice?.command, 34);
        h.dispose();
      });

      test('on 4.6.14 the name has no number: nothing is sent, the notice stays', () async {
        final h = _Harness();
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 188});
        await h.notifier.ackLowBattery();
        expect(h.calls, isEmpty);
        expect(h.state.notice?.command, 188);
        h.dispose();
      });

      test('held on a build nobody has ridden: nothing is sent, the notice stays', () async {
        final h = _Harness(software: 'gen1-moveos5-5.0.2');
        h.notifier.onEvent({'_contract': stockContract('gen1-moveos5-5.0.2', version: '5.0.9')});
        expect(h.notifier.unchecked.value?.serviceVersion, '5.0.9');
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 189});
        await h.notifier.ackLowBattery();
        expect(h.calls, isEmpty);
        expect(h.state.notice?.command, 189);
        h.dispose();
      });
    });

    test('restart faults 72 and 75 carry the restart action', () {
      final h = _Harness();
      for (final ordinal in [72, 75]) {
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': ordinal});
        expect(h.state.notice?.action, AlertAction.restartScooter);
        expect(h.state.alerts.first.action, AlertAction.restartScooter);
      }
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 73});
      expect(h.state.notice?.action, isNull);
      h.dispose();
    });

    // Stock's DERATION_BASED_POPUP with a timer.
    group('countdown notices', () {
      test('9 counts down from 10 s and closes; the derate latch stays', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 9});
          expect(h.state.notice?.body, 'Switching to Park in 10 s');
          async.elapse(const Duration(seconds: 1));
          expect(h.state.notice?.body, 'Switching to Park in 9 s');
          async.elapse(const Duration(seconds: 8));
          expect(h.state.notice?.body, 'Switching to Park in 1 s');
          async.elapse(const Duration(seconds: 1));
          expect(h.state.notice, isNull);
          expect(h.state.deratingActive, isTrue);
          h.dispose();
        });
      });

      test('32 is 30 s, 154 is 5 s', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 32});
          expect(h.state.notice?.body, 'Switching to Normal in 30 s');
          async.elapse(const Duration(seconds: 29));
          expect(h.state.notice?.body, 'Switching to Normal in 1 s');
          async.elapse(const Duration(seconds: 1));
          expect(h.state.notice, isNull);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 154});
          expect(h.state.notice?.body, 'Cruise off in 5 s');
          async.elapse(const Duration(seconds: 5));
          expect(h.state.notice, isNull);
          h.dispose();
        });
      });

      test('a repeat while it is up does not restart it; 0 and a new command end it', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 13});
          async.elapse(const Duration(seconds: 4));
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 13});
          expect(h.state.notice?.body, 'Switching to Normal in 6 s');
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 0});
          expect(h.state.notice, isNull);
          async.elapse(const Duration(seconds: 10));
          expect(h.state.notice, isNull);
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 13});
          async.elapse(const Duration(seconds: 2));
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
          async.elapse(const Duration(seconds: 20));
          expect(h.state.notice?.command, 162, reason: 'a held notice is not closed by the old countdown');
          h.dispose();
        });
      });

      test('LOCK ends a countdown', () {
        fakeAsync((async) {
          final h = _Harness();
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
          h.notifier.onEvent({'INT_VEHICLE_COMMAND': 9});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.notice, isNull);
          async.elapse(const Duration(seconds: 3));
          expect(h.state.notice, isNull);
          h.dispose();
        });
      });
    });

    test('a brief stock popup is a toast, not a notice', () {
      final h = _Harness();
      final shown = <String>[];
      h.container.listen(toastProvider, (_, t) {
        if (t != null) shown.add(t.message);
      });
      h.notifier.onEvent({'INT_VEHICLE_COMMAND': 47});
      expect(h.state.notice, isNull);
      expect(h.state.deratingActive, isTrue);
      expect(shown, ['Power reduced. Mode locked for now']);
      h.dispose();
    });
  });

  // Stock `VehicleInfoManager.onHillHoldActive`.
  group('hill hold popups (INT_HILL_HOLD_STATUS)', () {
    test('2 is said by the tell-tale alone; 4 counts down 3 s to the release', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        final shown = <String>[];
        h.container.listen(toastProvider, (_, t) {
          if (t != null) shown.add(t.message);
        });
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
        h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 2});
        expect(h.state.hillHoldActive, isTrue);
        h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 2});
        expect(shown, isEmpty, reason: 'a toast at every stop on a slope was noise');
        h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 4});
        expect(h.state.notice?.command, hillHoldNoticeId);
        expect(h.state.notice?.title, 'Hill hold');
        expect(h.state.notice?.body, 'Releasing in 3 s');
        expect(h.state.notice?.priority, AlertPriority.warning);
        async.elapse(const Duration(seconds: 2));
        expect(h.state.notice?.body, 'Releasing in 1 s');
        async.elapse(const Duration(seconds: 1));
        expect(h.state.notice, isNull);
        final logged = AnalyticsLogger.instance.recent('hhmis', 'hill_hold').map((e) => (e['data']! as Map)['to']);
        expect(logged, [2, 4]);
        h.dispose();
      });
    });

    test('the status leaving 4 closes the countdown at once, and only that notice', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 4});
        h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 3});
        expect(h.state.notice, isNull);
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 162});
        h.notifier.onEvent({'INT_HILL_HOLD_STATUS': 0});
        expect(h.state.notice?.command, 162);
        h.dispose();
      });
    });
  });

  group('trunk', () {
    void can(_Harness h, {required bool closed}) => h.notifier.applySensorUpdate(
          ambientBrightness: null,
          serviceIndicator: null,
          regenPowerLimitW: null,
          dischargePowerLimitW: null,
          rangeEcoCan: null,
          regenAvailability: null,
          towTheftState: null,
          busVoltage: null,
          packVoltage: null,
          packCurrent: null,
          trunkClosed: closed,
          vehicleLockStateBcm: null,
        );

    test('the latch bit on CAN is the trunk in every state while it reports', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
      can(h, closed: false);
      expect(h.state.trunkOpen, isTrue, reason: 'HHMIS has said nothing yet');
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 3});
      expect(h.state.trunkOpen, isFalse);
      for (final vehicleState in [3, 4, 6, 0, 2]) {
        h.notifier.onEvent({'INT_VEHICLE_STATE': vehicleState});
        can(h, closed: false);
        expect(h.state.trunkOpen, isTrue, reason: 'state $vehicleState: latch open');
        can(h, closed: true);
        expect(h.state.trunkOpen, isFalse, reason: 'state $vehicleState: latch closed');
      }
      h.dispose();
    });

    test('an open HHMIS never takes back is cleared by the latch closing', () {
      // A Gen 3 (7.1.30) log: VOID_UNLOCK_SEAT, TRUNK_STATUS 2, no 3 for
      // the rest of the day; 0x353 had the latch closed again within the
      // hour, and the button stayed OPEN (dead) through a ride. A Gen 1
      // bound with a 2 that its latch bit contradicted for two hours.
      AnalyticsLogger.instance.resetForTest();
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_TRUNK_STATUS': 3});
      can(h, closed: true);
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
      can(h, closed: false);
      expect(h.state.trunkOpen, isTrue);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 20});
      expect(h.state.alerts.map((a) => a.kind), contains(AlertKind.trunkOpen));
      can(h, closed: true);
      expect(h.state.trunkOpen, isFalse, reason: 'HHMIS still says 2; the latch is shut');
      expect(h.state.alerts.map((a) => a.kind), isNot(contains(AlertKind.trunkOpen)));
      expect(AnalyticsLogger.instance.recent('can', 'trunk_from_can'), isNotEmpty);
      h.dispose();
    });

    test('a boot opening or closing is announced in PARK and CHARGING only', () {
      final h = _Harness();
      final shown = <String>[];
      h.container.listen(toastProvider, (_, t) {
        if (t != null) shown.add(t.message);
      });
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 3});
      expect(shown, isEmpty, reason: 'the first value is a report, not a change');
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 3});
      expect(shown, ['Trunk open', 'Trunk closed']);
      h.notifier.onEvent({'INT_VEHICLE_STATE': 6});
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
      expect(shown.last, 'Trunk open');
      h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 20});
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 3});
      h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
      expect(shown, hasLength(3), reason: 'riding: stock shows nothing');
      expect(h.state.alerts.map((a) => a.kind), contains(AlertKind.trunkOpen), reason: 'ours only: the riding banner');
      h.dispose();
    });
  });

  group('charge limit', () {
    test('is kept but not sent on a home charger', () async {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_CHARGE_MODE': 3});
      h.notifier.setChargeLimit(80);
      await Future<void>.delayed(Duration.zero);
      expect(h.state.chargeLimit, 80);
      expect(h.calls.where((c) => c.contains('cmd: 18')), isEmpty);
      h.dispose();
    });

    test('a hypercharge start sends 0, then the limit 150 ms later, as stock does', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 40});
        h.notifier.setChargeLimit(80);
        h.notifier.onEvent({'INT_BOOST_HYPER_CHARGE_STATUS': 2});
        async.flushMicrotasks();
        expect(h.calls, ['sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 0}']);
        async.elapse(AidlVehicleNotifier.chargeLimitDelay);
        expect(h.calls, ['sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 0}', 'sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 80}']);
        h.notifier.onEvent({'INT_BOOST_HYPER_CHARGE_STATUS': 2});
        async.elapse(const Duration(seconds: 1));
        expect(h.calls, hasLength(2), reason: 'only the start re-arms it');
        // A change while hypercharging goes straight out.
        h.notifier.setChargeLimit(90);
        async.flushMicrotasks();
        expect(h.calls.last, 'sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 90}');
        final armed = AnalyticsLogger.instance.recent('hhmis', 'charge_limit_armed').single['data']! as Map;
        expect(armed['limit'], 80);
        expect(AnalyticsLogger.instance.recent('hhmis', 'hyper_charge_status'), hasLength(1));
        h.dispose();
      });
    });

    test('a limit the pack is already past falls back to stock\'s default: 100 from 70 %', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 85});
        h.notifier.setChargeLimit(80);
        h.notifier.onEvent({'INT_CHARGE_MODE': 6});
        expect(h.state.isBoostCharger, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(h.calls, ['sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 0}', 'sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 100}']);
        h.dispose();
      });
    });

    test('a rider who never set one gets stock\'s 70 below 70 %, and only for this session', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 40});
        h.notifier.onEvent({'INT_BOOST_HYPER_CHARGE_STATUS': 2});
        async.elapse(const Duration(seconds: 1));
        expect(h.calls.last, 'sendIntCmd {cmd: INT_HC_SOC_LIMIT_SET, value: 70}');
        expect(h.state.chargeLimit, 70);
        expect(PrefsService.getInt(PrefsKeys.chargeLimit, -1), -1, reason: 'the default is not the rider\'s choice');
        h.dispose();
      });
    });

    test('"Stop charging" sends stock\'s VOID_STOP_CHARGE, only on a hyper or boost charger', () async {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 40});
      h.notifier.stopCharging();
      await pumpEventQueue();
      expect(h.calls.where((c) => c.contains(HhmisCmd.stopCharge)), isEmpty);
      h.notifier.onEvent({'INT_BOOST_HYPER_CHARGE_STATUS': 2});
      h.notifier.stopCharging();
      await pumpEventQueue();
      expect(h.calls.where((c) => c.contains(HhmisCmd.stopCharge)), hasLength(1));
      h.dispose();
    });

    test('at the limit on a public charger: told, and the charge is stopped, once', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.container.listen(toastProvider, (_, _) {});
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 68});
        h.notifier.setChargeLimit(70);
        h.notifier.onEvent({'INT_BOOST_HYPER_CHARGE_STATUS': 2});
        async.elapse(const Duration(seconds: 1));
        h.notifier.onEvent({'INT_BATTERY_SOC': 69});
        expect(h.calls.where((c) => c.contains(HhmisCmd.stopCharge)), isEmpty);
        h.notifier.onEvent({'INT_BATTERY_SOC': 70});
        async.flushMicrotasks();
        expect(h.calls.where((c) => c.contains(HhmisCmd.stopCharge)), hasLength(1));
        expect(h.container.read(toastProvider)?.message, 'Stopped at your charge limit');
        h.notifier.onEvent({'INT_BATTERY_SOC': 71});
        h.notifier.onEvent({'INT_BATTERY_SOC': 70});
        async.flushMicrotasks();
        expect(h.calls.where((c) => c.contains(HhmisCmd.stopCharge)), hasLength(1));
        expect(AnalyticsLogger.instance.recent('hhmis', 'charge_limit_reached'), hasLength(1));
        h.dispose();
      });
    });
  });

  // Stock `updateVehicleESCLLockStatus`.
  group('handlebar notice (ESCL unlock-failed -> unlocked)', () {
    test('2 -> 1 confirms the handlebar unlocked, as stock, for 3 s', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 3});
        h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 2});
        expect(h.state.notice, isNull);
        h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
        expect(h.state.notice?.command, handlebarNoticeId);
        expect(h.state.notice?.title, 'Steering unlocked');
        expect(h.state.notice?.action, isNull, reason: 'stock confirms, it does not ask for a retry');
        expect(h.state.notice?.priority, AlertPriority.info);
        expect(h.state.unlockFailedWarning, isFalse);
        expect(AnalyticsLogger.instance.recent('safety', 'handlebar_prompt'), hasLength(1));
        async.elapse(const Duration(milliseconds: 2900));
        expect(h.state.notice?.body, '', reason: 'no countdown in the text');
        async.elapse(const Duration(milliseconds: 100));
        expect(h.state.notice, isNull);
        h.dispose();
      });
    });

    test('the retry sends CTA_UNLOCK; a plain unlock raises nothing; riding off closes it', () {
      fakeAsync((async) {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 3});
        h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
        expect(h.state.notice, isNull);
        h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 2});
        h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
        h.calls.clear();
        h.notifier.retryUnlock();
        async.flushMicrotasks();
        expect(h.calls, ['sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 1}']);
        h.notifier.onEvent({'INT_VEHICLE_STATE': 4});
        expect(h.state.notice, isNull);
        async.elapse(const Duration(seconds: 5));
        h.dispose();
      });
    });
  });

  group('HHMIS notification popups (TX 14)', () {
    test('unplug-charger-to-ride flashes its banner and is logged', () {
      AnalyticsLogger.instance.resetForTest();
      final h = _Harness();
      h.container.listen(toastProvider, (_, _) {});
      h.notifier.onEvent({'_notificationPopup': {'id': 6, 'type': 0, 'status': true}});
      expect(h.state.unplugToRideWarning, isTrue);
      expect(h.container.read(toastProvider), isNull);
      final logged = AnalyticsLogger.instance.recent('hhmis', 'notification_popup').single['data']! as Map;
      expect(logged['id'], 6);
      expect(logged['known'], isTrue);
      h.dispose();
    });

    test('a cleared state popup, the side-stand id and ids no HHMIS sends show nothing', () {
      AnalyticsLogger.instance.resetForTest();
      final h = _Harness();
      h.container.listen(toastProvider, (_, _) {});
      h.notifier.onEvent({'_notificationPopup': {'id': 6, 'type': 1, 'status': false}});
      h.notifier.onEvent({'_notificationPopup': {'id': 1, 'type': 0, 'status': true}});
      h.notifier.onEvent({'_notificationPopup': {'id': 4, 'type': 0, 'status': true}});
      h.notifier.onEvent({'_notificationPopup': {'id': 7, 'type': 0, 'status': true}});
      h.notifier.onEvent({'_notificationPopup': {'id': 99, 'type': 0, 'status': true}});
      expect(h.container.read(toastProvider), isNull);
      expect(AnalyticsLogger.instance.recent('hhmis', 'notification_popup'), hasLength(5));
      h.dispose();
    });
  });

  // Indicator toggles were PARTY_MODE_*_ON/OFF commands that
  // kept the lamp steady, not blinking. They're no-ops now; the state
  // comes from the handlebar via BOOL_*_INDICATOR_STATUS.
  test('toggleLeftIndicator / toggleRightIndicator send nothing', () async {
    final h = _Harness();
    h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': true});
    h.notifier.toggleRightIndicator();
    h.notifier.toggleLeftIndicator();
    await Future<void>.delayed(Duration.zero);
    expect(h.calls, isEmpty);
    h.dispose();
  });

  test('hazard is HAZARD_LIGHT_TOGGLE(50) with 1 then 0, not two turn signals', () {
    fakeAsync((async) {
      final h = _Harness();
      h.notifier.toggleHazard();
      async.flushMicrotasks();
      expect(h.calls, ['sendIntCmd {cmd: ${HhmisCmd.hazardToggle}, value: 1}']);
      expect(HhmisCmd.hazardToggle, 'HAZARD_LIGHT_TOGGLE');
      expect(h.notifier.hazardOn, isTrue, reason: 'held locally like stock HHMIC');
      // Real indicators flash on separate frames; one lamp lit is not hazard off.
      h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': true, 'BOOL_RIGHT_INDICATOR_STATUS': false});
      expect(h.notifier.hazardOn, isTrue);
      async.elapse(VehicleNotifier.indicatorThrottle);
      h.notifier.toggleHazard();
      async.flushMicrotasks();
      expect(h.calls.last, 'sendIntCmd {cmd: HAZARD_LIGHT_TOGGLE, value: 0}');
      expect(h.state.hazard, isFalse);
      h.dispose();
    });
  });

  test('BOOL_HAZARD_LIGHT_PERSIST_TOGGLE_STAT is the hazard state', () {
    final h = _Harness();
    h.notifier.onEvent({'BOOL_HAZARD_LIGHT_PERSIST_TOGGLE_STAT': true});
    expect(h.state.hazard, isTrue);
    h.notifier.onEvent({'BOOL_HAZARD_LIGHT_PERSIST_TOGGLE_STAT': false});
    expect(h.state.hazard, isFalse);
    h.dispose();
  });

  test('locking with hazards on switches them off first, like stock', () async {
    final h = _Harness();
    h.notifier.onEvent({'BOOL_HAZARD_LIGHT_PERSIST_TOGGLE_STAT': true});
    h.notifier.lockScooter();
    await Future<void>.delayed(Duration.zero);
    expect(h.calls.take(2), ['sendIntCmd {cmd: HAZARD_LIGHT_TOGGLE, value: 0}', 'sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}']);
    h.dispose();
  });

  test('autoPark sends INT_SIDE_STAND_STATUS = Lock_Now and only claims to be locking', () async {
    final h = _Harness();
    h.container.listen(toastProvider, (_, _) {});
    h.notifier.onEvent({'_connected': true});
    h.notifier.autoPark();
    await Future<void>.delayed(Duration.zero);
    expect(h.calls, ['sendIntCmd {cmd: ${HhmisCmd.sideStandStatus}, value: ${HhmisCmd.sideStandLockNow}}']);
    // No "Locking" toast (2026-12-06): the countdown and the lock screen say it.
    expect(h.container.read(toastProvider), isNull);
    expect(HhmisCmd.sideStandStatus, 'INT_SIDE_STAND_STATUS');
    expect(HhmisCmd.sideStandLockNow, 1);
    expect(HhmisCmd.sideStandRideNow, 0);
    h.dispose();
  });

  test('each regen mode sends one REGEN_SETTINGS_UPDATE(41) with its RegenState value', () async {
    final h = _Harness();
    // Parked and still: the only time a regen change goes.
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
    await Future<void>.delayed(Duration.zero);
    h.calls.clear();
    for (final m in RegenMode.values) {
      h.notifier.sendRegenMode(m);
    }
    await Future<void>.delayed(Duration.zero);
    expect(HhmisCmd.regenSettingsUpdate, 'REGEN_SETTINGS_UPDATE');
    expect(h.calls, [
      'sendIntCmd {cmd: REGEN_SETTINGS_UPDATE, value: 0}',
      'sendIntCmd {cmd: REGEN_SETTINGS_UPDATE, value: 1}',
      'sendIntCmd {cmd: REGEN_SETTINGS_UPDATE, value: 2}',
      'sendIntCmd {cmd: REGEN_SETTINGS_UPDATE, value: 3}',
    ]);
    h.dispose();
  });

  test('a regen change never goes with the motor on, even stopped', () async {
    final h = _Harness();
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 0});
    await Future<void>.delayed(Duration.zero);
    h.calls.clear();
    h.notifier.sendRegenMode(RegenMode.city);
    await Future<void>.delayed(Duration.zero);
    expect(h.calls.where((c) => c.contains('REGEN_SETTINGS_UPDATE')), isEmpty);
    h.dispose();
  });

  // Indicators are no longer driven by the control panel;
  // hazard still throttles and can be verified standalone.
  test('hazard taps within 150 ms coalesce to one command', () {
    fakeAsync((async) {
      final h = _Harness();
      h.notifier.toggleHazard();
      h.notifier.toggleHazard();
      async.flushMicrotasks();
      expect(h.calls, ['sendIntCmd {cmd: HAZARD_LIGHT_TOGGLE, value: 1}']);
      async.elapse(VehicleNotifier.indicatorThrottle);
      h.notifier.toggleHazard();
      async.flushMicrotasks();
      expect(h.calls.length, 2, reason: 'a tap after the window sends again');
      h.dispose();
    });
  });

  test('hazard-on-lock is not a feature toggle HHMIS can carry', () {
    expect(HhmisCmd.features.values, isNot(contains(50)), reason: '50 is the live hazard switch');
    expect(RidingFeature.values.map((f) => f.name), isNot(contains('hazardOnLock')));
  });

  test('indicator state is not set locally; the vehicle echoes it', () {
    final h = _Harness();
    h.notifier.toggleLeftIndicator();
    expect(h.state.turnLeft, isFalse);
    h.notifier.onEvent({'BOOL_LEFT_INDICATOR_STATUS': true});
    expect(h.state.turnLeft, isTrue);
    h.dispose();
  });

  test('verifyPasscode resolves from the HHMIS callback', () async {
    final h = _Harness();
    final pending = h.notifier.verifyPasscode('000000') as Future<(bool, int)>;
    await Future<void>.delayed(Duration.zero);
    expect(h.calls.last, 'verifyPasscode {code: 000000, verifyOnly: false}');
    h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}, '_unlocked': true, 'INT_VEHICLE_STATE': 0});
    expect(await pending, (true, 5));
    expect(h.state.locked, isFalse, reason: 'the unlock event wins over a stale LOCK state in the same batch');
    h.dispose();
  });

  test('a wrong passcode carries the remaining attempts', () async {
    final h = _Harness();
    final pending = h.notifier.verifyPasscode('111111') as Future<(bool, int)>;
    h.notifier.onEvent({'_passcode': {'success': false, 'remaining': 3}});
    expect(await pending, (false, 3));
    expect(h.notifier.passcodeAttemptsRemaining, 3);
    h.dispose();
  });

  test('verifyPasscode reports no answer, not a wrong PIN, when HHMIS stays silent', () {
    fakeAsync((async) {
      final h = _Harness();
      (bool, int)? result;
      (h.notifier.verifyPasscode('000000') as Future<(bool, int)>).then((r) => result = r);
      async.flushMicrotasks();
      expect(result, isNull);
      async.elapse(AidlVehicleNotifier.passcodeTimeout + const Duration(milliseconds: 1));
      expect(result, (false, VehicleNotifier.passcodeNoAnswer));
      h.dispose();
    });
  });

  test('verifyPasscode reports no answer at once when the bridge cannot send', () async {
    final h = _Harness(sendOk: false);
    h.container.listen(toastProvider, (_, _) {});
    expect(await (h.notifier.verifyPasscode('000000') as Future<(bool, int)>), (false, VehicleNotifier.passcodeNoAnswer));
    h.dispose();
  });

  test('checkPasscode asks HHMIS to verify only', () async {
    final h = _Harness();
    final pending = h.notifier.checkPasscode('123456') as Future<bool?>;
    await Future<void>.delayed(Duration.zero);
    expect(h.calls.last, 'verifyPasscode {code: 123456, verifyOnly: true}');
    h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
    expect(await pending, isTrue);
    h.dispose();
  });

  test('switch cube music keys: 0 play/pause, 1 next, 2 previous', () async {
    final h = _Harness();
    h.notifier.onEvent({'INT_BT_MUSIC_COMMAND': 1});
    h.notifier.onEvent({'INT_BT_MUSIC_COMMAND': 2});
    h.notifier.onEvent({'INT_BT_MUSIC_COMMAND': 0});
    await Future<void>.delayed(Duration.zero);
    expect(h.calls, ['mediaKey next', 'mediaKey prev', 'mediaKey playPause'],
        reason: 'no session to read: the phone decides which way the toggle goes');
    expect(h.state.mediaPlaying, isFalse, reason: 'no guess at the playing state');
    h.notifier.onEvent({'INT_BT_MUSIC_COMMAND': 7});
    await Future<void>.delayed(Duration.zero);
    expect(h.calls.length, 3, reason: 'unknown keys do nothing');
    h.dispose();
  });

  // HHMIS answers every unlock with (true, 0): it zeroes its limit first.
  test('a passcode success never reports attempts, so (true, 0) starts no lockout', () async {
    final h = _Harness();
    h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 0}});
    expect(h.container.read(passcodeReportProvider), isNull);
    expect(h.notifier.passcodeAttemptsRemaining, VehicleNotifier.maxPasscodeAttempts);
    h.notifier.onEvent({'_passcode': {'success': false, 'remaining': 2}});
    expect(h.container.read(passcodeReportProvider)?.remaining, 2, reason: 'failures still count');
    h.dispose();
  });

  test('a verify-only passcode check reports -1 attempts, which means untouched', () async {
    final h = _Harness();
    h.notifier.onEvent({'_passcode': {'success': false, 'remaining': 3}});
    expect(h.notifier.passcodeAttemptsRemaining, 3);
    h.notifier.onEvent({'_passcode': {'success': false, 'remaining': -1}});
    expect(h.notifier.passcodeAttemptsRemaining, VehicleNotifier.maxPasscodeAttempts);
    h.notifier.onEvent({'INT_PROFILE_REMAINING_ATTEMPTS': 2});
    expect(h.notifier.passcodeAttemptsRemaining, 2);
    h.notifier.onEvent({'INT_PROFILE_REMAINING_ATTEMPTS': -1});
    expect(h.notifier.passcodeAttemptsRemaining, VehicleNotifier.maxPasscodeAttempts);
    h.dispose();
  });

  test('the mode ladder cannot change the mode locally on hardware', () async {
    final h = _Harness();
    h.container.listen(toastProvider, (_, _) {});
    h.notifier.onEvent({'STR_VEHICLE_DRIVE_MODE': 'ECO'});
    h.notifier.selectDriveMode(DriveMode.sport);
    h.notifier.setDriveMode(DriveMode.hyper);
    await Future<void>.delayed(Duration.zero);
    expect(h.state.driveMode, DriveMode.eco);
    expect(h.calls, isEmpty);
    expect(h.container.read(toastProvider)?.message, 'Mode is on the handlebar switch');
    h.dispose();
  });

  test('a mode tap while moving does not even toast', () async {
    final h = _Harness();
    h.container.listen(toastProvider, (_, _) {});
    h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 18});
    h.notifier.selectDriveMode(DriveMode.sport);
    await Future<void>.delayed(Duration.zero);
    expect(h.container.read(toastProvider), isNull);
    h.dispose();
  });

  test('the take-me-home countdown is left to the vehicle', () {
    final h = _Harness();
    h.notifier.onEvent({'BOOL_TAKE_ME_HOME_TOGGLE_STAT': true});
    h.notifier.tickTakeMeHome();
    expect(h.state.takeMeHomeLights, isFalse);
    h.dispose();
  });

  test('ambient-driven features stay inert until the sensor reports', () async {
    final h = _Harness();
    expect(h.state.ambientKnown, isFalse);
    h.container.read(themeProvider.notifier).setTheme(DashTheme.ember);
    h.container.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.ambientSensor);
    h.container.read(autoThemeProvider.notifier).evaluateAmbient(h.state.ambientBrightness);
    expect(h.container.read(themeProvider), DashTheme.ember, reason: 'no reading, no switch');
    h.container.read(brightnessProvider.notifier).set(80);
    h.container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.autoBrightness, true);
    expect(h.container.read(brightnessProvider), 80, reason: 'no reading, brightness untouched');
    h.dispose();
  });

  test('applySensorUpdate stores CAN sensor values and marks ambient known', () {
    final h = _Harness();
    h.notifier.onEvent({'FLOAT_VEHICLE_VOLTAGE': 52.0, 'FLOAT_VEHICLE_CURRENT': -8.0});
    h.notifier.applySensorUpdate(
      ambientBrightness: 72,
      serviceIndicator: true,
      regenPowerLimitW: 1200,
      dischargePowerLimitW: 7000,
      rangeEcoCan: 46,
      regenAvailability: 0,
      towTheftState: 1,
      busVoltage: null,
      packVoltage: null,
      packCurrent: null,
      trunkClosed: true,
      vehicleLockStateBcm: 3,
    );
    final s = h.state;
    expect(s.ambientBrightness, 72);
    expect(s.ambientKnown, isTrue);
    expect(s.serviceIndicator, isTrue);
    expect(s.regenPowerLimitW, 1200);
    expect(s.dischargePowerLimitW, 7000);
    expect(s.rangeEcoCan, 46);
    expect(s.regenAvailability, 0);
    expect(s.regenAvailabilityKnown, isTrue);
    expect(s.towTheftState, 1);
    expect(s.tamperDetected, isTrue);
    expect(s.busVoltage, 52.0, reason: 'a missing CAN reading keeps the HHMIS value');
    expect(s.packCurrent, -8.0);
    expect(s.trunkStateKnown, isTrue);
    expect(s.trunkOpen, isFalse, reason: '0x353 bit 2 = 1 is HVDP isTrunkLock(true) = closed');
    expect(s.lockState, 4, reason: 'no HHMIS vehicle state yet, so BCM Locked (3) may assert locked');
    h.notifier.applySensorUpdate(
      ambientBrightness: null,
      serviceIndicator: null,
      regenPowerLimitW: null,
      dischargePowerLimitW: null,
      rangeEcoCan: null,
      regenAvailability: null,
      towTheftState: null,
      busVoltage: 51.5,
      packVoltage: null,
      packCurrent: -9.0,
      trunkClosed: null,
      vehicleLockStateBcm: null,
    );
    expect(h.state.ambientBrightness, 72, reason: 'unknown ambient leaves the last reading');
    expect(h.state.rangeEcoCan, 46);
    expect(h.state.tamperDetected, isTrue, reason: 'an unseen 0x683 does not clear the alert');
    expect(h.state.serviceIndicator, isTrue);
    expect(h.state.regenPowerLimitW, 1200);
    expect(h.state.busVoltage, 51.5);
    expect(h.state.trunkStateKnown, isTrue, reason: 'a null trunkClosed keeps the last reading');
    expect(h.state.trunkOpen, isFalse);
    h.notifier.applySensorUpdate(
      ambientBrightness: null,
      serviceIndicator: null,
      regenPowerLimitW: null,
      dischargePowerLimitW: null,
      rangeEcoCan: null,
      regenAvailability: null,
      towTheftState: 2,
      busVoltage: null,
      packVoltage: null,
      packCurrent: null,
      trunkClosed: false,
      vehicleLockStateBcm: 1,
    );
    expect(h.state.tamperDetected, isTrue, reason: 'INACTIVE (2) does not clear it; leaving ALARM does');
    expect(h.state.towTheftState, 2);
    expect(h.state.trunkOpen, isTrue, reason: '0x353 bit 2 = 0 is isTrunkLock(false) = open');
    expect(h.state.lockState, 4, reason: 'CAN never unlocks: 0x144 is the last lock operation, not the lock');
    expect(h.state.unlockFailedWarning, isFalse);
    expect(h.state.lockFailedWarning, isFalse);
    h.dispose();
  });

  test('an HHMIS tamper alert survives publishes until 0x683 is seen', () {
    final h = _Harness();
    h.notifier.onEvent({'INT_TOW_THEFT_DETECTION_ALERT': 1});
    h.notifier.applySensorUpdate(
      ambientBrightness: 40, serviceIndicator: null, regenPowerLimitW: null, dischargePowerLimitW: null,
      rangeEcoCan: null, regenAvailability: null, towTheftState: null, busVoltage: null, packVoltage: null, packCurrent: null, trunkClosed: null, vehicleLockStateBcm: null,
    );
    expect(h.state.tamperDetected, isTrue);
    expect(h.state.towTheftState, 1);
    h.dispose();
  });

  test('CAN owns regen availability once it has reported', () {
    final h = _Harness();
    h.notifier.onEvent({'BOOL_VEHICLE_REGEN_AVAIL_STATUS': false});
    expect(h.state.regenAvailability, 0);
    h.notifier.applySensorUpdate(
      ambientBrightness: null, serviceIndicator: null, regenPowerLimitW: null, dischargePowerLimitW: null,
      rangeEcoCan: null, regenAvailability: 1, towTheftState: null, busVoltage: null, packVoltage: null, packCurrent: null, trunkClosed: null, vehicleLockStateBcm: null,
    );
    expect(h.state.regenAvailability, 1);
    h.notifier.onEvent({'BOOL_VEHICLE_REGEN_AVAIL_STATUS': false, 'INT_VEHICLE_SPEED': 3});
    expect(h.state.regenAvailability, 1, reason: 'the HHMIS bool no longer overwrites the CAN nibble');
    expect(h.state.speed, 3);
    h.dispose();
  });

  test('smart headlight never writes lowBeam on the device; HHMIS owns the lamp', () {
    final h = _Harness();
    h.container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.smartHeadlight, true);
    h.container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.autoHeadlight, false);
    h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 20, 'BOOL_LOW_BEAM_STATUS': false, 'BOOL_HIGH_BEAM_STATUS': false});
    expect(h.state.vehicleState, VehicleState.riding);
    h.notifier.applySensorUpdate(
      ambientBrightness: 5, serviceIndicator: null, regenPowerLimitW: null, dischargePowerLimitW: null,
      rangeEcoCan: null, regenAvailability: null, towTheftState: null, busVoltage: null, packVoltage: null, packCurrent: null, trunkClosed: null, vehicleLockStateBcm: null,
    );
    expect(h.state.lowBeam, isFalse, reason: 'dark ambient must not flip the lamp locally');
    expect(h.notifier.managesSmartHeadlightLocally, isFalse);
    h.notifier.onEvent({'BOOL_LOW_BEAM_STATUS': true});
    expect(h.state.lowBeam, isTrue, reason: 'the vehicle echo is the only writer');
    h.dispose();
  });

  test('CAN ambient drives auto brightness on the device', () {
    // On a scooter whose sensor has shown itself to work.
    VehicleData.actOnAmbient = true;
    addTearDown(() => VehicleData.actOnAmbient = false);
    AidlVehicleNotifier.debugAmbientHealth = AmbientHealth.proven;
    addTearDown(() => AidlVehicleNotifier.debugAmbientHealth = null);
    final h = _Harness();
    h.container.read(autoBrightnessProvider);
    h.container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.autoBrightness, true);
    h.container.read(brightnessProvider.notifier).set(80);
    h.notifier.applySensorUpdate(
      ambientBrightness: 0, serviceIndicator: null, regenPowerLimitW: null, dischargePowerLimitW: null,
      rangeEcoCan: null, regenAvailability: null, towTheftState: null, busVoltage: null, packVoltage: null, packCurrent: null, trunkClosed: null, vehicleLockStateBcm: null,
    );
    expect(h.container.read(brightnessProvider), 30);
    h.dispose();
  });

  test('the mock is still the default outside Android', () {
    expect(useAidlVehicle, isFalse);
    final c = ProviderContainer();
    expect(c.read(vehicleProvider.notifier), isNot(isA<AidlVehicleNotifier>()));
    c.dispose();
  });

  group('connections, stale data, boot handshake and lock echo', () {
    setUp(AnalyticsLogger.instance.resetForTest);
    tearDown(AnalyticsLogger.instance.resetForTest);

    List<Map<String, Object?>> events(String cat, String evt) => AnalyticsLogger.instance.recent(cat, evt);
    Map<Object?, Object?> data(Map<String, Object?> e) => e['data']! as Map<Object?, Object?>;

    /// Runs [body] on the fake clock, with the analytics clock following it.
    void onFakeClock(void Function(FakeAsync async, _Harness h) body) {
      fakeAsync((async) {
        AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
        final h = _Harness();
        h.container.listen(toastProvider, (_, _) {});
        body(async, h);
        h.dispose();
      });
    }

    int reattaches(_Harness h) => h.calls.where((c) => c.startsWith('reattachCallback')).length;

    test('the Connections snapshot reflects what HHMIS and the commands did', () {
      onFakeClock((async, h) {
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
        async.elapse(const Duration(seconds: 2));
        h.notifier.resetTrip();
        async.flushMicrotasks();
        h.notifier.onEvent({'INT_VEHICLE_COMMAND': 59});
        final health = h.notifier.health;
        expect(health.connectedForMicros, greaterThanOrEqualTo(2000000));
        expect(health.lastCommand, 'resetTrip');
        expect(health.lastCommandOk, isTrue);
        expect(health.lastVehicleCommand, 59);
        expect(health.projectLoadedSent, isTrue);
        h.notifier.reattachNow();
        async.flushMicrotasks();
        expect(h.notifier.health.reattaches, 1);
        expect(reattaches(h), 1);
      });
    });

    // The model's 100 % / 180 km / 30° / 28° defaults
    // are not readings.
    group('known flags', () {
      test('nothing is known at bind; each value becomes known when HHMIS sends it', () {
        onFakeClock((async, h) {
          expect([h.state.socKnown, h.state.rangeKnown, h.state.motorTempKnown, h.state.batteryTempKnown], everyElement(isFalse));
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4});
          expect(h.state.hhmisKnown, isTrue);
          expect([h.state.socKnown, h.state.rangeKnown, h.state.motorTempKnown, h.state.batteryTempKnown], everyElement(isFalse),
              reason: 'bound, but the first batch carried none of them');
          h.notifier.onEvent({'INT_BATTERY_SOC': 97});
          expect(h.state.socKnown, isTrue);
          expect(h.state.rangeKnown, isFalse);
          h.notifier.onEvent({'INT_VEHICLE_RANGE': 132, 'FLOAT_BATTERY_EFF_TEMP': 34.0});
          expect(h.state.rangeKnown, isTrue);
          expect(h.state.batteryTempKnown, isTrue);
          expect(h.state.motorTempKnown, isFalse, reason: 'motor temperature is sparse');
          h.notifier.onEvent({'FLOAT_MOTOR_TEMPERATURE': 41.5});
          expect(h.state.motorTempKnown, isTrue);
        });
      });

      test('a wrong-typed value does not count as an arrival', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_BATTERY_SOC': 'n/a', 'INT_VEHICLE_RANGE': null});
          expect(h.state.socSeen, isFalse);
          expect(h.state.rangeSeen, isFalse);
        });
      });

      test('stale data and a lost bind hide the values; fresh data brings them back', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_BATTERY_SOC': 80, 'INT_VEHICLE_RANGE': 100});
          expect(h.state.socKnown && h.state.rangeKnown, isTrue);
          async.elapse(AidlVehicleNotifier.staleAfter + const Duration(seconds: 1));
          expect(h.state.hhmisStale, isTrue);
          expect(h.state.socKnown || h.state.rangeKnown, isFalse);
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
          expect(h.state.socKnown && h.state.rangeKnown, isTrue);
          h.notifier.onEvent({'_connected': false});
          expect(h.state.socKnown || h.state.rangeKnown, isFalse);
        });
      });
    });

    group('stale HHMIS data', () {
      test('3 s of silence in front marks the data stale; the next batch clears it', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 42});
          async.elapse(AidlVehicleNotifier.staleAfter - const Duration(milliseconds: 600));
          expect(h.state.hhmisStale, isFalse);
          async.elapse(const Duration(seconds: 1));
          expect(h.state.hhmisStale, isTrue);
          expect(h.state.hhmisConnected, isTrue, reason: 'still bound; only the data is frozen');
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 40});
          expect(h.state.hhmisStale, isFalse);
          expect(events('hhmis', 'stale').map((e) => data(e)['on']), [true, false]);
        });
      });

      test('nothing is flagged while paused (the stock dashboard may hold the slot)', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.onLifecyclePause();
          async.elapse(const Duration(seconds: 30));
          expect(h.state.hhmisStale, isFalse);
        });
      });

      // Overnight, every wake flashed "Reconnecting…" for 0.5 s
      // because the gap was measured from the data before the screen went off.
      test('a wake after a long pause gets the full grace period before stale', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0});
          h.notifier.onLifecyclePause();
          async.elapse(const Duration(minutes: 67));
          h.notifier.onLifecycleResume();
          async.elapse(AidlVehicleNotifier.staleAfter - const Duration(milliseconds: 600));
          expect(h.state.hhmisStale, isFalse);
          expect([for (final e in events('hhmis', 'stale')) (e['data'] as Map)['in_front']], [false],
              reason: 'only the unseen flag raised behind the pause');
          async.elapse(const Duration(seconds: 1));
          expect(h.state.hhmisStale, isTrue, reason: 'still silent 3 s after the wake');
        });
      });

      test('a reattach echo is not live data and does not clear it', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          async.elapse(AidlVehicleNotifier.stalenessThreshold + const Duration(seconds: 1));
          expect(h.state.hhmisStale, isTrue);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0, '_volume': 5});
          expect(h.state.hhmisStale, isTrue);
        });
      });
    });

    group('boot handshake and touch heartbeat (stock HHMIC parity)', () {
      test('PROJECT_LOADED waits out LOCK/PASSCODE, then goes out once', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 2});
          async.flushMicrotasks();
          expect(h.projectLoaded, 0, reason: 'HHMIS ignores it while its saved state is PASSCODE');
          h.notifier.onEvent({'INT_VEHICLE_STATE': 6});
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
          async.flushMicrotasks();
          expect(h.projectLoaded, 1);
          expect(data(events('hhmis', 'project_loaded_sent').single)['state'], 6);
        });
      });

      test('a restart mid-ride waits until the scooter is stationary', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 32});
          async.flushMicrotasks();
          expect(h.projectLoaded, 0);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
          async.flushMicrotasks();
          expect(h.projectLoaded, 1);
        });
      });

      test("HHMIS's PARK-then-saved-state reply never flashes the charging screen to parked", () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6});
          expect(h.state.vehicleState, VehicleState.charging);
          async.elapse(const Duration(seconds: 3));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          expect(h.state.vehicleState, VehicleState.charging, reason: 'the PARK is held');
          async.elapse(const Duration(milliseconds: 20));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 6});
          async.elapse(AidlVehicleNotifier.projectLoadedEchoHold);
          expect(h.state.vehicleState, VehicleState.charging);
          expect(data(events('hhmis', 'project_loaded_echo').single)['then'], 6);
        });
      });

      test('a real PARK in the window still lands after the hold', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6});
          async.elapse(const Duration(seconds: 3));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          async.elapse(AidlVehicleNotifier.projectLoadedEchoHold + const Duration(milliseconds: 1));
          expect(h.state.vehicleState, VehicleState.parked);
        });
      });

      // After the scooter rebooted, HHMIS's first
      // state values flashed PASSCODE -> PARK -> PASSCODE in 300 ms. We held
      // the dashboard behind the pin screen for that window, confusing the
      // rider typing digits. The guard drops a PARK that comes right after
      // the first PASSCODE and is revoked within the hold.
      test('a PARK right after the first PASSCODE is held and dropped when PASSCODE returns', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          async.elapse(const Duration(milliseconds: 47));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          async.elapse(const Duration(milliseconds: 200));
          expect(h.state.vehicleState, VehicleState.parked, reason: 'still held');
          expect(h.state.locked, isTrue, reason: 'lock screen stays up during the hold');
          h.notifier.onEvent({'INT_VEHICLE_STATE': 2});
          async.elapse(AidlVehicleNotifier.coldBindParkHold + const Duration(seconds: 1));
          expect(h.state.locked, isTrue, reason: 'the transient PARK was dropped');
          expect(events('hhmis', 'cold_bind_park_dropped'), hasLength(1));
        });
      });

      // 2026-12-01, owner's Gen 1: HHMIS died at 25 km/h, came back with
      // LOCK, and six seconds later sent READY with the speed. The lock
      // screen covered the speedometer for those six seconds.
      group('a LOCK while the speed is above 0', () {
        void riding(_Harness h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 25});
        }

        test('is held and dropped when HHMIS goes on to READY', () {
          onFakeClock((async, h) {
            riding(h);
            h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
            expect(h.state.locked, isFalse, reason: 'held: a scooter cannot lock at 25 km/h');
            async.elapse(const Duration(seconds: 6));
            expect(h.state.locked, isFalse);
            h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 0});
            async.elapse(AidlVehicleNotifier.lockWhileMovingMax);
            expect(h.state.locked, isFalse, reason: 'the LOCK was dropped');
            final outcomes = [for (final e in events('safety', 'lock_while_moving')) data(e)['outcome']];
            expect(outcomes, ['held', 'dropped']);
          });
        });

        test('is applied once the speed has read 0 for a moment', () {
          onFakeClock((async, h) {
            riding(h);
            h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
            h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
            async.elapse(AidlVehicleNotifier.lockWhileMovingSettle);
            async.elapse(AidlVehicleNotifier.lockWhileMovingCheck);
            expect(h.state.locked, isTrue);
            expect(data(events('safety', 'lock_while_moving').last)['outcome'], 'stopped');
          });
        });

        test('is applied after the longest hold even if the speed never comes back', () {
          onFakeClock((async, h) {
            riding(h);
            h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
            async.elapse(AidlVehicleNotifier.lockWhileMovingMax - const Duration(seconds: 1));
            expect(h.state.locked, isFalse);
            async.elapse(const Duration(seconds: 1) + AidlVehicleNotifier.lockWhileMovingCheck);
            expect(h.state.locked, isTrue);
            expect(data(events('safety', 'lock_while_moving').last)['outcome'], 'expired');
          });
        });

        test('the boot is refused while a LOCK is held, though the scooter reads stopped', () {
          onFakeClock((async, h) {
            riding(h);
            h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
            h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
            expect(h.state.locked, isFalse);
            expect(h.state.provenStopped, isTrue);
            h.notifier.openTrunk();
            expect(h.calls.where((c) => c.contains(HhmisCmd.unlockSeat)), isEmpty);
            expect(data(events('safety', 'held_lock_refused').single), {'flow': 'trunk'});
            h.notifier.lockScooter();
            expect(h.state.pendingLock, isNull, reason: 'every stop-gated command waits for the held LOCK');
            async.elapse(AidlVehicleNotifier.lockWhileMovingSettle + AidlVehicleNotifier.lockWhileMovingCheck);
            expect(h.state.locked, isTrue);
            expect(h.container.read(lockHeldProvider), isFalse);
          });
        });

        test('a LOCK that comes with the stop is applied at once', () {
          onFakeClock((async, h) {
            riding(h);
            h.notifier.onEvent({'INT_VEHICLE_SPEED': 0, 'INT_VEHICLE_STATE': 0});
            expect(h.state.locked, isTrue);
            expect(events('safety', 'lock_while_moving'), isEmpty);
          });
        });

        test('a LOCK at 0 km/h is applied at once', () {
          onFakeClock((async, h) {
            h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
            h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
            expect(h.state.locked, isTrue);
            expect(events('safety', 'lock_while_moving'), isEmpty);
          });
        });
      });

      // A real PARK (after a correct passcode) must still go through.
      test('a PARK that holds is applied after the hold', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          async.elapse(const Duration(milliseconds: 47));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          async.elapse(AidlVehicleNotifier.coldBindParkHold + const Duration(milliseconds: 1));
          expect(h.state.vehicleState, VehicleState.parked);
          expect(h.state.locked, isFalse);
        });
      });

      // Outside the cold-bind window (e.g. normal unlock a minute later),
      // PASSCODE -> PARK is instant and must not be held.
      test('PASSCODE -> PARK outside the cold-bind window is applied at once', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          async.elapse(AidlVehicleNotifier.coldBindParkWindow + const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          expect(h.state.vehicleState, VehicleState.parked);
          expect(h.state.locked, isFalse);
          expect(events('hhmis', 'cold_bind_park_dropped'), isEmpty);
        });
      });

      test('BOOL_TOUCH_STATUS: true after a touch, false after, nothing while paused', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.markTouched();
          async.elapse(AidlVehicleNotifier.touchStatusEvery);
          async.elapse(AidlVehicleNotifier.touchStatusEvery);
          // At the touch itself (the vehicle locks about a
          // minute after the last one it heard of, and waiting for the tick
          // cost up to a second), again at the tick, then false.
          expect(h.touches, [true, true, false]);
          h.notifier.onLifecyclePause();
          h.notifier.markTouched();
          async.elapse(AidlVehicleNotifier.touchStatusEvery * 3);
          expect(h.touches, hasLength(3), reason: 'nothing while paused, a touch included');
          expect(events('hhmis', 'touch_status').map((e) => data(e)['on']), [true, false]);
        });
      });
    });

    group('callback-slot watchdog', () {
      test('an unanswered passcode with silent HHMIS takes the slot back at once', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          async.elapse(const Duration(seconds: 1));
          h.notifier.verifyPasscode('123456');
          async.elapse(AidlVehicleNotifier.passcodeTimeout + const Duration(milliseconds: 1));
          expect(reattaches(h), 1, reason: '6 s of silence is far past 2 s; the 12 s window is not waited out');
          expect(events('safety', 'passcode_no_answer'), hasLength(1));
          expect(h.container.read(toastProvider)?.message, "Scooter didn't answer, try again");
        });
      });

      test('an unanswered passcode while HHMIS still streams does not reattach', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          h.notifier.verifyPasscode('123456');
          for (var i = 0; i < 10; i++) {
            async.elapse(const Duration(milliseconds: 510));
            h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
          }
          expect(reattaches(h), 0);
          expect(events('safety', 'passcode_no_answer'), hasLength(1));
        });
      });

      // HHMIS answers addCallback with LOCK and leaves its passcode blocker
      // set, holding back LOCK and CHARGING until PARK (U05-F2).
      test('silence on the passcode screen does not reattach; an unanswered PIN still does', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          async.elapse(const Duration(seconds: 40));
          expect(reattaches(h), 0);
          expect(events('hhmis', 'reattach_held'), isNotEmpty);
          h.notifier.verifyPasscode('123456');
          async.elapse(AidlVehicleNotifier.passcodeTimeout + const Duration(milliseconds: 1));
          expect(reattaches(h), 1, reason: 'the rider waits on an answer, and the unlock that follows clears the blocker');
        });
      });

      test('resume with fresh data does not reattach', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onLifecyclePause();
          async.elapse(const Duration(seconds: 5));
          h.notifier.onLifecycleResume();
          async.flushMicrotasks();
          expect(reattaches(h), 0);
          expect(events('hhmis', 'lifecycle_resume'), hasLength(1));
        });
      });

      test('the overlay Apps sheet resuming the lent engine is not the dashboard in front', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onLifecyclePause();
          async.elapse(const Duration(seconds: 74));
          h.container.read(appSurfaceProvider.notifier).set(AppSurface.overlay);
          h.notifier.onLifecycleResume();
          async.flushMicrotasks();
          expect(reattaches(h), 0, reason: 'stale data behind another app is not reclaimed from the sheet');
          expect(events('hhmis', 'lifecycle_resume'), isEmpty);
          expect(data(events('hhmis', 'lifecycle_resume_ignored').single), {'surface': 'overlay'});
          expect(h.container.read(ownScreenVisibleProvider), isFalse);
          h.container.read(appSurfaceProvider.notifier).set(AppSurface.dash);
          h.notifier.onLifecycleResume();
          async.flushMicrotasks();
          expect(events('hhmis', 'lifecycle_resume'), hasLength(1));
        });
      });

      test('resume with stale data reattaches at once', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onLifecyclePause();
          async.elapse(const Duration(seconds: 74));
          h.notifier.onLifecycleResume();
          async.flushMicrotasks();
          expect(reattaches(h), 1);
          expect(data(events('hhmis', 'reattach_scheduled').single)['resume_triggered'], isTrue);
        });
      });

      test('13 s of silence while resumed reattaches once, then waits for the backoff', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          async.elapse(const Duration(seconds: 13));
          expect(reattaches(h), 1);
          expect(h.calls.last, 'reattachCallback null', reason: 'a single platform call, nothing else');
          async.elapse(const Duration(seconds: 6));
          expect(reattaches(h), 1, reason: 'the 3 s ticks do not pile on');
          expect(events('hhmis', 'reattach_scheduled'), hasLength(1));
        });
      });

      test('the backoff ladder gives up after its last rung until real data arrives', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          async.elapse(const Duration(seconds: 12));
          expect(reattaches(h), 1);
          async.elapse(const Duration(seconds: 12));
          expect(reattaches(h), 2, reason: '10 s after the first');
          async.elapse(const Duration(seconds: 30));
          expect(reattaches(h), 3, reason: '30 s after the second');
          async.elapse(const Duration(minutes: 5));
          expect(reattaches(h), 3, reason: 'a legitimately quiet HHMIS is not poked forever');
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
          expect(data(events('hhmis', 'reattach_recovered').single)['attempts'], 3);
          async.elapse(const Duration(seconds: 13));
          expect(reattaches(h), 4, reason: 'real data re-arms the watchdog');
        });
      });

      test('data arriving resets the backoff', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          async.elapse(const Duration(seconds: 13));
          expect(reattaches(h), 1);
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
          expect(events('hhmis', 'reattach_recovered'), hasLength(1));
          async.elapse(const Duration(seconds: 15));
          expect(reattaches(h), 2, reason: 'a fresh 12 s silence, not a 10 s backoff');
          expect(data(events('hhmis', 'reattach_scheduled').last)['attempt'], 0, reason: 'back at the first rung');
        });
      });

      test('paused, nothing reattaches however long the silence', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onLifecyclePause();
          async.elapse(const Duration(minutes: 5));
          expect(reattaches(h), 0);
          expect(events('hhmis', 'reattach_scheduled'), isEmpty);
        });
      });

      // HHMIS answers addCallback with a forced LOCK (setStarTup) and the
      // system volume (updateInitialSystemVolume).
      const echo = {'INT_VEHICLE_STATE': 0, '_volume': 6};

      test('the reattach echo is neither liveness nor the vehicle state, so the ladder still caps', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
          expect(h.state.locked, isFalse);
          for (var i = 0; i < 3; i++) {
            final before = reattaches(h);
            while (reattaches(h) == before) {
              async.elapse(const Duration(seconds: 1));
            }
            async.elapse(const Duration(milliseconds: 20));
            h.notifier.onEvent(echo);
            expect(h.state.locked, isFalse, reason: 'the forced LOCK is not applied (attempt $i)');
          }
          async.elapse(const Duration(minutes: 5));
          expect(reattaches(h), 3);
          expect(events('hhmis', 'reattach_recovered'), isEmpty);
          expect(events('hhmis', 'reattach_echo'), hasLength(3));
          expect(h.state.volume, 40, reason: 'the volume is still real');
        });
      });

      // On older builds the forced LOCK of a reattach was a locked edge 4 to
      // 188 ms long. It is dropped before it reaches the lock state, so what
      // closes at a lock (Settings, the DIY editor in it) does not see it.
      test('the reattach echo closes nothing; a real lock does', () {
        onFakeClock((async, h) {
          h.container.listen(settingsScreenOpenProvider, (_, _) {});
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
          h.container.read(settingsScreenOpenProvider.notifier).open();
          expect(h.container.read(settingsScreenOpenProvider), isTrue);
          h.notifier.reattachNow();
          async.elapse(const Duration(milliseconds: 20));
          h.notifier.onEvent(echo);
          expect(h.state.locked, isFalse);
          async.elapse(const Duration(milliseconds: 100));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
          expect(h.container.read(settingsScreenOpenProvider), isTrue);
          expect(events('hhmis', 'reattach_echo'), hasLength(1));
          async.elapse(const Duration(seconds: 5));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.locked, isTrue);
          expect(h.container.read(settingsScreenOpenProvider), isFalse);
        });
      });

      test('outside the echo window, or with real keys alongside, the batch is live data', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
          async.elapse(const Duration(seconds: 12));
          expect(reattaches(h), 1);
          h.notifier.onEvent({...echo, 'INT_VEHICLE_SPEED': 0});
          expect(events('hhmis', 'reattach_recovered'), hasLength(1));
          expect(h.state.locked, isTrue, reason: 'with real data alongside, LOCK is taken as-is');
          async.elapse(const Duration(seconds: 2));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(events('hhmis', 'reattach_echo'), isEmpty);
        });
      });

      test('HHMIS callbacks on underscore keys count as liveness; bridge keys do not', () {
        for (final key in ['_rangeByMode', '_passcode', '_unlocked', '_volume']) {
          onFakeClock((async, h) {
            h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
            async.elapse(const Duration(seconds: 10));
            h.notifier.onEvent({key: key == '_passcode' ? {'success': false, 'remaining': 4} : key == '_rangeByMode' ? [1, 2, 3, 4] : 1});
            async.elapse(const Duration(seconds: 10));
            expect(reattaches(h), 0, reason: key);
          });
        }
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_SPEED': 0});
          async.elapse(const Duration(seconds: 10));
          h.notifier.onEvent({'_wifi': true, '_bt': false});
          async.elapse(const Duration(seconds: 3));
          expect(reattaches(h), 1);
        });
      });
    });

    group('lock waits for the ESCL echo', () {
      test('the lock goes over the bus first; CTA_LOCK is not sent when the frame was taken', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.canLock = () async => const CanLockResult(0, 'app');
          h.notifier.lockScooter();
          async.flushMicrotasks();
          expect(h.calls.where((c) => c.contains('INT_ESCL_LOCK_CMD')), isEmpty);
          expect(data(events('safety', 'lock_can').single), {'via': 'app'});
          expect(h.state.pendingLock?.source, LockSource.userLock, reason: 'still waits for the ESCL echo');
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          expect(h.state.pendingLock, isNull);
          async.elapse(AidlVehicleNotifier.canLockEchoWait);
          expect(h.calls.where((c) => c.contains('INT_ESCL_LOCK_CMD')), isEmpty, reason: 'echoed: nothing more');
        });
      });

      test('a bus lock the scooter does not echo is followed by CTA_LOCK', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.canLock = () async => const CanLockResult(0, 'app');
          h.notifier.lockScooter();
          async.flushMicrotasks();
          async.elapse(AidlVehicleNotifier.canLockEchoWait);
          expect(h.calls, contains('sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}'));
          expect(events('safety', 'lock_can_unconfirmed'), hasLength(1));
        });
      });

      test('no frame written: CTA_LOCK goes out as before', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.canLock = () async => const CanLockResult(0, null, 'no_link');
          h.notifier.lockScooter();
          async.flushMicrotasks();
          expect(h.calls, contains('sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}'));
          expect(data(events('safety', 'lock_can').single), {'via': null, 'why': 'no_link'});
        });
      });

      test('moving off while the bus write is out sends nothing more and drops the lock', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          final can = Completer<CanLockResult>();
          h.notifier.canLock = () => can.future;
          h.notifier.lockScooter();
          async.flushMicrotasks();
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 12});
          can.complete(const CanLockResult(0, null, 'timeout'));
          async.flushMicrotasks();
          expect(h.calls.where((c) => c.contains('INT_ESCL_LOCK_CMD')), isEmpty);
          expect(h.state.pendingLock, isNull);
        });
      });

      test('ESCL refusing the bus lock is not followed by CTA_LOCK', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.canLock = () async => const CanLockResult(0, 'app');
          h.notifier.lockScooter();
          async.flushMicrotasks();
          async.elapse(const Duration(milliseconds: 1500));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(AidlVehicleNotifier.lockStateWait);
          expect(h.state.lockFailedAtMicros, isNotNull);
          async.elapse(AidlVehicleNotifier.canLockEchoWait);
          expect(h.calls.where((c) => c == 'sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}'), isEmpty);
          expect(events('safety', 'lock_can_unconfirmed'), isEmpty);
        });
      });

      test('a lock cancelled by moving sends no CTA_LOCK when the scooter stops again', () {
        debugUseAidlVehicle = true;
        addTearDown(() => debugUseAidlVehicle = null);
        onFakeClock((async, h) {
          h.container.listen(lockingProvider, (_, _) {});
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.canLock = () async => const CanLockResult(0, 'app');
          h.container.read(lockingProvider.notifier).start();
          async.flushMicrotasks();
          expect(h.state.pendingLock, isNotNull);
          async.elapse(const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 4});
          expect(h.container.read(lockingProvider), isFalse);
          expect(h.state.pendingLock, isNull);
          expect(h.container.read(toastProvider)?.message, LockingNotifier.mayStillLockMessage);
          expect(data(events('safety', 'lock_abandoned').single), containsPair('may_still_lock', true));
          async.elapse(const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
          expect(h.state.provenStopped, isTrue);
          async.elapse(AidlVehicleNotifier.lockEchoTimeout);
          expect(h.calls.where((c) => c.contains('INT_ESCL_LOCK_CMD')), isEmpty);
          expect(events('safety', 'lock_can_unconfirmed'), isEmpty);
          expect(events('safety', 'lock_timeout'), isEmpty);
        });
      });

      test('an absent bus write goes straight to CTA_LOCK', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.canLock = () async => const CanLockResult(-1, null, 'absent');
          h.notifier.lockScooter();
          async.flushMicrotasks();
          expect(h.calls, contains('sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}'));
          expect(data(events('safety', 'lock_can').single), {'via': null, 'why': 'absent'});
          async.elapse(AidlVehicleNotifier.canLockEchoWait);
          expect(events('safety', 'lock_can_unconfirmed'), isEmpty);
        });
      });

      test('a bus write ends before the dashboard stops waiting for it', () {
        expect(CanLink.lockQueueWithin + canWriteTimeout, lessThan(BatteryDiagnosticsNotifier.lockWait));
      });

      test('lockScooter is pending until ESCL says locked', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.flushMicrotasks();
          expect(h.state.pendingLock?.source, LockSource.userLock);
          expect(data(events('safety', 'lock_sent').single), {'source': 'userLock', 'cmd': 'INT_ESCL_LOCK_CMD', 'value': 0});
          async.elapse(const Duration(milliseconds: 800));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          expect(h.state.pendingLock, isNull);
          expect(data(events('safety', 'lock_confirmed').single), {'source': 'userLock', 'took_ms': 800, 'after_failure': false});
          async.elapse(AidlVehicleNotifier.lockEchoTimeout);
          expect(events('safety', 'lock_timeout'), isEmpty);
          expect(h.state.lockFailedAtMicros, isNull);
        });
      });

      test('no echo within the window marks the lock failed, then the failure clears', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.autoPark();
          async.flushMicrotasks();
          expect(h.state.pendingLock?.source, LockSource.autoPark);
          async.elapse(AidlVehicleNotifier.lockEchoTimeout);
          expect(h.state.pendingLock, isNotNull, reason: 'the UI tells locking from failed by lockFailedAtMicros');
          expect(h.state.lockFailedAtMicros, isNotNull);
          expect(data(events('safety', 'lock_timeout').single),
              {'source': 'autoPark', 'waited_ms': AidlVehicleNotifier.lockEchoTimeout.inMilliseconds});
          expect(h.container.read(toastProvider)?.message, 'Scooter did not confirm the lock');
          async.elapse(AidlVehicleNotifier.lockFailedHold);
          expect(h.state.lockFailedAtMicros, isNull);
          expect(h.state.pendingLock, isNull, reason: 'the attempt is over; a spinner must not outlive it');
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          expect(events('safety', 'lock_not_latched'), isEmpty, reason: 'a later ESCL report is not this attempt');
          expect(events('safety', 'lock_confirmed'), isEmpty);
        });
      });

      test('a late echo still clears the pending lock and takes back the warning', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.elapse(AidlVehicleNotifier.lockEchoTimeout + const Duration(seconds: 1));
          expect(h.state.lockFailedAtMicros, isNotNull);
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          expect(h.state.pendingLock, isNull);
          expect(h.state.lockFailedAtMicros, isNull);
          expect(data(events('safety', 'lock_confirmed').single)['after_failure'], isTrue);
          expect(h.container.read(toastProvider)?.message, isNot('Scooter locked'), reason: 'the lock screen says it');
          expect(h.state.handlebarFree, isFalse, reason: 'the late echo was "locked"');
        });
      });

      test('ESCL "lock failed" (4) fails the lock when no LOCK follows within the wait', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.elapse(const Duration(milliseconds: 600));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          expect(h.state.lockFailedAtMicros, isNull, reason: 'the vehicle may still say LOCK');
          expect(data(events('safety', 'lock_escl_free').single), {'source': 'userLock', 'took_ms': 600});
          async.elapse(AidlVehicleNotifier.lockStateWait);
          expect(h.state.lockFailedAtMicros, isNotNull);
          expect(data(events('safety', 'lock_not_latched').single), {'source': 'userLock', 'took_ms': 1600});
          expect(h.container.read(toastProvider), isNull, reason: 'no toast under the lock screen coming in');
          async.elapse(AidlVehicleNotifier.lockEchoTimeout);
          expect(events('safety', 'lock_timeout'), isEmpty, reason: 'one failure, not two');
        });
      });

      // 2026-12-12 log: ESCL 4 at 2.34 s, LOCK 270 ms later with the handlebar
      // free. One lock, never failed: the key keeps its spinner throughout.
      test('ESCL 4 then LOCK within the wait confirms the lock, never failed', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.lockScooter();
          async.elapse(const Duration(milliseconds: 2340));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(const Duration(milliseconds: 270));
          expect(h.state.lockFailedAtMicros, isNull);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.pendingLock, isNull);
          expect(h.state.handlebarFree, isTrue);
          expect(data(events('safety', 'lock_confirmed').single)['after_failure'], isFalse);
          async.elapse(AidlVehicleNotifier.lockStateWait * 2);
          expect(events('safety', 'lock_not_latched'), isEmpty);
          expect(h.state.lockFailedAtMicros, isNull);
        });
      });

      // 2026-12-06 log: lock_rejected then lock_confirmed after_failure, and
      // "Steering lock failed" flashed under the incoming lock screen.
      group('locked with the handlebar free', () {
        void lockWithFreeHandlebar(FakeAsync async, _Harness h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          h.notifier.lockScooter();
          async.elapse(const Duration(milliseconds: 600));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          // The lock's own 3 s re-check is over.
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
        }

        test('the lock screen says so, with no toast', () {
          onFakeClock((async, h) {
            lockWithFreeHandlebar(async, h);
            expect(h.state.locked, isTrue);
            expect(h.state.handlebarFree, isTrue);
            expect(data(events('safety', 'lock_confirmed').single)['after_failure'], isTrue);
            expect(h.container.read(toastProvider), isNull);
          });
        });

        test('Lock handlebar sends CTA_LOCK, logged; "locked" clears the line', () {
          onFakeClock((async, h) {
            lockWithFreeHandlebar(async, h);
            h.calls.clear();
            h.notifier.lockHandlebar();
            async.flushMicrotasks();
            expect(h.calls, ['sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: 0}']);
            expect(data(events('safety', 'escl_retry').single), {'cmd': 'INT_ESCL_LOCK_CMD', 'value': 0});
            h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
            expect(h.state.handlebarFree, isFalse);
            async.elapse(AidlVehicleNotifier.esclFailDebounce);
            expect(h.calls.where((c) => c.contains('CHIME')), isEmpty, reason: 'locked: no re-check');
          });
        });

        test('still failed after 3 s: CTA_IGNORE and the negative chime, as stock; the line stays', () {
          onFakeClock((async, h) {
            lockWithFreeHandlebar(async, h);
            h.notifier.lockHandlebar();
            async.flushMicrotasks();
            h.calls.clear();
            async.elapse(AidlVehicleNotifier.esclFailDebounce);
            expect(h.calls, [
              'sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: ${HhmisCmd.esclIgnoreValue}}',
              'sendIntCmd {cmd: ${HhmisCmd.playChime}, value: ${HhmisCmd.chimeNegative}}',
            ]);
            expect(h.state.handlebarFree, isTrue);
          });
        });

        test('the unlock clears the line', () {
          onFakeClock((async, h) {
            lockWithFreeHandlebar(async, h);
            h.notifier.onEvent({'INT_VEHICLE_STATE': 3, '_unlocked': true});
            expect(h.state.locked, isFalse);
            expect(h.state.handlebarFree, isFalse);
          });
        });

        test('nothing goes unless locked with the handlebar free, in Park and proven stopped', () {
          onFakeClock((async, h) {
            h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
            h.calls.clear();
            h.notifier.lockHandlebar();
            async.flushMicrotasks();
            expect(h.calls, isEmpty, reason: 'not locked');
            lockWithFreeHandlebar(async, h);
            h.calls.clear();
            h.notifier.onEvent({'INT_VEHICLE_SPEED': 12});
            h.notifier.lockHandlebar();
            async.flushMicrotasks();
            expect(h.calls.where((c) => c.contains('INT_ESCL_LOCK_CMD')), isEmpty, reason: 'moving');
            expect(events('safety', 'escl_retry'), isEmpty);
          });
        });

        test('a first ESCL 4 at bind while locked is yesterday\'s, not a line', () {
          onFakeClock((async, h) {
            h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 4});
            expect(h.state.locked, isTrue);
            expect(h.state.handlebarFree, isFalse);
          });
        });
      });

      test('a lock the bridge could not send is not left pending', () {
        fakeAsync((async) {
          final h = _Harness(sendOk: false);
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.flushMicrotasks();
          expect(h.state.pendingLock, isNull);
          async.elapse(AidlVehicleNotifier.lockEchoTimeout);
          expect(events('safety', 'lock_timeout'), isEmpty);
          h.dispose();
        });
      });

      // 2 s was too short: a ride log showed
      // the confirm arriving ~12 s after the send. The timeout is now ~15 s
      // so a real lock is no longer reported as "did not confirm".
      test('lockEchoTimeout waits ~15 s, not the old 2 s', () {
        expect(AidlVehicleNotifier.lockEchoTimeout, greaterThanOrEqualTo(const Duration(seconds: 15)));
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 2));
          expect(h.state.lockFailedAtMicros, isNull, reason: '2 s is now within the echo window');
          // Late confirm within the window still counts.
          async.elapse(const Duration(seconds: 10));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          expect(h.state.pendingLock, isNull);
          expect(data(events('safety', 'lock_confirmed').single)['took_ms'], 12000);
        });
      });

      // ESCL is not the only truth. The vehicle state going
      // to LOCK (0) means the scooter locked; so does CHARGING (6) during a
      // lock-while-charging. Confirms don't need ESCL = 3.
      test('vehicle state going to LOCK confirms a pending lock', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.flushMicrotasks();
          async.elapse(const Duration(milliseconds: 500));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.pendingLock, isNull);
          expect(events('safety', 'lock_confirmed'), hasLength(1));
        });
      });

      test('vehicle state going to CHARGING while locking confirms it', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.flushMicrotasks();
          async.elapse(const Duration(milliseconds: 500));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 6});
          expect(h.state.pendingLock, isNull);
          expect(events('safety', 'lock_confirmed'), hasLength(1));
        });
      });

      // ESCL 4 + a state change to LOCK = locked, handlebar free. Warn,
      // do not fail. ESCL 4 with no state change still fails.
      test('ESCL 4 with a lock state transition warns, does not fail', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true});
          h.notifier.lockScooter();
          async.flushMicrotasks();
          async.elapse(const Duration(milliseconds: 500));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4, 'INT_VEHICLE_STATE': 0});
          expect(h.state.pendingLock, isNull, reason: 'confirmed via the state change');
          expect(h.state.lockFailedAtMicros, isNull);
          expect(events('safety', 'lock_not_latched'), isEmpty);
          expect(events('safety', 'lock_confirmed'), hasLength(1));
        });
      });
    });

    group('passcode change waits for the HPMS ack', () {
      Future<bool>? change;
      bool? result;

      void start(_Harness h) {
        result = null;
        change = h.notifier.changePasscode('246810')..then((ok) => result = ok);
      }

      test('a positive ack within 3 s confirms', () {
        onFakeClock((async, h) {
          start(h);
          async.flushMicrotasks();
          h.notifier.onEvent({'BOOL_PROFILE_PASSCODE_CHANGED_ACK': true});
          async.flushMicrotasks();
          expect(result, isTrue);
          expect(h.container.read(toastProvider)?.message, 'Passcode updated');
          expect(change, isNotNull);
        });
      });

      test('a negative ack fails', () {
        onFakeClock((async, h) {
          start(h);
          async.flushMicrotasks();
          h.notifier.onEvent({'BOOL_PROFILE_PASSCODE_CHANGED_ACK': false});
          async.flushMicrotasks();
          expect(result, isFalse);
          expect(h.container.read(toastProvider)?.message, 'Change failed');
        });
      });

      test('no ack within 3 s fails without claiming success', () {
        onFakeClock((async, h) {
          start(h);
          async.elapse(AidlVehicleNotifier.passcodeChangeTimeout);
          expect(result, isFalse);
          expect(h.container.read(toastProvider)?.message, 'No confirmation — try again');
        });
      });

      test('the change screen closes only on the ack', () {
        onFakeClock((async, h) {
          h.container.listen(changePasscodeOpenProvider, (_, _) {});
          h.container.listen(changePasscodeProvider, (_, _) {});
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          h.container.read(changePasscodeOpenProvider.notifier).open();
          final n = h.container.read(changePasscodeProvider.notifier);
          void enter(String pin) {
            for (final ch in pin.split('')) {
              n.enterDigit(int.parse(ch));
            }
          }

          enter('123456');
          async.flushMicrotasks();
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': -1}});
          async.flushMicrotasks();
          expect(h.container.read(changePasscodeProvider).step, PasscodeStep.create);
          enter('246810');
          enter('246810');
          async.flushMicrotasks();
          expect(h.container.read(changePasscodeOpenProvider), isTrue, reason: 'not before HPMS confirms');
          h.notifier.onEvent({'BOOL_PROFILE_PASSCODE_CHANGED_ACK': false});
          async.flushMicrotasks();
          expect(h.container.read(changePasscodeOpenProvider), isTrue);
          expect(h.container.read(changePasscodeProvider).lastResult, ChangePasscodeResult.notChanged,
              reason: 'a refusal is not a wrong passcode');
          async.elapse(ChangePasscodeNotifier.notChangedDelay);
          expect(h.container.read(changePasscodeProvider).step, PasscodeStep.verify, reason: 'stock starts over');
          enter('123456');
          async.flushMicrotasks();
          h.notifier.onEvent({'_passcode': {'success': true, 'remaining': -1}});
          async.flushMicrotasks();
          enter('246810');
          enter('246810');
          async.flushMicrotasks();
          h.notifier.onEvent({'BOOL_PROFILE_PASSCODE_CHANGED_ACK': true});
          async.flushMicrotasks();
          expect(h.container.read(changePasscodeOpenProvider), isFalse);
        });
      });
    });

    test('every passcode result is logged with its round trip', () {
      onFakeClock((async, h) {
        h.notifier.verifyPasscode('111111');
        async.elapse(const Duration(milliseconds: 180));
        h.notifier.onEvent({'_passcode': {'success': false, 'remaining': 4}});
        expect(data(events('safety', 'passcode_result').single), {'success': false, 'remaining': 4, 'round_trip_ms': 180});
        expect(h.container.read(passcodeReportProvider)?.remaining, 4, reason: 'the lock screen hears HPMS too');
      });
    });

    // HHMIS calls onPasscodeVerify twice per verification,
    // ~80 ms apart, and the second line had `round_trip_ms: null`.
    test('HHMIS repeating a passcode result is one log line; a new result is another', () {
      onFakeClock((async, h) {
        h.notifier.verifyPasscode('111111');
        async.elapse(const Duration(milliseconds: 204));
        h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
        async.elapse(const Duration(milliseconds: 87));
        h.notifier.onEvent({'_passcode': {'success': true, 'remaining': 5}});
        expect(data(events('safety', 'passcode_result').single), {'success': true, 'remaining': 5, 'round_trip_ms': 204});
        h.notifier.onEvent({'_passcode': {'success': false, 'remaining': 4}});
        expect(events('safety', 'passcode_result'), hasLength(2), reason: 'a different answer is not a repeat');
        async.elapse(AidlVehicleNotifier.passcodeRepeatWindow);
        h.notifier.onEvent({'_passcode': {'success': false, 'remaining': 4}});
        expect(events('safety', 'passcode_result'), hasLength(3), reason: 'nor is the same answer a second later');
        expect(h.container.read(passcodeReportProvider)?.remaining, 4);
      });
    });

    // Seen on a ride: two `ui.tap ctl-trunk` 157 ms apart, cmd 26 twice.
    test('two taps on the boot button inside 2 s send unlockSeat once', () {
      onFakeClock((async, h) {
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
        h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 3});
        async.flushMicrotasks();
        h.calls.clear();
        h.notifier.toggleTrunk();
        async.elapse(const Duration(milliseconds: 157));
        h.notifier.toggleTrunk();
        async.flushMicrotasks();
        expect(h.calls, ['sendVoidCmd {cmd: ${HhmisCmd.unlockSeat}}']);
        async.elapse(AidlVehicleNotifier.trunkThrottle);
        h.notifier.openTrunk();
        async.flushMicrotasks();
        expect(h.calls, hasLength(2), reason: 'a later press is a new press');
      });
    });

    // 2026-12-01: HHMIS bound on an asleep bus with a stale 2 and the boot
    // key went dead until CAN said otherwise; five presses did nothing.
    test('the boot key sends unlockSeat when the boot reads open or unknown', () {
      onFakeClock((async, h) {
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
        async.flushMicrotasks();
        h.calls.clear();
        h.notifier.toggleTrunk();
        async.flushMicrotasks();
        expect(h.calls, ['sendVoidCmd {cmd: ${HhmisCmd.unlockSeat}}'], reason: 'not known yet');
        async.elapse(AidlVehicleNotifier.trunkThrottle);
        h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
        expect(h.state.trunkOpen, isTrue);
        h.notifier.toggleTrunk();
        async.flushMicrotasks();
        expect(h.calls, hasLength(2), reason: 'reads open');
      });
    });

    test('HHMIS throwing is "refused", not "not connected"', () {
      fakeAsync((async) {
        final c = ProviderContainer(overrides: [
          vehicleProvider.overrideWith(() => AidlVehicleNotifier(identity: stockIdentity(), 
                events: const Stream.empty(),
                invoke: (_, _) async => throw PlatformException(code: hhmisErrorCode),
              )),
        ]);
        c.listen(toastProvider, (_, _) {});
        (c.read(vehicleProvider.notifier) as AidlVehicleNotifier).resetTrip();
        async.flushMicrotasks();
        expect(c.read(toastProvider)?.message, 'Scooter refused the command');
        c.dispose();
      });
    });

    test('a batch that says disconnected is not overridden by its data keys', () {
      final h = _Harness();
      h.notifier.onEvent({'_connected': true});
      h.notifier.onEvent({'_connected': false, 'INT_VEHICLE_SPEED': 3});
      expect(h.state.hhmisConnected, isFalse);
      h.dispose();
    });

    test('Adaptive Power Boost is ClientCmd 42 and its echo drives the telltale', () async {
      final h = _Harness();
      h.notifier.setFeature(RidingFeature.adaptivePowerBoost, true);
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, ['sendIntCmd {cmd: ADAPTIVE_POWERBOOST_TOGGLE, value: 1}']);
      h.notifier.onEvent({'BOOL_VEHICLE_ADAPTIVE_POWER_BOOST_STATUS': true});
      expect(h.state.apbActive, isTrue);
      expect(HhmisCmd.features.keys.map((f) => f.name), isNot(contains('regen')), reason: 'REGEN_TOGGLE never disabled regen');
      h.dispose();
    });

    // openTrunk refuses while locked (helmet stays put;
    // what the vehicle does on unlockSeat when locked is still open).
    test('openTrunk refuses while locked', () async {
      final h = _Harness();
      expect(h.state.locked, isTrue);
      h.notifier.openTrunk();
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, isEmpty);
      // Unlock and try again - now it sends.
      h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
      h.notifier.openTrunk();
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, ['sendVoidCmd {cmd: ${HhmisCmd.unlockSeat}}']);
      h.dispose();
    });

    // 1 is SIDE_STAND_ENABLE, the bypass: HHMIS sends 0x6BC 5A (DISABLE)
    // at each unlock on a scooter whose stand cuts drive (2026-11-26).
    test('sideStandCutOff sends SIDE_STAND_TOGGLE inverted: bypass = 1, sensor on = 0', () async {
      final h = _Harness();
      h.notifier.setFeature(RidingFeature.sideStandCutOff, false);
      h.notifier.setFeature(RidingFeature.sideStandCutOff, true);
      await Future<void>.delayed(Duration.zero);
      expect(h.calls, [
        'sendIntCmd {cmd: SIDE_STAND_TOGGLE, value: 1}',
        'sendIntCmd {cmd: SIDE_STAND_TOGGLE, value: 0}',
      ]);
      expect(h.notifier.acksFeature(RidingFeature.sideStandCutOff), isTrue);
      h.dispose();
    });

    // 2026-11-27, Gen 1 on 5.0.2: once PROJECT_LOADED reached HHMIS the
    // handlebar skipped My Mode; stock resends it at every owner unlock.
    group('custom ride mode (CUSTOM_RIDE_DATA)', () {
      const replay = {
        'CUSTOM_RIDE_MODE': 1,
        'CUSTOM_RIDE_SPEED': 115,
        'CUSTOM_RIDE_POWER_TORQUE': 100,
        'CUSTOM_RIDE_THROTTLE_SENSITIVITY': 2,
        'CUSTOM_RIDE_REGEN_INTENSITY': 3,
      };
      List<String> sent(_Harness h) => h.calls.where((c) => c.contains('CUSTOM_RIDE_DATA')).toList();

      test("stock's JSON: strings, stock's order, the default the scooter reported", () {
        expect(
          AidlVehicleNotifier.customRideJson(const CustomRideMode(enabled: true, topSpeedKmh: 115, powerPercent: 100, throttle: 2, regen: 3)),
          '{"diyRideModeToggle":"true","topSpeed":"115","powerTorque":"100","throttleSensitivity":"2",'
          '"regenIntensity":"3","enableCustomRideMode":"1","defaultCustomRideMode":"0"}',
        );
        expect(AidlVehicleNotifier.customRideJson(const CustomRideMode(enabled: true, topSpeedKmh: 115)), isNull);
      });

      // Gen 3 (7.1.30) writes the rider's choice there; 5.0.2 a fixed 0.
      test('"start in my mode" goes back as the scooter reported it only where stock sends it', () {
        String json(bool? isDefault, {required bool sendsDefault}) => AidlVehicleNotifier.customRideJson(
              CustomRideMode(enabled: true, isDefault: isDefault, topSpeedKmh: 115, powerPercent: 100, throttle: 2, regen: 3),
              sendsDefault: sendsDefault,
            )!;
        expect(json(true, sendsDefault: true), contains('"defaultCustomRideMode":"1"'));
        expect(json(false, sendsDefault: true), contains('"defaultCustomRideMode":"0"'));
        expect(json(null, sendsDefault: true), contains('"defaultCustomRideMode":"0"'));
        expect(json(true, sendsDefault: false), contains('"defaultCustomRideMode":"0"'), reason: '5.0.2 keeps it in the profile and never sends it');
      });

      test('a Gen 3 rider who starts in their mode keeps that after an unlock', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness(software: 'gen3-moveos5-7.1.30');
          h.notifier.allowUnchecked();
          void stream(Duration d) {
            for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 500)) {
              h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
              async.elapse(const Duration(milliseconds: 500));
            }
          }

          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          async.flushMicrotasks();
          h.notifier.onEvent({...replay, 'DEFAULT_RIDE_MODE': 1});
          stream(const Duration(seconds: 6));
          expect(sent(h).single, contains('"defaultCustomRideMode":"1"'));
          h.dispose();
        });
      });

      test('a scooter that never reports the default still gets its mode back, a moment later', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness(software: 'gen1-moveos5-5.0.2');
          h.notifier.allowUnchecked();
          void stream(Duration d) {
            for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 500)) {
              h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
              async.elapse(const Duration(milliseconds: 500));
            }
          }

          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          async.flushMicrotasks();
          h.notifier.onEvent(replay);
          stream(const Duration(seconds: 6));
          expect(sent(h).single, contains('"defaultCustomRideMode":"0"'));
          h.dispose();
        });
      });

      test('sent once after an unlock, when the replay is in, and after PROJECT_LOADED has acted', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness(software: 'gen1-moveos5-5.0.2');
          h.notifier.allowUnchecked();
          // The scooter streams all the time; a quiet bridge is stale.
          void stream(Duration d) {
            for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 500)) {
              h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
              async.elapse(const Duration(milliseconds: 500));
            }
          }

          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onEvent(replay);
          stream(const Duration(seconds: 10));
          expect(sent(h), isEmpty, reason: 'locked');
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          async.flushMicrotasks();
          expect(h.projectLoaded, 1);
          h.notifier.onEvent({'CUSTOM_RIDE_MODE': 1, 'CUSTOM_RIDE_SPEED': 115});
          h.notifier.onEvent(replay);
          stream(const Duration(seconds: 2));
          expect(sent(h), isEmpty, reason: 'HHMIS acts on PROJECT_LOADED 3 s late');
          stream(const Duration(seconds: 3));
          expect(sent(h), hasLength(1));
          expect(sent(h).single, contains('"enableCustomRideMode":"1"'));
          h.notifier.onEvent(replay);
          stream(const Duration(seconds: 10));
          expect(sent(h), hasLength(1), reason: 'once per unlock');
          h.dispose();
        });
      });

      test('anyone but the owner gets stock\'s Save with the mode off; the owner their mode', () {
        for (final (type, owner) in [('GUEST', false), ('OWNER', true)]) {
          fakeAsync((async) {
            AnalyticsLogger.instance.resetForTest();
            AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
            final h = _Harness(software: 'gen1-moveos5-5.0.2', bridge: _Hpms(type));
            h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0, 'INT_PROFILE_VEHICLE_TYPE': 3});
            h.notifier.allowUnchecked();
            h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
            async.flushMicrotasks();
            h.notifier.onEvent({...replay, 'CUSTOM_RIDE_POWER_TORQUE': 80, 'CUSTOM_RIDE_SPEED': 100, 'DEFAULT_RIDE_MODE': 0});
            for (var i = 0; i < 12; i++) {
              h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
              async.elapse(const Duration(milliseconds: 500));
            }
            final json = jsonDecode(RegExp(r'value: (\{[^}]*\})').firstMatch(sent(h).single)!.group(1)!) as Map;
            if (owner) {
              expect(json, containsPair('enableCustomRideMode', '1'));
              expect(json, containsPair('powerTorque', '80'));
            } else {
              expect(json, {
                'diyRideModeToggle': 'false',
                'topSpeed': '100',
                'powerTorque': '100',
                'throttleSensitivity': '2',
                'regenIntensity': '3',
                'enableCustomRideMode': '0',
                'defaultCustomRideMode': '0',
              });
              expect(h.state.customRide.enabled, isFalse);
            }
            expect(AnalyticsLogger.instance.recent('custom_ride', 'profile_type').single['data'], {'owner': owner});
            h.dispose();
          });
        }
      });

      test('a replay that came before the unlock was reported is not lost: sent from what the scooter said, and logged', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness(software: 'gen1-moveos5-5.0.2');
          h.notifier.allowUnchecked();
          void stream(Duration d) {
            for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 500)) {
              h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
              async.elapse(const Duration(milliseconds: 500));
            }
          }

          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onEvent(replay);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          stream(const Duration(seconds: 5));
          expect(sent(h), isEmpty);
          stream(const Duration(seconds: 2));
          expect(sent(h).single, contains('"enableCustomRideMode":"1"'));
          expect(AnalyticsLogger.instance.recent('hhmis', 'custom_ride_no_replay').single['data'], {'seen': 0, 'live': true});
          stream(const Duration(seconds: 10));
          expect(sent(h), hasLength(1));
          h.dispose();
        });
      });

      test('nothing replayed since this start: nothing is sent from what an earlier start saved', () {
        fakeAsync((async) {
          // 2026-11-28, Gen 3 on 7.1.30: the app started on an unlocked
          // scooter, no replay came, and the saved values said "off".
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness(software: 'gen3-moveos5-7.1.30');
          h.notifier.allowUnchecked();
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onEvent({'CUSTOM_RIDE_MODE': 0, 'CUSTOM_RIDE_SPEED': 60, 'CUSTOM_RIDE_POWER_TORQUE': 40});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          for (var i = 0; i < 40; i++) {
            h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
            async.elapse(const Duration(milliseconds: 500));
          }
          expect(sent(h), isEmpty);
          expect(AnalyticsLogger.instance.recent('hhmis', 'custom_ride_no_replay').single['data'], {'seen': 0, 'live': false});
          h.dispose();
        });
      });

      test('a build without the command sends nothing', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          final h = _Harness();
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_ESCL_STATUS': 3, 'INT_VEHICLE_SPEED': 0});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent(replay);
          async.elapse(const Duration(seconds: 10));
          expect(sent(h), isEmpty);
          h.dispose();
        });
      });
    });

    group('analytics fidelity', () {
      test('each unknown key logs once per distinct value, capped at 10', () {
        onFakeClock((async, h) {
          for (var i = 0; i < 100; i++) {
            h.notifier.onEvent({'INT_SOMETHING_OLD': 60, 'INT_SOMETHING_NEW': i});
            async.elapse(AidlVehicleNotifier.unknownKeysRollup);
          }
          final seen = events('hhmis', 'unknown_key_seen').map((e) => data(e)['key']).toList();
          // Steady key: one event (same value each time).
          expect(seen.where((k) => k == 'INT_SOMETHING_OLD').length, 1);
          // Fluctuating key: 10 distinct values logged, then capped.
          expect(seen.where((k) => k == 'INT_SOMETHING_NEW').length, 10);
        });
      });

      test('batch and unknown_keys key lists are not cut at 20', () {
        onFakeClock((async, h) {
          final batch = {'_connected': true, for (var i = 0; i < 30; i++) 'INT_UNMAPPED_$i': i};
          h.notifier.onEvent(batch);
          expect((data(events('hhmis', 'batch').single)['keys']! as List).length, 31);
          async.elapse(AidlVehicleNotifier.unknownKeysRollup);
          expect((data(events('hhmis', 'unknown_keys').single)['keys']! as List).length, 30);
        });
      });

      test('the bind batch is logged on every reconnect', () {
        final h = _Harness();
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0});
        h.notifier.onEvent({'INT_VEHICLE_SPEED': 0});
        h.notifier.onEvent({'_connected': false});
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
        final binds = events('hhmis', 'batch').where((e) => data(e)['nth'] == 1).toList();
        expect(binds, hasLength(2));
        expect(data(binds.last)['keys'], containsAll(['_connected', 'INT_VEHICLE_STATE']));
        h.dispose();
      });
    });

    test('_hwInfo_<id> from TX 2 populates firmware version and VIN fields', () {
      final h = _Harness();
      h.notifier.onEvent({'_hwInfo_0': 'BCM-1.2.3'});
      h.notifier.onEvent({'_hwInfo_1': 'BMS-4.5.6'});
      h.notifier.onEvent({'_hwInfo_2': 'BLE-2.0.1'});
      h.notifier.onEvent({'_hwInfo_3': 'HU-3.4.5'});
      h.notifier.onEvent({'_hwInfo_4': 'HBC-9.1'});
      h.notifier.onEvent({'_hwInfo_5': 'MCU-7.8.9'});
      h.notifier.onEvent({'_hwInfo_6': 'MA3LRDE43P000001'});
      expect(h.state.bcmVersion, 'BCM-1.2.3');
      expect(h.state.bmsVersion, 'BMS-4.5.6');
      expect(h.state.bleVersion, 'BLE-2.0.1');
      expect(h.state.huVersion, 'HU-3.4.5');
      expect(h.state.hbcVersion, 'HBC-9.1');
      expect(h.state.mcuVersion, 'MCU-7.8.9');
      expect(h.state.vin, 'MA3LRDE43P000001');
      // Unknown ids (bootloaders 0x14-0x16) are accepted without crashing.
      h.notifier.onEvent({'_hwInfo_20': 'BOOT-1.0'});
      expect(h.state.vin, 'MA3LRDE43P000001', reason: 'unknown id does not clobber VIN');
      // Empty value is ignored (otherwise a reset packet would wipe the field).
      h.notifier.onEvent({'_hwInfo_6': ''});
      expect(h.state.vin, 'MA3LRDE43P000001');
      h.dispose();
    });

    test('several hardware ids in one bridge batch all land', () {
      final h = _Harness();
      h.notifier.onEvent({'_hwInfo_5': 'MCU-7.8.9', '_hwInfo_6': 'MA3LRDE43P000001', '_hwInfo_0': 'BCM-1.2.3'});
      expect(h.state.mcuVersion, 'MCU-7.8.9');
      expect(h.state.vin, 'MA3LRDE43P000001');
      expect(h.state.bcmVersion, 'BCM-1.2.3');
      h.dispose();
    });

    group('CAN 0x144 lock state', () {
      void sensor(_Harness h, int? bcm) => h.notifier.applySensorUpdate(
            ambientBrightness: null, serviceIndicator: null, regenPowerLimitW: null, dischargePowerLimitW: null,
            rangeEcoCan: null, regenAvailability: null, towTheftState: null, busVoltage: null, packVoltage: null,
            packCurrent: null, trunkClosed: null, vehicleLockStateBcm: bcm,
          );

      void onClock(void Function(FakeAsync async, _Harness h) body) => fakeAsync((async) {
            AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
            final h = _Harness();
            body(async, h);
            h.dispose();
          });

      test('a fresh HHMIS PARK wins over a trailing BCM Locked after a passcode unlock', () {
        onClock((async, h) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          expect(h.state.locked, isFalse);
          async.elapse(const Duration(milliseconds: 400));
          sensor(h, 3);
          expect(h.state.locked, isFalse, reason: 'the BCM trails PARK by 0.1-0.8 s; no flicker back to the lock screen');
        });
      });

      test('BCM Locked asserts locked once HHMIS vehicle state has gone stale', () {
        onClock((async, h) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          async.elapse(AidlVehicleNotifier.stalenessThreshold + const Duration(seconds: 1));
          sensor(h, 3);
          expect(h.state.locked, isTrue);
        });
      });

      test('a CAN-asserted lock is logged with its source (G-11)', () {
        onClock((async, h) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          async.elapse(AidlVehicleNotifier.stalenessThreshold + const Duration(seconds: 1));
          AnalyticsLogger.instance.resetForTest();
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          sensor(h, 3);
          sensor(h, 3);
          final logged = AnalyticsLogger.instance.recent('can', 'lock_asserted');
          expect(logged, hasLength(1), reason: 'once per assertion, not once per 2 Hz publish');
          final data = logged.single['data'] as Map;
          expect(data['bcm'], 3);
          expect(data['hhmis_state_age_ms'], 13000);
        });
      });

      test('a BCM Locked that HHMIS overrules logs nothing', () {
        onClock((async, h) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          AnalyticsLogger.instance.resetForTest();
          // The reset drops the fake clock; on the real one the PARK looks as old as the run.
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          sensor(h, 3);
          expect(AnalyticsLogger.instance.recent('can', 'lock_asserted'), isEmpty);
        });
      });

      test('BCM Unlocked never unlocks, even with HHMIS stale', () {
        onClock((async, h) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.locked, isTrue);
          async.elapse(const Duration(minutes: 1));
          sensor(h, 1);
          expect(h.state.locked, isTrue, reason: 'only HHMIS (PARK, _unlocked) may lift the lock screen');
        });
      });

      test('a sticky BCM Lock_Fail or Unlock_Fail raises no alert', () {
        onClock((async, h) {
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
          sensor(h, 4);
          sensor(h, 2);
          expect(h.state.lockFailedWarning, isFalse, reason: '0x144 read 4 for minutes on an unlocked scooter');
          expect(h.state.unlockFailedWarning, isFalse);
        });
      });

      test('the reattach echo LOCK does not refresh HHMIS state freshness', () {
        onClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3});
          async.elapse(AidlVehicleNotifier.stalenessThreshold + const Duration(seconds: 1));
          expect(h.calls.where((c) => c.startsWith('reattachCallback')), hasLength(1));
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0, '_volume': 5});
          expect(h.state.locked, isFalse, reason: 'the echo LOCK is dropped');
          sensor(h, 3);
          expect(h.state.locked, isTrue, reason: 'the echo is not a fresh vehicle state, so a stale-HHMIS BCM Locked still applies');
        });
      });
    });

    group('ESCL failure reply (stock CTA_IGNORE)', () {
      List<String> ignores(_Harness h) =>
          h.calls.where((c) => c == 'sendIntCmd {cmd: INT_ESCL_LOCK_CMD, value: ${HhmisCmd.esclIgnoreValue}}').toList();

      test('a transition into lock-fail sends CTA_IGNORE once, at once', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.flushMicrotasks();
          expect(ignores(h), hasLength(1));
          expect(data(events('safety', 'escl_ignore_sent').single)['trigger'], 'escl');
        });
      });

      test('an unlock-fail transition sends CTA_IGNORE too', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 3});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 2});
          async.flushMicrotasks();
          expect(ignores(h), hasLength(1));
        });
      });

      test('the inherited first value sends nothing', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.flushMicrotasks();
          expect(ignores(h), isEmpty);
        });
      });

      // Seen on a scooter: no ESCL until the rider's first lock, then 4 while
      // unlocked; without CTA_IGNORE the VCU took 9.5 s to lock.
      test('a first value of lock-fail while unlocked is live: CTA_IGNORE', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, '_unlocked': true});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.flushMicrotasks();
          expect(ignores(h), hasLength(1));
        });
      });

      test('LOCK, PASSCODE or MOTOR_ON clears the warning and a pending debounce', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(h.state.lockFailedWarning, isTrue);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          expect(h.state.lockFailedWarning, isFalse);
          h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(h.state.lockFailedWarning, isFalse, reason: 'the VCU locked before the 3 s check');
        });
      });

      test('locked on the charger (HHMIS reports 6, not 0): no banner from a later lock-fail', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 6, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 0});
          h.notifier.onEvent({'INT_VEHICLE_STATE': 6});
          expect(h.state.locked, isTrue);
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(h.state.lockFailedWarning, isFalse);
        });
      });

      test('own lock still failed after 3 s: CTA_IGNORE again and the negative chime', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.lockScooter();
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(ignores(h), hasLength(2));
          expect(h.calls, contains('sendIntCmd {cmd: ${HhmisCmd.playChime}, value: ${HhmisCmd.chimeNegative}}'));
          expect(events('safety', 'escl_ignore_sent').map((e) => data(e)['trigger']), ['escl', 'lock_recheck']);
        });
      });

      test('own lock that succeeds within 3 s plays no chime', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.lockScooter();
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(h.calls.where((c) => c.contains('cmd: ${HhmisCmd.playChime}')), isEmpty);
        });
      });
    });

    group('ESCL 3-second debounce (mimics stock HHMIC checkESCL*FailedStatus)', () {
      test('a lock-fail TRANSITION from Unlocked that persists past 3 s raises the warning', () {
        onFakeClock((async, h) {
          // Establish a prior value; only transitions from a real prior
          // value into 4 arm the debounce. (From Locked the scooter is locked,
          // and a locked scooter gets no lock-fail banner.)
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          expect(h.state.lockFailedWarning, isFalse, reason: 'not yet — stock waits 3 s first');
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(h.state.lockFailedWarning, isTrue);
          final logged = events('safety', 'escl_fail_debounced');
          expect(logged, hasLength(1));
          expect(data(logged.single)['kind'], 'lock');
        });
      });

      test('a lock-fail that resolves to Locked within 3 s raises no warning', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(const Duration(seconds: 2));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          async.elapse(const Duration(seconds: 2));
          expect(h.state.lockFailedWarning, isFalse);
          expect(events('safety', 'escl_fail_debounced'), isEmpty);
        });
      });

      test('a lock-fail that returns to Unlocked within 3 s raises no warning', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 3});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(const Duration(seconds: 1));
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 1});
          async.elapse(const Duration(seconds: 5));
          expect(h.state.lockFailedWarning, isFalse);
        });
      });

      test('an unlock-fail TRANSITION from Locked that persists past 3 s raises the warning', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 3});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 2});
          expect(h.state.unlockFailedWarning, isFalse);
          async.elapse(AidlVehicleNotifier.esclFailDebounce);
          expect(h.state.unlockFailedWarning, isTrue);
          expect(data(events('safety', 'escl_fail_debounced').single)['kind'], 'unlock');
        });
      });

      test('a Locked while a lock-fail timer is pending cancels the debounce', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 3});
          async.elapse(const Duration(seconds: 5));
          expect(h.state.lockFailedWarning, isFalse);
          expect(events('safety', 'escl_fail_debounced'), isEmpty);
        });
      });

      test('repeated 4 reports after a transition do not restart the debounce clock', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_ESCL_STATUS': 1});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          for (var i = 0; i < 10; i++) {
            async.elapse(const Duration(milliseconds: 250));
            h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          }
          // 10 × 250 ms = 2.5 s so far. Push one more half second to cross 3 s.
          async.elapse(const Duration(milliseconds: 600));
          expect(h.state.lockFailedWarning, isTrue,
              reason: 'the debounce started on the first ESCL=4 and fires once, 3 s later');
          expect(events('safety', 'escl_fail_debounced'), hasLength(1));
        });
      });

      // Observed in a ride log: scooter was charging, rider
      // was in PASSCODE mode, and HHMIS replayed ESCL=4 as the first-ever
      // value in this session (inherited from a prior lock where handlebars
      // weren't fully in position). The debounce fired at +3 s and showed
      // "Handlebars not locked" on screen — confusing noise, not an active
      // lock failure. Fix: ignore the initial observation.
      test('the INITIAL ESCL=4 (previous=null) does NOT raise the warning', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 4});
          async.elapse(AidlVehicleNotifier.esclFailDebounce + const Duration(seconds: 2));
          expect(h.state.lockFailedWarning, isFalse,
              reason: 'inherited state, not a genuine lock-fail transition');
          expect(events('safety', 'escl_fail_debounced'), isEmpty);
        });
      });

      test('the INITIAL ESCL=2 (previous=null) does NOT raise the unlock warning', () {
        onFakeClock((async, h) {
          h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 2});
          h.notifier.onEvent({'INT_VEHICLE_ESCL_STATUS': 2});
          async.elapse(AidlVehicleNotifier.esclFailDebounce + const Duration(seconds: 2));
          expect(h.state.unlockFailedWarning, isFalse);
          expect(events('safety', 'escl_fail_debounced'), isEmpty);
        });
      });
    });
  });
}
