import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/screens/diagnostics/cut_writes_panel.dart';
import 'package:opendash/state/firmware_block_state.dart';

class _Fixed extends FirmwareBlockNotifier {
  _Fixed(this.initial);
  final FirmwareBlockView initial;
  final switched = <bool>[];

  @override
  FirmwareBlockView build() => initial;

  @override
  Future<void> setCutWrites(bool on, {required String from}) async => switched.add(on);
}

void main() {
  Finder k(String id) => find.byKey(ValueKey(id));

  FirmwareBlockView view(SnapshotWrites s, {bool on = true, bool cut = true, FirmwareBlockStatus status = FirmwareBlockStatus.blocked}) =>
      FirmwareBlockView(on: on, status: status, locked: true, cutWrites: cut, snapshots: s);

  Future<_Fixed> pump(WidgetTester tester, FirmwareBlockView v) async {
    final n = _Fixed(v);
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [firmwareBlockProvider.overrideWith(() => n)],
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CutWritesPanel()))),
    ));
    return n;
  }

  String line(WidgetTester tester) => tester.widget<Text>(k('cut-writes-line')).data!;

  testWidgets('says it waits for a restart, then that it is off; the switch turns it off', (tester) async {
    await pump(tester, view(SnapshotWrites.restart));
    expect(line(tester), contains('next restarts'));
    expect(k('cut-writes-restart'), findsOneWidget);
    final n = await pump(tester, view(SnapshotWrites.off));
    expect(line(tester), startsWith('On.'));
    expect(k('cut-writes-restart'), findsNothing);
    await tester.tap(find.descendant(of: k('cut-writes-switch'), matching: find.text('Off')));
    expect(n.switched, [false]);
  });

  testWidgets('the firmware block off: says what it needs', (tester) async {
    await pump(tester, view(SnapshotWrites.on, on: false, status: FirmwareBlockStatus.off));
    expect(line(tester), contains('Block firmware updates'));
    expect(k('cut-writes-switch'), findsNothing, reason: 'a ticked On would say it is in use');
    expect(k('cut-writes-updates'), findsOneWidget);
  });

  testWidgets('turned off while in use: back at a restart, offered; not in use yet: none needed', (tester) async {
    await pump(tester, view(SnapshotWrites.onRestart, cut: false));
    expect(line(tester), contains('next restarts'));
    expect(k('cut-writes-restart'), findsOneWidget);
    await pump(tester, view(SnapshotWrites.on, cut: false));
    expect(k('cut-writes-restart'), findsNothing);
  });

  testWidgets('a scooter without the switch, or that runs no commands: none is offered', (tester) async {
    await pump(tester, view(SnapshotWrites.absent));
    expect(k('cut-writes-switch'), findsNothing);
    await pump(tester, view(SnapshotWrites.unknown, status: FirmwareBlockStatus.unavailable));
    expect(k('cut-writes-switch'), findsNothing);
  });
}
