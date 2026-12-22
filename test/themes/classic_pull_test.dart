// Classic's quick controls pulled down from the top (owner, 2026-11-30):
// core's full shade at a stop, the strip on the move, the column under a
// banner, hung under the tell-tale row, which stays drawn above it.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import '../conformance/support.dart';
import 'package:opendash/state/backup_controls.dart';

Future<ProviderContainer> boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(overrides: [chosenSkinProvider.overrideWithValue(classicTheme)], child: const OpenDashApp()));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
  await settle(tester);
  return c;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> pull(WidgetTester tester) async {
  await tester.flingFrom(const Offset(640, 20), const Offset(0, 120), 1000);
  await settle(tester);
}

Finder k(String key) => find.byKey(ValueKey(key));

/// Every tell-tale that raises no banner of its own, and the right signal.
void lightEverything(ProviderContainer c) {
  c.read(vehicleProvider.notifier)
    ..setCruise(CruiseMode.standby)
    ..setHillHold(true)
    ..setApb(true)
    ..setRegenNotification(true)
    ..setTakeMeHome(true)
    ..setAutoTurnOff(true)
    ..setTurnRight(true);
}

const telltales = ['tt-cruise', 'tt-hillHold', 'tt-apb', 'tt-regen', 'tt-takeMeHome', 'tt-autoTurnOff'];

/// Every lit tell-tale is drawn, takes its own tap over the open shade, and
/// nothing of the shade lies on it.
void expectTelltalesClear(WidgetTester tester, List<String> lit, List<String> shade) {
  final row = tester.getRect(k('telltale-strip-position'));
  for (final t in lit) {
    expect(k(t).hitTestable(), findsOneWidget, reason: '$t above the shade');
    final r = tester.getRect(k(t));
    for (final s in shade) {
      if (k(s).evaluate().isEmpty) continue;
      expect(tester.getRect(k(s)).overlaps(r.deflate(0.5)), isFalse, reason: '$s over $t');
    }
  }
  for (final s in shade) {
    if (k(s).evaluate().isEmpty) continue;
    expect(tester.getRect(k(s)).top, greaterThanOrEqualTo(row.bottom - 0.5), reason: '$s under the tell-tale row');
  }
}

const fullShade = ['shade-clock', 'shade-date', 'shade-battery', 'ctl-hazard', 'ctl-beam', 'ctl-restart', 'shade-wifi', 'shade-hotspot', 'shade-bt', 'shade-appearance', 'shade-updates', 'shade-brightness'];
const strip = ['ctl-hazard', 'ctl-beam', 'ctl-brightness'];

void main() {
  // These tests are about the beam key, a backup control that is off by default.
  setUp(() => BackupControls.debugInitial = {BackupControl.highBeam});
  tearDown(() => BackupControls.debugInitial = null);
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);

  testWidgets('no right-edge handle and no edge swipe: a swipe in from the right opens nothing', (tester) async {
    final c = await boot(tester);
    expect(k('ctl-handle'), findsNothing);
    expect(k('ctl-edge'), findsNothing);
    await tester.flingFrom(const Offset(1270, 400), const Offset(-200, 0), 1500);
    await settle(tester);
    expect(c.read(controlPanelOpenProvider), isFalse);
  });

  testWidgets('a pull down from the top opens the full shade at a stop, under the status strip, logged', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier).setLowBeam(true);
    await pull(tester);
    expect(c.read(controlPanelOpenProvider), isTrue);
    expect(AnalyticsLogger.instance.recent('ui', 'swipe').last['data'], containsPair('from', 'top'));
    expect(k('quick-shade'), findsOneWidget);
    for (final key in ['ctl-hazard', 'ctl-beam', 'ctl-restart', 'shade-wifi', 'shade-hotspot', 'shade-bt', 'shade-appearance', 'shade-updates', 'shade-brightness-slider', 'shade-auto']) {
      expect(k(key).hitTestable(), findsOneWidget, reason: key);
    }
    expect(tester.getRect(k('quick-shade')).top, greaterThanOrEqualTo(StatusBar.height));
    // Classic's look: Archivo, the live accent.
    expect((k('shade-clock').evaluate().single.widget as Text).style!.fontFamily, 'Archivo');
    await tester.tapAt(const Offset(640, 700));
    await settle(tester);
    expect(c.read(controlPanelOpenProvider), isFalse);
  });

  testWidgets('at a stop the shade hangs under the tell-tale row, which stays drawn above it', (tester) async {
    final c = await boot(tester);
    lightEverything(c);
    c.read(vehicleProvider.notifier).setLowBeam(true);
    await settle(tester);
    await pull(tester);
    expectTelltalesClear(tester, telltales, fullShade);
    // A tap on a tell-tale names it, as ever, and leaves the shade open.
    await tester.tap(k('tt-cruise'));
    await settle(tester);
    expect(c.read(controlPanelOpenProvider), isTrue);
  });

  testWidgets('on the move: the strip, under every lit tell-tale, clear of the speed and the turn signals', (tester) async {
    final c = await boot(tester);
    lightEverything(c);
    c.read(vehicleProvider.notifier)
      ..setLowBeam(true)
      ..setSideStand(false)
      ..setSpeed(52);
    await settle(tester);
    await pull(tester);
    expect(k('quick-shade-strip'), findsOneWidget);
    expect(k('quick-shade'), findsNothing);
    for (final key in strip) {
      expect(k(key).hitTestable(), findsOneWidget, reason: key);
    }
    expectTelltalesClear(tester, telltales, strip);
    final bar = tester.getRect(k('quick-shade-strip'));
    for (final key in ['speed-numeral', 'speed-unit', 'turn-left', 'turn-right']) {
      expect(bar.overlaps(tester.getRect(k(key)).deflate(0.5)), isFalse, reason: key);
    }
  });

  testWidgets('on the move under an alert: the column at the right, under the banner, tell-tales and speed in view', (tester) async {
    final c = await boot(tester);
    lightEverything(c);
    c.read(vehicleProvider.notifier)
      ..setLowBeam(true)
      ..setSideStand(false)
      ..setSpeed(52)
      ..setBrakeWorn(true)
      ..setFault(true)
      ..setFaultCode('P0A1F');
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    c.read(controlPanelOpenProvider.notifier).open();
    await settle(tester);
    final banner = tester.getRect(k('alert-banner'));
    final column = tester.getRect(k('quick-shade-strip'));
    expect(column.top, greaterThanOrEqualTo(banner.bottom - 1));
    expect(k('alert-banner').hitTestable(), findsOneWidget);
    expectTelltalesClear(tester, [...telltales, 'tt-brakeWorn'], strip);
    for (final key in ['speed-numeral', 'speed-unit']) {
      expect(column.overlaps(tester.getRect(k(key)).deflate(0.5)), isFalse, reason: key);
    }
    for (final key in strip) {
      expect(tester.getSize(k(key)).height, greaterThanOrEqualTo(80), reason: key);
    }
  });

  testWidgets('on the charging screen the shade pulls from the top too, with no tell-tale row to clear', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier).setCharging(true);
    await settle(tester);
    await settle(tester);
    await pull(tester);
    expect(c.read(controlPanelOpenProvider), isTrue);
    expect(k('ctl-handle'), findsNothing);
    expect(k('shade-clock').hitTestable(), findsOneWidget);
    expect(k('ctl-hazard'), findsNothing);
  });
}
