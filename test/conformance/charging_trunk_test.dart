import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'dashboard_layout_test.dart' show regionsFor;
import 'support.dart';

/// The charger cable lives in the trunk, and stock keeps its trunk button
/// on the charging screen: every theme's charging screen has one, on the
/// glass, at the touch floor, clear of the other controls, and it opens the
/// trunk. 2026-12-06: Cockpit's own charging face had none.
class _TrunkSpy extends VehicleNotifier {
  int toggles = 0;

  @override
  void toggleTrunk() {
    toggles++;
    super.toggleTrunk();
  }
}

/// A theme whose charging face places no trunk key: core's own button
/// stands in.
class _NoTrunkFace extends DashSkin {
  const _NoTrunkFace();
  DashSkin get _base => themeById('apex');

  @override
  String get id => 'test-no-trunk-face';
  @override
  String get name => 'No trunk on the charger';
  @override
  List<PaletteSpec> get palettes => _base.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => _base.protectedRegions;
  @override
  Widget buildCluster(ClusterKit kit) => _base.buildCluster(kit);
  @override
  Widget? buildChargingFace(ClusterKit kit) =>
      kit.charging((context, c) => Center(child: Text('${c.soc ?? '—'}', key: const ValueKey('no-trunk-face'))));
}

Future<(Dash, _TrunkSpy)> _charging(WidgetTester tester, DisplayProfile profile, DashSkin theme, PaletteSpec? palette) async {
  final spy = _TrunkSpy();
  final d = await Dash.boot(tester, profile, theme: theme, overrides: [vehicleProvider.overrideWith(() => spy)]);
  if (palette != null) {
    d.container.read(themeProvider.notifier).setTheme(palette.palette);
    await d.settle();
  }
  d.vehicle
    ..setBattery(42)
    ..setCharging(true);
  d.vehicle.state = d.vehicle.state.copyWith(trunkStateKnown: true, trunkOpen: false);
  await d.settle();
  await tester.pump(const Duration(seconds: 2));
  await d.settle();
  return (d, spy);
}

Future<void> _tapsTrunk(Dash d, _TrunkSpy spy) async {
  await d.tester.tap(find.byKey(const ValueKey('dash-trunk')));
  await d.settle();
  expect(spy.toggles, 1);
  expect(d.container.read(vehicleProvider).trunkOpen, isTrue);
}

void main() {
  setUpAll(loadDashFonts);

  for (final theme in themeRegistry) {
    for (final palette in {theme.defaultNight, ?theme.defaultDay}) {
      for (final profile in profiles) {
        testWidgets('${theme.id}: the trunk key while charging at ${profile.name} on ${palette.id}', (tester) async {
          final (d, spy) = await _charging(tester, profile, theme, palette);
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('dash-trunk')), findsOneWidget);
          final r = d.rect('dash-trunk');
          expect(r, isNotNull, reason: 'shown');
          expect(d.offCanvas(['dash-trunk']), isEmpty);
          expect(r!.width, greaterThanOrEqualTo(DashTouch.min - 1));
          expect(r.height, greaterThanOrEqualTo(DashTouch.min - 1));
          expect(d.overlaps(regionsFor[theme.id]!).where((o) => o.contains('dash-trunk')), isEmpty);
          await _tapsTrunk(d, spy);
        });
      }
    }
  }

  testWidgets("a charging face that places no trunk key gets core's", (tester) async {
    final (d, spy) = await _charging(tester, profiles.first, const _NoTrunkFace(), null);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('no-trunk-face')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-trunk')), findsOneWidget);
    expect(d.offCanvas(['dash-trunk']), isEmpty);
    await _tapsTrunk(d, spy);
  });
}
