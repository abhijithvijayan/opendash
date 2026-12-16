import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required bool stale}) => tester.pumpWidget(
        MaterialApp(
          home: Center(child: SpeedDial(speed: 42, accent: Colors.green, scaleMax: 120, stale: stale)),
        ),
      );

  testWidgets('a stale reading shows a dash, not a frozen number', (tester) async {
    await pump(tester, stale: false);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('42'), findsOneWidget);
    await pump(tester, stale: true);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('—'), findsOneWidget);
    expect(find.text('42'), findsNothing);
  });

  testWidgets('going backward the speed stays, in the warning colour', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: SpeedDial(speed: 3, accent: Colors.green, scaleMax: 120, backward: true)),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('km/h'), findsOneWidget);
    expect(tester.widget<Text>(find.text('3')).style!.color, DashTheme.dark.warning);
  });

  testWidgets('a stale reading shows the dash over any letter', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: SpeedDial(speed: 0, accent: Colors.green, scaleMax: 120, stale: true, mark: DialMark.park)),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('—'), findsOneWidget);
    expect(find.text('P'), findsNothing);
  });
}
