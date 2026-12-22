import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/touch_watch.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/screens/locked/locked_screen.dart';

import '../conformance/support.dart';

class FakeBridge implements TouchWatchBridge {
  void Function(String, Map<Object?, Object?>)? handler;
  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? h) => handler = h;
  @override
  void askScreens() {}
}

/// The touch notice (and a toast, in the same place) covers nothing the
/// rider reads or would tap once touch is back: on the lock screen not the
/// PIN keys, the dots or the clock (in the heading's place), on the dashboard (in the status strip) not the
/// theme's keys.
void main() {
  setUpAll(loadDashFonts);

  late ProviderContainer c;

  Future<Rect> notice(WidgetTester tester, String theme, {required bool locked}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bridge = FakeBridge();
    await tester.pumpWidget(ProviderScope(
      overrides: [chosenSkinProvider.overrideWithValue(themeById(theme)), touchWatchBridgeProvider.overrideWithValue(bridge)],
      child: const OpenDashApp(),
    ));
    c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier).setLocked(locked);
    await tester.pump(const Duration(seconds: 6));
    bridge.handler!('screens', {'count': 1});
    bridge.handler!('screens', {'count': 0});
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    return tester.getRect(find.byKey(const ValueKey('touch-lost')));
  }

  for (final theme in themeRegistry) {
    testWidgets('${theme.id}: on the lock screen, clear of the keypad and the clock', (tester) async {
      final r = await notice(tester, theme.id, locked: true);
      for (final digit in ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9']) {
        for (final e in find.text(digit).evaluate()) {
          expect(r.overlaps(tester.getRect(find.byWidget(e.widget))), isFalse, reason: 'key $digit');
        }
      }
      // In the heading's place over the keypad, clear of the dots.
      final keys = tester.getRect(find.byType(Keypad));
      expect((r.center.dx - keys.center.dx).abs(), lessThan(1), reason: 'centred over the keypad');
      expect(r.width, lessThanOrEqualTo(LockedScreen.messageWidth));
      expect(r.bottom, lessThanOrEqualTo(tester.getRect(find.byType(PinDots)).top - 24 + 0.5));
      expect(tester.widget<AnimatedOpacity>(find.ancestor(of: find.byKey(const ValueKey('lock-heading')), matching: find.byType(AnimatedOpacity)).first).opacity, 0, reason: 'the heading gives way');
      await tester.pump(const Duration(seconds: 25));
    });

    testWidgets('${theme.id}: on the dashboard, clear of the keys', (tester) async {
      final r = await notice(tester, theme.id, locked: false);
      for (final key in ['apps-key', 'settings-key', 'shortcut-key', 'dash-trunk', 'apex-media']) {
        for (final e in find.byKey(ValueKey(key)).evaluate()) {
          expect(r.overlaps(tester.getRect(find.byWidget(e.widget))), isFalse, reason: key);
        }
      }
      await tester.pump(const Duration(seconds: 25));
    });
  }

  group('after 20 s the notice says what to do', () {
    setUp(AnalyticsLogger.instance.resetForTest);

    testWidgets('on the lock screen: try restarting', (tester) async {
      await notice(tester, 'classic', locked: true);
      expect(find.text("Touch isn't working. Try restarting the scooter"), findsNothing);
      await tester.pump(const Duration(seconds: 19));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Touch isn't working. Try restarting the scooter"), findsOneWidget);
      expect(AnalyticsLogger.instance.recent('touch', 'hint').single['data'], containsPair('where', 'lock'));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('on the dashboard only once stopped, and the log says whether a lock came first', (tester) async {
      await notice(tester, 'apex', locked: false);
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setSideStand(false)
        ..setSpeed(30);
      await tester.pump(const Duration(seconds: 21));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Touch isn't working. Lock, or restart"), findsNothing);
      c.read(vehicleProvider.notifier).setSpeed(0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Touch isn't working. Lock, or restart"), findsOneWidget);
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 1));
      (c.read(touchWatchBridgeProvider) as FakeBridge).handler!('screens', {'count': 1});
      await tester.pump(const Duration(milliseconds: 300));
      final back = AnalyticsLogger.instance.recent('touch', 'back').single['data'] as Map;
      expect(back['hinted'], isTrue);
      expect(back['locked_while_lost'], isTrue);
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
