import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/temp_readout.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';
import '../theme_pack/fixture_packs.dart';
import 'host_test_themes.dart';

/// Core's safety layers are drawn above every theme. With each theme: the
/// layer is shown, and the speed under it stays readable (its centre clear,
/// no more than a quarter of it covered).
final speedKey = {
  'classic': 'speed-numeral',
  'apex': 'apex-hero',
  'aura': 'aura-hero',
  'panda': 'panda-hero',
  'cockpit': 'cockpit-speed',
  'test-bottom-strip': 'speed-numeral',
  'test-top-right-pull': 'speed-numeral',
  'test-right-edge': 'speed-numeral',
  'pulse': 'motion-hero',
  'ember': 'motion-hero',
  'blades': 'motion-hero',
  'ribbon': 'motion-hero',
  'terrain': 'motion-hero',
  for (final t in packFixtureThemes) t.id: packSpeedKey(t),
};

void main() {
  setUpAll(loadDashFonts);

  final layers = <String, (Future<void> Function(Dash), Rect? Function(Dash, WidgetTester))>{
    'an alert banner': (
      (d) async {
        d.vehicle.setFault(true);
        d.vehicle.setFaultCode('P0A1F');
      },
      (d, _) => d.rect('alert-banner'),
    ),
    'the heat banner, all four temperatures shown': (
      (d) async {
        d.vehicle.setMcuTemp(106);
        d.container.read(tempsAllProvider.notifier).toggle();
      },
      (d, _) => d.rect('alert-banner'),
    ),
    'a ringing call': ((d) async => d.vehicle.simulateIncomingCall(), (d, _) => d.rect('incoming-call')),
    'a call in progress': ((d) async => d.vehicle.setCallActive(true), (d, _) => d.rect('active-call')),
    'a toast': (
      (d) async => d.vehicle.setBtConnected(true),
      (d, _) => d.rect('toast'),
    ),
  };

  test('every theme names its speed readout here', () {
    for (final t in themeRegistry) {
      expect(speedKey, contains(t.id));
    }
  });

  for (final theme in [...themeRegistry, ...hostTestThemes, ...packFixtureThemes]) {
    for (final profile in profiles) {
      for (final MapEntry(key: name, value: (raise, find_)) in layers.entries) {
        testWidgets('${theme.id}: $name is shown over a ride, and the speed stays readable, at ${profile.name}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          d.vehicle
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(88);
          await d.settle();
          await raise(d);
          await d.settle();
          await tester.pump(const Duration(milliseconds: 300));

          final layer = find_(d, tester);
          expect(layer, isNotNull, reason: '$name not shown');
          final speed = d.rect(speedKey[theme.id]!);
          expect(speed, isNotNull, reason: 'no speed on screen');
          expect(layer!.contains(speed!.center), isFalse, reason: '$name over the speed: $layer, $speed');
          final cover = layer.intersect(speed);
          final covered = cover.width <= 0 || cover.height <= 0 ? 0.0 : cover.width * cover.height / (speed.width * speed.height);
          expect(covered, lessThanOrEqualTo(0.25), reason: '$name covers ${(covered * 100).round()} % of the speed');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 10));
        });
      }
    }
  }
}
