import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/hotspot_state.dart';
import 'package:opendash/state/passcode_gate.dart';

/// The scooter's hotspot: switched from the quick shade's card (and from
/// the strip's icon, which shows only while it is on and opens the shade); a long press opens
/// Android's hotspot page behind the passcode.
void main() {
  late ProviderContainer container;
  late MockPlatformService platform;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(() => AnalyticsLogger.instance.resetForTest());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpApp(WidgetTester tester) async {
    platform = MockPlatformService();
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServiceProvider.overrideWithValue(platform)],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    container.read(vehicleProvider.notifier).setLocked(false);
    container.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await settle(tester);
  }

  bool hotspot() => container.read(vehicleProvider).hotspotOn;

  /// What the shade card's tap runs.
  Future<void> tapCard(WidgetTester tester) async {
    await container.read(hotspotProvider.notifier).toggle('quick_shade');
    await settle(tester);
  }

  testWidgets('the strip shows it only while on: the card switches it on; a tap on the icon opens the shade, never switches it off', (tester) async {
    await pumpApp(tester);
    expect(hotspot(), isFalse);
    expect(k('status-hotspot'), findsNothing);
    await tapCard(tester);
    expect(platform.hotspotSwitches, [true]);
    expect(hotspot(), isTrue);
    expect(k('status-hotspot'), findsOneWidget);
    await tester.tap(k('status-hotspot'));
    await settle(tester);
    // 2026-12-06 audit R9: a tap switched it off at once, with no undo.
    expect(platform.hotspotSwitches, [true]);
    expect(hotspot(), isTrue);
    expect(k('shade-hotspot').hitTestable(), findsOneWidget);
    expect(platform.systemPages, isEmpty);
    await tester.tap(k('shade-hotspot'));
    await settle(tester);
    expect(platform.hotspotSwitches, [true, false]);
    expect(hotspot(), isFalse);
    expect(k('status-hotspot'), findsNothing);
    expect(AnalyticsLogger.instance.recent('hotspot', 'toggle').last['data'],
        allOf(containsPair('on', false), containsPair('from', 'quick_shade'), containsPair('result', 'ok')));
  });

  testWidgets('without the access it is asked for, then the switch goes ahead', (tester) async {
    await pumpApp(tester);
    platform.writeSettings = false;
    await tapCard(tester);
    final request = container.read(accessProvider).request;
    expect(request?.accesses, [Access.hotspot]);
    expect(hotspot(), isFalse);
    await container.read(accessProvider.notifier).allow();
    await settle(tester);
    expect(platform.writeSettings, isTrue);
    expect(platform.hotspotSwitches, [true, true]);
    expect(hotspot(), isTrue);
  });

  testWidgets('"Not now" decides only that tap: the next one asks again', (tester) async {
    await pumpApp(tester);
    platform.writeSettings = false;
    for (var i = 0; i < 2; i++) {
      await tapCard(tester);
      expect(container.read(accessProvider).request?.accesses, [Access.hotspot]);
      container.read(accessProvider.notifier).done();
      await settle(tester);
    }
    expect(hotspot(), isFalse);
    expect(platform.systemPages, isEmpty);
  });

  testWidgets('granted and still refused for it: the page, not the prompt again', (tester) async {
    await pumpApp(tester);
    platform.writeSettings = false;
    await tapCard(tester);
    // The grant is reported, yet the switch still says no access.
    platform.writeSettings = true;
    platform.hotspotResult = HotspotSwitch.noAccess;
    container.read(accessProvider.notifier).done();
    await settle(tester);
    await container.read(hotspotProvider.notifier).toggle('test', retry: true);
    await settle(tester);
    expect(container.read(accessProvider).request, isNull);
    expect(container.read(passcodeGateProvider).open, isTrue);
  });

  testWidgets("refused by Android: its hotspot page, behind the passcode", (tester) async {
    await pumpApp(tester);
    platform.hotspotResult = HotspotSwitch.failed;
    await tapCard(tester);
    expect(hotspot(), isFalse);
    expect(container.read(passcodeGateProvider).open, isTrue);
  });

  testWidgets('a long press on the icon asks the passcode for the hotspot page', (tester) async {
    await pumpApp(tester);
    container.read(vehicleProvider.notifier).setHotspot(true);
    await settle(tester);
    await tester.longPress(k('status-hotspot'));
    await settle(tester);
    expect(platform.hotspotSwitches, isEmpty);
    expect(container.read(passcodeGateProvider).open, isTrue);
  });

  testWidgets('refused while riding', (tester) async {
    await pumpApp(tester);
    container.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    container.read(vehicleProvider.notifier).setSpeed(30);
    await settle(tester);
    await container.read(hotspotProvider.notifier).toggle('test');
    await settle(tester);
    expect(platform.hotspotSwitches, isEmpty);
  });
}
