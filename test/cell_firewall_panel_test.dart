import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/screens/settings/sections/cell_firewall_panel.dart';
import 'package:opendash/screens/settings/widgets.dart';

void main() {
  const channel = MethodChannel('in.abhijithvijayan.opendash.platform');

  testWidgets('reading the off setting does not enable protection', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final writes = <bool>[];
    var enabled = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cellFirewallSetEnabled') {
        enabled = call.arguments as bool;
        writes.add(enabled);
      }
      return {'supported': true, 'enabled': enabled, 'active': false, 'error': null};
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CellFirewallPanel())));
    await tester.pump();
    expect(tester.widget<ToggleRow>(find.byKey(const ValueKey('cell-firewall-toggle'))).value, isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(writes, isEmpty);
    // Only an explicit toggle sends the enable operation to Android.
    tester.widget<ToggleRow>(find.byKey(const ValueKey('cell-firewall-toggle'))).onChanged!(true);
    await tester.pump();
    expect(writes, [true]);
    expect(find.text('Applying protection…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('unsupported profiles do not offer the toggle', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async =>
        {'supported': false, 'enabled': false, 'active': false, 'error': null});
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CellFirewallPanel())));
    await tester.pump();
    expect(find.byKey(const ValueKey('cell-firewall-toggle')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
