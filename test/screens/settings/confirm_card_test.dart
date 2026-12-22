import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/screens/settings/widgets.dart';

/// A tap beside a ConfirmCard never runs an action that does something.
void main() {
  Future<List<String>> tapOutside(WidgetTester tester, {String? secondary, VoidCallback? onDismiss, required List<String> did}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: ConfirmCard(
          title: 'Title',
          body: 'Body',
          primaryLabel: 'Go',
          onPrimary: () => did.add('primary'),
          secondaryLabel: secondary,
          onSecondary: secondary == null ? null : () => did.add('secondary'),
          onDismiss: onDismiss,
        ),
      ),
    ));
    await tester.tapAt(const Offset(20, 20));
    await tester.pump();
    return did;
  }

  testWidgets('a secondary that does something is not run by a tap outside', (tester) async {
    expect(await tapOutside(tester, secondary: 'Open the stock dashboard', did: []), isEmpty);
  });

  testWidgets('a plain Cancel is what a tap outside means', (tester) async {
    expect(await tapOutside(tester, secondary: ConfirmCard.cancelLabel, did: []), ['secondary']);
  });

  testWidgets('no secondary: a tap outside does nothing', (tester) async {
    expect(await tapOutside(tester, did: []), isEmpty);
  });

  testWidgets('an explicit dismiss is run instead', (tester) async {
    final did = <String>[];
    expect(await tapOutside(tester, secondary: 'Keep it on', onDismiss: () => did.add('dismiss'), did: did), ['dismiss']);
  });

  testWidgets('a tap on the card itself does nothing', (tester) async {
    final did = <String>[];
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: ConfirmCard(title: 'Title', body: 'Body', primaryLabel: 'Go', onPrimary: () => did.add('primary'),
            secondaryLabel: ConfirmCard.cancelLabel, onSecondary: () => did.add('secondary')),
      ),
    ));
    await tester.tap(find.text('Body'));
    await tester.pump();
    expect(did, isEmpty);
  });
}
