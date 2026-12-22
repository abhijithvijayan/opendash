// Renders every screen of the OpenDash Link flow on the scooter's 1280x768
// panel, against the mock platform, for a UX walk-through. Here rather than in
// tool/screenshots because it needs the theme fixtures the tests load. Run:
//   flutter test test/tools/link_flow_render_test.dart --dart-define=OPENDASH_NO_DEV_PANEL=true
// PNGs land in build/screenshots/link.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:opendash/state/link_state.dart';
import 'package:opendash/state/link_update.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/registry.dart';

const out = 'build/screenshots/link';
const size = Size(1280, 768);
const dpr = 236.0 / 160;
const path = '/mock/apks/${PlatformService.linkUpdateFile}';

/// A mock scooter whose link download can be held half way.
class _Scooter extends MockPlatformService {
  Completer<String?>? hold;
  int got = 0;

  @override
  Future<String?> partDownload(String url, {required String id, String? cert}) => hold?.future ?? super.partDownload(url, id: id, cert: cert);

  @override
  int downloadProgress(String filename) => filename == PlatformService.linkUpdateFile ? got : super.downloadProgress(filename);
}

// ignore_for_file: invalid_use_of_visible_for_testing_member
void main() {
  AccessNotifier.debugAskAfterUnlock = false;
  AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 12);
  TrustedClock.wall = () => DateTime(2026, 1, 1, 10, 24);
  AutoBrightness.clock = () => DateTime(2026, 1, 1, 12);
  RidingFeature.debugDefaults = const {RidingFeature.autoBrightness: false};

  testWidgets('OpenDash Link flow', timeout: Timeout.none, (t) async {
    await _fonts();
    t.view.physicalSize = size;
    t.view.devicePixelRatio = dpr;
    final p = _Scooter()
      ..linkEngine = false
      ..linkRelease = null;
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: key,
      child: ProviderScope(
        overrides: [
          chosenSkinProvider.overrideWithValue(classicTheme),
          platformServiceProvider.overrideWithValue(p),
        ],
        child: const OpenDashApp(),
      ),
    ));
    await t.pump();
    final c = ProviderScope.containerOf(t.element(find.byType(OpenDashApp)));
    final v = c.read(vehicleProvider.notifier);
    c.read(themeProvider.notifier).setTheme(classicTheme.defaultNight.palette);
    await t.pump(const Duration(seconds: 3));
    v
      ..setLocked(false)
      ..setBattery(82)
      ..setSpeed(0)
      ..setPower(0)
      ..setVehicleState(VehicleState.parked)
      ..setSideStand(true)
      // Off Wi-Fi nothing downloads by itself, so each state can be shown.
      ..setWifi(false);
    await t.pump(const Duration(seconds: 6));

    Future<void> settle([int ms = 1500]) async {
      await t.pump();
      for (var gone = 0; gone < ms; gone += 33) {
        await t.pump(const Duration(milliseconds: 33));
      }
    }

    Future<void> shot(String name) async {
      await settle();
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final img = await b.toImage(pixelRatio: dpr);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        img.dispose();
        File('$out/$name.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
      });
      final ex = t.takeException();
      // ignore: avoid_print
      print(ex == null ? '  $out/$name.png' : 'EXCEPTION $name: $ex');
    }

    final link = c.read(linkStateProvider.notifier);
    final update = c.read(linkUpdateProvider.notifier);
    c.listen(linkUpdateProvider, (_, _) {});
    final card = find.byKey(const ValueKey('link-card'));

    Future<void> updates() async {
      c.read(otaScreenOpenProvider.notifier).open();
      await settle();
      c.invalidate(linkEngineInstalledProvider);
      c.invalidate(linkConsentProvider);
      await settle(400);
      if (card.evaluate().isEmpty) {
        await t.scrollUntilVisible(card, 200, scrollable: find.byType(Scrollable).last);
      }
      await t.ensureVisible(card);
      await settle(600);
    }

    Future<void> home() async {
      c.read(otaScreenOpenProvider.notifier).close();
      await settle(2500);
    }

    void release(int build, String version) {
      p
        ..linkRelease = MockPlatformService.fakeLinkRelease(build: build, version: version)
        ..linkInstallsTo = build
        ..apkInfos[path] = ApkInfo(package: linkEnginePackage, versionCode: build, versionName: version, signer: MockPlatformService.ownSigner);
    }

    // ---- 1. A scooter that has no engine, and nothing published yet.
    await updates();
    await shot('01-updates-no-engine');

    // ---- 2. A release is found.
    release(1, '0.1.0');
    await update.check();
    await updates();
    await shot('02-updates-available-first');

    // ---- 3. Downloading.
    p
      ..hold = Completer<String?>()
      ..got = 420;
    unawaited(update.startDownload());
    await settle(900);
    await updates();
    await shot('03-updates-downloading');

    // ---- 4. Downloaded and checked.
    p.hold!.complete(path);
    p.hold = null;
    await settle();
    await updates();
    await shot('04-updates-ready-first');

    // ---- 5. The home-screen card, at a stop in Park.
    await home();
    await shot('05-home-card-first');

    // ---- 6. "Install now": the passcode comes first.
    c.read(partUpdateOfferProvider.notifier).install('link', 1);
    await settle();
    await shot('06-passcode');

    // ---- 7. Android confirmed: installed.
    if (c.read(passcodeGateProvider).open) {
      for (final d in [1, 2, 3, 4, 5, 6]) {
        c.read(passcodeGateProvider.notifier).enterDigit(d);
      }
    }
    await t.pump(const Duration(milliseconds: 900));
    await shot('07-home-installed-toast');

    // ---- 8. Installed, waiting for the companion's setup.
    await t.pump(const Duration(seconds: 8));
    await updates();
    await shot('08-updates-waiting-setup');

    // ---- 9. Set up and running.
    p.linkPending = jsonEncode({
      'v': 1,
      'from': 'companion',
      'enabled': true,
      'config': {
        'v': 1,
        'rotationId': 'cfg-2',
        'ttlSec': 3600,
        'transport': 'masque',
        'endpoints': ['162.159.198.1:443'],
        'params': {
          'allowedIps': ['104.16.0.0/13'],
        },
      },
    });
    await link.look();
    await settle();
    await updates();
    await shot('09-updates-link-on');

    // ---- 10. The VPN permission could not be switched on.
    p.linkConsentNow = false;
    await updates();
    await shot('10-updates-vpn-needed');
    p.linkConsentNow = true;

    // ---- 11. A download that fails its checks.
    release(2, '0.2.0');
    p.downloadedSha = 'bad';
    await update.check();
    await update.startDownload();
    await settle();
    await updates();
    await shot('11-updates-failed');
    p.downloadedSha = 'c0ffee';

    // ---- 12. An update of an engine that is there.
    update.retry();
    await updates();
    await shot('12-updates-available-update');
    await update.startDownload();
    await settle();
    await updates();
    await shot('13-updates-ready-update');
    await home();
    await shot('14-home-card-update');

    // ---- 15. The rider turns the link off.
    link.setEnabled(false);
    await updates();
    await shot('15-updates-off');

    await t.pumpWidget(const SizedBox.shrink());
    t.view.reset();
  });
}

Future<void> _fonts() async {
  Future<void> load(String family, List<String> paths) async {
    final l = FontLoader(family);
    for (final p in paths) {
      l.addFont(Future.value(ByteData.view(Uint8List.fromList(File(p).readAsBytesSync()).buffer)));
    }
    await l.load();
  }

  await load('Archivo', ['assets/fonts/Archivo-Variable.ttf']);
  await load('Barlow Condensed', [
    'assets/fonts/BarlowCondensed-Regular.ttf',
    'assets/fonts/BarlowCondensed-SemiBold.ttf',
  ]);
  await load('Chakra Petch', ['assets/fonts/ChakraPetch-Bold.ttf']);
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (root != null && icons.existsSync()) await load('MaterialIcons', [icons.path]);
}
