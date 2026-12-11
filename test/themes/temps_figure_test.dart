import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/temp_readout.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

// The temperature follows the heat on every theme that shows one, and a tap
// on it shows all four until the next tap (owner, 2026-12-05).
String textOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;
Color? colorOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).style!.color;

/// Every line under [key] drawn whole, at no less than [floor] after any
/// shrink to fit: what the conformance floor, which reads the style, misses.
void readable(WidgetTester tester, String key, {double floor = 20}) {
  final paragraphs = find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(RichText)).evaluate().map((e) => e.renderObject! as RenderParagraph);
  final label = paragraphs.first;
  double scale(RenderBox b) => (b.localToGlobal(Offset(b.size.width, 0)) - b.localToGlobal(Offset.zero)).dx / b.size.width;
  final unit = scale(label);
  for (final p in paragraphs) {
    final text = p.text.toPlainText();
    expect(p.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(p.size.width + 0.5), reason: '"$text" cut');
    expect(p.text.style!.fontSize! * scale(p) / unit, greaterThanOrEqualTo(floor - 0.01), reason: '"$text" shrunk');
  }
}

void main() {
  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  final pulse = themeRegistry.firstWhere((t) => t.id == 'pulse');
  final cockpit = themeRegistry.firstWhere((t) => t.id == 'cockpit');

  testWidgets('Motion: the motor, then the warm part in its colour, then all four by a tap, kept', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: pulse);
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setMotorTemp(60)
      ..setBatteryTemp(28)
      ..setMcuTemp(50);
    await d.settle();
    final p = d.container.read(uiThemeProvider);
    expect(find.text('MOTOR'), findsOneWidget);
    expect(textOf(tester, 'motion-temp'), '60 °C');
    expect(colorOf(tester, 'motion-temp'), p.bone);

    d.vehicle.setMcuTemp(80);
    await d.settle();
    expect(find.text('MCU'), findsOneWidget);
    expect(find.text('MOTOR'), findsNothing);
    expect(textOf(tester, 'motion-temp'), '80 °C');
    expect(colorOf(tester, 'motion-temp'), p.warning);

    await tester.tap(find.byKey(const ValueKey('temps-key')));
    await d.settle();
    expect(find.byKey(const ValueKey('motion-temp')), findsNothing);
    for (final (part, text) in [('motor', '60 °C'), ('controller', '80 °C'), ('pack', '28 °C')]) {
      expect(textOf(tester, 'motion-temp-$part'), text);
    }
    expect(colorOf(tester, 'motion-temp-controller'), p.warning);
    expect(colorOf(tester, 'motion-temp-motor'), p.bone);
    // The trip, odometer and power stay.
    expect(find.text('TRIP'), findsOneWidget);
    expect(find.text('ODO'), findsOneWidget);
    expect(PrefsService.getBool(PrefsKeys.tempsAll, false), isTrue);

    // No time-out.
    await tester.pump(const Duration(minutes: 2));
    await d.settle();
    expect(find.byKey(const ValueKey('motion-temps')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('temps-key')));
    await d.settle();
    expect(textOf(tester, 'motion-temp'), '80 °C');
    expect(d.container.read(tempsAllProvider), isFalse);
  });

  testWidgets('Motion: the rider\'s all four is there after a restart, riding', (tester) async {
    await PrefsService.setBool(PrefsKeys.tempsAll, true);
    final d = await Dash.boot(tester, profiles.last, theme: pulse);
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(50);
    await d.settle();
    expect(find.byKey(const ValueKey('motion-temps')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('temps-key')));
    await d.settle();
    expect(find.byKey(const ValueKey('motion-temp')), findsOneWidget, reason: 'a readout toggle works on the move');
  });

  for (final theme in [pulse, cockpit]) {
    testWidgets('${theme.id}: all four at their widest are drawn whole at the text floor on the small panel', (tester) async {
      await PrefsService.setBool(PrefsKeys.tempsAll, true);
      final d = await Dash.boot(tester, profiles.last, theme: theme);
      d.container.read(useFahrenheitProvider.notifier).set(true);
      d.vehicle.state = d.vehicle.state.copyWith(
          vehicleState: VehicleState.ready, motorTemp: 199, mcuTemp: -40, mcuTempSeen: true, pduTemp: 130, pduTempSeen: true, batteryTemp: 120);
      await d.settle();
      for (final part in ['motor', 'controller', 'bms', 'pack']) {
        expect(find.byKey(ValueKey('${theme.id == 'cockpit' ? 'cockpit' : 'motion'}-temp-$part')), findsOneWidget);
      }
      // A pack's four stand in core's own key for the temperatures.
      readable(tester, theme.id == 'cockpit' ? 'cockpit-temps' : 'temps-key');
      if (theme.id == 'pulse') {
        for (final key in ['motion-figures']) {
          readable(tester, key);
        }
      }
    });
  }

  testWidgets('Cockpit: no temperature while cool, a card while warm, all four on a tap', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: cockpit);
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setMotorTemp(60)
      ..setMcuTemp(50);
    await d.settle();
    expect(find.byKey(const ValueKey('cockpit-temps')), findsNothing);
    expect(d.rect('temps-key'), isNull);

    d.vehicle.setPduTemp(80);
    await d.settle();
    final p = d.container.read(uiThemeProvider);
    expect(find.text('BMS'), findsOneWidget);
    expect(textOf(tester, 'cockpit-temp'), '80 °C');
    expect(colorOf(tester, 'cockpit-temp'), p.warning);
    expect(d.rect('temps-key')!.height, greaterThanOrEqualTo(80));

    await tester.tap(find.byKey(const ValueKey('temps-key')));
    await d.settle();
    expect(textOf(tester, 'cockpit-temp-bms'), '80 °C');
    expect(textOf(tester, 'cockpit-temp-motor'), '60 °C');
    expect(d.rect('temps-key')!.bottom, lessThan(d.rect('cockpit-odo')!.top));

    d.vehicle.setPduTemp(60);
    await d.settle();
    expect(find.byKey(const ValueKey('cockpit-temps')), findsNothing, reason: 'gone once cool, whatever the choice');
    expect(d.container.read(tempsAllProvider), isTrue);
  });
}
