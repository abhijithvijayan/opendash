import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/dev/dev_panel.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/battery_health_state.dart';
import 'package:opendash/models/battery_diagnostics.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/cell_bar_chart.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/screens/diagnostics/temp_heatmap.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/status_bar/status_icons.dart';

void main() {
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  BatteryDiagnosticsNotifier bat() => container.read(batteryDiagnosticsProvider.notifier);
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
    await settle(tester);
  }

  Future<void> openDiagnostics(WidgetTester tester) async {
    await pumpApp(tester);
    container.read(settingsScreenOpenProvider.notifier).open();
    container.read(diagnosticsOpenProvider.notifier).open();
    await settle(tester);
  }

  Future<void> openBattery(WidgetTester tester) async {
    await openDiagnostics(tester);
    container.read(diagTabProvider.notifier).set(DiagTab.battery);
    await settle(tester);
  }

  group('diagnostics tabs', () {
    testWidgets('overview is the default page, and every page is reachable and tall enough', (tester) async {
      await openDiagnostics(tester);
      expect(container.read(diagTabProvider), DiagTab.overview);
      expect(DiagTab.values.map((t) => t.label), ['Overview', 'Battery', 'Live data', 'Faults', 'System']);
      expect(k('diag-overview'), findsOneWidget);
      for (final t in DiagTab.values) {
        expect(tester.getSize(k('diag-tab-${t.name}')).height, greaterThanOrEqualTo(DashTouch.control), reason: t.name);
      }
      await tester.tap(k('diag-tab-liveData'));
      await settle(tester);
      expect(k('diag-Speed'), findsOneWidget);
      await tester.tap(k('diag-tab-faultCodes'));
      await settle(tester);
      expect(find.text('No fault active now'), findsOneWidget);
      await tester.tap(k('diag-tab-system'));
      await settle(tester);
      expect(k('diag-system'), findsOneWidget);
      await tester.tap(k('diag-tab-battery'));
      await settle(tester);
      expect(k('diag-battery'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('connections tab shows the data sources and refreshes', (tester) async {
      await openDiagnostics(tester);
      await tester.tap(k('diag-tab-system'));
      await settle(tester);
      expect(k('diag-connections'), findsOneWidget);
      await tester.tap(k('fold-diag-links-details'));
      await settle(tester);
      for (final h in ['VEHICLE DATA (HHMIS)', 'CAN BUS (GRPC)', 'APP']) {
        expect(find.text(h, skipOffstage: false), findsOneWidget, reason: h);
      }
      expect(find.text('Mock data'), findsNWidgets(4), reason: 'tests run on the mock providers: two cards and their details');
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await tester.tap(k('diag-tab-battery'));
      await settle(tester);
    });

    testWidgets('live data is grouped under plain section headers', (tester) async {
      await openDiagnostics(tester);
      await tester.tap(k('diag-tab-liveData'));
      await settle(tester);
      for (final h in ['MOVING', 'BATTERY', 'SCOOTER', 'LIGHTS', 'ELECTRICAL']) {
        expect(find.text(h, skipOffstage: false), findsOneWidget, reason: h);
      }
      final powertrain = tester.getRect(find.text('MOVING'));
      final speed = tester.getRect(k('diag-Speed'));
      final battery = tester.getRect(find.text('BATTERY'));
      expect(speed.top, greaterThan(powertrain.bottom));
      expect(battery.top, greaterThan(speed.bottom));
      for (final id in ['Speed', 'RPM', 'Power', 'Torque', 'Battery SoC', 'Battery Temp', 'Regen Range', 'Range',
          'Drive Mode', 'Vehicle State', 'Lock State', 'Turn Left', 'Turn Right', 'High Beam', 'Side Stand', 'Trunk Open']) {
        expect(find.byKey(ValueKey('diag-$id'), skipOffstage: false), findsOneWidget, reason: id);
      }
    });
  });

  group('live data switch test', () {
    testWidgets('eight handlebar switches, each to press and see light up', (tester) async {
      await openDiagnostics(tester);
      await tester.tap(k('diag-tab-liveData'));
      await settle(tester);
      for (final n in ['horn', 'frontBrake', 'rearBrake', 'leftIndicator', 'rightIndicator', 'beam', 'driveModeBtn', 'cruise']) {
        expect(find.descendant(of: k('diag-switch-$n'), matching: find.text('Press it')), findsOneWidget, reason: n);
        expect(tester.getSize(k('diag-switch-$n')).height, greaterThanOrEqualTo(72), reason: n);
      }
      expect(tester.widget<Text>(k('diag-switch-tried')).data, '0 of 8 tried');
      final v0 = container.read(vehicleProvider);
      container.read(vehicleProvider.notifier).state = v0.copyWith(liveInputs: const LiveInputs(horn: true));
      await settle(tester);
      expect(find.descendant(of: k('diag-switch-horn'), matching: find.text('Pressed')), findsOneWidget);
      container.read(vehicleProvider.notifier).state = v0;
      await settle(tester);
      expect(find.descendant(of: k('diag-switch-horn'), matching: find.text('Worked')), findsOneWidget);
      expect(tester.widget<Text>(k('diag-switch-tried')).data, '1 of 8 tried');
      await tester.tap(k('diag-tab-battery'));
      await settle(tester);
      await tester.tap(k('diag-tab-liveData'));
      await settle(tester);
      expect(find.descendant(of: k('diag-switch-horn'), matching: find.text('Press it')), findsOneWidget, reason: 'a fresh test each visit');
    });
  });

  group('live data units', () {
    testWidgets('speed, distances and temperatures follow the unit settings; the lock state is named', (tester) async {
      String value(String id) => tester
          .widgetList<Text>(find.descendant(of: k('diag-$id'), matching: find.byType(Text), skipOffstage: false))
          .map((t) => t.data)
          .join(' ');
      await openDiagnostics(tester);
      await tester.tap(k('diag-tab-liveData'));
      v().setSpeed(50);
      v().setBatteryTemp(30);
      v().setMotorTemp(40);
      await settle(tester);
      expect(value('Speed'), allOf(contains('50'), contains('km/h')));
      expect(value('Lock State'), contains('Unlocked'));
      container.read(useMilesProvider.notifier).set(true);
      container.read(useFahrenheitProvider.notifier).set(true);
      await settle(tester);
      final s = container.read(vehicleProvider);
      expect(value('Speed'), allOf(contains('31'), contains('mph')));
      expect(value('Range'), allOf(contains('${toDisplayDistance(s.range, true)}'), contains('mi')));
      expect(value('Regen Range'), allOf(contains(toDisplayDistanceD(s.regenRangeKm, true).toStringAsFixed(1)), contains('mi')));
      expect(value('Battery Temp'), allOf(contains('86'), contains('°F')));
      expect(value('Motor Temp'), allOf(contains('104'), contains('°F')));
      container.read(useMilesProvider.notifier).set(false);
      container.read(useFahrenheitProvider.notifier).set(false);
    });
  });

  group('battery tab', () {
    testWidgets('each ride carries a bar for its distance per percent, longest for the best', (tester) async {
      await openBattery(tester);
      final rows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('ride-bar-'));
      expect(rows, findsWidgets);
      final widths = [for (final e in rows.evaluate()) tester.getSize(find.byWidget(e.widget)).width];
      final segs = container.read(batteryHealthProvider).segments;
      final recent = segs.length > 10 ? segs.sublist(segs.length - 10) : segs;
      final best = recent.reduce((a, b) => b.kmPerPercent > a.kmPerPercent ? b : a);
      expect(tester.getSize(k('ride-bar-${best.timestamp}')).width, widths.reduce((a, b) => a > b ? a : b));
    });

    testWidgets('stat tiles show health, spread, average and balance', (tester) async {
      await openBattery(tester);
      final d = container.read(batteryDiagnosticsProvider);
      // The headline tile is measured capacity (from charge history), not
      // the SoH that reads 100 on a worn pack.
      expect(find.descendant(of: k('diag-capacity'), matching: find.textContaining('kWh')), findsOneWidget);
      expect(find.descendant(of: k('diag-capacity'), matching: find.textContaining('Capacity (measured)')), findsOneWidget);
      expect(find.descendant(of: k('diag-spread'), matching: find.text('${d.cellSpreadMv!.round()} mV')), findsOneWidget);
      expect(find.descendant(of: k('diag-avg'), matching: find.text('${d.cellAvgV!.toStringAsFixed(3)} V')), findsOneWidget);
      expect(find.descendant(of: k('diag-balance'), matching: find.text('Even')), findsOneWidget);
      expect(tester.widget<Text>(k('diag-cells-summary')).data, 'Cells balanced · spread ${d.cellSpreadMv!.round()} mV');
      final tops = <double>{};
      for (final id in ['diag-charge', 'diag-capacity', 'diag-spread', 'diag-cycles', 'diag-true-range']) {
        expect(tester.getSize(k(id)).height, greaterThanOrEqualTo(72), reason: id);
        tops.add(tester.getTopLeft(k(id)).dy);
      }
      expect(tops, hasLength(1), reason: 'one even row');
      bat().setDegradedCells(true);
      await settle(tester);
      expect(find.descendant(of: k('diag-balance'), matching: find.text('Uneven')), findsOneWidget);
      final spread = tester.widget<AnimatedDefaultTextStyle>(
          find.descendant(of: k('diag-spread'), matching: find.byType(AnimatedDefaultTextStyle)));
      expect(spread.style.color, DashColors.critical, reason: 'spread beyond 40mV');
      // Tapping a tile with an info id reveals its explanation and range.
      await tester.tap(k('diag-spread'));
      await settle(tester);
      expect(find.textContaining('weak or ageing cell'), findsOneWidget);
      expect(find.textContaining('Under 20 mV healthy'), findsOneWidget);
    });

    testWidgets('a tile explanation closes when the ride starts and does not open on the move', (tester) async {
      await openBattery(tester);
      await tester.tap(k('diag-spread'));
      await settle(tester);
      expect(find.textContaining('weak or ageing cell'), findsOneWidget);
      v().setSpeed(22);
      await settle(tester);
      expect(find.textContaining('weak or ageing cell'), findsNothing, reason: 'a dialog over the island and the readouts');
      expect(k('diag-body'), findsOneWidget, reason: 'Diagnostics itself rides on');
      await tester.tap(k('diag-spread'));
      await settle(tester);
      expect(find.textContaining('weak or ageing cell'), findsNothing);
      v().setSpeed(0);
      await settle(tester);
      await tester.tap(k('diag-spread'));
      await settle(tester);
      expect(find.textContaining('weak or ageing cell'), findsOneWidget);
    });

    testWidgets('cell chart paints fourteen bars, green unless a cell strays', (tester) async {
      await openBattery(tester);
      CellBarChartPainter painter() => tester.widget<CustomPaint>(k('cell-chart')).painter as CellBarChartPainter;
      expect(painter().cells.length, 14);
      final rects = painter().barRects(const Size(560, 200));
      expect(rects.length, 14);
      for (var i = 1; i < rects.length; i++) {
        expect(rects[i].left, greaterThan(rects[i - 1].right), reason: 'bars do not overlap');
      }
      expect(rects.every((r) => r.height > 0), isTrue);
      expect(painter().cells.map(painter().colorFor), everyElement(DashColors.eco));
      expect(painter().avgVoltage, closeTo(container.read(batteryDiagnosticsProvider).cellAvgV!, 1e-9));
      bat().setDegradedCells(true);
      await settle(tester);
      expect(painter().colorFor(painter().cells[2]), DashColors.warning);
      expect(painter().colorFor(painter().cells[10]), DashColors.warning);
      expect(painter().colorFor(painter().cells[0]), DashColors.eco);
      expect(painter().colorFor(const CellReading(index: 1, voltage: 0, deviationMv: 0, state: CellState.missing)), DashColors.inkLift);
    });

    testWidgets('heatmap shows the sensors plus the balancing resistor, a legend, and warms with the pack', (tester) async {
      await openBattery(tester);
      // Six pack sensors, controller, motor, and the balancing resistor.
      expect(find.byType(TempTile), findsNWidgets(9));
      expect(k('temp-legend'), findsOneWidget);
      expect(tester.widgetList<TempTile>(find.byType(TempTile)).where((t) => t.reading.label == 'Balancing').length, 1,
          reason: 'resistor temp sits in the grid as a tile, not buried in a text row');
      for (final t in tester.widgetList<TempTile>(find.byType(TempTile))) {
        expect(tester.getRect(find.byWidget(t)).height, greaterThanOrEqualTo(56 * (tester.getRect(k('diag-body')).height / 768)));
      }
      expect(find.text('Controller'), findsOneWidget);
      expect(find.text('Motor'), findsOneWidget);
      Color tile(int i) => tester.widget<TempTile>(k('temp-tile-$i')).color;
      final cool = tile(0);
      bat().setHotPack(true);
      await settle(tester);
      expect(tile(0), isNot(cool));
      expect(tile(0).r, greaterThan(tile(0).b), reason: 'hot reads red, not blue');
      expect(cool.b, greaterThan(cool.r), reason: 'a 32° pack reads cool');
    });

    test('tile colour is the palette heat over the card, interpolated through the four stops', () {
      Color tint(Color c) => Color.alphaBlend(c.withValues(alpha: heatTint), DashColors.inkLift);
      expect(tempTileColor(20), tint(DashColors.charging));
      expect(tempTileColor(35), tint(DashColors.eco));
      expect(tempTileColor(45), tint(DashColors.warning));
      expect(tempTileColor(55), tint(DashColors.critical));
      expect(tempTileColor(70), tint(DashColors.critical), reason: 'clamped above the top stop');
      expect(tempTileColor(10), tint(DashColors.charging), reason: 'clamped below the bottom stop');
      expect(tempTileColor(40), tint(Color.lerp(DashColors.eco, DashColors.warning, 0.5)!));
      expect(tempTileColor(double.nan), DashColors.slate, reason: 'a silent sensor reads neutral, not hot');
      expect(legendStops, [0, closeTo(15 / 35, 1e-9), closeTo(25 / 35, 1e-9), 1]);
    });

    test('every palette, light and dark: the tile text clears 4.5 on every heat, and hot reads redder than cool', () {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance(), lb = b.computeLuminance();
        return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
      }

      final saved = DashColors.current;
      addTearDown(() => DashColors.current = saved);
      for (final theme in themeRegistry) {
        for (final p in theme.palettes) {
          DashColors.current = p.palette;
          final id = '${theme.id}/${p.id}';
          for (var c = 10.0; c <= 75; c += 2.5) {
            for (final stops in [tempStops, resistorTempStops]) {
              expect(contrast(DashColors.bone, tempTileColor(c, stops)), greaterThanOrEqualTo(4.5), reason: '$id at $c°');
            }
          }
          expect(contrast(DashColors.bone, tempTileColor(double.nan)), greaterThanOrEqualTo(4.5), reason: '$id silent');
          final hot = tempTileColor(60), cool = tempTileColor(20);
          expect(hot.r - hot.b, greaterThan(cool.r - cool.b), reason: id);
        }
      }
    });

    test('the balancing resistor runs on its own warmer scale', () {
      // Sola calls 20-60C the healthy band, so a 46C resistor should read
      // calm, not the amber the 20-55 pack scale would paint it.
      expect(tempTileColor(46, resistorTempStops).r, lessThan(tempTileColor(46).r),
          reason: '46C is less red on the resistor scale than on the pack scale');
      expect(tempTileColor(68, resistorTempStops), tempTileColor(99), reason: 'hot clamps to red');
      expect(tempTileColor(20, resistorTempStops), tempTileColor(0));
    });

    testWidgets('the pack now and the limits it sets, side by side under the cells, in plain words', (tester) async {
      await openBattery(tester);
      final d = container.read(batteryDiagnosticsProvider);
      final chart = tester.getRect(k('cell-chart'));
      final now = tester.getRect(k('diag-card-pack-now'));
      final limits = tester.getRect(k('diag-card-limits-the-pack-sets'));
      expect(now.top, greaterThan(chart.bottom));
      expect(limits.top, closeTo(now.top, 0.5));
      expect(limits.left, greaterThan(now.right));
      expect(find.text('${d.busVoltage!.toStringAsFixed(2)} V'), findsOneWidget);
      expect(find.text('+0.5 A, charging'), findsOneWidget);
      expect(find.text('+${d.packPowerKw!.toStringAsFixed(2)} kW'), findsOneWidget);
      v().setPower(-2);
      await settle(tester);
      expect(find.textContaining(RegExp(r'^-\d+\.\d A, giving$')), findsOneWidget);
      expect(find.text('-2.00 kW'), findsOneWidget);
      v().setPower(0);
      await settle(tester);
      expect(find.text('Most it gives'), findsOneWidget);
      expect(find.text('18.0 kW'), findsOneWidget);
      expect(find.text('3.2 kW'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      bat().setBalancing(true);
      await settle(tester);
      expect(find.text('Balancing now'), findsOneWidget);
      expect(find.text('Not now'), findsNothing);
    });
  });

  group('dev panel', () {
    testWidgets('battery toggles drive the mock', (tester) async {
      await openBattery(tester);
      container.read(devPanelOpenProvider.notifier).toggle();
      await settle(tester);
      final list = find.descendant(of: find.byType(DevPanel), matching: find.byType(ListView));
      for (final id in ['dev-degraded-cells', 'dev-hot-pack', 'dev-balancing']) {
        await tester.scrollUntilVisible(k(id), 200, scrollable: find.descendant(of: list, matching: find.byType(Scrollable)).first);
        await settle(tester);
        await tester.tap(find.descendant(of: k(id), matching: find.byType(Switch)));
        await settle(tester);
      }
      final d = container.read(batteryDiagnosticsProvider);
      expect(d.balancingNeeded, isTrue);
      expect(d.temps.first.tempC, greaterThanOrEqualTo(48));
      expect(d.balancingActive, isTrue);
    });
  });

  group('toolbar and trunk polish', () {
    testWidgets('the toolbar carries a battery icon left of the percentage', (tester) async {
      await pumpApp(tester);
      container.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      final icon = find.descendant(of: k('overlay-toolbar'), matching: find.byType(BatteryIcon));
      expect(icon, findsOneWidget);
      final size = tester.getSize(icon);
      expect(size.height, inInclusiveRange(16, 18));
      expect(tester.getRect(icon).right, lessThanOrEqualTo(tester.getRect(k('toolbar-battery')).left));
      expect(tester.widget<BatteryIcon>(icon).soc, container.read(vehicleProvider).batterySoc);
    });

    testWidgets('the trunk label sits under its icon', (tester) async {
      await pumpApp(tester);
      final icon = tester.getRect(find.descendant(of: k('dash-trunk'), matching: find.byType(TrunkOpenIcon)));
      final label = tester.getRect(find.descendant(of: k('dash-trunk'), matching: find.text('Trunk')));
      expect(label.top, greaterThanOrEqualTo(icon.bottom));
      expect((label.center.dx - icon.center.dx).abs(), lessThan(1));
      final size = tester.getSize(k('dash-trunk'));
      expect(size.width, greaterThanOrEqualTo(72));
      expect(size.height, greaterThanOrEqualTo(72));
    });
  });

  group('true range toggle gating', () {
    testWidgets('diagnostics hides true range tiles when predictedRange is off', (tester) async {
      await openBattery(tester);
      expect(k('diag-true-range'), findsOneWidget);
      expect(k('diag-confidence'), findsOneWidget);
      container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.predictedRange, false);
      await settle(tester);
      expect(k('diag-true-range'), findsNothing);
      expect(k('diag-stock-range'), findsNothing);
      expect(k('diag-km-pct'), findsNothing);
      expect(k('diag-confidence'), findsNothing);
      expect(k('diag-capacity'), findsOneWidget, reason: 'core tiles remain');
    });

    testWidgets('battery page says "range" whichever figure it shows; the peek is only for the learned one', (tester) async {
      await pumpApp(tester);
      expect(find.text('range'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('range')));
      await settle(tester);
      expect(find.byKey(const ValueKey('range-peek')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      container.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.predictedRange, false);
      await settle(tester);
      expect(find.text('range'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('range')));
      await settle(tester);
      expect(find.byKey(const ValueKey('range-peek')), findsNothing);
    });
  });
}
