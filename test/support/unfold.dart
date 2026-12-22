import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/settings/widgets.dart';

/// Opens every fold on the page, as a rider tapping Details would.
Future<void> unfoldAll(WidgetTester tester) async {
  for (final e in find.byType(FoldRow).evaluate().toList()) {
    final f = e.widget as FoldRow;
    final head = find.byKey(ValueKey('fold-${f.id ?? f.label}'));
    await tester.ensureVisible(head);
    await tester.tap(head);
    await tester.pump(const Duration(milliseconds: 400));
  }
}
