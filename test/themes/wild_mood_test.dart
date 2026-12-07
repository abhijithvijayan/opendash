import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/alert_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart' show AssetBackground;
import 'package:opendash/themes/registry.dart';
import 'package:opendash/themes/wild_mood/wild_mood.dart';

import '../conformance/support.dart';

void main() {
  setUpAll(loadDashFonts);

  const wild = WildMood();
  Finder key(String id) => find.byKey(ValueKey(id));

  testWidgets('moves Wild Mood indicators and preserves the speed warning', (
    tester,
  ) async {
    final dash = await Dash.boot(tester, profiles.first, theme: wild);
    dash.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSpeed(92)
      ..setPositionLight(true)
      ..setCruise(CruiseMode.active);
    await dash.settle();
    expect(key('tt-speedLimit'), findsOneWidget);
    expect(key('tt-cruise'), findsNothing);
    expect(
      dash.container.read(activeAlertsProvider).map((alert) => alert.kind),
      contains(AlertKind.speedLimitExceeded),
    );
    expect(
      dash.rect('footer-cruise')!.left,
      greaterThanOrEqualTo(dash.rect('footer-drl')!.right - 0.5),
    );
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
    final torque = dash.rect('wild-value-TORQUE')!;
    expect(
      torque.center.dy,
      closeTo(dash.rect('wild-value-POWER')!.center.dy, 0.5),
    );
    final art = dash.rect('wild-ride-art')!;
    expect(dash.rect('wild-mood-data')!.left - art.right, greaterThan(110));
    await swipe('wild-mood-data');
    expect(key('wild-value-ODOMETER').hitTestable(), findsOneWidget);
  });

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
        pairingPanel.top - dash.rect('wild-mood-left')!.top,
        closeTo(12, 0.5),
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
        dash.rect('wild-music-player')!.top,
        closeTo(pairingPanel.top, 0.5),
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
      expect(drlSlot.left, closeTo(beamSlot.right, 0.5));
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
    final motorY = dash.rect('wild-value-MOTOR')!.center.dy;
    final torqueY = dash.rect('wild-value-TORQUE')!.center.dy;
    final rideBattery = find
        .descendant(of: key('wild-cluster'), matching: find.byType(Image))
        .evaluate()
        .map((e) => e.widget)
        .whereType<Image>()
        .singleWhere(
          (image) =>
              (image.image as AssetImage).assetName ==
              'assets/themes/wild/battery.png',
        );
    expect(rideBattery.width, 45);

    dash.vehicle
      ..setBattery(54)
      ..setCharging(true);
    await dash.settle();
    expect(tester.widget<Text>(key('wild-charge-soc')).data, '54%');
    expect(
      dash.rect('wild-value-CHARGING POWER')!.center.dy,
      closeTo(motorY, 1),
    );
    expect(
      dash.rect('wild-value-BATTERY TEMP')!.center.dy,
      closeTo(torqueY, 2),
    );
    final chargeBattery = find
        .descendant(of: key('wild-charging'), matching: find.byType(Image))
        .evaluate()
        .map((e) => e.widget)
        .whereType<Image>()
        .singleWhere(
          (image) =>
              (image.image as AssetImage).assetName ==
              'assets/themes/wild/battery.png',
        );
    expect(chargeBattery.width, 45);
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

Future<void> expectFooter(WidgetTester tester, Dash dash, {required bool trunk}) async {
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
  expect(battery.left, closeTo(83, 0.5));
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
