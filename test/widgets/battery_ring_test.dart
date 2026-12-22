import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/widgets/gauges/battery_ring.dart';
import 'package:opendash/theme/typography.dart';
import '../conformance/support.dart';

void main() {
  testWidgets('100 percent stays inside the Classic battery ring', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: BatteryRing(
            soc: 100,
            accent: Color(0xFF00FF00),
            diameter: 216,
            stroke: 8,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final lane = tester.getRect(
      find.byKey(const ValueKey('battery-ring-value-lane')),
    );
    final value = tester.getRect(
      find.byKey(const ValueKey('battery-ring-value')),
    );
    expect(find.text('100'), findsOneWidget);
    expect(find.text('%'), findsOneWidget);
    // Narrower than the ring's middle row: the figure's corners stay off the arc.
    expect(lane.width, lessThan(164));
    expect(value.width, lessThanOrEqualTo(lane.width));
  });

  testWidgets('charging decimal keeps the value style; only the percent sign is small', (tester) async {
    const valueStyle = TextStyle(fontSize: 120, fontFamily: 'ChargeFace', fontWeight: FontWeight.w600);
    const unitStyle = TextStyle(fontSize: 20, fontFamily: 'UnitFace');
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: BatteryRing(
            soc: 82,
            tenth: '.4',
            accent: Color(0xFF00FF00),
            diameter: 320,
            valueStyle: valueStyle,
            unitStyle: unitStyle,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final whole = tester.widget<Text>(find.text('82')).style!;
    final tenth = tester.widget<Text>(find.text('.4')).style!;
    final percent = tester.widget<Text>(find.text('%')).style!;
    expect(tenth.fontSize, whole.fontSize);
    expect(tenth.fontFamily, whole.fontFamily);
    expect(tenth.fontWeight, whole.fontWeight);
    expect(percent.fontSize, 20);
    expect(percent.fontFamily, 'UnitFace');
  });

  // "81.3%" touched the charging ring's arc at its corners (owner, 2026-12-13).
  group('with the real faces', () {
  setUpAll(loadDashFonts);
  for (final (diameter, stroke, size) in [(396.0, 14.0, 136.0), (240.0, 10.0, 80.0)]) {
    testWidgets('the widest figure stays inside the ring at its full height: $diameter', (tester) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: BatteryRing(
            soc: 99,
            tenth: '.9',
            accent: const Color(0xFF00FF00),
            diameter: diameter,
            stroke: stroke,
            valueStyle: DashText.speed.copyWith(fontSize: size),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      final ring = tester.getRect(find.byType(BatteryRing));
      final figure = tester.getRect(find.byKey(const ValueKey('battery-ring-value')));
      // The track's inner edge: its centre line less half a stroke.
      final inner = diameter / 2 - 2 * stroke - stroke / 2;
      final digits = Rect.fromCenter(center: figure.center, width: figure.width, height: figure.height * 0.76);
      for (final corner in [digits.topLeft, digits.topRight, digits.bottomLeft, digits.bottomRight]) {
        expect((corner - ring.center).distance, lessThan(inner), reason: '$corner');
      }
    });
  }
  });
}
