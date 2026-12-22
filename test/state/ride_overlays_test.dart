import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/diagnostics_methods.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/ride_overlays.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

const video = 'org.schabi.newpipe', other = 'org.example.float';

/// Android's draw-over-apps switch as the head unit keeps it.
class FakeAppOps {
  final allowed = <String>{};
  final ignored = <String>{};
  final sent = <String>[];
  int reads = 0;
  bool down = false;

  Future<List<String>?> read() async {
    reads++;
    return down ? null : allowed.toList();
  }

  Future<bool> set(String pkg, {required bool shown}) async {
    if (down) return false;
    sent.add('${shown ? 'show' : 'hide'} $pkg');
    (shown ? ignored : allowed).remove(pkg);
    (shown ? allowed : ignored).add(pkg);
    return true;
  }
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late FakeAppOps ops;
  late MockPlatformService platform;
  final maps = appCatalog.firstWhere((a) => a.id == 'maps');

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    ops = FakeAppOps();
    RideOverlays.watching = true;
    RideOverlays.reader = ops.read;
    RideOverlays.setter = ops.set;
    platform = MockPlatformService()
      ..addLaunchable(const InstalledApp(package: video, label: 'Video'))
      ..addLaunchable(const InstalledApp(package: other, label: 'Float'))
      ..addLaunchable(InstalledApp(package: maps.package, label: 'Maps'))
      ..addLaunchable(const InstalledApp(package: 'com.android.settings', label: 'Settings', system: true));
  });
  tearDown(() {
    RideOverlays.watching = false;
    RideOverlays.reader = RideOverlays.recoveryReader;
    RideOverlays.setter = RideOverlays.recoverySetter;
    PrefsService.resetForTest();
  });

  Future<ProviderContainer> start({VehicleState vs = VehicleState.parked, int speed = 0}) async {
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
    c.read(vehicleProvider.notifier)
      ..setConnected(true)
      ..setVehicleState(vs)
      ..setSpeed(speed);
    c.listen(ridingLockoutProvider, (_, _) {});
    await c.read(outsideAppsProvider.notifier).refresh();
    c.listen(rideOverlaysProvider, (_, _) {});
    await settle();
    return c;
  }

  Future<void> move(ProviderContainer c, int speed, VehicleState vs) async {
    c.read(vehicleProvider.notifier)
      ..setVehicleState(vs)
      ..setSpeed(speed);
    await settle();
  }

  List<Object?> logged(String evt) => [for (final e in AnalyticsLogger.instance.recent('apps', evt)) e['data']];

  test('an app that is not for riding loses its floating window on moving off and has it back in Park', () async {
    ops.allowed.addAll({video, maps.package, 'in.abhijithvijayan.opendash', 'com.android.settings', 'com.olaelectric.hmiclient'});
    final c = await start();
    expect(ops.sent, isEmpty, reason: 'nothing is changed while parked');
    await move(c, 20, VehicleState.riding);
    expect(ops.sent, ['hide $video'], reason: 'never OpenDash, the stock software, Android or an app for the ride');
    expect(c.read(rideOverlaysProvider), {video});
    expect(logged('overlays_hidden').single, {'count': 1, 'failed': 0});
    expect(logged('overlays_hidden').toString(), isNot(contains('newpipe')));

    await move(c, 0, VehicleState.ready);
    expect(ops.sent, ['hide $video'], reason: 'a stop at a light is still the ride');
    await move(c, 0, VehicleState.parked);
    expect(ops.sent, ['hide $video', 'show $video']);
    expect(c.read(rideOverlaysProvider), isEmpty);
    expect(logged('overlays_restored').single, {'count': 1, 'failed': 0});

    await move(c, 20, VehicleState.riding);
    expect(ops.sent.last, 'hide $video', reason: 'and again on the next ride, with no new read');
    expect(ops.reads, 1);
  });

  test('nobody allowed, nothing sent', () async {
    final c = await start();
    await move(c, 20, VehicleState.riding);
    await move(c, 0, VehicleState.parked);
    expect(ops.sent, isEmpty);
    expect(logged('overlays_hidden'), isEmpty);
  });

  test('the switch is read again when the rider comes back from an app: one granted there is hidden on the next ride', () async {
    final c = await start();
    c.read(outsideAppProvider.notifier).set(appCatalog.firstWhere((a) => a.package == video));
    ops.allowed.add(video);
    c.read(outsideAppProvider.notifier).set(null);
    await settle();
    expect(ops.reads, 2);
    await move(c, 20, VehicleState.riding);
    expect(ops.sent, ['hide $video']);
  });

  test('returned from an app on moving off, its window goes with it', () async {
    final c = await start();
    c.read(outsideAppProvider.notifier).set(appCatalog.firstWhere((a) => a.package == video));
    ops.allowed.add(video);
    await move(c, 20, VehicleState.riding);
    expect(ops.sent, isEmpty);
    c.read(outsideAppProvider.notifier).set(null);
    await settle();
    expect(ops.sent, ['hide $video']);
  });

  test('an app the catalogue does not list is treated as Apps treats it: not for riding', () async {
    ops.allowed.add(other);
    final c = await start();
    await move(c, 20, VehicleState.riding);
    expect(ops.sent, ['hide $other']);
  });

  test('hidden when OpenDash died mid-ride: given back at the next start in Park', () async {
    await PrefsService.setString(PrefsKeys.rideOverlaysHidden, video);
    ops.ignored.add(video);
    await start();
    expect(ops.sent, ['show $video']);
    expect(PrefsService.getString(PrefsKeys.rideOverlaysHidden, ''), '');
  });

  test('a restore that did not go through is tried again at the next Park', () async {
    ops.allowed.add(video);
    final c = await start();
    await move(c, 20, VehicleState.riding);
    ops.down = true;
    await move(c, 0, VehicleState.parked);
    expect(c.read(rideOverlaysProvider), {video});
    expect(logged('overlays_restored').last, {'count': 0, 'failed': 1});
    ops.down = false;
    await move(c, 0, VehicleState.ready);
    await move(c, 0, VehicleState.parked);
    expect(ops.sent, ['hide $video', 'show $video']);
    expect(c.read(rideOverlaysProvider), isEmpty);
  });

  test('a scooter whose diagnostics service runs no commands is never asked', () async {
    ops.allowed.add(video);
    final c = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      scooterCapabilitiesProvider.overrideWithValue(const ScooterCapabilities(diagnosticsAbsent: {DiagMethod.execute})),
    ]);
    addTearDown(c.dispose);
    c.read(vehicleProvider.notifier).setConnected(true);
    await c.read(outsideAppsProvider.notifier).refresh();
    c.listen(rideOverlaysProvider, (_, _) {});
    await settle();
    await move(c, 20, VehicleState.riding);
    expect(ops.reads, 0);
    expect(ops.sent, isEmpty);
  });
}
