import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/touch_watch.dart';
import 'package:opendash/widgets/overlays/toast_overlay.dart';

class FakeBridge implements TouchWatchBridge {
  void Function(String, Map<Object?, Object?>)? handler;
  int asked = 0;

  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? h) => handler = h;

  @override
  void askScreens() => asked++;

  void send(String method, [Map<Object?, Object?> args = const {}]) => handler!(method, args);
}

void main() {
  late FakeBridge bridge;
  late ProviderContainer c;

  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    bridge = FakeBridge();
    c = ProviderContainer(overrides: [
      touchWatchBridgeProvider.overrideWithValue(bridge),
    ]);
    c.read(touchWatchProvider);
  });
  tearDown(() => c.dispose());

  TouchWatch watch() => c.read(touchWatchProvider.notifier);

  test('asks Android for the touchscreens once it listens', () {
    expect(bridge.asked, 1);
  });

  testWidgets('fingers Android saw and the dashboard did not, three in a row, are told and logged', (tester) async {
    for (var i = 0; i < 2; i++) {
      bridge.send('native_down');
      await tester.pump(const Duration(milliseconds: 1100));
    }
    expect(c.read(touchWatchProvider), isNull);
    bridge.send('native_down');
    await tester.pump(const Duration(milliseconds: 1100));
    expect(c.read(touchWatchProvider), TouchLoss.notReachingDashboard);
    expect(AnalyticsLogger.instance.recent('touch', 'lost').single['data'], containsPair('why', 'notReachingDashboard'));
    watch().dashboardTouched();
    expect(c.read(touchWatchProvider), isNull);
    expect(AnalyticsLogger.instance.recent('touch', 'back'), hasLength(1));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a finger both saw is no miss, in either order', (tester) async {
    for (var i = 0; i < 5; i++) {
      if (i.isEven) {
        watch().dashboardTouched();
        bridge.send('native_down');
      } else {
        bridge.send('native_down');
        await tester.pump(const Duration(milliseconds: 300));
        watch().dashboardTouched();
      }
      await tester.pump(const Duration(milliseconds: 1100));
    }
    expect(c.read(touchWatchProvider), isNull);
    expect(AnalyticsLogger.instance.recent('touch', 'lost'), isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a touchscreen that was there and stays gone 3 s is told; it coming back clears it', (tester) async {
    bridge.send('screens', {'count': 1, 'why': 'start'});
    bridge.send('screens', {'count': 0, 'why': 'removed'});
    await tester.pump(const Duration(seconds: 2));
    expect(c.read(touchWatchProvider), isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(c.read(touchWatchProvider), TouchLoss.screenGone);
    final lost = AnalyticsLogger.instance.recent('touch', 'lost').single['data'] as Map;
    expect(lost['why'], 'screenGone');
    expect(lost['cause'], 'removed');
    bridge.send('screens', {'count': 1, 'why': 'added'});
    expect(c.read(touchWatchProvider), isNull);
    expect(AnalyticsLogger.instance.recent('touch', 'back').single['data'], containsPair('why', 'screenGone'));
    await tester.pump(const Duration(seconds: 25));
  });

  testWidgets("the boot's moment without a touchscreen says nothing", (tester) async {
    bridge.send('screens', {'count': 1, 'why': 'start'});
    bridge.send('screens', {'count': 0, 'why': 'removed'});
    await tester.pump(const Duration(milliseconds: 600));
    bridge.send('screens', {'count': 1, 'why': 'added'});
    await tester.pump(const Duration(seconds: 5));
    expect(c.read(touchWatchProvider), isNull);
    expect(AnalyticsLogger.instance.recent('touch', 'lost'), isEmpty);
  });

  testWidgets('a busy touch controller with nothing reaching the window is told, until a touch arrives', (tester) async {
    bridge.send('irq_without_touch', {'irq_per_s': 80});
    expect(c.read(touchWatchProvider), TouchLoss.notReachingApp);
    expect(AnalyticsLogger.instance.recent('touch', 'lost').single['data'], containsPair('irq_per_s', 80));
    bridge.send('irq_ok');
    expect(c.read(touchWatchProvider), isNull);
    bridge.send('irq_without_touch', {'irq_per_s': 60});
    watch().dashboardTouched();
    expect(c.read(touchWatchProvider), isNull);
    await tester.pump(const Duration(seconds: 25));
  });

  test('a head unit that never lists a touchscreen gets no notice', () {
    bridge.send('screens', {'count': 0, 'why': 'start'});
    bridge.send('screens', {'count': 0, 'why': 'asked'});
    expect(c.read(touchWatchProvider), isNull);
  });

  testWidgets('the notice is the message shown, over any toast, until touch is back', (tester) async {
    final sub = c.listen(shownMessageProvider, (_, _) {});
    expect(sub.read(), isNull);
    bridge.send('screens', {'count': 1});
    bridge.send('screens', {'count': 0});
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sub.read()?.message, ToastOverlay.touchLostMessage(TouchLoss.screenGone));
    expect(sub.read()?.id, ToastOverlay.touchLostId);
    bridge.send('screens', {'count': 1});
    await tester.pump(const Duration(seconds: 1));
    expect(sub.read(), isNull);
    sub.close();
  });
}
