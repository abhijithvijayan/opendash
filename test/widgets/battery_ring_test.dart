import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/widgets/gauges/battery_ring.dart';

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
    expect(
      lane.width,
      164,
    ); // 216 px less the ring's 40 px inner-edge reserve and 12 px clearance.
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
}
