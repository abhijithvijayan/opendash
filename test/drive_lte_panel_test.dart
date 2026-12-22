import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/screens/settings/sections/drive_lte_panel.dart';
import 'package:opendash/state/drive_lte_state.dart';

class _Fixed extends DriveLteNotifier {
  _Fixed(this.initial);
  final DriveLteView initial;
  final switched = <bool>[];

  @override
  DriveLteView build() => initial;

  @override
  Future<void> setOn(bool on, {required String from}) async {
    switched.add(on);
    state = DriveLteView(on: on, status: state.status);
  }
}

void main() {
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<_Fixed> pump(WidgetTester tester, DriveLteView v) async {
    final n = _Fixed(v);
    await tester.pumpWidget(ProviderScope(
      overrides: [driveLteProvider.overrideWith(() => n)],
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: DriveLtePanel()))),
    ));
    return n;
  }

  String line(WidgetTester tester) => tester.widget<Text>(k('drive-lte-line')).data!;

  testWidgets('latched and left: says what Ola did, suggests a check, and the switch turns it on', (tester) async {
    final n = await pump(tester, const DriveLteView(on: false, status: DriveLteStatus.left));
    expect(line(tester), contains('12 V supply dipped once'));
    expect(find.textContaining('worth having it checked'), findsOneWidget);
    expect(find.text('Found by iLagTooMuch.'), findsOneWidget);
    await tester.tap(find.descendant(of: k('drive-lte-switch'), matching: find.text('On')));
    await tester.pump();
    expect(n.switched, [true]);
  });

  testWidgets('nothing latched: no service advice', (tester) async {
    await pump(tester, const DriveLteView(on: true, status: DriveLteStatus.clear));
    expect(line(tester), startsWith('On.'));
    expect(find.textContaining('worth having it checked'), findsNothing);
    // What it is for is said whatever the state, and what Off does.
    expect(tester.widget<Text>(k('drive-lte-about')).data, allOf(contains('12 V'), contains('Off leaves it as Ola made it')));
  });

  testWidgets('set for good: says a dip can no longer turn it off', (tester) async {
    await pump(tester, const DriveLteView(on: true, status: DriveLteStatus.clear, held: true));
    expect(line(tester), contains('can no longer turn it off'));
  });

  testWidgets('a scooter that cannot: no switch', (tester) async {
    await pump(tester, const DriveLteView(on: true, status: DriveLteStatus.unavailable));
    expect(k('drive-lte-switch'), findsNothing);
  });
}
