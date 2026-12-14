import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/diagnostics/battery_tab.dart';
import 'package:opendash/screens/diagnostics/diagnostics_screen.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/error_state.dart';
import 'package:flutter/services.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'support.dart';

/// Every screen behind the dashboard, on both panels: it lays out without
/// an overflow and draws no text under the floor.
final screens = <String, Future<void> Function(Dash d)>{
  for (final section in SettingsSection.values)
    'Settings, ${section.label}': (d) async {
      d.container.read(settingsScreenOpenProvider.notifier).open();
      await d.settle();
      d.container.read(settingsSectionProvider.notifier).set(section);
    },
  for (final group in AppsGroup.values)
    'Apps, ${group.label}': (d) async {
      d.container.read(appLauncherOpenProvider.notifier).open();
      await d.settle();
      final chip = find.byKey(ValueKey('apps-group-${group.name}'));
      if (chip.evaluate().isNotEmpty) await d.tester.tap(chip);
    },
  'Apps, the install dialog': (d) async {
    d.container.read(appLauncherOpenProvider.notifier).open();
    await d.settle();
    await d.tester.tap(find.byKey(const ValueKey('apps-group-store')));
    await d.settle();
    await d.tester.ensureVisible(find.byKey(const ValueKey('app-brave')));
    await d.settle();
    await d.tester.tap(find.byKey(const ValueKey('app-brave')));
  },
  for (final tab in DiagTab.values)
    'Diagnostics, ${tab.name}': (d) async {
      d.container.read(diagTabProvider.notifier).set(tab);
      d.container.read(diagnosticsOpenProvider.notifier).open();
    },
  'Bluetooth': (d) async => d.container.read(btScreenOpenProvider.notifier).open(),
  'Touch test': (d) async {
    d.container.read(settingsScreenOpenProvider.notifier).open();
    await d.settle();
    d.container.read(touchTestOpenProvider.notifier).open();
  },
  'Charging': (d) async => d.vehicle.setCharging(true),
  'Locked': (d) async => d.vehicle.setLocked(true),
  // The stock dashboard removed or turned off: the reason where its button was.
  'Locked, unreachable, stock dashboard off': (d) async {
    await _stockOff(d);
    d.vehicle
      ..setConnected(false)
      ..setLocked(true);
  },
  'Safe Mode, stock dashboard off': (d) async {
    await _stockOff(d);
    d.container.read(crashRecoveryProvider.notifier).enterSafeMode();
  },
  'Error card, stock dashboard off': (d) async {
    await _stockOff(d);
    d.container.read(appErrorProvider.notifier).report(Exception('boom'));
  },
  'Settings, Developer, stock dashboard off': (d) async {
    await _stockOff(d);
    d.container.read(settingsScreenOpenProvider.notifier).open();
    await d.settle();
    d.container.read(settingsSectionProvider.notifier).set(SettingsSection.developer);
  },
  'Apps on its Maps tile': (d) async =>
      d.container.read(appManagerProvider.notifier).offerInstall(appCatalog.firstWhere((a) => a.id == 'maps'), from: 'test'),
};

/// The platform channel answers that the stock dashboard is disabled (the
/// tests run as Android, on the real channel).
Future<void> _stockOff(Dash d) async {
  const channel = MethodChannel('in.abhijithvijayan.opendash.platform');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'appState' ? 'disabled' : null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await d.container.read(stockMissingProvider.notifier).check();
  expect(d.container.read(stockMissingProvider), 'disabled');
}

void main() {
  setUpAll(loadDashFonts);

  // Each theme styles these pages (`SettingsStyle`), dark and light where
  // it has a light palette.
  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, ?theme.defaultDay]) {
      for (final profile in profiles) {
        for (final MapEntry(key: name, value: open) in screens.entries) {
          testWidgets('$name at ${profile.name}, ${theme.name} ${palette.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            d.container.read(themeProvider.notifier).show(palette.palette);
            await d.settle();
            await open(d);
            await d.settle();
            await tester.pump(const Duration(seconds: 2));
            await d.settle();
            expect(tester.takeException(), isNull);
            expect(d.textUnder(DashType.floor), isEmpty);
          });
        }
      }
    }
  }

  // 2026-11-29: each tab took at least 80 px and was followed by 32, so the
  // short "Battery" stood 49 px from "Live Data" and the others 32 apart.
  for (final profile in profiles) {
    testWidgets('Diagnostics tabs: one gap between labels, each a full target, at ${profile.name}', (tester) async {
      final d = await Dash.boot(tester, profile);
      d.container.read(diagnosticsOpenProvider.notifier).open();
      await d.settle();
      final boxes = [for (final t in DiagTab.values) d.rect('diag-tab-${t.name}')!];
      final labels = [for (final t in DiagTab.values) d.drawnUnder(find.byKey(ValueKey('diag-tab-${t.name}'))).single];
      expect(labels.first.left, closeTo(DashSpace.gutter, 0.5), reason: 'in line with the page under it');
      for (var i = 0; i < boxes.length; i++) {
        expect(boxes[i].width, greaterThanOrEqualTo(DashTouch.min - 0.5));
        expect(boxes[i].height, greaterThanOrEqualTo(DashTouch.control - 0.5));
        if (i == 0) continue;
        expect(boxes[i].left, greaterThanOrEqualTo(boxes[i - 1].right - 0.5), reason: 'tabs share no glass');
        expect(labels[i].left - labels[i - 1].right, closeTo(labels[1].left - labels[0].right, 0.5), reason: '$labels');
      }
    });
  }

  // The Battery tab's tiles and cards stand one gap apart, down and across,
  // and tiles in a row are one height.
  for (final profile in profiles) {
    testWidgets('Diagnostics, battery: one gap between tiles and cards at ${profile.name}', (tester) async {
      final d = await Dash.boot(tester, profile);
      d.container.read(diagTabProvider.notifier).set(DiagTab.battery);
      d.container.read(diagnosticsOpenProvider.notifier).open();
      await d.settle();
      await tester.pump(const Duration(seconds: 2));
      await d.settle();
      final page = find.byKey(const ValueKey('diag-battery'));
      final blocks = [
        for (final e in find.descendant(of: page, matching: find.byWidgetPredicate((w) {
          final k = w.key;
          return k is ValueKey<String> && (k.value.startsWith('diag-card-') || const {'diag-charge', 'diag-capacity', 'diag-spread', 'diag-cycles', 'diag-charge-rate', 'diag-eta-80', 'diag-eta-full', 'diag-true-range'}.contains(k.value));
        })).evaluate())
          d.rect((e.widget.key! as ValueKey<String>).value)!,
      ];
      expect(blocks.length, greaterThan(8));
      bool level(Rect a, Rect b) => a.top < b.bottom - 1 && b.top < a.bottom - 1;
      for (final b in blocks) {
        // Whatever ends last above it, in any column: a short row of tiles
        // leaves its grid's other cells empty.
        final above = blocks.where((a) => a.bottom <= b.top + 0.5).map((a) => a.bottom);
        if (above.isNotEmpty) {
          expect(b.top - above.reduce(math.max), closeTo(BatteryTab.gap, 0.5), reason: 'over $b');
        }
        final left = blocks.where((a) => level(a, b) && a.right <= b.left + 0.5).toList();
        if (left.isNotEmpty) {
          final a = left.reduce((x, y) => x.right > y.right ? x : y);
          expect(b.left - a.right, closeTo(BatteryTab.gap, 0.5), reason: 'beside $b');
          if (b.height < 100) expect(b.height, closeTo(a.height, 0.5), reason: 'one height in a row');
        }
      }
    });
  }
}
