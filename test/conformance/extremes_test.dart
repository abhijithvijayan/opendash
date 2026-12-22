import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/temp_readout.dart';
import 'package:opendash/state/trip_readout.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import '../theme_pack/fixture_packs.dart';
import '../themes/host_test_themes.dart';
import 'support.dart';

/// Data at its edges, for every theme, with nothing asked of the theme's
/// author: a theme that throws, overflows or hands over to Classic on any of
/// these does not ship. The scenes in `dashboard_layout_test.dart` are
/// the rides riders have; these are the ones nobody drew a mock-up for.
typedef Extreme = void Function(Dash d);

final long = List.filled(12, 'Thiruvananthapuram').join(' ');

void riding(Dash d) {
  d.vehicle.setVehicleState(VehicleState.ready);
  d.vehicle.setSideStand(false);
}

/// The theme's panel on its last page, as a rider may leave it.
void offBattery(Dash d) {
  final panel = d.container.read(activeSkinProvider).tour?.panel;
  if (panel == null) return;
  if (panel.id == ClassicParts.widgetPagesId) {
    d.container.read(widgetPageProvider.notifier).set(panel.names.length - 1);
  } else {
    d.container.read(clusterPageRequestProvider.notifier).show(panel.id, panel.names.length - 1);
  }
}

void edit(Dash d, VehicleData Function(VehicleData) f) => d.vehicle.state = f(d.vehicle.state);

final dashboard = <String, Extreme>{
  'three-digit speed at full power': (d) {
    riding(d);
    d.vehicle.setSpeed(199);
    d.vehicle.setPower(99.9);
  },
  'full regen': (d) {
    riding(d);
    d.vehicle.setSpeed(40);
    d.vehicle.setRegenActive(true);
    d.vehicle.setPower(-30);
  },
  'an empty battery and no range': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setBattery(0);
    edit(d, (v) => v.copyWith(range: 0));
  },
  'a full battery, the longest range and odometer': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setBattery(100);
    edit(d, (v) => v.copyWith(range: 999));
    d.vehicle.setOdometer(999999);
    d.vehicle.setTrip(99999.9);
  },
  'battery tenths at their widest, riding, the longest range': (d) {
    riding(d);
    d.vehicle.setSpeed(199);
    d.container.read(chargingPercentDecimalProvider.notifier).set(true);
    edit(d, (v) => v.copyWith(batterySoc: 99, rawBatterySoc: 99.9, range: 999));
  },
  'the panel off its battery page, a full battery, the longest range, this ride and odometer, in miles': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.container.read(useMilesProvider.notifier).set(true);
    d.vehicle.setBattery(100);
    edit(d, (v) => v.copyWith(range: 1608, odometer: 999999, tripMeter: 99999.9, rideDistanceKm: 16093.4));
    d.container.read(tripShowsRideProvider.notifier).toggle();
    offBattery(d);
  },
  'the panel off its battery page, nothing known yet': (d) {
    edit(d, (v) => v.copyWith(socSeen: false, rangeSeen: false, odometer: 0, tripMeter: 0));
    offBattery(d);
  },
  'nothing known yet': (d) {
    edit(d, (v) => v.copyWith(socSeen: false, rangeSeen: false, odometer: 0, tripMeter: 0));
  },
  'this ride unknown, on the move': (d) {
    riding(d);
    d.vehicle.setSpeed(40);
    edit(d, (v) => v.copyWith(rideDistanceSeen: false));
    d.container.read(tripShowsRideProvider.notifier).toggle();
  },
  'this ride and the trip at their longest, in miles, all four temperatures': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.container.read(useMilesProvider.notifier).set(true);
    d.vehicle.setTrip(99999.9);
    edit(d, (v) => v.copyWith(rideDistanceKm: 999.999));
    d.container.read(tempsAllProvider.notifier).toggle();
    d.container.read(tripShowsRideProvider.notifier).toggle();
  },
  // Smart park (MoveOS 5): its word in the state word's place and its own
  // label in the mode slot, then backing up as reverse.
  'smart park creeping forward': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.debugSetMotion(parkAssist: true);
    d.vehicle.setSpeed(3);
  },
  'smart park backing up': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.debugSetMotion(parkAssist: true, reverse: true);
    d.vehicle.setSpeed(3);
  },
  'stale data on the move': (d) {
    riding(d);
    d.vehicle.setSpeed(60);
    edit(d, (v) => v.copyWith(hhmisStale: true));
  },
  'every name as long as it gets': (d) {
    riding(d);
    d.vehicle.setSpeed(30);
    d.vehicle.setBtConnected(true, name: long);
    d.vehicle.setMediaPlaying(true);
    edit(d, (v) => v.copyWith(songTitle: long, songArtist: long));
    d.vehicle.setNavDirection(long, distance: '1288.5 km');
  },
  'every alert and tell-tale at once': (d) {
    riding(d);
    d.vehicle.setSpeed(25);
    d.vehicle.setBattery(3);
    d.vehicle.setFault(true);
    d.vehicle.setFaultCode('P0A1F');
    d.vehicle.setDerating(true);
    d.vehicle.setBrakeWorn(true);
    d.vehicle.setThermalWarning(true);
    d.vehicle.setLimpMode(true);
    d.vehicle.setServiceIndicator(true);
    d.vehicle.setHighBeam(true);
    d.vehicle.setTurnLeft(true);
    d.vehicle.setTurnRight(true);
    d.vehicle.setCruise(CruiseMode.active);
    d.vehicle.setTrunkOpen(true);
  },
  'every temperature unknown, all four shown': (d) {
    riding(d);
    edit(d, (v) => v.copyWith(motorTempSeen: false, batteryTempSeen: false, pduTempSeen: false, mcuTempSeen: false));
    d.container.read(tempsAllProvider.notifier).toggle();
  },
  'temperatures at their edges in °F, all four shown': (d) {
    riding(d);
    d.container.read(useFahrenheitProvider.notifier).set(true);
    edit(d, (v) => v.copyWith(motorTemp: 199, mcuTemp: -40, mcuTempSeen: true, pduTemp: 0, pduTempSeen: true, batteryTemp: 120));
    d.container.read(tempsAllProvider.notifier).toggle();
  },
  'one part far past its limit, in °F': (d) {
    riding(d);
    d.container.read(useFahrenheitProvider.notifier).set(true);
    edit(d, (v) => v.copyWith(motorTemp: 0, batteryTemp: 120, mcuTemp: -40, mcuTempSeen: true));
  },
  'a call from a long name': (d) {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setBtConnected(true, name: long);
    edit(d, (v) => v.copyWith(callerName: long));
    d.vehicle.setCallActive(true);
  },
};

final lock = <String, Extreme>{
  'locked, battery tenths at their widest, the longest range': (d) {
    d.container.read(chargingPercentDecimalProvider.notifier).set(true);
    edit(d, (v) => v.copyWith(batterySoc: 99, rawBatterySoc: 99.9, range: 999));
  },
  'locked, empty and stale': (d) {
    d.vehicle.setBattery(0);
    edit(d, (v) => v.copyWith(range: 0, hhmisStale: true));
  },
  'locked, nothing known yet': (d) => edit(d, (v) => v.copyWith(socSeen: false, rangeSeen: false)),
  'locked, full and charging': (d) {
    d.vehicle.setBattery(100);
    edit(d, (v) => v.copyWith(range: 999));
    d.vehicle.setCharging(true);
  },
};

final charging = <String, Extreme>{
  'charging, battery tenths at their widest': (d) {
    d.container.read(chargingPercentDecimalProvider.notifier).set(true);
    edit(d, (v) => v.copyWith(batterySoc: 98, rawBatterySoc: 98.8, range: 999));
  },
  'charging from empty': (d) {
    d.vehicle.setBattery(0);
    edit(d, (v) => v.copyWith(range: 0));
  },
  'charging, full and the longest range': (d) {
    d.vehicle.setBattery(100);
    edit(d, (v) => v.copyWith(range: 999));
    d.vehicle.setChargerState(ChargingState.complete);
  },
  'charging, stale': (d) => edit(d, (v) => v.copyWith(hhmisStale: true)),
};

void main() {
  setUpAll(loadDashFonts);

  for (final theme in <DashSkin>[...themeRegistry, ...hostTestThemes, ...packFixtureThemes]) {
    final palettes = [theme.defaultNight, ?theme.defaultDay];
    for (final palette in palettes) {
      for (final profile in profiles) {
        for (final (where, extremes) in [('dash', dashboard), ('lock', lock), ('charging', charging)]) {
          for (final MapEntry(key: name, value: extreme) in extremes.entries) {
            testWidgets('${theme.id}: $name at ${profile.name} on ${palette.id}', (tester) async {
              final d = await Dash.boot(tester, profile, theme: theme);
              d.container.read(themeProvider.notifier).setTheme(palette.palette);
              if (where == 'lock') d.vehicle.setLocked(true);
              if (where == 'charging') d.vehicle.setCharging(true);
              await d.settle();
              extreme(d);
              await d.settle();
              await tester.pump(const Duration(seconds: 2));
              await d.settle();

              expect(tester.takeException(), isNull);
              expect(d.container.read(themeFailureProvider), isNull, reason: 'handed over to Classic');
              expect(d.container.read(activeSkinProvider).id, theme.id);
              expect(d.container.read(crashRecoveryProvider).consecutiveCrashes, 0);
            });
          }
        }
      }
    }
  }

  testWidgets('a theme that overflows on long text is caught', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: const _Overflows());
    d.vehicle.setMediaPlaying(true);
    edit(d, (v) => v.copyWith(songTitle: long));
    await d.settle();
    expect(tester.takeException(), isA<FlutterError>());
  });
}

/// A theme that lays the song out in a fixed row: what the long names catch.
class _Overflows extends DashSkin {
  const _Overflows();
  @override
  String get id => 'test-overflows';
  @override
  String get name => 'Overflows';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  Widget buildCluster(ClusterKit kit) => kit.media(
        (_, m) => Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 200, child: Row(children: [Text(m.title, softWrap: false)])),
        ),
      );
}
