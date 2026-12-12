import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/locked/keypad.dart';

void main() {
  Widget dots(bool slanted) => Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: PinDots(filled: 2, shakeTrigger: 0, color: const Color(0xFFFFFFFF), slanted: slanted)),
      );

  // A theme set aside under the keypad eased Apex's slots into Classic's
  // dots and asserted "A circle cannot have a border radius" (2026-12-13).
  testWidgets('slots ease into round dots and back without an error', (tester) async {
    await tester.pumpWidget(dots(true));
    await tester.pumpWidget(dots(false));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpWidget(dots(true));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
  });
}
