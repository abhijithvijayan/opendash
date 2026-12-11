// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
// What a cross-check of Classic against Apex found (2026-11-30): the two
// themes told the rider different things, or one of them told it wrong.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/widgets/debug/bookmark_gesture.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/settings_state.dart' show tripResetProvider;
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/util/format.dart';
import 'package:opendash/widgets/indicators/mode_ladder.dart';
import 'package:opendash/widgets/panel/trip_stats_page.dart' show modeBars;
import 'package:opendash/widgets/status_bar/status_icons.dart'
    show ThermometerIcon;
import 'package:opendash/state/last_known.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'package:opendash/providers/vehicle_provider.dart';

import '../conformance/support.dart';
import '../helpers/stock.dart';
import '../helpers/apex.dart';

DashSkin get classic => classicTheme;
final apex = apexTheme;

Future<ProviderContainer> boot(
  WidgetTester tester,
  DashSkin theme, {
  bool unlock = true,
  List overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [chosenSkinProvider.overrideWithValue(theme), ...overrides],
      child: const OpenDashApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  if (unlock) {
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
  }
  return c;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 400));
}

String text(String key) =>
    (find.byKey(ValueKey(key)).evaluate().single.widget as Text).data!;

void stale(ProviderContainer c, bool on) {
  final n = c.read(vehicleProvider.notifier);
  n.state = n.state.copyWith(hhmisStale: on);
}

void main() {
  setUpAll(loadDashFonts);

  // A, and Classic's state word: a P, R or H from data that stopped
  // arriving looked live on Apex, and Classic said PARKED under a "—".
  group('stale data never looks live', () {
    for (final (name, setup) in [
      ('parked', (VehicleNotifier n) => n.setVehicleState(VehicleState.parked)),
      (
        'in reverse',
        (VehicleNotifier n) => n
          ..setVehicleState(VehicleState.ready)
          ..activateReverse(),
      ),
      (
        'held on a hill',
        (VehicleNotifier n) => n
          ..setVehicleState(VehicleState.ready)
          ..setHillHold(true),
      ),
    ]) {
      testWidgets('Apex: a dash and NO DATA, $name', (tester) async {
        final c = await boot(tester, apex);
        setup(c.read(vehicleProvider.notifier));
        await settle(tester);
        stale(c, true);
        await settle(tester);
        expect(text('apex-hero'), '—');
        expect(find.textContaining('NO\nDATA'), findsOneWidget);
        stale(c, false);
        await settle(tester);
        expect(text('apex-hero'), isNot('—'));
      });

      testWidgets('Classic: NO DATA under the dash, $name', (tester) async {
        final c = await boot(tester, classic);
        setup(c.read(vehicleProvider.notifier));
        await settle(tester);
        stale(c, true);
        await settle(tester);
        expect(text('speed-numeral'), '—');
        expect(find.byKey(const ValueKey('wordmark-NO_DATA')), findsOneWidget);
        expect(find.text('NO DATA'), findsOneWidget);
        for (final w in ['PARKED', 'READY', 'REVERSE', 'HILL HOLD']) {
          expect(find.text(w), findsNothing, reason: w);
        }
      });
    }
  });

  // B: on a scooter the mode is on the handlebar (HHMIS has no command for
  // it), so Apex's badge opened a picker whose every row only said so.
  group('the drive mode on a scooter', () {
    test('only the mock can select a drive mode', () {
      final c = ProviderContainer(
        overrides: [
          vehicleProvider.overrideWith(
            () => AidlVehicleNotifier(
              identity: stockIdentity(),
              events: const Stream.empty(),
              invoke: (_, _) async => true,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(vehicleProvider.notifier).selectsDriveMode, isFalse);
      final mock = ProviderContainer();
      addTearDown(mock.dispose);
      expect(mock.read(vehicleProvider.notifier).selectsDriveMode, isTrue);
    });

    for (final state in [VehicleState.ready, VehicleState.parked]) {
      testWidgets(
        'Apex: the badge says where the mode is, once, ${state.name}',
        (tester) async {
          final c = await boot(
            tester,
            apex,
            overrides: [vehicleProvider.overrideWith(_Handlebar.new)],
          );
          c.read(vehicleProvider.notifier).setVehicleState(state);
          await settle(tester);
          await tester.tap(find.byKey(const ValueKey('mode-badge')));
          await tester.pump();
          expect(c.read(modePickerOpenProvider), isFalse);
          expect(
            c.read(toastProvider)?.message,
            'Mode is on the handlebar switch',
          );
          await settle(tester);
          expect(find.byKey(const ValueKey('mode-picker')), findsNothing);
        },
      );
    }

    testWidgets('Apex: still nothing on the move', (tester) async {
      final c = await boot(
        tester,
        apex,
        overrides: [vehicleProvider.overrideWith(_Handlebar.new)],
      );
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setSideStand(false)
        ..setSpeed(30);
      await settle(tester);
      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.byKey(const ValueKey('mode-badge')));
      await tester.pump();
      expect(c.read(modePickerOpenProvider), isFalse);
      expect(c.read(toastProvider), isNull);
    });

    testWidgets(
      'Classic: a ladder row says where the mode is and changes nothing',
      (tester) async {
        final c = await boot(
          tester,
          classic,
          overrides: [vehicleProvider.overrideWith(_Handlebar.new)],
        );
        final n = c.read(vehicleProvider.notifier)
          ..setVehicleState(VehicleState.ready)
          ..setDriveMode(DriveMode.normal);
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('mode-row-sport')));
        await tester.pump();
        expect(n.state.driveMode, DriveMode.normal);
        expect(
          c.read(toastProvider)?.message,
          'Mode is on the handlebar switch',
        );
      },
    );

    testWidgets('the mock keeps its picker', (tester) async {
      final c = await boot(tester, apex);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('mode-badge')));
      await settle(tester);
      expect(c.read(modePickerOpenProvider), isTrue);
    });
  });

  clockTests();
  lastKnownTests();
  brandTests();
  navAndMyModeTests();
  thresholdTests();
  classicChargingTests();
  classicLockTests();
  tripResetTests();
  ladderTests();
}

/// C: Apex showed the time on one dash page only and none while charging,
/// and the clock's bookmark and version gestures, which a log review leans
/// on, were Classic's only. Since 2026-12-01 its tell-tales sit after the
/// lamps and the time is the strip's, in the middle as on Classic.
void clockTests() {
  group('a clock on every Apex page, with the clock gestures', () {
    Future<void> expectClock(
      WidgetTester tester,
      ProviderContainer c,
      String where,
    ) async {
      final clock = find.byKey(const ValueKey('status-clock'));
      expect(clock.hitTestable(), findsOneWidget, reason: where);
      final t =
          find
                  .descendant(of: clock, matching: find.byType(Text))
                  .evaluate()
                  .single
                  .widget
              as Text;
      expect(t.data, c.read(vehicleProvider).time, reason: where);
    }

    testWidgets('on each dash page, in the same place', (tester) async {
      final c = await boot(tester, apex);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
      await settle(tester);
      Rect? at;
      for (final i in [0, 1, 2]) {
        await tester.tap(find.byKey(ValueKey('apex-panel-dot-$i')));
        await settle(tester);
        await expectClock(tester, c, 'page $i');
        final r = tester.getRect(find.byKey(const ValueKey('status-clock')));
        expect(r, at ?? r, reason: 'page $i');
        at = r;
      }
    });

    testWidgets('on each charging page', (tester) async {
      final c = await boot(tester, apex);
      c.read(vehicleProvider.notifier).setCharging(true);
      await settle(tester);
      for (final i in [0, 1, 2]) {
        await tester.tap(find.byKey(ValueKey('apex-charge-panel-dot-$i')));
        await settle(tester);
        await expectClock(tester, c, 'charging page $i');
      }
    });

    testWidgets(
      'a triple tap bookmarks the log and a long press says the version',
      (tester) async {
        final c = await boot(tester, apex);
        for (var i = 0; i < 3; i++) {
          await tester.tap(find.byKey(const ValueKey('status-clock')));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(c.read(bookmarkProvider), 1);
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
        await tester.longPress(find.byKey(const ValueKey('status-clock')));
        await tester.pump();
        expect(c.read(toastProvider)?.message, '$appName v$appVersion');
      },
    );

    testWidgets("Classic's strip clock keeps both", (tester) async {
      final c = await boot(tester, classic);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const ValueKey('status-clock')));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(c.read(bookmarkProvider), 1);
    });
  });
}

/// D: before the first reading Apex's ODO read a false 0, and its SoC and
/// range a dash where Classic shows the last values seen, dimmed.
void lastKnownTests() {
  group('the last values seen, dimmed, on the kit readouts', () {
    ProviderContainer container(VehicleData Function(VehicleData) shape) {
      final c = ProviderContainer(
        overrides: [lastKnownProvider.overrideWith(_Seen.new)],
      );
      addTearDown(c.dispose);
      final n = c.read(vehicleProvider.notifier)..setConnected(true);
      n.state = shape(n.state);
      return c;
    }

    test('stale: the last SoC and range, marked seen', () {
      final c = container((v) => v.copyWith(hhmisStale: true));
      final b = c.read(batteryViewProvider);
      expect((b.soc, b.seen), (66, true));
      final r = c.read(rangeViewProvider);
      expect((r.value, r.seen), (81, true));
    });

    test('live values are not marked seen', () {
      final c = container((v) => v.copyWith(batterySoc: 42));
      expect(c.read(batteryViewProvider).seen, isFalse);
      expect(c.read(batteryViewProvider).soc, 42);
      expect(c.read(rangeViewProvider).seen, isFalse);
    });

    test('no odometer yet: the last one dimmed, else a dash, never 0', () {
      final c = container((v) => v.copyWith(hhmisBacked: true, odometer: 0));
      final r = c.read(rideViewProvider);
      expect((r.odo, r.odoSeen), (groupThousands(12408), true));
      final none = ProviderContainer();
      addTearDown(none.dispose);
      final n = none.read(vehicleProvider.notifier);
      n.state = n.state.copyWith(hhmisBacked: true, odometer: 0);
      expect(none.read(rideViewProvider).odo, isNull);
    });

    testWidgets('Apex draws them dimmed', (tester) async {
      final c = await boot(
        tester,
        apex,
        overrides: [lastKnownProvider.overrideWith(_Seen.new)],
      );
      stale(c, true);
      await settle(tester);
      Text t(String k) =>
          find.byKey(ValueKey(k)).evaluate().single.widget as Text;
      expect(t('apex-soc').data, '66');
      final ash = c.read(uiThemeProvider).ash;
      expect(t('apex-soc').style!.color, ash);
      expect(t('apex-range').data, '81');
      expect(t('apex-range').style!.color, ash);
    });
  });
}

/// H: Apex's lock, shade, Settings, volume meter and PIN slots wore the
/// SPORT accent, so a rider's own SPORT colour recoloured them while the
/// dash kept the brand orange.
void brandTests() {
  group("Apex's own orange is never the SPORT accent", () {
    const green = Color(0xFF00FF00);
    test('the brand role follows the palette, not a custom SPORT', () {
      for (final s in apex.palettes) {
        final custom = s.palette.withAccent('SPORT', green);
        expect(
          PaletteRole.brand.of(custom),
          apexBrandIn(s.palette),
          reason: s.id,
        );
        expect(apexBrandIn(custom), apexBrandIn(s.palette), reason: s.id);
      }
      expect(PaletteRole.brand.of(apexNight), apexBrand);
      expect(PaletteRole.brand.of(apexDay), apexBrandDay);
    });

    test('every Apex style that wore SPORT wears the brand', () {
      final h = apex.host;
      expect(h.lock.accent, PaletteRole.brand);
      expect(h.settings.accent, PaletteRole.brand);
      expect(h.settings.header, PaletteRole.brand);
      expect(h.shade!.accent, PaletteRole.brand);
      expect(h.volume.accent, PaletteRole.brand);
    });

    test(
      'a palette without its own colour takes the live accent, else bone',
      () {
        final p = classic.palettes.first.palette;
        expect(p.brand, isNull);
        expect(PaletteRole.brand.of(p, live: green), green);
        expect(PaletteRole.brand.of(p), p.bone);
      },
    );

    testWidgets('the lock face keeps the orange under a custom SPORT', (
      tester,
    ) async {
      final c = await boot(tester, apex, unlock: false);
      c
          .read(themeProvider.notifier)
          .setTheme(apexNight.withAccent('SPORT', green));
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 6));
      final tag = find.descendant(
        of: find.byKey(const ValueKey('lock-apex-tag')),
        matching: find.text('LOCKED'),
        matchRoot: true,
      );
      expect(tester.widget<Text>(tag).style!.color, apexBrand);
    });
  });
}

/// F: Apex labelled the time left on the route "ETA" (it is a duration) and
/// dropped the distance left. G: Classic's trip page drew My Mode in bone.
void navAndMyModeTests() {
  testWidgets('Apex: the route left as Classic says it, distance · time', (
    tester,
  ) async {
    final c = await boot(tester, apex);
    c
        .read(vehicleProvider.notifier)
        .setNavDirection('Turn left onto 4th Cross', distance: '200 m');
    await settle(tester);
    final v = c.read(vehicleProvider);
    expect(
      text('apex-nav-totals'),
      '${v.navTotalDistance} · ${v.navTotalTime}',
    );
    expect(find.text('ETA'), findsNothing);
    expect(
      c.read(navViewProvider).totals,
      '${v.navTotalDistance} · ${v.navTotalTime}',
    );
  });

  test("Classic's by-mode bars draw My Mode in its own colour", () {
    final v = const VehicleData().copyWith(
      customRide: const CustomRideMode(
        name: 'MyRide',
        enabled: true,
        todayKm: 3,
      ),
    );
    final custom = modeBars(v).singleWhere((b) => b.key == 'custom');
    expect(custom.color, DashColors.current.diy);
  });
}

/// I: the strip's thermometer used fixed 40 / 50 °C while the pages use the
/// scooter's own limits; limp range was amber on the dash and red on the
/// lock screen.
void thresholdTests() {
  group("one set of thresholds", () {
    Color? thermometer(WidgetTester tester) {
      final f = find.descendant(
        of: find.byKey(const ValueKey('status-temp')),
        matching: find.byType(ThermometerIcon),
      );
      return f.evaluate().isEmpty
          ? null
          : tester.widget<ThermometerIcon>(f).color;
    }

    testWidgets("the strip's thermometer follows the scooter's cell limits", (
      tester,
    ) async {
      final c = await boot(tester, classic);
      final n = c.read(vehicleProvider.notifier);
      final p = c.read(uiThemeProvider);
      const limits = ThermalLimits();
      const warnAt = 55 - VehicleData.thermalAdvance;
      expect(limits.cellWarn, 55);
      n.setBatteryTemp(warnAt);
      await settle(tester);
      expect(
        thermometer(tester),
        isNull,
        reason: 'at the pre-derate point, not past it',
      );
      n.setBatteryTemp(warnAt + 1);
      await settle(tester);
      expect(thermometer(tester), p.warning);
      n.setBatteryTemp(limits.cellError + 1);
      await settle(tester);
      expect(thermometer(tester), p.critical);
      // A scooter with lower limits warns sooner.
      n.state = n.state.copyWith(
        thermalLimits: const ThermalLimits(cellWarn: 45, cellError: 50),
        batteryTemp: 41,
      );
      await settle(tester);
      expect(thermometer(tester), p.warning);
    });

    test(
      'limp range is critical wherever it is drawn, as the limp mode alert',
      () {
        const r = RangeView(value: 12, unit: 'KM', approx: false, limp: true);
        expect(r.level, Level.critical);
        expect(
          const RangeView(
            value: 12,
            unit: 'KM',
            approx: false,
            limp: false,
          ).level,
          Level.normal,
        );
      },
    );

    for (final theme in [classic, apex]) {
      testWidgets(
        '${theme.id}: limp range in the critical colour on the dash and the lock screen',
        (tester) async {
          final c = await boot(tester, theme);
          c.read(vehicleProvider.notifier).setLimpMode(true);
          await settle(tester);
          final p = c.read(uiThemeProvider);
          Color? colorOf(String key) {
            final f = find.byKey(ValueKey(key));
            if (f.evaluate().isEmpty) return null;
            final w = f.evaluate().single.widget;
            if (w is Text) return w.style!.color;
            return tester
                .widget<Text>(
                  find.descendant(of: f, matching: find.byType(Text)).first,
                )
                .style!
                .color;
          }

          expect(
            colorOf(theme.id == 'apex' ? 'apex-range' : 'range-limp'),
            p.critical,
          );
          c.read(vehicleProvider.notifier).setLocked(true);
          await tester.pump(const Duration(seconds: 6));
          expect(colorOf('lock-range'), c.read(uiThemeProvider).critical);
        },
      );
    }
  });
}

/// Classic's charging screen on core's charging rules (`chargingViewFor`),
/// as Apex's face: the current range and the pack's heat in its level's
/// colour, no "0.00 kW" while nothing goes in, and the limit a full key.
void classicChargingTests() {
  group("Classic's charging screen on core's rules", () {
    Future<ProviderContainer> charging(WidgetTester tester) async {
      final c = await boot(tester, classic);
      c.read(vehicleProvider.notifier)
        ..setBattery(42)
        ..setCharging(true);
      await settle(tester);
      return c;
    }

    testWidgets('the current range, and the pack in its level colour', (
      tester,
    ) async {
      final c = await charging(tester);
      final r = c.read(rangeViewProvider);
      expect(text('charge-range'), '${r.value}');
      final n = c.read(vehicleProvider.notifier);
      n.setBatteryTemp(
        const ThermalLimits().cellWarn - VehicleData.thermalAdvance + 2,
      );
      await settle(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('charge-temp')))
            .style!
            .color,
        c.read(uiThemeProvider).warning,
      );
      expect(c.read(chargingViewProvider).pack.level, Level.warning);
    });

    testWidgets('no power while nothing goes in', (tester) async {
      final c = await charging(tester);
      c
          .read(vehicleProvider.notifier)
          .setChargerState(ChargingState.initializing);
      await settle(tester);
      expect(find.byKey(const ValueKey('charge-power')), findsNothing);
      expect(find.textContaining(RegExp(r'kW$')), findsNothing);
      expect(c.read(chargingViewProvider).rateKw, isNull);
    });

    testWidgets(
      'the limit is a key of at least 80 px that opens core\'s popup',
      (tester) async {
        final c = await charging(tester);
        c.read(vehicleProvider.notifier)
          ..setHyperCharger(true)
          ..setChargeLimit(80);
        await settle(tester);
        final size = tester.getSize(
          find.byKey(const ValueKey('charge-limit-edit')),
        );
        expect(size.width, greaterThanOrEqualTo(DashTouch.min));
        expect(size.height, greaterThanOrEqualTo(DashTouch.min));
        await tester.tap(find.byKey(const ValueKey('charge-limit-edit')));
        await settle(tester);
        expect(
          find.byKey(const ValueKey('charge-limit-popup')),
          findsOneWidget,
        );
      },
    );
  });
}

/// Classic's lock face: the battery and the range large, as numbers; no
/// segment bar (that is Apex's look, and on Classic it read as too much).
void classicLockTests() {
  group("Classic's lock face", () {
    Future<ProviderContainer> locked(
      WidgetTester tester, {
      List overrides = const [],
    }) async {
      final c = await boot(
        tester,
        classic,
        unlock: false,
        overrides: overrides,
      );
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 6));
      return c;
    }

    testWidgets(
      'the battery and the range large, no bar; low battery in its level colour',
      (tester) async {
        final c = await locked(tester);
        c.read(vehicleProvider.notifier).setBattery(42);
        await tester.pump(const Duration(milliseconds: 700));
        final soc = tester.widget<Text>(find.byKey(const ValueKey('lock-soc')));
        expect(soc.data, '42');
        expect(soc.style!.fontSize, greaterThanOrEqualTo(64));
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('lock-range')))
              .style!
              .fontSize,
          greaterThanOrEqualTo(64),
        );
        expect(find.byKey(const ValueKey('lock-battery-bar')), findsNothing);
        final p = c.read(uiThemeProvider);
        expect(soc.style!.color, p.bone);
        c.read(vehicleProvider.notifier).setBattery(8);
        await tester.pump(const Duration(milliseconds: 700));
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('lock-soc')))
              .style!
              .color,
          p.critical,
        );
        final date = tester.getRect(find.byKey(const ValueKey('lock-date')));
        expect(
          tester.getRect(find.byKey(const ValueKey('lock-soc'))).top,
          greaterThan(date.bottom),
        );
      },
    );

    testWidgets('the last values seen are dimmed', (tester) async {
      final c = await locked(
        tester,
        overrides: [lastKnownProvider.overrideWith(_Seen.new)],
      );
      stale(c, true);
      await tester.pump(const Duration(milliseconds: 700));
      final p = c.read(uiThemeProvider);
      expect(text('lock-soc'), '66');
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('lock-soc')))
            .style!
            .color,
        p.ash,
      );
    });
  });
}

/// J: Apex's TRIP reset had no sign it could be tapped, and on the move a
/// tap was silently dropped; Classic's shows its mark at a stop only.
void tripResetTests() {
  testWidgets('Apex: the reset mark at a stop, none on the move', (
    tester,
  ) async {
    final c = await boot(tester, apex);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
    await settle(tester);
    expect(find.byKey(const ValueKey('apex-trip-reset-mark')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('trip-reset')));
    await settle(tester);
    expect(c.read(tripResetProvider), isTrue);
    c.read(tripResetProvider.notifier).cancel();
    c.read(vehicleProvider.notifier)
      ..setSideStand(false)
      ..setSpeed(30);
    await settle(tester);
    expect(find.byKey(const ValueKey('apex-trip-reset-mark')), findsNothing);
  });
}

/// Classic's ladder on the move: the current mode at full strength, the
/// others at full strength (`ModeLadder.readOnlyOpacity`), still untappable.
void ladderTests() {
  testWidgets(
    "Classic: on the move the current mode's row stays at full strength",
    (tester) async {
      final c = await boot(tester, classic);
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setDriveMode(DriveMode.normal)
        ..setSideStand(false)
        ..setSpeed(40);
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      double opacity(String mode) => tester
          .widget<AnimatedOpacity>(
            find
                .descendant(
                  of: find.byKey(ValueKey('mode-row-$mode')),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      expect(opacity('normal'), 1.0);
      for (final m in ['eco', 'sport', 'hyper']) {
        expect(opacity(m), ModeLadder.readOnlyOpacity, reason: m);
      }
      await tester.tap(
        find.byKey(const ValueKey('mode-row-sport')),
        warnIfMissed: false,
      );
      await settle(tester);
      expect(
        c.read(vehicleProvider).driveMode,
        DriveMode.normal,
        reason: 'still read-only on the move',
      );
    },
  );
}

class _Seen extends LastKnownNotifier {
  @override
  LastKnown build() => const LastKnown(soc: 66, rangeKm: 81, odometer: 12408);
}

/// The mock, but with the mode on the handlebar as on a scooter.
class _Handlebar extends VehicleNotifier {
  @override
  bool get selectsDriveMode => false;
}
