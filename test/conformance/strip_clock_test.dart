import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'support.dart';

/// The strip's clock and what shares the strip with it: never on top of a
/// lamp, a warning or a tell-tale, in the middle while there is room, and
/// never drawn under the text floor. Apex's tell-tales moved beside the
/// lamps on 2026-12-01; with all of them lit they ran across the clock.
const _strip = [
  'status-position-light',
  'tt-cruise',
  'tt-hillHold',
  'tt-apb',
  'tt-regen',
  'tt-brakeWorn',
  'tt-takeMeHome',
  'tt-autoTurnOff',
  'tt-speedLimit',
  'tt-standBypass',
  'status-temp',
  'status-service',
  'status-apps',
  'status-settings',
  'status-wifi',
  'status-hotspot',
  'status-bt',
  'status-bell',
];

void main() {
  setUpAll(loadDashFonts);

  final scenes = <String, void Function(Dash)>{
    'nothing lit, parked': (d) {},
    // The widest the right group gets: its icon shows only while it is on.
    'nothing lit, the hotspot on, parked': (d) => d.vehicle.setHotspot(true),
    'a ride with four tell-tales': (d) => d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(40)
      ..setLowBeam(true)
      ..setPositionLight(true)
      ..setCruise(CruiseMode.standby)
      ..setRegenNotification(true)
      ..setTakeMeHome(true),
    'every tell-tale and lamp lit': (d) => d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setCruise(CruiseMode.standby)
      ..setHillHold(true)
      ..setApb(true)
      ..setRegenNotification(true)
      ..setBrakeWorn(true)
      ..setTakeMeHome(true)
      ..setAutoTurnOff(true)
      ..setLowBeam(true)
      ..setHighBeam(true)
      ..setPositionLight(true),
  };

  for (final theme in themeRegistry) {
    for (final profile in profiles) {
      for (final MapEntry(key: name, value: scene) in scenes.entries) {
        testWidgets('${theme.id}: $name at ${profile.name}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          scene(d);
          await d.settle();
          await tester.pump(const Duration(seconds: 2));
          final clock = d.rect('status-clock');
          if (name.startsWith('nothing')) {
            expect(clock, isNotNull, reason: 'the time is shown');
            if (theme.host.statusClockOnRight) {
              expect(clock!.left, greaterThanOrEqualTo(d.rect('status-bt')!.right - 0.5), reason: 'after Bluetooth');
            } else {
              expect(clock!.center.dx, closeTo(640, 1), reason: 'in the middle while there is room');
            }
          }
          if (clock == null) return;
          for (final id in _strip) {
            final r = d.rect(id);
            if (r == null) continue;
            expect(r.overlaps(clock.deflate(0.5)), isFalse, reason: '$id under the clock');
          }
          final text = find.descendant(of: find.byKey(const ValueKey('status-clock')), matching: find.byType(Text));
          final box = tester.renderObject<RenderBox>(text);
          final drawn = (box.localToGlobal(Offset(0, box.size.height)) - box.localToGlobal(Offset.zero)).dy;
          final scale = drawn / box.size.height;
          expect(DashText.clock.fontSize! * scale * 1280 / (profile.pixels.width / (profile.dpi / 160)),
              greaterThanOrEqualTo(DashType.floor - 0.01),
              reason: 'the clock is never drawn under the text floor');
        });
      }
    }
  }
}
