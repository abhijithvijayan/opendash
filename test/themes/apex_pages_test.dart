// Apex's panel pages and charging face, from hrishiuttekar's Apex port
// (feat/apex-layout: ApexPerformancePage, ApexTodayPage, the charging
// panel), on the theme engine: the theme draws, core decides.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/themes/engine/theme_api.dart';

import '../conformance/support.dart';
import '../helpers/apex.dart';

Future<ProviderContainer> boot(WidgetTester tester, {DashSkin? theme}) async {
  theme ??= apexTheme;
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(overrides: [chosenSkinProvider.overrideWithValue(theme)], child: const OpenDashApp()));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  return c;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

String text(String key) => (find.byKey(ValueKey(key)).evaluate().single.widget as Text).data!;
Finder key(String k) => find.byKey(ValueKey(k));

Future<void> swipeLeft(WidgetTester tester, String pager) async {
  await tester.drag(key(pager), const Offset(-300, 0));
  await settle(tester);
}

void main() {
  setUpAll(loadDashFonts);

  testWidgets('the panel turns from battery to performance to today, by swipe and by dot', (tester) async {
    await boot(tester);
    expect(key('apex-soc'), findsOneWidget);
    await swipeLeft(tester, 'apex-panel');
    expect(key('apex-perf-power'), findsOneWidget);
    expect(key('apex-soc'), findsNothing);
    await tester.tap(key('apex-panel-dot-2'));
    await settle(tester);
    expect(key('apex-today-ride'), findsOneWidget);
    await tester.tap(key('apex-panel-dot-0'));
    await settle(tester);
    expect(key('apex-soc'), findsOneWidget);
  });

  testWidgets('pages turn on the move, as Classic\'s do', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(40);
    await settle(tester);
    await swipeLeft(tester, 'apex-panel');
    expect(key('apex-perf-power'), findsOneWidget);
  });

  testWidgets('performance: the controller asleep reads a dash, not 0', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.parked)
      ..setMcuTemp(0);
    await tester.tap(key('apex-panel-dot-1'));
    await settle(tester);
    expect(text('apex-temp-controller'), '—');
    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.ready)
      ..setMcuTemp(61);
    await settle(tester);
    expect(text('apex-temp-controller'), '61');
  });

  testWidgets('today: this ride and today are labelled apart', (tester) async {
    await boot(tester);
    await tester.tap(key('apex-panel-dot-2'));
    await settle(tester);
    expect(find.text('THIS RIDE'), findsOneWidget);
    expect(find.text('TODAY'), findsWidgets);
  });

  testWidgets('charging: Apex draws its own face, Classic keeps its screen', (tester) async {
    final c = await boot(tester);
    c.read(chargingPercentDecimalProvider.notifier).set(true);
    c.read(vehicleProvider.notifier).setCharging(true);
    await settle(tester);
    expect(key('apex-charging'), findsOneWidget);
    expect(key('charge-label'), findsNothing);
    // The scooter's precise level, cut to a tenth: the decimal shares the
    // number's style, with only the percent sign kept small.
    final raw = c.read(vehicleProvider).rawBatterySoc;
    expect(text('apex-hero'), '${raw.floor()}');
    expect(text('apex-charge-tenth'), '.${(raw * 10).floor() % 10}');
    expect(text('apex-charge-percent'), '%');
    final wholeStyle = tester.widget<Text>(key('apex-hero')).style!;
    final tenthStyle = tester.widget<Text>(key('apex-charge-tenth')).style!;
    final percentStyle = tester.widget<Text>(key('apex-charge-percent')).style!;
    expect(tenthStyle.fontSize, wholeStyle.fontSize);
    expect(tenthStyle.fontFamily, wholeStyle.fontFamily);
    expect(tenthStyle.color, wholeStyle.color);
    expect(percentStyle.fontSize, 36);
    expect(find.descendant(of: key('apex-charging'), matching: find.text('CHARGING')), findsOneWidget,
        reason: 'the badge says it; the status line under the band does not repeat it');
    expect(text('apex-charge-status'), isNot(contains('CHARGING')));
    c.read(vehicleProvider.notifier).setChargerState(ChargingState.notCharging);
    await settle(tester);
    expect(text('apex-charge-status'), contains('NOT CHARGING'), reason: 'a status that says more still shows');
  });

  testWidgets('Classic\'s charging screen is unchanged', (tester) async {
    final c = await boot(tester, theme: classicTheme);
    c.read(vehicleProvider.notifier).setCharging(true);
    await settle(tester);
    expect(key('charge-label'), findsOneWidget);
    expect(key('apex-charging'), findsNothing);
  });

  testWidgets('the time to full shows only while charging', (tester) async {
    final c = await boot(tester);
    final n = c.read(vehicleProvider.notifier)..setBattery(42);
    n.setCharging(true);
    await settle(tester);
    expect(key('apex-charge-full'), findsOneWidget);
    n.setChargerState(ChargingState.initializing);
    await settle(tester);
    expect(key('apex-charge-full'), findsNothing);
    n.setChargerState(ChargingState.complete);
    await settle(tester);
    expect(key('apex-charge-full'), findsNothing);
  });

  testWidgets('the limit opens core\'s popup on a hyper charger only, and never over the lock screen', (tester) async {
    final c = await boot(tester);
    final n = c.read(vehicleProvider.notifier)..setCharging(true);
    await settle(tester);
    // A home charger does not stop at a limit: nothing to edit.
    expect(key('charge-limit-key'), findsNothing);
    expect(c.read(chargeLimitPopupProvider), isFalse);
    n.setHyperCharger(true);
    await settle(tester);
    await tester.tap(key('charge-limit-key'));
    await settle(tester);
    expect(key('charge-limit-popup'), findsOneWidget);
    n.setLocked(true);
    await tester.pump(const Duration(seconds: 3));
    expect(key('charge-limit-popup'), findsNothing);
  });

  testWidgets('the history page lists the sessions core keeps', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier).setCharging(true);
    await settle(tester);
    await tester.tap(key('apex-charge-panel-dot-2'));
    await settle(tester);
    expect(key('apex-history-0'), findsOneWidget);
  });

  testWidgets('an alert banner draws over the charging face', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier)
      ..setCharging(true)
      ..setFault(true);
    await settle(tester);
    final banner = key('alert-banner');
    expect(banner, findsOneWidget);
    final hits = tester.hitTestOnBinding(tester.getCenter(banner)).path.map((e) => e.target).toList();
    final bannerBox = tester.renderObject(banner);
    final faceBox = tester.renderObject(key('apex-charging'));
    expect(hits.indexOf(bannerBox), isNonNegative);
    final face = hits.indexOf(faceBox);
    expect(face == -1 || hits.indexOf(bannerBox) < face, isTrue);
  });
}
