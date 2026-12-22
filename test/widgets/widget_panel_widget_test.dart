import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/widgets/gauges/battery_ring.dart';
import 'package:opendash/widgets/panel/rpm_gauge.dart';
import 'package:opendash/widgets/panel/trip_icons.dart';
import 'package:opendash/widgets/panel/trip_stats_page.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(
      tester.element(find.byType(OpenDashApp)),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    // The unlock raises the handlebar hint; let it expire before tapping.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> swipeLeft(WidgetTester tester) async {
    await tester.fling(find.byType(PageView), const Offset(-90, 0), 700);
    await settle(tester);
  }

  // HHMIS sends rpm / 100; the page shows real rpm.
  testWidgets('the motor page shows real rpm from the live value', (
    tester,
  ) async {
    await pumpApp(tester);
    await swipeLeft(tester);
    expect(tester.widget<Text>(k('rpm-value')).data, '0');
    // Setting off from PARK brings the battery back; turned to again on the move.
    v().setSpeed(100);
    await settle(tester);
    expect(container.read(widgetPageProvider), 0);
    container.read(widgetPageProvider.notifier).set(1);
    await settle(tester);
    expect(container.read(vehicleProvider).rpm, 31);
    expect(tester.widget<Text>(k('rpm-value')).data, '3,100');
    expect(tester.widget<RpmGauge>(find.byType(RpmGauge)).rpm, 3100);
  });

  // Audit 2026-11-29: stock sends one decimal and it was rounded away.
  testWidgets('today\'s distance shows one decimal under 100 km', (tester) async {
    await pumpApp(tester);
    container.read(widgetPageProvider.notifier).set(2);
    v().state = container.read(vehicleProvider).copyWith(dailyDistance: 12.8);
    await settle(tester);
    expect(find.descendant(of: k('trip-today-km'), matching: find.text('12.8')), findsOneWidget);
    v().state = container.read(vehicleProvider).copyWith(dailyDistance: 123.4);
    await settle(tester);
    expect(find.descendant(of: k('trip-today-km'), matching: find.text('123')), findsOneWidget);
  });

  // Audit 2026-11-29: both Gen 3 scooters send the day's efficiency as a
  // 3-character zero, and the row never showed.
  test('Wh/km: the scooter\'s figure when it sends one, else ours over a day of 1 km or more', () {
    expect(shownEfficiency(scooter: 42.5, kwhToday: 0.9, todayKm: 18.4), 42.5);
    expect(shownEfficiency(scooter: 0, kwhToday: 0.39, todayKm: 7.8), closeTo(50, 1e-9));
    expect(shownEfficiency(scooter: 0, kwhToday: 0.39, todayKm: 0.9), 0, reason: 'too short to mean anything');
    expect(shownEfficiency(scooter: 0, kwhToday: 0, todayKm: 7.8), 0);
  });

  testWidgets('the Wh/km row shows on a scooter that sends no efficiency', (tester) async {
    await pumpApp(tester);
    container.read(widgetPageProvider.notifier).set(2);
    v().state = container.read(vehicleProvider).copyWith(rideEfficiency: 0, energyUsed: 0.39, dailyDistance: 7.8);
    await settle(tester);
    expect(find.descendant(of: k('efficiency'), matching: find.text('50')), findsOneWidget);
  });

  // 2026-11-28: the scooter's "range regenerated today" (4.9 km, as the Ola
  // app showed it) was drawn as "kWh regen" beside "kWh used".
  testWidgets('the trip page says which figures are this ride and which are today', (tester) async {
    await pumpApp(tester);
    container.read(widgetPageProvider.notifier).set(2);
    container.read(vehicleProvider.notifier).state = container
        .read(vehicleProvider)
        .copyWith(
          rideDistanceKm: 12.3,
          dailyDistance: 18,
          regenRangeKm: 4.94,
          rideEfficiency: 30,
          ecoDistance: 0.2,
          normalDistance: 1.1,
          sportDistance: 9.96,
          hyperDistance: 12.6,
        );
    await settle(tester);

    final order = [
      find.text('This ride'),
      k('trip-this-ride'),
      find.text('Today'),
      k('trip-today-km'),
      k('trip-top'),
      k('trip-avg'),
      k('trip-energy'),
      k('trip-regen'),
      k('efficiency'),
      find.text('By mode'),
      k('mode-bar-eco'),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        tester.getRect(order[i]).top,
        greaterThanOrEqualTo(tester.getRect(order[i - 1]).bottom),
        reason: 'item $i sits under item ${i - 1}',
      );
    }
    String unit(String id) => tester
        .widgetList<Text>(find.descendant(of: k(id), matching: find.byType(Text)))
        .last
        .data!;
    expect(unit('trip-this-ride'), 'km');
    expect(unit('trip-today-km'), 'km');
    expect(unit('trip-regen'), 'km regen');
    expect(unit('efficiency'), 'Wh/km');
    expect(
      find.descendant(of: k('trip-regen'), matching: find.text('4.9')),
      findsOneWidget,
    );
    TripGlyph glyph(String id) => tester
        .widget<TripStatIcon>(
          find.descendant(of: k(id), matching: find.byType(TripStatIcon)),
        )
        .glyph;
    expect(
      {glyph('trip-energy'), glyph('trip-regen'), glyph('efficiency')}.length,
      3,
      reason: 'used, regenerated and Wh/km each have a glyph of their own',
    );

    String modeKm(String mode) => unit('mode-bar-$mode');
    expect(modeKm('eco'), '0.2 km');
    expect(modeKm('normal'), '1.1 km');
    expect(modeKm('sport'), '10 km');
    expect(modeKm('hyper'), '13 km');
  });

  testWidgets('widget pages wrap in both directions', (tester) async {
    await pumpApp(tester);
    expect(find.byType(WidgetPanel), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WidgetPanel),
        matching: find.byType(BatteryRing),
      ),
      findsOneWidget,
    );
    expect(k('range-caption'), findsOneWidget);
    expect(container.read(widgetPageProvider), 0);

    await swipeLeft(tester);
    expect(container.read(widgetPageProvider), 1);
    expect(find.byType(RpmGauge), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WidgetPanel),
        matching: find.text('Torque'),
      ),
      findsOneWidget,
    );

    expect(k('motor-temp'), findsOneWidget);

    await swipeLeft(tester);
    expect(container.read(widgetPageProvider), 2);
    container.read(vehicleProvider.notifier).state = container
        .read(vehicleProvider)
        .copyWith(rideDistanceKm: 12.3);
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('trip-this-ride')),
        matching: find.text('12.3'),
      ),
      findsOneWidget,
    );
    expect(find.text('By mode'), findsOneWidget);
    expect(find.text('km regen'), findsOneWidget);
    expect(k('mode-bar-hyper'), findsOneWidget);

    await swipeLeft(tester);
    expect(
      container.read(widgetPageProvider),
      0,
      reason: 'the last page wraps to the battery page',
    );
    expect(
      find.descendant(
        of: find.byType(WidgetPanel),
        matching: find.byType(BatteryRing),
      ),
      findsOneWidget,
    );

    await tester.fling(find.byType(PageView), const Offset(90, 0), 700);
    await settle(tester);
    expect(
      container.read(widgetPageProvider),
      2,
      reason: 'the first page wraps back to trip stats',
    );
  });

  testWidgets('page resets to the battery ring when the scooter locks', (
    tester,
  ) async {
    await pumpApp(tester);
    await swipeLeft(tester);
    expect(container.read(widgetPageProvider), 1);
    v().setCharging(true);
    await settle(tester);
    expect(container.read(widgetPageProvider), 1);
    v().setCharging(false);
    await settle(tester);
    v().setLocked(true);
    await tester.pump();
    expect(container.read(widgetPageProvider), 0);
    v().setLocked(false);
    await settle(tester);
    expect(
      find.descendant(
        of: find.byType(WidgetPanel),
        matching: find.byType(BatteryRing),
      ),
      findsOneWidget,
    );
  });

  testWidgets('dots follow the page', (tester) async {
    await pumpApp(tester);
    // The dot visual is an AnimatedContainer inside the tappable
    // GestureDetector, so the dots are tappable.
    AnimatedContainer dot(int i) => tester.widget<AnimatedContainer>(
      find.descendant(
        of: k('dot-$i'),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(dot(0).constraints?.maxWidth ?? 10, 10);
    await swipeLeft(tester);
    final active = tester.widget<PageDots>(find.byType(PageDots)).active;
    expect(active, 1);
  });

  testWidgets('tapping a dot jumps the page', (tester) async {
    await pumpApp(tester);
    // Navigation hides the page indicators; make that state explicit so this
    // interaction test always exercises visible, enabled dots.
    v().setNavActive(false);
    await settle(tester);
    expect(container.read(widgetPageProvider), 0);
    final dot2 = tester.getRect(k('dot-2'));
    await tester.tapAt(dot2.topLeft + const Offset(2, 2));
    await settle(tester);
    expect(container.read(widgetPageProvider), 2);
    final dot0 = tester.getRect(k('dot-0'));
    await tester.tapAt(dot0.topLeft + const Offset(2, 2));
    await settle(tester);
    expect(container.read(widgetPageProvider), 0);
  });

  testWidgets(
    'stopping at a light keeps the page where the rider put it; setting off after PARK brings the battery back',
    (tester) async {
      await pumpApp(tester);
      v().setVehicleState(VehicleState.ready);
      v().setSpeed(30);
      await settle(tester);
      v().setSpeed(0);
      await settle(tester);
      await swipeLeft(tester);
      expect(container.read(widgetPageProvider), 1);
      for (var i = 0; i < 3; i++) {
        v().setVehicleState(VehicleState.riding);
        v().setSpeed(30);
        await settle(tester);
        v().setSpeed(0);
        v().setVehicleState(VehicleState.ready);
        await settle(tester);
      }
      expect(
        container.read(widgetPageProvider),
        1,
        reason: 'a traffic light is not a screen change',
      );
      expect(AnalyticsLogger.instance.recent('ui', 'panel_reset'), isEmpty);
      v().setVehicleState(VehicleState.parked);
      await settle(tester);
      expect(container.read(widgetPageProvider), 1);
      expect(AnalyticsLogger.instance.recent('ui', 'panel_reset'), isEmpty);
      // 2026-12-06 audit R5: a new ride starts on the battery.
      v().setVehicleState(VehicleState.ready);
      v().setSpeed(30);
      await settle(tester);
      expect(container.read(widgetPageProvider), 0);
      expect(AnalyticsLogger.instance.recent('ui', 'panel_reset').last['data'], containsPair('cause', 'ride'));
    },
  );

  testWidgets(
    'every sideways drag on the panel is logged, whether or not it turned the page',
    (tester) async {
      await pumpApp(tester);
      List<Map<Object?, Object?>> attempts() => [
        for (final e in AnalyticsLogger.instance.recent('ui', 'swipe_attempt'))
          e['data']! as Map,
      ];
      // Too short to turn the page.
      await tester.drag(find.byType(PageView), const Offset(-30, 0));
      await settle(tester);
      expect(container.read(widgetPageProvider), 0);
      expect(attempts().single['target'], 'widget-panel');
      expect(attempts().single['from'], 0);
      expect(attempts().single['dx_fraction'], lessThan(0));
      expect(AnalyticsLogger.instance.recent('ui', 'swipe'), isEmpty);
      await swipeLeft(tester);
      expect(container.read(widgetPageProvider), 1);
      expect(attempts(), hasLength(2));
      expect(AnalyticsLogger.instance.recent('ui', 'swipe'), hasLength(1));
      // A tap is not an attempt.
      await tester.tap(find.byType(PageView));
      await settle(tester);
      expect(attempts(), hasLength(2));
    },
  );

  testWidgets('performance page motor temp reflects the dev sliders', (
    tester,
  ) async {
    await pumpApp(tester);
    await swipeLeft(tester);
    v().setMotorTemp(90);
    await settle(tester);
    expect(
      find.descendant(of: k('motor-temp'), matching: find.text('90')),
      findsOneWidget,
    );
  });

  // 2026-11-30, Classic, riding: 10 of 13 sideways drags did not turn the
  // page, 0.47 of the panel at 850 design px/s among them. The head unit's
  // own scale: 1280x768 physical at 236 dpi.
  group('on the head unit\'s scale', () {
    const dpr = 1.475;
    Future<void> pumpHeadUnit(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 768);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      await pumpApp(tester);
    }

    /// A sideways drag on the panel of [dx] design px over [ms].
    Future<void> drag(WidgetTester tester, double dx, int ms) async {
      await tester.timedDrag(find.byType(PageView), Offset(dx / dpr, 0), Duration(milliseconds: ms));
      await settle(tester);
    }

    List<Map<Object?, Object?>> swipes() => [for (final e in AnalyticsLogger.instance.recent('ui', 'swipe')) e['data']! as Map];

    for (final riding in [false, true]) {
      testWidgets('${riding ? 'riding' : 'parked'}: a slow drag of a quarter of the panel turns the page, either way', (tester) async {
        await pumpHeadUnit(tester);
        if (riding) {
          v()
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(30);
          await settle(tester);
        }
        await drag(tester, -75, 1000);
        expect(container.read(widgetPageProvider), 1);
        expect(swipes().last, {'target': 'widget-panel', 'from': 0, 'to': 1});
        await drag(tester, 75, 1000);
        expect(container.read(widgetPageProvider), 0);
      });
    }

    testWidgets('a quick flick turns it, short as it is; a short slow drag does not', (tester) async {
      await pumpHeadUnit(tester);
      await drag(tester, -40, 800);
      expect(container.read(widgetPageProvider), 0);
      final a = AnalyticsLogger.instance.recent('ui', 'swipe_attempt').last['data']! as Map;
      expect(a['dx_fraction'], closeTo(-0.13, 0.011), reason: 'of the panel, in design pixels');
      expect(a['px_per_s'] as int, closeTo(50, 3));
      await drag(tester, -48, 80);
      expect(container.read(widgetPageProvider), 1);
    });

    testWidgets('a dot tap turns the page and logs the tap, not a swipe', (tester) async {
      await pumpHeadUnit(tester);
      await tester.tap(k('dot-1'));
      await settle(tester);
      expect(container.read(widgetPageProvider), 1);
      expect(AnalyticsLogger.instance.recent('ui', 'tap').last['data'], {'target': 'widget-dot', 'to': 1, 'from': 0});
      await tester.tap(k('dot-0'));
      await settle(tester);
      await tester.tap(k('dot-2'));
      await settle(tester);
      expect(container.read(widgetPageProvider), 2, reason: 'not left on the page it passed');
      expect(swipes(), isEmpty);
    });
  });
}
