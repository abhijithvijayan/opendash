import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/battery_diagnostics.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_commands.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/weather_service.dart';
import 'package:opendash/state/format_settings.dart'
    show chargingPercentDecimalProvider;
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/screen_trip.dart';
import 'package:opendash/state/settings_state.dart' show tripResetProvider;
import 'package:opendash/state/terms.dart' show kTermsVersion;
import 'package:opendash/state/weather_area.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/state/alert_state.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart' show AssetBackground;
import 'package:opendash/themes/registry.dart';
import 'package:opendash/themes/wild_mood/wild_mood.dart';
import 'package:opendash/themes/wild_mood/wild_parts.dart';
import 'package:opendash/themes/wild_mood/wild_progress.dart';
import 'package:opendash/state/wild_weather.dart';
import 'package:opendash/widgets/status_bar/status_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

void main() {
  setUpAll(loadDashFonts);
  setUp(() {
    TrustedClock.wall = () => DateTime(2026, 12, 10, 9, 36);
    addTearDown(TrustedClock.resetForTest);
  });

  const wild = WildMood();
  Finder key(String id) => find.byKey(ValueKey(id));

  testWidgets('moves Wild Mood indicators and preserves the speed warning', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.first, theme: wild);
    dash.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSpeed(92)
      ..setLowBeam(true)
      ..setPositionLight(true)
      ..setCruise(CruiseMode.active);
    await dash.settle();
    expect(key('tt-speedLimit'), findsOneWidget);
    expect(key('tt-cruise'), findsNothing);
    final cruiseIcon = find.descendant(
      of: key('footer-cruise'),
      matching: find.byType(FittedBox),
    );
    final lowBeamIcon = find.descendant(
      of: key('footer-low-beam'),
      matching: find.byType(FittedBox),
    );
    expect(
      tester.getSize(cruiseIcon).height / tester.getSize(lowBeamIcon).height,
      closeTo(1.25, 0.01),
    );
    expect(
      dash.container.read(activeAlertsProvider).map((alert) => alert.kind),
      contains(AlertKind.speedLimitExceeded),
    );
    final beam = dash.rect('footer-low-beam')!;
    final drl = dash.rect('footer-drl')!;
    final cruise = dash.rect('footer-cruise')!;
    expect(drl.left - beam.right, closeTo(15, 0.5));
    expect(cruise.left - drl.right, closeTo(15, 0.5));
    expect(
      dash.rect('footer-cruise')!.right,
      lessThan(dash.rect('turn-left')!.left),
    );

    dash.vehicle
      ..setSpeed(0)
      ..setSideStand(true)
      ..setVehicleState(VehicleState.parked);
    await dash.settle();
    final stand = dash.rect('footer-side-stand')!;
    expect(stand.left, greaterThan(dash.rect('turn-right')!.right));
    expect(stand.right, lessThan(dash.rect('status-apps')!.left));

    dash.vehicle.setLocked(true);
    await dash.settle();
    expect(key('lock-brightness'), findsNothing);
  });

  testWidgets('swipes the left and right panels without pagination dots', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.first, theme: wild);
    dash.vehicle
      ..setMediaPlaying(true)
      ..setPower(4.5);
    await dash.settle();
    expect(key('wild-value-MOTOR'), findsOneWidget);
    expect(key('wild-mood-data-dot-0'), findsNothing);
    expect(key('wild-mood-left-dot-0'), findsNothing);

    Future<void> swipe(String page) async {
      await tester.fling(key(page), const Offset(-110, 0), 700);
      await dash.settle();
    }

    await swipe('wild-mood-left');
    expect(key('np-play').hitTestable(), findsOneWidget);
    await tester.tap(key('np-play').hitTestable());
    await dash.settle();
    expect(dash.container.read(vehicleProvider).mediaPlaying, isFalse);
    await swipe('wild-mood-left');
    expect(find.text('4.5 kW'), findsOneWidget);
    final torque = dash.rect('wild-torque')!;
    expect(torque.center.dy, closeTo(dash.rect('wild-power')!.center.dy, 0.5));
    final art = dash.rect('wild-ride-art')!;
    expect(art.width, closeTo(518 * 1.25, 0.5));
    expect(art.height, closeTo(468 * 1.25, 0.5));
    expect(dash.rect('wild-mood-left')!.right, lessThan(art.left));
    expect(dash.rect('wild-mood-data')!.left, greaterThan(art.right));
    await swipe('wild-mood-data');
    expect(key('wild-value-ODOMETER').hitTestable(), findsOneWidget);
  });

  for (final palette in [WildMood.night, WildMood.day]) {
    testWidgets(
      '${palette.name} has independent widget pages and a persistent clock',
      (tester) async {
        final dash = await Dash.boot(tester, profiles.first, theme: wild);
        dash.container.read(themeProvider.notifier).setTheme(palette);
        dash.vehicle
          ..setVehicleState(VehicleState.parked)
          ..setTrunkOpen(true)
          ..setPower(4.5)
          ..setMediaPlaying(true);
        await dash.settle();
        expect(find.byType(TrunkOpenIcon), findsNothing);
        expect(key('dash-trunk'), findsOneWidget);
        expect(tester.widget<Text>(key('wild-speed')).style!.fontSize, 185);
        expect(tester.widget<Text>(key('wild-speed-unit')).style!.fontSize, 30);

        final signal = tester.getRect(find.byType(SignalIcon));
        final wifi = tester.getRect(find.byType(WifiIcon));
        final bluetoothFinder = find.byType(BluetoothIcon);
        final bluetooth = tester.getRect(bluetoothFinder);
        expect(tester.widget<BluetoothIcon>(bluetoothFinder).verticalInset, 2);
        expect(bluetooth.center.dy, closeTo(wifi.center.dy, 0.2));
        final thinnerStroke =
            (Paint()..strokeWidth = 22 * 0.16 * 0.75).strokeWidth;
        expect(bluetoothFinder, paints..path(strokeWidth: thinnerStroke));
        expect(
          bluetooth.left - wifi.right,
          closeTo(wifi.left - signal.right, 0.2),
        );

        final clock = dash.rect('status-clock');
        expect(clock, isNotNull);
        void showToast() {
          dash.container.read(toastProvider.notifier).show('Bookmark 1 saved');
        }

        showToast();
        await dash.settle();
        expect(find.text('Bookmark 1 saved'), findsOneWidget);
        expect(dash.rect('status-clock'), clock);
        expect(dash.overlaps(['status-clock', 'toast-text']), isEmpty);

        final left = key('wild-mood-left');
        final right = key('wild-mood-data');
        Future<void> swipe(Finder panel, {bool forward = true}) async {
          await tester.fling(panel, Offset(forward ? -110 : 110, 0), 700);
          await dash.settle();
        }

        Finder inPanel(Finder panel, String id) =>
            find.descendant(of: panel, matching: key(id)).hitTestable();

        final temperatures = inPanel(left, 'wild-temperatures');
        final centerY = tester.getCenter(temperatures).dy;
        expect(
          tester.getCenter(temperatures).dx,
          closeTo(tester.getCenter(left).dx, 0.5),
        );
        void expectCentered(Finder panel, String id) {
          final widget = inPanel(panel, id);
          expect(widget, findsOneWidget);
          expect(
            tester.getCenter(widget).dy,
            closeTo(centerY, 0.5),
            reason: id,
          );
          if (id == 'wild-trip') {
            expect(
              tester.getCenter(widget).dx,
              closeTo(tester.getCenter(panel).dx, 0.5),
            );
          }
        }

        expectCentered(right, 'wild-torque');

        await swipe(right, forward: false);
        expectCentered(right, 'wild-weather');
        await swipe(right, forward: false);
        expectCentered(right, 'wild-this-trip');
        await swipe(right, forward: false);
        expectCentered(right, 'wild-power');
        WildProgress powerProgress() =>
            tester.widget(inPanel(right, 'wild-power-progress'));
        expect(powerProgress().neutral, 0.5);
        expect(powerProgress().fraction, greaterThan(0.5));
        dash.vehicle.setPower(-2);
        await dash.settle();
        expect(find.text('-2.0 kW'), findsOneWidget);
        expect(find.text('REGEN'), findsOneWidget);
        expect(powerProgress().fraction, lessThan(0.5));
        dash.vehicle.setPower(0);
        await dash.settle();
        expect(powerProgress().fraction, 0.5);
        dash.vehicle.setPower(4.5);
        await dash.settle();
        expect(inPanel(left, 'wild-value-MOTOR'), findsOneWidget);
        expect(inPanel(left, 'wild-value-POWER'), findsNothing);
        await swipe(left);
        await swipe(left);
        expectCentered(left, 'wild-power');
        expectCentered(right, 'wild-power');
        await swipe(right, forward: false);
        expectCentered(right, 'wild-music-player');
        await swipe(left, forward: false);
        expectCentered(left, 'wild-music-player');
        expectCentered(right, 'wild-music-player');
        await swipe(left);
        await swipe(left);
        expectCentered(left, 'wild-torque');
        expectCentered(right, 'wild-music-player');
        await swipe(left);
        expectCentered(left, 'wild-trip');
        await swipe(left);
        expectCentered(left, 'wild-this-trip');
        await swipe(left);
        expectCentered(left, 'wild-weather');
        await swipe(right, forward: false);
        expectCentered(right, 'wild-temperatures');
        expect(
          tester.getCenter(inPanel(right, 'wild-temperatures')).dx,
          closeTo(tester.getCenter(right).dx, 0.5),
        );
        await swipe(right, forward: false);
        expectCentered(right, 'wild-trip');

        dash.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setSpeed(92)
          ..setCruise(CruiseMode.standby)
          ..setRegenNotification(true);
        await dash.settle();
        expect(key('tt-cruise'), findsNothing);
        expect(key('tt-regen'), findsNothing);
        expect(key('tt-speedLimit'), findsOneWidget);

        dash.vehicle
          ..setSpeed(0)
          ..setBattery(54)
          ..setCharging(true);
        await dash.settle();
        expect(find.byType(TrunkOpenIcon), findsNothing);
        expect(
          tester.widget<Text>(key('wild-charge-soc')).style!.fontSize,
          130,
        );
        expect(
          tester.widget<Text>(key('wild-charge-label')).style!.fontSize,
          35,
        );
        expect(dash.rect('wild-charge-art')!.width, closeTo(590, 0.5));
        expect(dash.rect('wild-charge-art')!.height, closeTo(590, 0.5));
        showToast();
        await dash.settle();
        expect(find.text('Bookmark 1 saved'), findsOneWidget);
        expect(dash.rect('status-clock'), isNotNull);
        expect(
          dash.overlaps([
            'wild-charge-soc',
            'wild-charge-label',
            'toast-text',
            'status-clock',
          ]),
          isEmpty,
        );
      },
    );
  }

  for (final palette in [WildMood.night, WildMood.day]) {
    testWidgets(
      '${palette.name} shows floating alerts with event-specific icons',
      (tester) async {
        final dash = await Dash.boot(tester, profiles.first, theme: wild);
        dash.container.read(themeProvider.notifier).setTheme(palette);
        dash.vehicle.setNotice(handlebarPrompt.notice(handlebarNoticeId));
        await dash.settle();

        final icon = key('floating-alert-icon');
        final badge =
            tester.widget<Container>(icon).decoration! as BoxDecoration;
        expect(badge.shape, BoxShape.circle);
        expect(badge.color!.g, greaterThan(badge.color!.r));
        final mask = tester.widget<Image>(
          find.descendant(of: icon, matching: find.byType(Image)),
        );
        expect(
          (mask.image as AssetImage).assetName,
          'assets/themes/wild/handlebar.png',
        );
        expect(
          mask.color,
          palette.isLight ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        );
        expect(find.text('Steering unlocked'), findsOneWidget);

        final banner = dash.rect('alert-banner')!;
        expect(banner.width, lessThan(640));
        expect(banner.center.dx, closeTo(640, 0.5));
        final bubble =
            tester.widget<Container>(key('alert-banner')).decoration!
                as BoxDecoration;
        expect(bubble.borderRadius, isNotNull);

        dash.vehicle
          ..setNotice(null)
          ..setVehicleState(VehicleState.ready)
          ..setSpeed(92);
        await dash.settle();
        Icon alertGlyph() => tester.widget<Icon>(
          find.descendant(of: icon, matching: find.byType(Icon)),
        );
        expect(alertGlyph().icon, Icons.priority_high_rounded);
        expect(alertGlyph().color, const Color(0xFFFFCF55));
        expect(key('alert-dismiss'), findsOneWidget);

        dash.vehicle
          ..setSpeed(0)
          ..setBattery(100)
          ..setChargerState(ChargingState.complete);
        await dash.settle();
        expect(alertGlyph().icon, Icons.check_rounded);
        expect(find.text('Charging complete'), findsOneWidget);
        expect(dash.overlaps(['alert-banner', 'wild-charge-soc']), isEmpty);
      },
    );
  }

  for (final (index, palette) in [WildMood.night, WildMood.day].indexed) {
    testWidgets('${palette.name} shows live charge under the lock keypad', (
      tester,
    ) async {
      TrustedClock.wall = () => DateTime(2026, 12, 9, 9, 41);
      addTearDown(TrustedClock.resetForTest);
      final dash = await Dash.boot(tester, profiles[index], theme: wild);
      dash.container.read(themeProvider.notifier).setTheme(palette);
      dash.vehicle
        ..setBattery(54)
        ..setCharging(true)
        ..setLocked(true);
      await dash.settle();

      final keypad = find.byType(Keypad);
      final zero = find.descendant(of: keypad, matching: find.text('0'));
      final charge = key('lock-charge-status');
      final emergency = key('lock-emergency');
      final foreground = palette.isLight
          ? const Color(0xFF000000)
          : const Color(0xFFF3F5EB);
      expect(
        tester.widget<ColoredBox>(key('lock-background')).color,
        palette.isLight ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
      );
      expect(tester.widget<Text>(zero).style!.color, foreground);
      expect(tester.widget<PinDots>(find.byType(PinDots)).outline, foreground);
      expect(tester.widget<Text>(key('lock-time')).style!.color, foreground);
      expect(key('lock-version'), findsNothing);
      expect(tester.widget<Text>(charge).data, 'Charging · 54%');
      expect(emergency, findsNothing);
      final decimals = dash.container.read(
        chargingPercentDecimalProvider.notifier,
      );
      decimals.set(true);
      await dash.settle();
      expect(tester.widget<Text>(charge).data, 'Charging · 53.3%');
      dash.vehicle.setLocked(false);
      await dash.settle();
      expect(tester.widget<Text>(key('wild-charge-soc')).data, '53.3%');
      decimals.set(false);
      await dash.settle();
      expect(tester.widget<Text>(key('wild-charge-soc')).data, '54%');
      dash.vehicle.setLocked(true);
      await dash.settle();
      expect(tester.widget<Text>(charge).data, 'Charging · 54%');
      final chargeRect = tester.getRect(charge);
      expect(chargeRect.center.dx, closeTo(tester.getCenter(zero).dx, 0.5));
      expect(chargeRect.top, greaterThan(tester.getRect(keypad).bottom));
      expect(
        dash.overlaps(['lock-date', 'lock-charge-status', 'lock-time']),
        isEmpty,
      );

      dash.vehicle.setBattery(55);
      await dash.settle();
      expect(tester.widget<Text>(charge).data, 'Charging · 55%');

      dash.vehicle.setBattery(100);
      await dash.settle();
      expect(
        tester.widget<Text>(charge).data,
        'Charged. Safe to unplug · 100%',
      );
      expect(emergency, findsNothing);
      expect(
        dash.overlaps(['lock-date', 'lock-charge-status', 'lock-time']),
        isEmpty,
      );

      dash.vehicle.setCharging(false);
      await dash.settle();
      expect(charge, findsNothing);
      expect(emergency.hitTestable(), findsOneWidget);
      final emergencyRect = tester.getRect(emergency);
      expect(emergencyRect.center.dx, closeTo(tester.getCenter(zero).dx, 0.5));
      expect(emergencyRect.top, closeTo(tester.getRect(keypad).bottom, 0.5));
      expect(
        dash.overlaps(['lock-date', 'lock-emergency', 'lock-time']),
        isEmpty,
      );
    });
  }

  testWidgets(
    'music page centers artwork and metadata and reacts to Bluetooth',
    (tester) async {
      final dash = await Dash.boot(tester, profiles.first, theme: wild);
      await tester.fling(key('wild-mood-left'), const Offset(-110, 0), 700);
      await dash.settle();
      expect(key('wild-music-unpaired'), findsOneWidget);
      expect(key('np-play'), findsNothing);
      final pairingPanel = dash.rect('wild-music-unpaired')!;
      expect(
        pairingPanel.center.dy,
        closeTo(dash.rect('wild-mood-left')!.center.dy, 0.5),
      );

      final bytes = await rootBundle.load('assets/themes/wild/battery.png');
      dash.vehicle
        ..setMediaPlaying(true)
        ..setAlbumArt(
          base64Encode(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          ),
        );
      await dash.settle();
      expect(key('wild-music-unpaired'), findsNothing);
      final player = key('wild-music-player');
      expect(
        dash.rect('wild-music-player')!.center.dy,
        closeTo(pairingPanel.center.dy, 0.5),
      );
      final art = find.descendant(of: player, matching: find.byType(Image));
      expect(tester.widget<Image>(art).image, isA<MemoryImage>());
      expect(key('wild-music-progress'), findsOneWidget);
      final playX = dash.rect('np-play')!.center.dx;
      expect(dash.rect('wild-track')!.center.dx, closeTo(playX, 0.5));
      expect(dash.rect('wild-artist')!.center.dx, closeTo(playX, 0.5));
      expect(
        tester.getCenter(art).dx,
        closeTo(tester.getCenter(key('np-play')).dx, 0.5),
      );

      dash.vehicle.setBtConnected(false);
      await dash.settle();
      expect(key('wild-music-unpaired'), findsOneWidget);
      expect(key('wild-music-player'), findsNothing);
    },
  );

  testWidgets(
    'registers a skin with live ride data and dedicated signal slots',
    (tester) async {
      expect(themeById(wild.id), isA<WildMood>());
      final dash = await Dash.boot(tester, profiles.first, theme: wild);
      dash.vehicle
        ..setVehicleState(VehicleState.ready)
        ..setSpeed(36)
        ..setBattery(84)
        ..setHillHold(true)
        ..setHighBeam(true)
        ..setPositionLight(true)
        ..setTurnLeft(true);
      await dash.settle();

      expect(tester.widget<Text>(key('wild-speed')).data, '36');
      expect(key('footer-hill-hold'), findsOneWidget);
      expect(key('footer-high-beam'), findsOneWidget);
      expect(key('footer-drl'), findsOneWidget);
      final beam = expectLamp('footer-high-beam', 'high-beam', tester);
      final drl = expectLamp('footer-drl', 'drl', tester);
      final beamSlot = dash.rect('footer-high-beam')!;
      final drlSlot = dash.rect('footer-drl')!;
      expect(drlSlot.left - beamSlot.right, closeTo(15, 0.5));
      expect(
        tester.getRect(drl).height / tester.getRect(beam).height,
        closeTo(1.2, 0.01),
      );
      await expectFooter(tester, dash, trunk: false);
      expect(
        dash.overlaps([
          'wild-battery',
          'footer-hill-hold',
          'footer-high-beam',
          'footer-drl',
          'turn-left',
          'wild-drive-mode',
          'turn-right',
        ]),
        isEmpty,
      );

      await tester.tap(key('wild-battery'));
      await dash.settle();
      final range = dash.container.read(rangeViewProvider);
      final rangeText = find.descendant(
        of: key('wild-battery'),
        matching: find.text('${range.value} ${range.unit.toLowerCase()}'),
      );
      expect(rangeText, findsOneWidget);
      expect(
        tester.getRect(rangeText).right,
        lessThanOrEqualTo(tester.getRect(key('wild-battery')).right + 0.5),
      );
      dash.vehicle
        ..setHighBeam(false)
        ..setLowBeam(true);
      await dash.settle();
      expectLamp('footer-low-beam', 'low-beam', tester);
      expect(key('footer-high-beam'), findsNothing);
      expect(
        dash.rect('footer-low-beam')!.center.dx,
        closeTo(beamSlot.center.dx, 0.5),
      );
      expect(
        dash.rect('footer-drl')!.center.dx,
        closeTo(drlSlot.center.dx, 0.5),
      );
      dash.vehicle.setConnected(false);
      await dash.settle();
      expect(tester.widget<Text>(key('wild-speed')).data, '—');
      expect(key('footer-low-beam'), findsNothing);
    },
  );

  testWidgets('Trunk works in Park and stays hidden in every drive mode', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.first, theme: wild);
    dash.container.read(themeProvider.notifier).setTheme(WildMood.night);
    dash.vehicle.setVehicleState(VehicleState.parked);
    await dash.settle();
    final trunkSlot = dash.rect('dash-trunk');
    expect(trunkSlot, isNotNull);
    expect(trunkSlot!.bottom, closeTo(768, 0.5));
    await expectFooter(tester, dash, trunk: true);
    expect(key('apps-swipe-zone'), findsOneWidget);
    expect(key('apps-swipe-grabber'), findsNothing);
    expect(key('wild-drive-mode'), findsNothing);
    await tester.tap(key('dash-trunk'));
    await dash.settle();
    expect(dash.container.read(vehicleProvider).trunkOpen, isTrue);

    dash.vehicle.setVehicleState(VehicleState.ready);
    for (final mode in DriveMode.values) {
      dash.vehicle.setDriveMode(mode);
      await dash.settle();
      await expectFooter(tester, dash, trunk: false);
      final label = tester.widget<Text>(key('wild-drive-mode'));
      expect(label.data, mode.label);
      expect(label.style!.fontSize, 31.25);
      expect(label.style!.color, const Color(0xFFFFFFFF));
      final center = dash.rect('wild-drive-mode')!.center;
      expect((center - trunkSlot.center).distance, lessThan(0.5));
    }
    dash.vehicle.setSpeed(36);
    await dash.settle();
    await expectFooter(tester, dash, trunk: false);
    dash.container.read(themeProvider.notifier).setTheme(WildMood.day);
    await dash.settle();
    final lightLabel = tester.widget<Text>(key('wild-drive-mode'));
    expect(lightLabel.style!.color, const Color(0xFF000000));
    expect(
      (dash.rect('wild-drive-mode')!.center - trunkSlot.center).distance,
      lessThan(0.5),
    );

    dash.vehicle
      ..setSpeed(0)
      ..setVehicleState(VehicleState.parked);
    await dash.settle();
    await expectFooter(tester, dash, trunk: true);
    final parkedSlot = dash.rect('dash-trunk')!;
    expect((parkedSlot.topLeft - trunkSlot.topLeft).distance, lessThan(0.5));
    expect(
      (parkedSlot.bottomRight - trunkSlot.bottomRight).distance,
      lessThan(0.5),
    );
    expect(key('wild-drive-mode'), findsNothing);
  });

  testWidgets(
    'temperature rows stay centered with matching bubbles and live warning colours',
    (tester) async {
      final dash = await Dash.boot(tester, profiles.last, theme: wild);
      final motorIcon = key('wild-temperature-icon-MOTOR');
      final batteryIcon = key('wild-temperature-icon-BATTERY');
      final motor = key('wild-value-MOTOR');
      final battery = key('wild-value-BATTERY');
      final group = key('wild-temperatures');
      final divider = key('wild-temperature-divider');
      final panel = key(WildLayout.leftPagesId);

      BoxDecoration bubble(Finder icon) =>
          tester
                  .widget<DecoratedBox>(
                    find.descendant(
                      of: icon,
                      matching: find.byType(DecoratedBox),
                    ),
                  )
                  .decoration
              as BoxDecoration;

      for (final palette in [WildMood.night, WildMood.day]) {
        dash.container.read(themeProvider.notifier).setTheme(palette);
        dash.vehicle
          ..setMotorTemp(41)
          ..setBatteryTemp(33);
        await dash.settle();

        final center = tester.getCenter(group);
        expect((center - tester.getCenter(panel)).distance, lessThan(0.5));
        expect(
          tester.getRect(motorIcon).size,
          tester.getRect(batteryIcon).size,
        );
        expect(bubble(motorIcon), bubble(batteryIcon));
        expect(
          tester.getRect(motorIcon).left,
          closeTo(tester.getRect(batteryIcon).left, 0.5),
        );
        expect(
          tester.getRect(motor).left,
          closeTo(tester.getRect(battery).left, 0.5),
        );
        expect(
          tester.getRect(motor).bottom,
          lessThan(tester.getRect(find.text('MOTOR')).top),
        );
        expect(
          tester.getRect(battery).bottom,
          lessThan(tester.getRect(find.text('BATTERY')).top),
        );
        expect(
          tester.getRect(divider).width,
          lessThan(tester.getRect(group).width),
        );
        expect(tester.getCenter(divider).dx, closeTo(center.dx, 0.5));
        expect(tester.widget<Text>(motor).style!.fontFamily, 'Archivo');
        expect(tester.widget<Text>(motor).style!.color, palette.bone);
        expect(
          tester.widget<Text>(find.text('MOTOR')).style!.color,
          palette.ash,
        );

        dash.vehicle
          ..setMotorTemp(150)
          ..setBatteryTemp(70);
        await dash.settle();
        expect(tester.widget<Text>(motor).data, '150°C');
        expect(tester.widget<Text>(motor).style!.color, palette.warning);
        expect(tester.widget<Text>(battery).data, '70°C');
        expect(tester.widget<Text>(battery).style!.color, palette.critical);
        expect((tester.getCenter(group) - center).distance, lessThan(0.5));
      }
    },
  );

  testWidgets('charging vine and wildlife follow the live percentage', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.first, theme: wild);
    final vehicle = dash.vehicle;
    final track = key('wild-charge-track');
    final vine = key('wild-charge-vine');
    final particle = key('wild-charge-particle');
    const start = 5 * math.pi / 6;
    const sweep = 4 * math.pi / 3;

    List<Invocation> drawCalls(Finder finder, Symbol method) {
      final canvas = TestRecordingCanvas();
      tester
          .widget<CustomPaint>(finder)
          .painter!
          .paint(canvas, const Size(590, 590));
      return [
        for (final call in canvas.invocations)
          if (call.invocation.memberName == method) call.invocation,
      ];
    }

    Offset particleAt() =>
        drawCalls(particle, #drawCircle).last.positionalArguments.first
            as Offset;
    Offset point(double fraction) {
      final angle = start + sweep * fraction;
      return const Offset(295, 318) +
          Offset(math.cos(angle), math.sin(angle)) * 237;
    }

    bool visible(String sprite) =>
        tester
            .widget<AnimatedOpacity>(key('wild-charge-sprite-$sprite'))
            .opacity >
        0;
    Future<void> chargeTo(int soc) async {
      vehicle.setBattery(soc);
      await dash.settle();
      expect(tester.widget<Text>(key('wild-charge-soc')).data, '$soc%');
      final baseArc = drawCalls(track, #drawArc).single;
      expect(baseArc.positionalArguments[1], closeTo(start, 1e-8));
      expect(baseArc.positionalArguments[2], closeTo(sweep, 1e-8));
      final activeArc = drawCalls(vine, #drawArc);
      expect(activeArc.length, soc == 0 ? 0 : 1);
      if (soc > 0) {
        expect(activeArc.single.positionalArguments[1], closeTo(start, 1e-8));
        expect(
          activeArc.single.positionalArguments[2],
          closeTo(sweep * soc / 100, 1e-8),
        );
      }
      expect(visible('kingfisher'), soc >= 20);
      expect(visible('monkey'), soc >= 40);
      expect(visible('tiger'), soc >= 90);
      expect(key('wild-charge-wood'), findsOneWidget);
    }

    vehicle
      ..setBattery(0)
      ..setCharging(true);
    await chargeTo(0);
    expect(particle, findsNothing);
    vehicle.setBattery(50);
    await tester.pump();
    await tester.pump();
    for (final expected in [0.125, 0.375, 0.5, 0.375, 0.125, 0.0]) {
      await tester.pump(const Duration(milliseconds: 500));
      expect((particleAt() - point(expected)).distance, lessThan(0.01));
    }
    await tester.pump(const Duration(milliseconds: 500));
    final beforeChange = particleAt();
    vehicle.setBattery(66);
    await tester.pump();
    expect((particleAt() - beforeChange).distance, lessThan(0.01));
    vehicle.setBattery(8);
    await tester.pump();
    expect((particleAt() - point(0.08)).distance, lessThan(0.01));

    for (final percent in [19, 20, 39, 40, 79, 80, 89, 90, 95, 89, 100]) {
      await chargeTo(percent);
      final eta80 = tester.widget<Text>(key('wild-charge-eta-80')).data;
      expect(eta80 == 'Reached', percent >= 80);
    }
    expect(particle, findsNothing);
    await chargeTo(54);
    vehicle.setChargerState(ChargingState.notCharging);
    await dash.settle();
    expect(particle, findsNothing);
    expect(find.text('Check charger connection'), findsOneWidget);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    vehicle.setChargerState(ChargingState.charging);
    await dash.settle();
    expect((particleAt() - point(0)).distance, lessThan(0.01));
    await tester.pump(const Duration(seconds: 1));
    expect((particleAt() - point(0)).distance, lessThan(0.01));

    vehicle.setCharging(false);
    await dash.settle();
    vehicle
      ..setBattery(90)
      ..setCharging(true)
      ..setHyperCharger(true);
    await tester.pump();
    expect(visible('tiger'), isTrue);
    await tester.tap(key('wild-charge-label'));
    await dash.settle();
    expect(key('charge-limit-popup'), findsOneWidget);
  });

  testWidgets('charging keeps the day background and core status controls', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.first, theme: wild);
    dash.container.read(themeProvider.notifier).setTheme(WildMood.day);
    await dash.settle();
    AssetBackground ground() {
      final layer = find.byType(BackgroundLayer);
      final image = tester.widget<Image>(
        find.descendant(of: layer, matching: find.byType(Image)),
      );
      expect(image.fit, BoxFit.fill, reason: 'all corner leaves stay in frame');
      expect(
        (image.image as AssetImage).assetName,
        'assets/themes/wild/foliage.png',
      );
      return tester.widget<BackgroundLayer>(layer).spec as AssetBackground;
    }

    final rideGround = ground();
    final torqueY = dash.rect('wild-torque')!.center.dy;
    dash.vehicle
      ..setBattery(54)
      ..setCharging(true);
    await dash.settle();
    expect(tester.widget<Text>(key('wild-charge-soc')).data, '54%');
    expect(dash.rect('wild-charge-power')!.center.dy, closeTo(torqueY, 1));
    expect(
      dash.rect('wild-charge-details-slot')!.topLeft,
      const Offset(966, WildLayout.chargeRightMetricsTop),
    );
    expect(dash.rect('wild-charge-details-slot')!.size, const Size(260, 154));
    await expectFooter(tester, dash, trunk: true);
    expect(dash.container.read(shownThemeProvider), WildMood.day);
    final chargeGround = ground();
    expect(chargeGround.asset, rideGround.asset);
    expect(chargeGround.wash, rideGround.wash);
    expect(key('turn-left'), findsOneWidget);
    await tester.tap(key('dash-trunk'));
    await dash.settle();
    expect(dash.container.read(vehicleProvider).trunkOpen, isTrue);

    expect(find.text('Charge details'), findsNothing);
    dash.vehicle.setHotspot(true);
    await dash.settle();
    await expectFooter(tester, dash, trunk: true);
    expect(ground().asset, rideGround.asset);
  });

  for (final palette in [WildMood.night, WildMood.day]) {
    testWidgets(
      '${palette.name} charging power follows pack telemetry and BMS status',
      (tester) async {
        final dash = await Dash.boot(
          tester,
          profiles.last,
          theme: wild,
          overrides: [
            vehicleProvider.overrideWith(_WidgetVehicle.new),
            batteryDiagnosticsProvider.overrideWith(_ChargingBms.new),
          ],
        );
        final vehicle = dash.vehicle as _WidgetVehicle;
        final bms = dash.container.read(
          batteryDiagnosticsProvider.notifier,
        ) as _ChargingBms;
        dash.container.read(themeProvider.notifier).setTheme(palette);
        await dash.settle();
        expect(key('wild-charge-power'), findsNothing);
        vehicle.setCharging(true);
        vehicle
          ..setBatteryTemp(33)
          ..update((v) => v.copyWith(chargeStartTime: '9:25 PM'));

        void report(double amps) => vehicle.update(
          (v) => v.copyWith(packVoltage: 52, packCurrent: amps),
        );
        double? fraction() => tester
            .widget<WildProgress>(key('wild-charge-power-progress'))
            .fraction;

        report(10);
        await dash.settle();
        expect(
          tester.widget<Text>(key('wild-value-BATTERY TEMP')).data,
          '33°C',
        );
        expect(
          tester.widget<Text>(key('wild-value-CHARGE STARTED')).data,
          '9:25 PM',
        );
        final details = dash.rect('wild-charge-details')!;
        final detailsSlot = dash.rect('wild-charge-details-slot')!;
        final battery = dash.rect('wild-charge-details-battery')!;
        final clock = dash.rect('wild-charge-details-clock')!;
        final divider = dash.rect('wild-charge-details-divider')!;
        expect((details.center - detailsSlot.center).distance, lessThan(0.5));
        expect(battery.width, closeTo(54, 0.5));
        expect(battery.size, clock.size);
        expect(battery.left, closeTo(clock.left, 0.5));
        expect(
          dash.rect('wild-value-BATTERY TEMP')!.left,
          closeTo(dash.rect('wild-value-CHARGE STARTED')!.left, 0.5),
        );
        expect(divider.width / details.width, closeTo(0.8, 0.01));
        expect(divider.center.dx, closeTo(details.center.dx, 0.5));
        vehicle.update((v) => v.copyWith(chargeStartTime: 'before 11:59 PM'));
        await dash.settle();
        final earlierStart = key('wild-value-CHARGE STARTED');
        expect(tester.widget<Text>(earlierStart).data, 'before 11:59 PM');
        expect(
          tester.renderObject<RenderParagraph>(earlierStart).didExceedMaxLines,
          isFalse,
        );
        expect(
          dash.rect('wild-value-CHARGE STARTED')!.right,
          lessThanOrEqualTo(detailsSlot.right + 0.5),
        );
        expect(find.text('0.52 kW'), findsOneWidget);
        expect(fraction(), closeTo(520 / 750, 1e-6));
        expect(find.text('ENERGY USED'), findsNothing);
        expect(find.text('Cell Balancing Unavailable'), findsOneWidget);
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.text('Cell Balancing Unavailable'),
              )
              .didExceedMaxLines,
          isFalse,
        );
        final pill = dash.rect('wild-charge-balancing');
        final slot = dash.rect('wild-charge-power')!;
        expect(pill!.center.dx, closeTo(slot.center.dx, 0.5));

        bms.report(false);
        await dash.settle();
        expect(find.text('Cell Balancing Inactive'), findsOneWidget);
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.text('Cell Balancing Inactive'),
              )
              .didExceedMaxLines,
          isFalse,
        );
        expect(dash.rect('wild-charge-balancing'), pill);
        bms.report(true, limitW: 600);
        await dash.settle();
        expect(find.text('Cell Balancing Active'), findsOneWidget);
        expect(dash.rect('wild-charge-balancing'), pill);
        expect(fraction(), closeTo(520 / 600, 1e-6));

        report(4);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        final animated = tester
            .widget<Text>(key('wild-value-CHARGING POWER'))
            .data!;
        final reading = double.parse(animated.split(' ').first);
        expect(fraction(), closeTo((reading / 0.6).clamp(0, 1), 0.01));
        await dash.settle();
        expect(find.text('0.21 kW'), findsOneWidget);
        report(30);
        await dash.settle();
        expect(find.text('1.56 kW'), findsOneWidget);
        expect(fraction(), 1);

        report(0);
        await dash.settle();
        expect(find.text('0.00 kW'), findsOneWidget);
        expect(fraction(), 0);
        vehicle.update((v) => v.copyWith(packVoltage: 0, busVoltage: 0));
        bms.report(null);
        await dash.settle();
        expect(tester.widget<Text>(key('wild-value-CHARGING POWER')).data, '—');
        expect(fraction(), isNull);
        expect(find.text('Cell Balancing Unavailable'), findsOneWidget);
        expect(dash.rect('wild-charge-balancing'), pill);

        vehicle.setHyperCharger(true);
        await dash.settle();
        expect(fraction(), isNull);
        bms.report(null, limitW: 2000);
        await dash.settle();
        final liveReading = tester
            .widget<Text>(key('wild-value-CHARGING POWER'))
            .data!;
        expect(
          fraction(),
          closeTo(double.parse(liveReading.split(' ').first) / 2, 0.005),
        );
        vehicle.setCharging(false);
        await dash.settle();
        expect(key('wild-charge-power'), findsNothing);
      },
    );
  }

  testWidgets('remembers independently swiped widgets after lock and restart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      PrefsKeys.termsAccepted: kTermsVersion,
      PrefsKeys.accessWelcomed: true,
      PrefsKeys.welcomeTourSeen: true,
    });
    await PrefsService.init();
    addTearDown(PrefsService.resetForTest);
    var dash = await Dash.boot(tester, profiles.first, theme: wild);
    final left = key(WildLayout.leftPagesId);
    final right = key(WildLayout.rightPagesId);
    await tester.fling(left, const Offset(-110, 0), 700);
    await dash.settle();

    // The last page wraps from the right panel's default Torque page.
    await tester.fling(right, const Offset(110, 0), 700);
    await dash.settle();
    expect(dash.container.read(clusterPagePreferencesProvider), {
      WildLayout.leftPagesId: WildPage.music.name,
      WildLayout.rightPagesId: WildPage.weather.name,
    });

    void expectSelections() {
      final shown = dash.container.read(clusterPageShownProvider);
      expect(
        shown[WildLayout.leftPagesId]?.$2,
        WildLayout.leftPages.indexOf(WildPage.music),
      );
      expect(
        shown[WildLayout.rightPagesId]?.$2,
        WildLayout.rightPages.indexOf(WildPage.weather),
      );
      expect(
        find.descendant(of: left, matching: key('wild-music-unpaired')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: right, matching: key('wild-weather')),
        findsOneWidget,
      );
    }

    dash.vehicle.setLocked(true);
    await dash.settle();
    dash.vehicle.setLocked(false);
    await dash.settle();
    expectSelections();

    await tester.pumpWidget(const SizedBox.shrink());
    await PrefsService.init();
    dash = await Dash.boot(tester, profiles.first, theme: wild);
    expectSelections();
  });

  testWidgets(
    'This Ride follows display sessions and Torque follows telemetry',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
      addTearDown(PrefsService.resetForTest);
      final dash = await Dash.boot(
        tester,
        profiles.first,
        theme: wild,
        overrides: [vehicleProvider.overrideWith(_WidgetVehicle.new)],
      );
      final vehicle = dash.vehicle as _WidgetVehicle;
      final display = dash.container.read(headUnitDisplayProvider.notifier);

      vehicle.update((v) => v.copyWith(odometer: 1256, odometerM: 1256000));
      display.set(false);
      await dash.settle();
      display.set(true);
      await dash.settle();
      vehicle.update((v) => v.copyWith(odometerM: 1257200, torque: 21));
      await dash.settle();
      expect(
        tester.widget<WildProgress>(key('wild-torque-progress')).fraction,
        closeTo(0.3, 0.12),
      );
      expect(find.text('21 Nm'), findsOneWidget);

      final show = dash.container
          .read(clusterPageRequestProvider.notifier)
          .show;
      show(
        WildLayout.leftPagesId,
        WildLayout.leftPages.indexOf(WildPage.thisTrip),
      );
      await dash.settle();
      expect(find.text('THIS RIDE'), findsOneWidget);
      expect(find.text('1.2 km'), findsOneWidget);
      final scooter = tester.widget<Image>(key('wild-this-ride-scooter'));
      expect(
        scooter.image,
        const AssetImage('assets/themes/wild/this-ride-scooter.webp'),
      );
      expect(scooter.width, 150);
      expect(scooter.height, 62);

      expect(
        tester
            .widget<Text>(key('wild-this-trip-total'))
            .textSpan!
            .toPlainText(),
        '1 256 km  ALL TIME',
      );

      display.set(false);
      expect(PrefsService.getDouble(PrefsKeys.lastScreenTripMeters, 0), 1200);
      vehicle.update((v) => v.copyWith(odometerM: 1257300));
      expect(dash.container.read(screenTripProvider), 1200);
      display.set(true);
      await dash.settle();
      expect(find.text('0 km'), findsOneWidget);
      vehicle.update((v) => v.copyWith(odometerM: 1257600));
      await dash.settle();
      expect(find.text('0.3 km'), findsOneWidget);
    },
  );

  testWidgets('Trip keeps its readouts centered with or without Reset', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.last, theme: wild);
    dash.vehicle
      ..setVehicleState(VehicleState.parked)
      ..setOdometer(1256)
      ..setTrip(23.15);
    dash.container
        .read(clusterPageRequestProvider.notifier)
        .show(
          WildLayout.rightPagesId,
          WildLayout.rightPages.indexOf(WildPage.trip),
        );
    await dash.settle();

    final trip = key('wild-value-TRIP');
    final odometer = key('wild-value-ODOMETER');
    final tripUnit = key('wild-unit-TRIP');
    final odoUnit = key('wild-unit-ODOMETER');
    final tripLabel = find.text('TRIP');
    final odoLabel = find.text('ODOMETER');
    final reset = key('trip-reset');
    final resetIcon = key('wild-trip-reset-icon');
    final group = key('wild-trip');
    final panel = key(WildLayout.rightPagesId);
    final divider = key('wild-trip-divider');

    void expectAligned() {
      final tripBounds = tester.getRect(trip);
      final odoBounds = tester.getRect(odometer);
      final tripUnitBounds = tester.getRect(tripUnit);
      final odoUnitBounds = tester.getRect(odoUnit);
      expect(tripBounds.left, closeTo(odoBounds.left, 0.5));
      expect(tripUnitBounds.left, closeTo(odoUnitBounds.left, 0.5));
      expect(
        tester.getCenter(tripLabel).dx,
        closeTo((tripBounds.left + tripUnitBounds.right) / 2, 0.5),
      );
      expect(
        tester.getCenter(odoLabel).dx,
        closeTo((odoBounds.left + odoUnitBounds.right) / 2, 0.5),
      );
      expect(
        tester.getRect(tripLabel).top - tripUnitBounds.bottom,
        closeTo(tester.getRect(odoLabel).top - odoUnitBounds.bottom, 0.5),
      );
    }

    for (final palette in [WildMood.night, WildMood.day]) {
      dash.container.read(themeProvider.notifier).setTheme(palette);
      await dash.settle();
      final bounds = tester.getRect(group);
      final line = tester.getRect(divider);
      expect((bounds.center - tester.getCenter(panel)).distance, lessThan(0.5));
      expect(line.center.dx, closeTo(bounds.center.dx, 0.5));
      expect(line.width, closeTo(bounds.width * 0.8, 0.5));
      expect(tester.widget<Text>(trip).data, '23.15');
      expect(tester.widget<Text>(odometer).data, '1 256');
      expect(tester.widget<Text>(tripUnit).data, 'KM');
      expect(tester.widget<Text>(odoUnit).data, 'KM');
      expectAligned();
      expect(tester.widget<Text>(trip).style!.color, palette.bone);
      expect(tester.widget<Text>(find.text('TRIP')).style!.color, palette.ash);
      expect(
        tester.renderObject<RenderParagraph>(trip).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester.getRect(resetIcon).left,
        greaterThan(tester.getRect(tripUnit).right),
      );
      expect(
        tester.getCenter(resetIcon).dy,
        closeTo(tester.getCenter(trip).dy, 0.5),
      );
      expect(reset.hitTestable(), findsOneWidget);
      expect(dash.rect('trip-reset')!.width, closeTo(80, 0.5));

      final tripIcon = tester.getRect(key('wild-trip-icon'));
      final odometerIcon = tester.getRect(key('wild-odometer-icon'));
      expect(tripIcon.width, closeTo(odometerIcon.width, 0.5));
      expect(tripIcon.height, closeTo(odometerIcon.height, 0.5));
      final temperatureIcon = key('wild-temperature-icon-MOTOR');
      expect(
        tripIcon.width,
        closeTo(tester.getRect(temperatureIcon).width, 0.5),
      );
      expect(
        tripIcon.height,
        closeTo(tester.getRect(temperatureIcon).height, 0.5),
      );
      final tripTile = tester.widget<DecoratedBox>(
        find.descendant(
          of: key('wild-trip-icon'),
          matching: find.byType(DecoratedBox),
        ),
      );
      final temperatureTile = tester.widget<DecoratedBox>(
        find.descendant(
          of: temperatureIcon,
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(tripTile.decoration, temperatureTile.decoration);
      expect(tripIcon.left, closeTo(odometerIcon.left, 0.5));
      final icons = find.descendant(of: group, matching: find.byType(Icon));
      expect(
        tester.widgetList<Icon>(icons).map((icon) => icon.icon),
        containsAll([Icons.route_rounded, Icons.speed_rounded]),
      );
    }

    final parked = tester.getRect(group);
    final initialTripUnit = tester.getRect(tripUnit);
    await tester.tap(reset);
    await dash.settle();
    expect(dash.container.read(tripResetProvider), isTrue);
    dash.container.read(tripResetProvider.notifier).confirm();
    await dash.settle();
    expect(tester.widget<Text>(trip).data, '0.00');
    expect(tester.getRect(tripUnit), initialTripUnit);
    expectAligned();

    dash.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSpeed(42);
    await dash.settle();
    expect(reset, findsNothing);
    expect(tester.getRect(group), parked);
    expect(tester.widget<Text>(trip).data, '0.00');
    expectAligned();

    dash.vehicle.setOdometer(1234567);
    await dash.settle();
    expect(tester.widget<Text>(odometer).data, '1 234 567');
    expect(tester.getRect(tripUnit), initialTripUnit);
    expectAligned();
    expect(
      tester.renderObject<RenderParagraph>(odometer).didExceedMaxLines,
      isFalse,
    );
    expect(
      tester.getRect(odometer).right,
      lessThanOrEqualTo(tester.getRect(panel).right),
    );
    expect(
      (tester.getCenter(group) - tester.getCenter(panel)).distance,
      lessThan(0.5),
    );
  });

  testWidgets('weather fetches only while selected and honors retry-after', (
    tester,
  ) async {
    var calls = 0;
    final clock = tester.binding.clock;
    final start = clock.now();
    final dash = await Dash.boot(
      tester,
      profiles.first,
      theme: wild,
      overrides: [
        weatherClockProvider.overrideWithValue(
          () => clock.now().difference(start),
        ),
        fetchWeatherProvider.overrideWithValue((client, area) async {
          expect(area, (latitude: 130, longitude: 776));
          calls++;
          if (calls == 1) {
            throw const WeatherRequestException(429, Duration(minutes: 30));
          }
          return (celsius: 23.0, conditions: 2, day: true, aqi: 225);
        }),
      ],
    );
    dash.container.read(weatherAreaProvider.notifier).report('12.976 77.594');
    final show = dash.container.read(clusterPageRequestProvider.notifier).show;
    await dash.settle();
    expect(calls, 0);
    show(
      WildLayout.leftPagesId,
      WildLayout.leftPages.indexOf(WildPage.weather),
    );
    await dash.settle();
    expect(calls, 1);
    await tester.pump(const Duration(minutes: 29));
    expect(calls, 1);
    await tester.pump(const Duration(minutes: 1));
    await dash.settle();
    expect(calls, 2);
    expect(find.text('23°C'), findsOneWidget);
    expect(find.text('PARTLY CLOUDY'), findsOneWidget);
    expect(find.text('AQI - 225'), findsOneWidget);
    expect(find.text('Open-Meteo · CAMS'), findsNothing);
    await tester.tap(key('wild-weather-sources'));
    await dash.settle();
    final card = dash.container.read(qrCardProvider)!;
    expect(card.caption, contains('CAMS ENSEMBLE'));
    expect(card.url, 'https://open-meteo.com/en/licence');
    dash.container.read(qrCardProvider.notifier).close();
    await dash.settle();
    expect(
      tester.widget<WildProgress>(key('wild-weather-aqi-bar')).fraction,
      0.45,
    );
    show(
      WildLayout.rightPagesId,
      WildLayout.rightPages.indexOf(WildPage.weather),
    );
    await dash.settle();
    expect(calls, 2);

    final display = dash.container.read(headUnitDisplayProvider.notifier);
    display.set(false);
    await tester.pump(const Duration(minutes: 20));
    expect(calls, 2);
    display.set(true);
    await dash.settle();
    expect(calls, 3);
    show(
      WildLayout.leftPagesId,
      WildLayout.leftPages.indexOf(WildPage.temperatures),
    );
    await dash.settle();
    show(
      WildLayout.rightPagesId,
      WildLayout.rightPages.indexOf(WildPage.torque),
    );
    await dash.settle();
    await tester.pump(const Duration(minutes: 20));
    expect(calls, 3);
  });
}

Finder expectLamp(String id, String asset, WidgetTester tester) {
  final finder = find.descendant(
    of: find.byKey(ValueKey(id)),
    matching: find.byType(Image),
  );
  final image = tester.widget<Image>(finder);
  expect(
    (image.image as AssetImage).assetName,
    'assets/themes/wild/$asset.png',
  );
  return finder;
}

Future<void> expectFooter(
  WidgetTester tester,
  Dash dash, {
  required bool trunk,
}) async {
  dash.container.read(toastProvider.notifier).dismiss();
  await dash.settle();
  Finder key(String id) => find.byKey(ValueKey(id));
  expect(key('dash-trunk'), trunk ? findsOneWidget : findsNothing);
  expect(key('wild-centre-clock'), findsNothing);
  expect(key('status-bell'), findsNothing);
  final batteryIcon = expectLamp('wild-battery', 'battery', tester);
  expect(tester.widget<Image>(batteryIcon).width, 42.5);
  final bt = dash.rect('status-bt')!;
  final wifi = dash.rect('status-wifi')!;
  final battery = dash.rect('wild-battery')!;
  final status = dash.rect('status-clock')!;
  expect(battery.left, closeTo(58, 0.5));
  expect(battery.center.dy, closeTo(wifi.center.dy, 0.5));
  expect(status.center.dy, closeTo(bt.center.dy, 0.5));
  expect(status.left, greaterThanOrEqualTo(bt.right - 0.5));
  expect(status.right, closeTo(1234, 0.5));
  expect(dash.rect('turn-left')!.center.dx, closeTo(490, 0.5));
  expect(dash.rect('turn-right')!.center.dx, closeTo(788, 0.5));
  if (trunk) {
    expect(dash.rect('dash-trunk')!.bottom, closeTo(768, 0.5));
    expect(
      dash.overlaps([
        'dash-trunk',
        'status-apps',
        'status-settings',
        'status-wifi',
        'status-hotspot',
        'status-bt',
        'status-clock',
        'turn-left',
        'turn-right',
      ]),
      isEmpty,
    );
  }
  expect(key('status-strip-background'), findsNothing);
  for (final id in [
    'turn-left',
    'turn-right',
    'footer-hill-hold',
    'footer-high-beam',
    'footer-low-beam',
    'footer-drl',
  ]) {
    if (dash.rect(id) case final signal?) {
      expect(signal.center.dy, closeTo(status.center.dy, 0.5), reason: id);
    }
  }
}

class _WidgetVehicle extends VehicleNotifier {
  void update(VehicleData Function(VehicleData) change) =>
      state = change(state);
}

class _ChargingBms extends BatteryDiagnosticsNotifier {
  @override
  BatteryDiagnostics build() => const BatteryDiagnostics();

  void report(bool? status, {double? limitW}) {
    state = BatteryDiagnostics(balancingActive: status, chargeLimitW: limitW);
  }
}
