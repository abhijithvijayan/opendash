import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart' show lockingProvider;
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/shortcut_key.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/engine/core_kit.dart' show shortcutGate;
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'conformance/support.dart';
import 'helpers/apex.dart';
import 'theme_pack/gallery_fixtures.dart';
import 'themes/classic_layout_fixture.dart';

Finder k(String key) => find.byKey(ValueKey(key));

CatalogApp app(String id) => appCatalog.firstWhere((a) => a.id == id);

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// A pack with pictures built with stand-in paths: only its layout is read.
DashSkin _withoutPictures(String id) {
  final assets = <String>{};
  void walk(Object? o) {
    if (o is Map) {
      if (o['asset'] case final String a) assets.add(a);
      o.values.forEach(walk);
    } else if (o is List) {
      o.forEach(walk);
    }
  }

  final json = GalleryFixtures.json(id);
  walk(json);
  assets.addAll((json['assets'] as Map).keys.cast<String>());
  final pack = parsePack(GalleryFixtures.bytes(id)).pack!;
  return PackRegistry.fromPack('pack-$id', pack, {for (final a in assets) a: 'none.png'}, const {})!;
}

Future<ProviderContainer> boot(WidgetTester tester, DashSkin theme, {List<String> installed = const [], String? choose}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final platform = MockPlatformService();
  for (final id in installed) {
    platform.setInstalled(app(id).package);
  }
  await tester.pumpWidget(ProviderScope(
    overrides: [chosenSkinProvider.overrideWithValue(theme), platformServiceProvider.overrideWithValue(platform)],
    child: const OpenDashApp(),
  ));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  await c.read(appManagerProvider.notifier).refresh();
  if (choose != null) c.read(shortcutChoiceProvider.notifier).choose(choose);
  c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
  await settle(tester);
  return c;
}

Future<void> ride(WidgetTester tester, ProviderContainer c, int speed) async {
  c.read(vehicleProvider.notifier)
    ..setVehicleState(VehicleState.ready)
    ..setSideStand(false)
    ..setSpeed(speed);
  await settle(tester);
}

double opacity(WidgetTester tester) => keyStrength(tester, k('shortcut-key'));

String? toast(ProviderContainer c) => c.read(toastProvider)?.message;

Rect rect(WidgetTester tester, String key) => tester.getRect(k(key));

void main() {
  setUpAll(loadDashFonts);
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    StockMissing.resetForTest();
  });

  group('the gate', () {
    final maps = app('maps'), browser = app('browser'), carplay = app('carplay');
    test('installed, at a stop: opens', () {
      expect(shortcutGate(browser, installed: true, riding: false, locked: false), (enabled: true, refusal: null));
    });
    test('an app for the ride opens on the move; anything else waits, with the reason', () {
      expect(shortcutGate(carplay, installed: true, riding: true, locked: false).enabled, isTrue);
      expect(shortcutGate(maps, installed: true, riding: true, locked: false).enabled, isTrue);
      expect(shortcutGate(browser, installed: true, riding: true, locked: false), (enabled: false, refusal: 'Browser opens when the scooter is stopped'));
    });
    test('not installed: offered at a stop, refused on the move with the reason', () {
      expect(shortcutGate(carplay, installed: false, riding: false, locked: false).enabled, isTrue);
      expect(shortcutGate(carplay, installed: false, riding: true, locked: false),
          (enabled: false, refusal: "CarPlay isn't installed. Get it from Apps when stopped"));
    });
    test('locked: nothing, installed or not, stopped or not', () {
      for (final installed in [true, false]) {
        for (final riding in [true, false]) {
          expect(shortcutGate(maps, installed: installed, riding: riding, locked: true).enabled, isFalse);
        }
      }
    });
  });

  final themes = <DashSkin>[apexTheme, classicTheme];
  for (final theme in themes) {
    final apex = theme.id == 'apex';
    // Apex writes its keys in capitals; Classic in its own words.
    String name(CatalogApp a) => apex ? a.chipName.toUpperCase() : a.chipName;
    Finder label(String text) => find.descendant(of: k('shortcut-key'), matching: find.text(text));

    group('${theme.id}: the shortcut key', () {
      testWidgets('the chosen app, installed: its name, and a tap opens it', (tester) async {
        final c = await boot(tester, theme, installed: ['carplay', 'maps'], choose: 'carplay');
        expect(label(name(app('carplay'))), findsOneWidget);
        await tester.tap(k('shortcut-key'));
        await settle(tester);
        expect(c.read(mockAppProvider)?.id, 'carplay');
        expect(AnalyticsLogger.instance.recent('ui', 'tap').last['data'], allOf(containsPair('target', 'shortcut-key'), containsPair('id', 'carplay')));
      });

      testWidgets('every choice, installed or not, is written whole at the riding size', (tester) async {
        final c = await boot(tester, theme, installed: [for (final a in shortcutChoicesFor(appCatalog, const {}, beta: false)) a.id]);
        for (final installed in [true, false]) {
          if (!installed) {
            for (final a in shortcutChoicesFor(appCatalog, const {}, beta: false)) {
              (c.read(platformServiceProvider) as MockPlatformService).setInstalled(a.package, installed: false);
            }
            await c.read(appManagerProvider.notifier).refresh();
          }
          for (final a in shortcutChoicesFor(appCatalog, const {}, beta: false)) {
            c.read(shortcutChoiceProvider.notifier).choose(a.id);
            await settle(tester);
            final texts = find.descendant(of: k('shortcut-key'), matching: find.byType(Text));
            expect(texts, findsWidgets);
            for (final e in texts.evaluate()) {
              final t = e.widget as Text;
              expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse, reason: '${a.id} ${t.data}');
              expect(t.style!.fontSize, greaterThanOrEqualTo(DashType.ridingLabel), reason: '${a.id} ${t.data}');
            }
          }
        }
      });

      testWidgets('never chosen, CarPlay installed: Lock on Apex, nothing on Classic', (tester) async {
        final c = await boot(tester, theme, installed: ['carplay']);
        // Lock shows only where it could lock: Park.
        c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
        await settle(tester);
        if (apex) expect(k('shortcut-key'), findsNothing, reason: 'Lock out of Park could only refuse');
        c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
        await settle(tester);
        if (apex) {
          expect(c.read(shortcutIsLockProvider), isTrue);
          expect(k('shortcut-key'), findsOneWidget);
          expect(label(name(app('carplay'))), findsNothing);
        } else {
          expect(k('shortcut-key'), findsNothing, reason: 'Classic shows the key only once it is chosen');
        }
      });

      testWidgets('not installed, at a stop: GET and the name, whole; Apps opens on its tile', (tester) async {
        final c = await boot(tester, theme, choose: 'browser');
        final texts = apex ? [label('GET BROWSER')] : [label('Get'), label('Browser')];
        for (final t in texts) {
          expect(t, findsOneWidget);
          expect(tester.renderObject<RenderParagraph>(t).didExceedMaxLines, isFalse);
          expect(tester.widget<Text>(t).style!.fontSize, greaterThanOrEqualTo(DashType.ridingLabel));
        }
        await tester.tap(k('shortcut-key'));
        await settle(tester);
        expect(c.read(mockAppProvider), isNull);
        expect(toast(c), isNull);
        expect(c.read(appLauncherOpenProvider), isTrue);
        expect(k('app-focus-browser'), findsOneWidget);
        expect(AnalyticsLogger.instance.recent('apps', 'get_offered').last['data'], allOf(containsPair('id', 'browser'), containsPair('from', 'shortcut_key')));
      });

      testWidgets('not installed, on the move: dimmed, the reason, Apps stays shut', (tester) async {
        final c = await boot(tester, theme, choose: 'carplay');
        await ride(tester, c, 30);
        expect(opacity(tester), lessThan(1));
        await tester.tap(k('shortcut-key'));
        await settle(tester);
        expect(c.read(appLauncherOpenProvider), isFalse);
        expect(c.read(mockAppProvider), isNull);
        expect(toast(c), "CarPlay isn't installed. Get it from Apps when stopped");
      });

      testWidgets('an app not for the ride, on the move: dimmed, refused with the reason, no launch', (tester) async {
        final c = await boot(tester, theme, installed: ['browser'], choose: 'browser');
        await ride(tester, c, 30);
        expect(opacity(tester), lessThan(1));
        await tester.tap(k('shortcut-key'));
        await settle(tester);
        expect(c.read(mockAppProvider), isNull);
        expect(toast(c), 'Browser opens when the scooter is stopped');
        expect(AnalyticsLogger.instance.recent('apps', 'launch_refused').last['data'],
            allOf(containsPair('id', 'browser'), containsPair('reason', 'riding'), containsPair('from', 'shortcut_key')));
      });

      testWidgets('an app for the ride, on the move: live', (tester) async {
        final c = await boot(tester, theme, installed: ['maps'], choose: 'maps');
        await ride(tester, c, 30);
        expect(opacity(tester), 1);
        await tester.tap(k('shortcut-key'));
        await settle(tester);
        expect(c.read(mockAppProvider)?.id, 'maps');
      });

      testWidgets('None: no key', (tester) async {
        final c = await boot(tester, theme, installed: ['maps'], choose: 'maps');
        expect(k('shortcut-key'), findsOneWidget);
        c.read(shortcutChoiceProvider.notifier).choose(shortcutNone);
        await settle(tester);
        expect(k('shortcut-key'), findsNothing);
      });

      testWidgets('the way back to an app stays its own', (tester) async {
        final c = await boot(tester, theme, installed: ['maps', 'carplay'], choose: 'maps');
        c.read(projectionResumeProvider.notifier).offer(app('carplay'));
        await settle(tester);
        final back = apex ? 'apps-key' : 'resume-projection';
        expect(rect(tester, back).overlaps(rect(tester, 'shortcut-key')), isFalse);
        expect(label(name(app('maps'))), findsOneWidget);
        await tester.tap(k(back));
        await settle(tester);
        expect(c.read(mockAppProvider)?.id, 'carplay');
      });

      testWidgets('the way back to the shortcut app is the shortcut key, not a second key', (tester) async {
        final c = await boot(tester, theme, installed: ['carplay'], choose: 'carplay');
        c.read(projectionResumeProvider.notifier).offer(app('carplay'));
        await settle(tester);
        expect(label(name(app('carplay'))), findsOneWidget, reason: 'one key names the app');
        expect(k('resume-projection'), findsNothing);
        if (apex) expect(find.descendant(of: k('apps-key'), matching: find.text('APPS')), findsOneWidget);
        await tester.tap(k('shortcut-key'));
        await settle(tester);
        expect(c.read(mockAppProvider)?.id, 'carplay');
      });
    });
  }

  // 2026-12-05: Apex drew APPS and SETTINGS on the dash and again, smaller,
  // in the strip. One way in each.
  for (final theme in themeRegistry) {
    testWidgets('${theme.id}: the strip leaves out the Apps and Settings the theme draws itself', (tester) async {
      final c = await boot(tester, theme);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      await settle(tester);
      expect(k('status-apps'), theme.host.appsEntry.contains(AppsEntry.clusterKey) ? findsNothing : findsOneWidget);
      expect(k('status-settings'), theme.host.settingsKey ? findsNothing : findsOneWidget);
      if (theme.host.appsEntry.contains(AppsEntry.clusterKey)) expect(k('apps-key'), findsOneWidget);
      if (theme.host.settingsKey) expect(k('settings-key'), findsOneWidget);
    });
  }

  // 2026-12-05: Pulse cut "GET CARPLAY" to "GET CARP…". Every choice, got
  // or not, reads whole on every theme that draws the key.
  for (final theme in themeRegistry) {
    testWidgets('${theme.id}: every key label is whole, the shortcut installed or not', (tester) async {
      final c = await boot(tester, theme, choose: 'maps');
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      await settle(tester);
      for (final a in c.read(shortcutChoicesProvider)) {
        c.read(shortcutChoiceProvider.notifier).choose(a.id);
        await settle(tester);
        if (k('shortcut-key').evaluate().isEmpty) continue;
        for (final id in ['shortcut-key', 'apps-key', 'settings-key', 'dash-trunk']) {
          if (k(id).evaluate().isEmpty) continue;
          for (final para in tester.renderObjectList<RenderParagraph>(find.descendant(of: k(id), matching: find.byType(RichText)))) {
            expect(para.didExceedMaxLines, isFalse, reason: '${a.id} $id: "${para.text.toPlainText()}"');
          }
        }
      }
    });
  }

  // 2026-12-06: Lock on the shortcut key, the shade's two-tap lock without
  // reaching the shade. Every theme that draws the key, night and day.
  for (final theme in themeRegistry.where((t) => t.tour?.shortcutKey ?? false)) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      group('${theme.id} on ${palette.id}: the shortcut key on Lock', () {
        Future<ProviderContainer> start(WidgetTester tester) async {
          final c = await boot(tester, theme, choose: shortcutLock);
          c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
          await settle(tester);
          c.read(themeProvider.notifier).setTheme(palette.palette);
          await settle(tester);
          return c;
        }

        Finder word(String w) => find.descendant(
            of: k('shortcut-key'), matching: find.byWidgetPredicate((x) => x is Text && x.data?.toLowerCase() == w.toLowerCase()));
        Finder glyph(IconData icon) => find.descendant(of: k('shortcut-key'), matching: find.byIcon(icon));
        void whole() {
          final texts = find.descendant(of: k('shortcut-key'), matching: find.byType(Text));
          expect(texts, findsWidgets);
          for (final e in texts.evaluate()) {
            final t = e.widget as Text;
            expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse, reason: t.data);
            expect(t.style!.fontSize, greaterThanOrEqualTo(DashType.ridingLabel), reason: t.data);
          }
        }

        testWidgets('the lock and its name, whole; armed by a tap, locked by a second', (tester) async {
          final c = await start(tester);
          var starts = 0;
          c.listen(lockingProvider, (was, now) => starts += !was! && now ? 1 : 0);
          expect(word('Lock'), findsOneWidget);
          expect(glyph(Icons.lock_outline_rounded), findsOneWidget);
          expect(opacity(tester), 1);
          whole();
          await tester.tap(k('shortcut-key'));
          await tester.pump();
          expect(word('Tap again'), findsOneWidget);
          expect(glyph(Icons.lock_rounded), findsOneWidget);
          expect(find.descendant(of: k('shortcut-key'), matching: k('shortcut-lock-armed')), findsOneWidget);
          whole();
          expect(c.read(lockingProvider), isFalse, reason: 'one tap only arms');
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(k('shortcut-key'));
          await tester.pump();
          expect(c.read(lockingProvider), isTrue);
          await tester.pump(const Duration(seconds: 2));
          expect(starts, 1);
          expect(c.read(vehicleProvider).locked, isTrue);
          expect([for (final e in AnalyticsLogger.instance.recent('ui', 'tap')) if ((e['data'] as Map)['target'] == 'shortcut-lock') (e['data'] as Map)['result']],
              ['armed', 'confirmed']);
        });

        testWidgets('one tap: back to Lock after 3 s, nothing sent', (tester) async {
          final c = await start(tester);
          await tester.tap(k('shortcut-key'));
          await tester.pump(const Duration(milliseconds: 2900));
          expect(k('shortcut-lock-armed'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          expect(k('shortcut-lock-armed'), findsNothing);
          expect(word('Lock'), findsOneWidget);
          expect(c.read(lockingProvider), isFalse);
          expect(c.read(vehicleProvider).locked, isFalse);
        });

        testWidgets('on the move: out of sight, as the shade\'s lock', (tester) async {
          final c = await start(tester);
          await ride(tester, c, 30);
          expect(k('shortcut-key'), findsNothing);
          expect(word('Lock'), findsNothing);
        });
      });
    }
  }

  group('Settings → Display', () {
    testWidgets('Shortcut key: the installed apps and None, then a way to Apps for the rest; a tap chooses', (tester) async {
      final c = await boot(tester, classicTheme, installed: ['maps']);
      c.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      await tester.tap(k('section-display'));
      await settle(tester);
      await tester.ensureVisible(k('shortcut-key-choice'));
      await settle(tester);
      final chips = find
          .descendant(of: k('shortcut-key-choice'), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .toList();
      expect(chips, ['Maps', 'Lock', 'None'], reason: 'no "X, not installed" chips; Lock always, before None');
      expect(
        tester.widget<Text>(k('shortcut-key-description')).data,
        allOf(startsWith('One tap on the dashboard, beside the trunk.'), endsWith('Lock: tap, then tap again within 3 s to lock.')),
      );
      final more = c.read(shortcutChoicesProvider).length - 1;
      expect(find.text('$more more apps can go here. Get them in Apps ›'), findsOneWidget);
      Finder chip(String text) => find.descendant(of: k('shortcut-key-choice'), matching: find.text(text));
      await tester.tap(chip('Maps'));
      await settle(tester);
      expect(c.read(shortcutChoiceProvider), 'maps');
      expect(c.read(shortcutAppProvider)?.id, 'maps');
      await tester.tap(chip('Lock'));
      await settle(tester);
      expect(c.read(shortcutChoiceProvider), shortcutLock);
      expect(c.read(shortcutAppProvider), isNull);
      await tester.tap(chip('None'));
      await settle(tester);
      expect(c.read(shortcutAppProvider), isNull);
      expect(c.read(shortcutIsLockProvider), isFalse);
      await tester.ensureVisible(k('shortcut-key-get-apps'));
      await settle(tester);
      await tester.tap(k('shortcut-key-get-apps'));
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isTrue);
    });
  });

  // SK3: where the key is comes from the theme, and a theme without one says so.
  for (final (id, says) in [
    ('apex', 'One tap on the dashboard, at the bottom.'),
    ('cockpit', 'One tap on the dashboard, at the top right.'),
    ('wild-mood', 'This theme has no shortcut key.'),
  ]) {
    testWidgets('Settings → Display on $id: the key\'s caption says "$says"', (tester) async {
      final c = await boot(tester, id == 'wild-mood' ? _withoutPictures(id) : themeById(id));
      c.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      await tester.tap(k('section-display'));
      await settle(tester);
      await tester.ensureVisible(k('shortcut-key-description'));
      await settle(tester);
      expect(tester.widget<Text>(k('shortcut-key-description')).data, startsWith(says));
    });
  }

  group('Apex bottom row', () {
    testWidgets('with the key: media, the shortcut, APPS, SETTINGS, TRUNK across the row', (tester) async {
      final c = await boot(tester, apexTheme, installed: ['maps']);
      // The key is Lock, which shows in Park.
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      await settle(tester);
      final keys = ['shortcut-key', 'apps-key', 'settings-key', 'dash-trunk'];
      expect(rect(tester, 'apex-media').left, ApexLayout.left);
      expect(rect(tester, 'dash-trunk').right, ApexLayout.right + ApexLayout.rightWidth);
      var x = rect(tester, 'apex-media').right;
      for (final key in keys) {
        final r = rect(tester, key);
        expect(r.left, x + 10, reason: key);
        expect(r.height, ApexLayout.rowHeight, reason: key);
        expect(r.width, greaterThanOrEqualTo(DashTouch.min), reason: key);
        x = r.right;
      }
      expect(rect(tester, 'shortcut-key').width, 200);
      expect(rect(tester, 'apex-media').width, 520);
    });

    testWidgets('None: the media tab takes the room, the other keys keep their size', (tester) async {
      final c = await boot(tester, apexTheme, installed: ['maps']);
      final apps = rect(tester, 'apps-key').size, settings = rect(tester, 'settings-key').size, trunk = rect(tester, 'dash-trunk').size;
      c.read(shortcutChoiceProvider.notifier).choose(shortcutNone);
      await settle(tester);
      expect(rect(tester, 'apex-media').width, 730);
      expect(rect(tester, 'apps-key').left, rect(tester, 'apex-media').right + 10);
      expect(rect(tester, 'dash-trunk').right, ApexLayout.right + ApexLayout.rightWidth);
      expect([rect(tester, 'apps-key').size, rect(tester, 'settings-key').size, rect(tester, 'dash-trunk').size], [apps, settings, trunk]);
    });
  });

  group('Classic placement', () {
    testWidgets('no shortcut chosen: the trunk takes the ladder\'s column, no hole; choosing one puts it first', (tester) async {
      final c = await boot(tester, classicTheme, installed: ['maps']);
      expect(k('shortcut-key'), findsNothing);
      expect(rect(tester, 'dash-trunk').left, ClassicLayout.leftColumn);
      c.read(shortcutChoiceProvider.notifier).choose('maps');
      await settle(tester);
      expect(rect(tester, 'shortcut-key').left, ClassicLayout.shortcutLeft);
      expect(rect(tester, 'dash-trunk').left, ClassicLayout.trunkLeft);
    });


    // On the move the trunk hides, and a key beside it floated alone 12 px
    // from the dial's box. In the ladder's column it is the outermost left
    // target, nearest the left thumb, and 120 px clear of the dial.
    testWidgets('in the ladder\'s column, the trunk inward beside it; it stays put on the move', (tester) async {
      final c = await boot(tester, classicTheme, installed: ['maps'], choose: 'maps');
      final key = rect(tester, 'shortcut-key');
      final trunk = rect(tester, 'dash-trunk');
      expect(key, const Rect.fromLTWH(72, ClassicLayout.trunkTop, 108, 96));
      expect(trunk, const Rect.fromLTWH(192, ClassicLayout.trunkTop, 108, 96));
      expect(trunk.left, key.right + 12);
      expect(key.left, ClassicLayout.leftColumn, reason: 'left-aligned with the mode ladder rows');
      expect(ClassicLayout.dialLeft - key.right, 120);
      expect(key.size, trunk.size, reason: 'twins');
      expect(trunk.right, lessThanOrEqualTo(ClassicLayout.dialLeft));
      c.read(vehicleProvider.notifier).setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
      await ride(tester, c, 40);
      expect(k('dash-trunk'), findsNothing);
      expect(rect(tester, 'shortcut-key'), key);
      expect(rect(tester, 'nav-bar').overlaps(key), isFalse);
    });
  });

  // 2026-12-07 (FAIL-9): back from Android Settings, Apex's Apps key read
  // "SETTINGS" beside the Settings key, the two alike. The way back reads as
  // one: the arrow and the app's name, whole, on every theme that places it.
  for (final theme in themeRegistry.where((t) => t.host.appsEntry.contains(AppsEntry.clusterKey))) {
    testWidgets('${theme.id}: the way back on the Apps key is an arrow and the name, whole', (tester) async {
      final c = await boot(tester, theme);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      c.read(projectionResumeProvider.notifier).offer(androidSettingsApp);
      await settle(tester);
      expect(find.descendant(of: k('apps-key'), matching: find.byIcon(Icons.arrow_back_rounded)), findsOneWidget);
      final texts = find.descendant(of: k('apps-key'), matching: find.byType(Text));
      expect(texts, findsOneWidget);
      final t = tester.widget<Text>(texts);
      expect(t.data!.toLowerCase(), androidSettingsApp.chipName.toLowerCase());
      expect(tester.renderObject<RenderParagraph>(texts).didExceedMaxLines, isFalse, reason: t.data);
      expect(t.style!.fontSize, greaterThanOrEqualTo(DashType.floor));
      expect(find.descendant(of: k('settings-key'), matching: find.byIcon(Icons.arrow_back_rounded)), findsNothing);
      // Not an app for the ride: on the move the key is plain Apps, dimmed.
      await ride(tester, c, 30);
      expect(find.descendant(of: k('apps-key'), matching: find.byIcon(Icons.arrow_back_rounded)), findsNothing);
      await ride(tester, c, 0);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.descendant(of: k('apps-key'), matching: find.byIcon(Icons.arrow_back_rounded)), findsOneWidget);
    });
  }
}
