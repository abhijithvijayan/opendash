import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import '../conformance/support.dart';

/// Classic's cluster, with core's options from PR #16 as [host] asks, and a
/// charging face of its own (an empty one: core's layers are what is measured).
class _Options extends DashSkin {
  const _Options(this.host, {this.slots = false});
  @override
  final HostChoices host;
  final bool slots;
  @override
  String get id => 'test-options';
  @override
  String get name => 'Options';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [ProtectedRegion('speed', Rect.fromLTWH(300, 90, 680, 500))];
  @override
  Widget buildCluster(ClusterKit kit) => const SizedBox.expand();
  @override
  Widget? buildChargingFace(ClusterKit kit) => const SizedBox.expand();
  @override
  Widget? buildStripSlot(StripSlot slot, ClusterKit kit, {bool charging = false}) => !slots
      ? null
      : charging
          ? Align(alignment: Alignment.centerRight, child: kit.trunkKey(size: const Size(96, 72)))
          : kit.battery((context, b) => Text('${b.soc}%', key: const ValueKey('slot-soc')));
}

Color _band(WidgetTester tester) =>
    tester.widget<ColoredBox>(find.ancestor(of: find.byType(StatusBar), matching: find.byType(ColoredBox)).first).color;

void main() {
  setUpAll(loadDashFonts);

  testWidgets('a clear strip has no band of its own; the default keeps the ink', (tester) async {
    final d = await Dash.boot(tester, profiles.first,
        theme: const _Options(HostChoices(statusStrip: StripEdge.bottom, strip: StripStyle(clear: true))));
    expect(_band(tester).a, 0);
    expect(d.rect('status-clock')!.top, greaterThanOrEqualTo(696));
  });

  testWidgets('a strip along the bottom keeps its band without the option', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: const _Options(HostChoices(statusStrip: StripEdge.bottom)));
    expect(_band(tester), d.container.read(uiThemeProvider).ink);
  });

  test('a clear strip is a region a picture under the dash is measured under', () {
    const clear = _Options(HostChoices(statusStrip: StripEdge.bottom, strip: StripStyle(clear: true)));
    expect(clear.groundRegions.map((r) => (r.id, r.rect)), contains((StripStyle.regionId, StripStyle.band)));
    expect(const _Options(HostChoices(statusStrip: StripEdge.bottom)).groundRegions.map((r) => r.id), isNot(contains(StripStyle.regionId)));
  });

  group('the strip on the charging face', () {
    testWidgets('stays along the bottom with the turn signals on top, and the slots say what they say there', (tester) async {
      final d = await Dash.boot(tester, profiles.first,
          theme: const _Options(
              HostChoices(statusStrip: StripEdge.bottom, strip: StripStyle(onCharging: true, slots: {StripSlot.centre})),
              slots: true));
      expect(d.rect('slot-soc'), isNotNull);
      d.vehicle.setCharging(true);
      await d.settle();
      await d.settle();
      expect(d.rect('status-clock')!.top, greaterThanOrEqualTo(696));
      expect(d.rect('turn-left')!.bottom, lessThanOrEqualTo(72));
      expect(d.rect('slot-soc'), isNull);
      final trunk = d.rect('dash-trunk')!;
      expect(StripStyle.centreRect.inflate(0.5).contains(trunk.topLeft) && StripStyle.centreRect.inflate(0.5).contains(trunk.bottomRight), isTrue,
          reason: '$trunk');
      expect(trunk.height, greaterThanOrEqualTo(64));
      expect(find.byKey(const ValueKey('dash-trunk')), findsOneWidget, reason: 'core leaves out its own trunk key when the strip holds one');
    });

    testWidgets('goes back to the top without the option', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: const _Options(HostChoices(statusStrip: StripEdge.bottom)));
      d.vehicle.setCharging(true);
      await d.settle();
      expect(d.rect('status-clock')!.top, lessThan(72));
    });
  });

  group('the lock palette', () {
    final midnight = classicTheme.palette('midnight')!;
    testWidgets('the lock screen wears it, the dash its own', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: const _Options(HostChoices(lock: LockStyle(palette: 'midnight'))));
      final dash = d.container.read(uiThemeProvider);
      expect(dash, isNot(midnight.palette));
      d.vehicle.setLocked(true);
      await d.settle();
      expect(d.container.read(uiThemeProvider), midnight.palette);
      d.vehicle.setLocked(false);
      await d.settle();
      expect(d.container.read(uiThemeProvider), dash);
    });

    testWidgets('a palette the theme does not have keeps the dash\'s', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: const _Options(HostChoices(lock: LockStyle(palette: 'nowhere'))));
      final dash = d.container.read(uiThemeProvider);
      d.vehicle.setLocked(true);
      await d.settle();
      expect(d.container.read(uiThemeProvider), dash);
    });
  });
}
