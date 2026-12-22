// Renders the README's screenshots at the scooter's 1280x768 panel, with the
// app's demo data, each by name, so they can be made again. Lives outside
// test/, so `flutter test` does not run it. Run:
//   flutter test tool/screenshots/render_test.dart --dart-define=OPENDASH_NO_DEV_PANEL=true
// PNGs land in build/screenshots: copy the README's to screenshots/, and
// build/screenshots/themes/* to screenshots/themes/.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/app_icon_cache.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/remove_apps.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import '../../test/helpers/stock.dart';

const out = 'build/screenshots';
const size = Size(1280, 768);
const dpr = 236.0 / 160;

// ignore_for_file: invalid_use_of_visible_for_testing_member
void main() {
  AccessNotifier.debugAskAfterUnlock = false;
  AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 12);
  TrustedClock.wall = () => DateTime(2026, 1, 1, 10, 24);
  AutoBrightness.clock = () => DateTime(2026, 1, 1, 12);
  RidingFeature.debugDefaults = const {RidingFeature.autoBrightness: false};

  testWidgets('README screenshots', timeout: Timeout.none, (t) async {
    final s = await _start(t, classicTheme);
    final v = s.v;
    final c = s.c;
    c.read(themeProvider.notifier).setTheme(DashTheme.dark);
    await _ride(t, v, DriveMode.hyper, 66, 6.0);
    await s.shot('riding');
    c.read(themeProvider.notifier).setTheme(DashTheme.light);
    await _ride(t, v, DriveMode.normal, 42, 2.4);
    await s.shot('light-theme');
    c.read(themeProvider.notifier).setTheme(DashTheme.dark);
    v.setCruise(CruiseMode.active);
    await _ride(t, v, DriveMode.normal, 48, 3.1);
    await s.shot('cruise');
    v.setCruise(CruiseMode.off);
    c.read(widgetPageProvider.notifier).set(1);
    await _ride(t, v, DriveMode.sport, 38, 5.2);
    await s.shot('performance');
    c.read(widgetPageProvider.notifier).set(0);
    await _ride(t, v, DriveMode.normal, 0, 0);
    await _park(t, v);
    c.read(controlPanelOpenProvider.notifier).open();
    await _settle(t);
    await s.shot('control-panel');
    c.read(controlPanelOpenProvider.notifier).close();
    await _settle(t);
    c.read(appLauncherOpenProvider.notifier).open();
    await _settle(t);
    await s.shot('apps');
    c.read(appLauncherOpenProvider.notifier).close();
    await _settle(t);
    c.read(diagnosticsOpenProvider.notifier).open();
    await _settle(t);
    await s.shot('diagnostics');
    c.read(diagnosticsOpenProvider.notifier).close();
    await _settle(t);
    v.setCharging(true);
    await _settle(t);
    await s.shot('charging');
    v.setCharging(false);
    v.setLocked(true);
    await t.pump(const Duration(seconds: 6));
    await _settle(t);
    await s.shot('lock');
    await s.done();
  });

  // One shot per palette of every theme, riding at the same moment:
  // themes/<theme>-<palette>.png.
  for (final theme in themeRegistry) {
    testWidgets('theme ${theme.id}', timeout: Timeout.none, (t) async {
      final s = await _start(t, theme);
      for (final p in theme.palettes) {
        s.c.read(themeProvider.notifier).setTheme(p.palette);
        await _ride(t, s.v, DriveMode.normal, 52, 3.4);
        await s.shot('themes/${theme.id}-${p.id}');
      }
      await s.done();
    });
  }
  // The Apps sheet over the dash with a head unit's worth of apps, each
  // with a plain drawn icon (no app's own artwork), and three in Recent.
  testWidgets('apps-sheet-full', timeout: Timeout.none, (t) async {
    final apps = await _HeadUnitApps.make(t);
    final s = await _start(t, classicTheme, overrides: apps.overrides);
    s.c.read(themeProvider.notifier).setTheme(DashTheme.dark);
    await _openApps(t, s);
    await s.shot('apps-sheet-full');
    await s.done();
  });

  // The Not trusted group's review: two apps the catalogue warns about
  // (made-up names), one ticked for removal.
  testWidgets('apps-review-remove', timeout: Timeout.none, (t) async {
    final apps = await _HeadUnitApps.make(t, flagged: true);
    final s = await _start(t, classicTheme, overrides: apps.overrides);
    s.c.read(themeProvider.notifier).setTheme(DashTheme.dark);
    await _openApps(t, s);
    s.c.read(removeAppsProvider.notifier).openReview();
    await _settle(t);
    s.c.read(removeAppsProvider.notifier).toggle(_HeadUnitApps.modTool);
    await _settle(t);
    await s.shot('apps-review-remove');
    await s.done();
  });

  // A notice from the project on the parked dash.
  testWidgets('notice-card', timeout: Timeout.none, (t) async {
    final s = await _start(t, classicTheme, overrides: [bundledCatalogProvider.overrideWithValue(_catalog(notice: true))]);
    s.c.read(themeProvider.notifier).setTheme(DashTheme.dark);
    await _park(t, s.v);
    await s.shot('notice-card');
    await s.done();
  });

  // Settings → Riding on a Gen 3 (service 7.1.30), at brake by wire.
  testWidgets('brake-by-wire', timeout: Timeout.none, (t) async {
    // Settings listens for Bluetooth, which has no Android side here.
    t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('in.abhijithvijayan.opendash.bt/events'), MockStreamHandler.inline(onListen: (_, _) {}));
    final s = await _start(t, classicTheme, overrides: [
      vehicleProvider.overrideWith(_Gen3Vehicle.new),
      scooterCapabilitiesProvider.overrideWithValue(ScooterCapabilities(software: stockIdentity('gen3-moveos5-7.1.30'))),
    ]);
    s.c.read(themeProvider.notifier).setTheme(DashTheme.dark);
    (s.v as _Gen3Vehicle).put((d) => d.copyWith(bbwStrength: () => 2));
    await _settle(t);
    s.c.read(brakeByWireFocusProvider.notifier).open();
    await _settle(t);
    // Down from where the focus leaves it, to show its section's header.
    await t.drag(find.byKey(const ValueKey('riding-brakeByWire')), const Offset(0, 190));
    await _settle(t);
    await s.shot('brake-by-wire');
    await s.done();
  });
}

Future<void> _openApps(WidgetTester t, _Session s) async {
  await s.c.read(appManagerProvider.notifier).refresh();
  await _settle(t);
  s.c.read(appLauncherOpenProvider.notifier).open();
  await _settle(t);
}

class _Gen3Vehicle extends VehicleNotifier {
  void put(VehicleData Function(VehicleData v) change) => state = change(state);
}

/// The bundled catalogue with made-up flagged apps and, with [notice], one
/// update notice in place of its own.
String _catalog({bool notice = false}) {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  doc['flagged'] = [
    {
      'id': 'mod-tool',
      'name': 'Mod tool',
      'reason': 'Not from OpenDash. It switches the scooter to service mode and takes over the home screen. Remove it unless you rely on it.',
      'leavesChanged': 'Removing it does not undo service mode: the scooter stays in it.',
      'packages': [_HeadUnitApps.modTool],
    },
    {
      'id': 'home-swap',
      'name': 'Home swap',
      'reason': 'Not from OpenDash. It replaces the home screen and can hide the dashboard while you ride.',
      'packages': [_HeadUnitApps.homeSwap],
    },
  ];
  doc['notices'] = [
    if (notice)
      {
        'id': 'charging-fix',
        'kind': 'update',
        'title': 'Update now: a fix for charging',
        'body': 'This update fixes the charging screen staying dark after the charger is plugged in. It takes a minute on Wi-Fi.',
        'action': {'type': 'update', 'label': 'Update'},
      },
  ];
  return jsonEncode(doc);
}

/// What the head unit has installed for the Apps scenes, and an icon for
/// each: simple shapes on a colour, drawn here.
class _HeadUnitApps {
  _HeadUnitApps(this.platform, this.icons, this.flagged);
  final MockPlatformService platform;
  final Map<String, ui.Image> icons;
  final bool flagged;

  static const modTool = 'com.example.modtool';
  static const homeSwap = 'com.example.homeswap';

  // (package, label, audio, colour, glyph)
  static const _apps = [
    ('com.andrerinas.headunitrevived', 'Android Auto', false, 0xFF2E7D6B, 'wheel'),
    ('app.organicmaps.web', 'Maps', false, 0xFF3A6FB0, 'pin'),
    ('com.duckduckgo.mobile.android', 'Browser', false, 0xFF5B5FC7, 'globe'),
    ('org.breezyweather', 'Weather', false, 0xFFD08A2E, 'sun'),
    ('me.zhanghai.android.files', 'File Manager', false, 0xFF4E7F9E, 'folder'),
    ('com.hxmst.otablocker', 'OTA Shield', false, 0xFF3F7D4A, 'shield'),
    ('org.localsend.localsend_app', 'Send Files', false, 0xFF2F8C9A, 'arrow'),
    ('com.olaelectric.hmiclient', 'Stock dashboard', false, 0xFF55595F, 'gauge'),
    ('com.example.music', 'Spotify', true, 0xFF7A4FB5, 'bars'),
    ('com.example.ytmusic', 'YouTube Music', true, 0xFFB8483E, 'play'),
    ('com.example.calendar', 'Calendar', false, 0xFF2D7FC1, 'grid'),
    ('com.example.notes', 'Notes', false, 0xFFC9A227, 'lines'),
  ];
  static const _flagged = [
    (modTool, 'Mod tool', false, 0xFF6B6F76, 'wrench'),
    (homeSwap, 'Home swap', false, 0xFF6B6F76, 'house'),
  ];

  static Future<_HeadUnitApps> make(WidgetTester t, {bool flagged = false}) async {
    final all = [..._apps, if (flagged) ..._flagged];
    final icons = <String, ui.Image>{};
    await t.runAsync(() async {
      for (final a in all) {
        icons[a.$1] = await _icon(Color(a.$4), a.$5);
      }
    });
    final platform = _IconPlatform();
    for (final a in all) {
      platform.addLaunchable(InstalledApp(package: a.$1, label: a.$2, audio: a.$3));
    }
    platform.recent = const RecentRead(apps: [
      RecentApp('com.example.music', 3000),
      RecentApp('org.breezyweather', 2000),
      RecentApp('com.duckduckgo.mobile.android', 1000),
    ]);
    return _HeadUnitApps(platform, icons, flagged);
  }

  List<Override> get overrides => [
        platformServiceProvider.overrideWithValue(platform),
        appIconDecoderProvider.overrideWithValue((png) async => icons[utf8.decode(png)]!.clone()),
        bundledCatalogProvider.overrideWithValue(_catalog()),
      ];
}

/// Hands the icon cache the package name for the decoder above to look up.
class _IconPlatform extends MockPlatformService {
  @override
  Future<Uint8List?> appIconSized(String package) async => Uint8List.fromList(utf8.encode(package));
}

Future<ui.Image> _icon(Color bg, String glyph) async {
  const n = 128.0;
  final r = ui.PictureRecorder();
  final c = Canvas(r);
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(4, 4, n - 8, n - 8), const Radius.circular(30)), Paint()..color = bg);
  const w = Color(0xFFF4F1EA);
  final fill = Paint()..color = w;
  final line = Paint()
    ..color = w
    ..style = PaintingStyle.stroke
    ..strokeWidth = 8
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  const m = Offset(n / 2, n / 2);
  switch (glyph) {
    case 'wheel':
      c.drawCircle(m, 30, line);
      c.drawCircle(m, 8, fill);
      for (final a in [-math.pi / 2, math.pi / 6, 5 * math.pi / 6]) {
        c.drawLine(m, m + Offset(math.cos(a), math.sin(a)) * 30, line);
      }
    case 'pin':
      final p = Path()
        ..moveTo(n / 2, 100)
        ..cubicTo(30, 66, 34, 30, n / 2, 30)
        ..cubicTo(94, 30, 98, 66, n / 2, 100)
        ..close();
      c.drawPath(p, fill);
      c.drawCircle(const Offset(n / 2, 58), 10, Paint()..color = bg);
    case 'globe':
      c.drawCircle(m, 32, line);
      c.drawOval(Rect.fromCenter(center: m, width: 30, height: 64), line);
      c.drawLine(m - const Offset(32, 0), m + const Offset(32, 0), line);
    case 'sun':
      c.drawCircle(m, 16, fill);
      for (var i = 0; i < 8; i++) {
        final a = i * math.pi / 4;
        final d = Offset(math.cos(a), math.sin(a));
        c.drawLine(m + d * 26, m + d * 36, line);
      }
    case 'folder':
      final p = Path()
        ..moveTo(28, 42)
        ..lineTo(54, 42)
        ..lineTo(62, 50)
        ..lineTo(100, 50)
        ..lineTo(100, 92)
        ..lineTo(28, 92)
        ..close();
      c.drawPath(p, fill);
    case 'shield':
      final p = Path()
        ..moveTo(n / 2, 28)
        ..lineTo(94, 40)
        ..cubicTo(94, 70, 82, 90, n / 2, 102)
        ..cubicTo(46, 90, 34, 70, 34, 40)
        ..close();
      c.drawPath(p, fill);
      final tick = Path()
        ..moveTo(50, 64)
        ..lineTo(60, 74)
        ..lineTo(80, 54);
      c.drawPath(tick, line..color = bg);
    case 'arrow':
      c.drawLine(const Offset(40, 88), const Offset(88, 40), line);
      c.drawPath(
          Path()
            ..moveTo(60, 40)
            ..lineTo(88, 40)
            ..lineTo(88, 68),
          line);
    case 'gauge':
      c.drawArc(Rect.fromCircle(center: m + const Offset(0, 8), radius: 34), math.pi * 0.85, math.pi * 1.3, false, line);
      c.drawLine(m + const Offset(0, 8), m + const Offset(18, -14), line);
      c.drawCircle(m + const Offset(0, 8), 7, fill);
    case 'bars':
      for (final (i, h) in [30.0, 52.0, 40.0, 22.0].indexed) {
        final x = 38.0 + i * 17;
        c.drawLine(Offset(x, m.dy + h / 2), Offset(x, m.dy - h / 2), line);
      }
    case 'play':
      c.drawCircle(m, 32, line);
      c.drawPath(
          Path()
            ..moveTo(54, 46)
            ..lineTo(82, 64)
            ..lineTo(54, 82)
            ..close(),
          fill);
    case 'grid':
      c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(32, 36, 64, 58), const Radius.circular(8)), line);
      c.drawLine(const Offset(32, 52), const Offset(96, 52), line);
      for (final x in [48.0, 64.0, 80.0]) {
        for (final y in [66.0, 80.0]) {
          c.drawCircle(Offset(x, y), 4, fill);
        }
      }
    case 'lines':
      for (final y in [44.0, 60.0, 76.0, 92.0]) {
        c.drawLine(Offset(38, y), Offset(y == 92 ? 70 : 90, y), line);
      }
    case 'wrench':
      c.drawLine(const Offset(44, 86), const Offset(76, 54), line..strokeWidth = 12);
      c.drawCircle(const Offset(80, 48), 14, line..strokeWidth = 8);
    case 'house':
      c.drawPath(
          Path()
            ..moveTo(34, 64)
            ..lineTo(n / 2, 36)
            ..lineTo(94, 64)
            ..lineTo(94, 94)
            ..lineTo(34, 94)
            ..close(),
          line);
  }
  final picture = r.endRecording();
  final img = await picture.toImage(n.toInt(), n.toInt());
  picture.dispose();
  return img;
}

class _Session {
  _Session(this.t, this.key, this.c, this.v);
  final WidgetTester t;
  final GlobalKey key;
  final ProviderContainer c;
  final VehicleNotifier v;

  Future<void> shot(String name) async {
    await t.pump();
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

  Future<void> done() async {
    await t.pumpWidget(const SizedBox.shrink());
    t.view.reset();
  }
}

Future<_Session> _start(WidgetTester t, DashSkin theme, {List<Override> overrides = const []}) async {
  await _fonts();
  t.view.physicalSize = size;
  t.view.devicePixelRatio = dpr;
  final key = GlobalKey();
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: ProviderScope(
      overrides: [chosenSkinProvider.overrideWithValue(theme), ...overrides],
      child: const OpenDashApp(),
    ),
  ));
  await t.pump();
  final c = ProviderScope.containerOf(t.element(find.byType(OpenDashApp)));
  final v = c.read(vehicleProvider.notifier);
  c.read(themeProvider.notifier).setTheme(theme.defaultNight.palette);
  await t.pump(const Duration(seconds: 3));
  v.setLocked(false);
  v.setBattery(82);
  await _park(t, v);
  return _Session(t, key, c, v);
}

Future<void> _park(WidgetTester t, VehicleNotifier v) async {
  v.setSpeed(0);
  v.setPower(0);
  v.setVehicleState(VehicleState.parked);
  v.setSideStand(true);
  await t.pump(const Duration(seconds: 6));
  await _settle(t);
}

Future<void> _ride(WidgetTester t, VehicleNotifier v, DriveMode mode, int speed, double kw) async {
  v.setVehicleState(VehicleState.ready);
  v.setSideStand(false);
  v.setDriveMode(mode);
  v.setSpeed(speed);
  v.setPower(kw);
  // Past the drive-mode toast.
  await t.pump(const Duration(seconds: 6));
  await _settle(t);
}

// Frame by frame, so a theme's moving art has eased to where it rests.
Future<void> _settle(WidgetTester t, [int ms = 600]) async {
  await t.pump();
  for (var gone = 0; gone < ms + 2400; gone += 33) {
    await t.pump(const Duration(milliseconds: 33));
  }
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
