import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';

// The charge flow on Cockpit's charging face animates only while a charge is
// going in. From PR #10 it repeated from the first frame, redrawing both
// chevrons 60 times a second through a finished charge, all night.
void main() {
  setUpAll(loadDashFonts);

  testWidgets('the flow runs while charging and stops when the charge is done or waiting', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: themeById('cockpit'));
    d.vehicle
      ..setBattery(42)
      ..setCharging(true);
    await d.settle();
    expect(find.byKey(const ValueKey('cockpit-charging')), findsOneWidget);
    expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0), reason: 'charging: the flow runs');

    for (final idle in [ChargingState.complete, ChargingState.notCharging, ChargingState.initializing]) {
      d.vehicle.setChargerState(idle);
      await d.settle();
      await tester.pump(const Duration(seconds: 1));
      expect(SchedulerBinding.instance.transientCallbackCount, 0, reason: '$idle: nothing animates');
      d.vehicle.setChargerState(ChargingState.charging);
      await d.settle();
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0), reason: 'charging again after $idle');
    }
  });
}
