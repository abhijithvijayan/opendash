import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/services/memory_stats.dart';
import 'package:opendash/screens/diagnostics/system_tab.dart' show diagSystemFocusProvider, SystemFocus;
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';

/// Draws the app's screens on both panels in the install reports, as PNGs at
/// each panel's own resolution, for a look before a release:
/// `flutter test tool/display_review/render_test.dart --dart-define=OPENDASH_NO_DEV_PANEL=true`
/// Nothing is asserted here; `test/conformance` holds the rules.
const out = String.fromEnvironment('OUT', defaultValue: 'build/display-review');

// ignore_for_file: invalid_use_of_visible_for_testing_member
void main() {
  AccessNotifier.debugAskAfterUnlock = false;
  AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 12);
  // One moment for every run, so two render sets compare pixel for pixel.
  TrustedClock.wall = () => DateTime(2026, 1, 1, 12, 34);
  AutoBrightness.clock = () => DateTime(2026, 1, 1, 12);
  RidingFeature.debugDefaults = const {RidingFeature.autoBrightness: false};
  for (final p in const [
    ('1280', Size(1280, 768), 236.0),
    ('800', Size(800, 480), 165.0),
  ]) {
    testWidgets('cap ${p.$1}', (tester) async {
      await _fonts();
      tester.view.physicalSize = p.$2;
      tester.view.devicePixelRatio = p.$3 / 160;
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: const ProviderScope(child: OpenDashApp()),
        ),
      );
      await tester.pump();
      final c = ProviderScope.containerOf(
        tester.element(find.byType(OpenDashApp)),
      );
      final v = c.read(vehicleProvider.notifier);
      Future<void> settle([int ms = 600]) async {
        await tester.pump();
        await tester.pump(Duration(milliseconds: ms));
        await tester.pump(const Duration(milliseconds: 400));
      }

      Future<void> shot(String name) async {
        await tester.pump();
        final b =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final img = await b.toImage(pixelRatio: p.$3 / 160);
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          final f = File('$out/${p.$1}-$name.png')
            ..parent.createSync(recursive: true);
          f.writeAsBytesSync(bytes!.buffer.asUint8List());
        });
        final ex = tester.takeException();
        if (ex != null) {
          // ignore: avoid_print
          print(
            'EXC ${p.$1}-$name: ${ex.toString().split('\n').take(3).join(' | ')}',
          );
        }
      }

      await tester.pump(const Duration(seconds: 3));
      c.read(themeProvider.notifier).setTheme(DashTheme.dark);
      v.setLocked(false);
      v.setVehicleState(VehicleState.ready);
      v.setNavActive(false);
      v.setSpeed(0);
      await tester.pump(const Duration(seconds: 6));
      await settle();
      await shot('01-parked');
      v.setCustomRideSetUp(true);
      await settle();
      await shot('02-custom-mode');
      v.setMediaPlaying(true);
      v.setBtConnected(true);
      await settle();
      await shot('03-media');
      v.setNavDirection(
        'Turn right onto Mahatma Gandhi Road',
        distance: '350 m',
      );
      await settle();
      await shot('04-nav-media-custom');
      v.setSpeed(52);
      v.setSideStand(false);
      v.setTurnLeft(true);
      v.setHighBeam(true);
      await settle();
      await shot('05-riding-nav');
      v.setFault(true);
      v.setFaultCode('P0A1F');
      v.setBattery(8);
      await settle(1500);
      await shot('06-riding-fault-lowbatt');
      v.setFault(false);
      v.setBattery(82);
      v.setTurnLeft(false);
      v.setHighBeam(false);
      v.setNavActive(false);
      v.setSpeed(0);
      v.setCustomRideSetUp(false);
      v.setMediaPlaying(false);
      await tester.pump(const Duration(seconds: 6));
      await settle();
      for (final page in [1, 2]) {
        {
          c.read(widgetPageProvider.notifier).set(page);
          await settle(900);
          await shot('07-panel-page$page');
        }
      }
      c.read(controlPanelOpenProvider.notifier).open();
      await settle();
      await shot('08-control-panel');
      c.read(controlPanelOpenProvider.notifier).close();
      await settle();
      c.read(settingsScreenOpenProvider.notifier).open();
      await settle();
      await shot('09-settings');
      c.read(settingsScreenOpenProvider.notifier).close();
      await settle();
      c.read(appLauncherOpenProvider.notifier).open();
      await settle();
      await shot('10-apps');
      c.read(appLauncherOpenProvider.notifier).close();
      await settle();
      c.read(diagnosticsOpenProvider.notifier).open();
      await settle();
      await shot('11-diagnostics');
      // A night like 2026-11-30's, so the Memory page has a curve to draw.
      for (var i = 0; i < 120; i++) {
        MemoryStats.instance.add(i * 60000000, {
          'rss_mb': 180 + i * 7,
          'system_mem_total_mb': 2845,
          'system_mem_available_mb': 1380 - i * 10,
          'swap_free_mb': 680 - i * 5,
          'swap_mb': i * 4,
          'threads': 61,
          'fds': 92,
        });
      }
      MemoryStats.instance.setMap(0, {'anon_mb': 640, 'malloc_mb': 160, 'java_mb': 6, 'gpu_mb': 40, 'file_mb': 140});
      c.read(diagSystemFocusProvider.notifier).set(SystemFocus.memory);
      c.read(diagTabProvider.notifier).set(DiagTab.system);
      await settle();
      await shot('11b-diagnostics-memory');
      MemoryStats.instance.resetForTest();
      c.read(diagTabProvider.notifier).set(DiagTab.battery);
      c.read(diagnosticsOpenProvider.notifier).close();
      await settle();
      c.read(btScreenOpenProvider.notifier).open();
      await settle();
      await shot('12-bluetooth');
      c.read(btScreenOpenProvider.notifier).close();
      await settle();
      c.read(settingsScreenOpenProvider.notifier).open();
      await settle();
      c.read(touchTestOpenProvider.notifier).open();
      await settle();
      await shot('12b-touch-test');
      await tester.tap(find.byKey(const ValueKey('touch-test-start')));
      await settle();
      await shot('12c-touch-test-taps');
      c.read(touchTestOpenProvider.notifier).close();
      c.read(settingsScreenOpenProvider.notifier).close();
      await settle();
      c.read(themeProvider.notifier).setTheme(DashTheme.light);
      v.setCustomRideSetUp(true);
      await tester.pump(const Duration(seconds: 3));
      await settle();
      await shot('13-light-parked');
      v.setSpeed(47);
      await settle();
      await shot('14-light-riding');
      v.setSpeed(0);
      v.setCustomRideSetUp(false);
      c.read(themeProvider.notifier).setTheme(DashTheme.dark);
      await tester.pump(const Duration(seconds: 6));
      v.setCharging(true);
      await settle();
      await shot('15-charging');
      v.setCharging(false);
      v.setLocked(true);
      await tester.pump(const Duration(seconds: 6));
      await settle();
      await shot('16-locked');
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
    });
  }
  _otherThemes();
}

/// Every theme after Classic, over the scenes that show what it draws:
/// `<panel>-<theme>-NN-name.png`.
void _otherThemes() {
  for (final theme in themeRegistry.skip(1)) {
    for (final p in const [
      ('1280', Size(1280, 768), 236.0),
      ('800', Size(800, 480), 165.0),
    ]) {
      testWidgets('${theme.id} ${p.$1}', (tester) async {
        await _fonts();
        tester.view.physicalSize = p.$2;
        tester.view.devicePixelRatio = p.$3 / 160;
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: ProviderScope(
              overrides: [chosenSkinProvider.overrideWithValue(theme)],
              child: const OpenDashApp(),
            ),
          ),
        );
        await tester.pump();
        final c = ProviderScope.containerOf(
          tester.element(find.byType(OpenDashApp)),
        );
        // Render each theme's night palette consistently. The stored day
        // palette may otherwise bleed into lock and charging surfaces.
        c.read(themeProvider.notifier).setTheme(theme.defaultNight.palette);
        final v = c.read(vehicleProvider.notifier);
        Future<void> settle([int ms = 600]) async {
          await tester.pump();
          await tester.pump(Duration(milliseconds: ms));
          await tester.pump(const Duration(milliseconds: 400));
        }

        Future<void> shot(String name) async {
          await tester.pump();
          final b =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final img = await b.toImage(pixelRatio: p.$3 / 160);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$out/${p.$1}-${theme.id}-$name.png')
              ..parent.createSync(recursive: true)
              ..writeAsBytesSync(bytes!.buffer.asUint8List());
          });
          final ex = tester.takeException();
          // ignore: avoid_print
          if (ex != null) print('EXCEPTION ${theme.id} $name: $ex');
        }

        await tester.pump(const Duration(seconds: 3));
        v.setLocked(false);
        v.setVehicleState(VehicleState.parked);
        v.setSpeed(0);
        await tester.pump(const Duration(seconds: 6));
        await settle();
        await shot('01-parked');
        v.setVehicleState(VehicleState.ready);
        v.setMediaPlaying(true);
        v.setBtConnected(true);
        await settle();
        await shot('02-ready-media');
        await tester.tap(find.byKey(const ValueKey('mode-badge')));
        await settle();
        await shot('03-mode-picker');
        await tester.tap(find.byKey(const ValueKey('mode-badge')));
        await settle();
        v.setNavDirection(
          'Turn right onto Mahatma Gandhi Road',
          distance: '350 m',
        );
        v.setSideStand(false);
        v.setSpeed(52);
        v.setPower(4.5);
        v.setTurnLeft(true);
        v.setHighBeam(true);
        await settle();
        await shot('04-riding-nav');
        v.setSpeed(108);
        v.setPower(9.8);
        await settle();
        await shot('05-riding-fast');
        v.setFault(true);
        v.setFaultCode('P0A1F');
        v.setBattery(8);
        await settle(1500);
        await shot('06-riding-fault-lowbatt');
        v.setFault(false);
        v.setBattery(82);
        v.setTurnLeft(false);
        v.setNavActive(false);
        v.setSpeed(0);
        v.setPower(0);
        await tester.pump(const Duration(seconds: 6));
        await settle();
        c.read(controlPanelOpenProvider.notifier).open();
        await settle();
        await shot('07-quick-controls');
        c.read(controlPanelOpenProvider.notifier).close();
        await settle();
        v.setCharging(true);
        await settle();
        await shot('08-charging');
        v.setCharging(false);
        v.setLocked(true);
        await tester.pump(const Duration(seconds: 6));
        await settle();
        await shot('09-locked');
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.reset();
      });
    }
  }
}

Future<void> _fonts() async {
  Future<void> load(String family, String path) async {
    final bytes = File(path).readAsBytesSync();
    final l = FontLoader(family)
      ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
    await l.load();
  }

  await load('Archivo', 'assets/fonts/Archivo-Variable.ttf');
  final barlow = FontLoader('Barlow Condensed');
  for (final f in [
    'BarlowCondensed-Regular.ttf',
    'BarlowCondensed-SemiBold.ttf',
  ]) {
    barlow.addFont(
      Future.value(
        ByteData.view(
          Uint8List.fromList(File('assets/fonts/$f').readAsBytesSync()).buffer,
        ),
      ),
    );
  }
  await barlow.load();
  await load('Chakra Petch', 'assets/fonts/ChakraPetch-Bold.ttf');
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final f = File(
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (f.existsSync()) await load('MaterialIcons', f.path);
  }
}
