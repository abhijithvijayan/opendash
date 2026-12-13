import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/screens/diagnostics/storage_tab.dart';
import 'package:opendash/services/memory_stats.dart';
import 'package:opendash/services/storage_wear.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/registry.dart';

import '../../test/conformance/support.dart';

/// Every Diagnostics tab in every theme, day and night, at the top and
/// scrolled, on both panels: where the tab row meets the page is the thing
/// to look at. `flutter test tool/display_review/diagnostics_tabs_test.dart
/// --dart-define=OPENDASH_NO_DEV_PANEL=true`
const out = String.fromEnvironment('OUT', defaultValue: 'build/display-review/diagnostics');

// ignore_for_file: invalid_use_of_visible_for_testing_member

void main() {
  AccessNotifier.debugAskAfterUnlock = false;
  AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 12);
  AutoBrightness.clock = () => DateTime(2026, 1, 1, 12);
  RidingFeature.debugDefaults = const {RidingFeature.autoBrightness: false};
  setUpAll(loadDashFonts);
  StorageTab.readWear = () async => const StorageWear(
        chip: 'GX6BAB',
        made: '01/2023',
        lifeA: 11,
        lifeB: 11,
        preEol: 1,
        dataWrittenBytes: 148130535936,
        uptimeSeconds: 166255,
        ownWrittenBytes: 99229696,
      );
  StorageTab.readWriters = () async => const [
        ProcessWrites('zygote64', 3000000000),
        ProcessWrites('com.olaelectric.dataaggregator', 500000000),
        ProcessWrites('/vendor/bin/hw/android.hardware.health@2.1-service', 40000000),
        ProcessWrites('in.abhijithvijayan.opendash', 20000000),
      ];

  for (final theme in themeRegistry) {
    for (final day in [false, true]) {
      final spec = day ? theme.defaultDay : theme.defaultNight;
      if (spec == null) continue;
      for (final p in const [('1280', Size(1280, 768), 236.0), ('800', Size(800, 480), 165.0)]) {
        testWidgets('${theme.id} ${day ? 'day' : 'night'} ${p.$1}', (tester) async {
          tester.view.physicalSize = p.$2;
          tester.view.devicePixelRatio = p.$3 / 160;
          addTearDown(tester.view.reset);
          for (var i = 0; i < 120; i++) {
            MemoryStats.instance.add(i * 60000000, {
              'rss_mb': 180 + i * 7,
              'system_mem_total_mb': 2845,
              'system_mem_available_mb': 1380 - i * 10,
              'swap_free_mb': 600,
              'threads': 61,
              'fds': 92,
            });
          }
          addTearDown(MemoryStats.instance.resetForTest);
          final key = GlobalKey();
          await tester.pumpWidget(RepaintBoundary(
            key: key,
            child: ProviderScope(
              overrides: [chosenSkinProvider.overrideWithValue(theme)],
              child: const OpenDashApp(),
            ),
          ));
          await tester.pump();
          final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
          c.read(themeProvider.notifier).setTheme(spec.palette);
          Future<void> settle() async {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
            await tester.pump(const Duration(milliseconds: 400));
          }

          Future<void> shot(String name) async {
            await tester.pump();
            final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            await tester.runAsync(() async {
              final img = await b.toImage(pixelRatio: p.$3 / 160);
              final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
              File('$out/${theme.id}-${day ? 'day' : 'night'}-${p.$1}-$name.png')
                ..parent.createSync(recursive: true)
                ..writeAsBytesSync(bytes!.buffer.asUint8List());
            });
          }

          await tester.pump(const Duration(seconds: 3));
          c.read(vehicleProvider.notifier).setLocked(false);
          await tester.pump(const Duration(seconds: 6));
          c.read(diagnosticsOpenProvider.notifier).open();
          await settle();
          for (final tab in DiagTab.values) {
            c.read(diagTabProvider.notifier).set(tab);
            await settle();
            if (tab == DiagTab.system) {
              await tester.ensureVisible(find.byKey(const ValueKey('diag-storage-read')));
              await tester.tap(find.byKey(const ValueKey('diag-storage-read')), warnIfMissed: false);
              await settle();
            }
            await shot('${tab.index}-${tab.name}-top');
            await tester.drag(find.byKey(const ValueKey('diag-page')), const Offset(0, -150), warnIfMissed: false);
            await settle();
            await shot('${tab.index}-${tab.name}-scrolled');
          }
        });
      }
    }
  }
}
