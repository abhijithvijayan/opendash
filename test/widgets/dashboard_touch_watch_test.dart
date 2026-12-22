import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/touch_watch.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';

void main() {
  testWidgets('canvas input counts a drag and cancellation in one coordinate-free summary', (tester) async {
    await Dash.boot(tester, profiles[1], theme: classicTheme);
    final log = AnalyticsLogger.instance;
    final before = log.recent('touch', 'canvas_input').length;
    final drag = await tester.startGesture(const Offset(5, 45));
    await drag.moveBy(const Offset(40, 0));
    await drag.cancel();
    await tester.tapAt(const Offset(5, 45));
    await tester.pump(const Duration(seconds: 2));
    final rows = log.recent('touch', 'canvas_input');
    expect(rows, hasLength(before + 1));
    expect(rows.last['data'], {
      'downs': 2, 'moves': 1, 'ups': 1, 'cancels': 1,
      'first_uptime_ms': isA<int>(), 'last_uptime_ms': isA<int>(),
    });
    await tester.pump(const Duration(seconds: 3));
    expect(log.recent('touch', 'canvas_input'), hasLength(rows.length));
  });

  testWidgets('taps on the Classic dashboard background reach the touch watch', (tester) async {
    final dash = await Dash.boot(tester, profiles[1], theme: classicTheme);
    // Empty dashboard background below the status strip on the 800×480 display.
    const background = Offset(5, 45);
    for (final state in [VehicleState.parked, VehicleState.ready]) {
      dash.vehicle.setVehicleState(state);
      await dash.settle();
      for (var i = 0; i < TouchWatch.missesToTell; i++) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'in.abhijithvijayan.opendash.touch',
          const StandardMethodCodec().encodeMethodCall(const MethodCall('native_down', {})),
          (_) {},
        );
        await tester.tapAt(background);
        await tester.pump(const Duration(milliseconds: 750));
      }
      await tester.pump(TouchWatch.answerWithin);
      expect(dash.container.read(touchWatchProvider), isNull, reason: state.name);
    }
  });
}
