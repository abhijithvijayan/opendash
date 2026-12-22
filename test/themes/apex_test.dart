// Behaviour carried over from hrishiuttekar's Apex port
// (test/screens/apex_screen_test.dart on feat/apex-layout), rewritten
// against the theme engine: the gates are core's, the look is the theme's.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/state/shortcut_key.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/themes/engine/core_kit.dart'
    show modePickerOpenProvider;

import '../conformance/support.dart';
import '../helpers/apex.dart';

Future<ProviderContainer> boot(
  WidgetTester tester, {
  bool unlock = true,
}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [chosenSkinProvider.overrideWithValue(apexTheme)],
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
}

String text(String key) =>
    (find.byKey(ValueKey(key)).evaluate().single.widget as Text).data!;

void ride(ProviderContainer c, int speed) {
  c.read(vehicleProvider.notifier)
    ..setVehicleState(VehicleState.ready)
    ..setSideStand(false)
    ..setSpeed(speed);
}

void main() {
  setUpAll(loadDashFonts);

  testWidgets(
    'the speed is never tweened: a new speed shows on the next frame',
    (tester) async {
      final c = await boot(tester);
      ride(c, 40);
      await settle(tester);
      expect(text('apex-hero'), '40');
      c.read(vehicleProvider.notifier).setSpeed(41);
      await tester.pump();
      expect(text('apex-hero'), '41');
    },
  );

  testWidgets('parked: P, the PARK badge, the trunk key enabled', (
    tester,
  ) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
    await settle(tester);
    expect(text('apex-hero'), 'P');
    expect(text('apex-mode-label'), 'PARK');
    await tester.tap(find.byKey(const ValueKey('dash-trunk')));
    await settle(tester);
    expect(c.read(vehicleProvider).trunkOpen, isTrue);
  });

  testWidgets(
    'riding: the trunk key stays dimmed and opens nothing, no trip reset is offered, the picker never opens',
    (tester) async {
      final c = await boot(tester);
      ride(c, 30);
      await settle(tester);
      expect(find.byKey(const ValueKey('trip-reset')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('dash-trunk')));
      await tester.tap(find.byKey(const ValueKey('trip-key')));
      await tester.tap(find.byKey(const ValueKey('mode-badge')));
      await settle(tester);
      expect(c.read(vehicleProvider).trunkOpen, isFalse);
      expect(c.read(tripResetProvider), isFalse);
      expect(c.read(modePickerOpenProvider), isFalse);
    },
  );

  testWidgets('riding: the keys stand back without a layer each', (
    tester,
  ) async {
    final c = await boot(tester);
    ride(c, 40);
    await settle(tester);
    Iterable<Layer> walk(Layer l) sync* {
      yield l;
      if (l is ContainerLayer) {
        for (var k = l.firstChild; k != null; k = k.nextSibling) {
          yield* walk(k);
        }
      }
    }

    // An Opacity under 1 is an offscreen pass on every frame on Impeller:
    // in 0.4.0 Apex's four dimmed keys were four of them on every ride frame.
    final faded = walk(tester.binding.renderViews.single.debugLayer!)
        .whereType<OpacityLayer>()
        .where((l) => (l.alpha ?? 255) < 255);
    expect(faded, isEmpty);
  });

  testWidgets('reverse shows the speed; hill hold shows H', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier)
      ..setVehicleState(VehicleState.ready)
      ..activateReverse();
    await settle(tester);
    expect(text('apex-hero'), '0');
    c.read(vehicleProvider.notifier)
      ..activateReverse()
      ..setHillHold(true);
    await settle(tester);
    expect(text('apex-hero'), 'H');
  });

  testWidgets('regen reads REGEN, not only cyan', (tester) async {
    final c = await boot(tester);
    ride(c, 30);
    c.read(vehicleProvider.notifier).setPower(-3);
    await settle(tester);
    expect(find.text('REGEN'), findsOneWidget);
    expect(text('apex-power-value'), '3.0 KW');
  });

  testWidgets(
    'the badge opens the picker at a stop and a row goes through core',
    (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('mode-badge')));
      await settle(tester);
      expect(c.read(modePickerOpenProvider), isTrue);
      await tester.tap(find.byKey(const ValueKey('mode-row-sport')));
      await settle(tester);
      expect(c.read(vehicleProvider).driveMode, DriveMode.sport);
      expect(c.read(modePickerOpenProvider), isFalse);
      // Setting off closes a picker left open.
      await tester.tap(find.byKey(const ValueKey('mode-badge')));
      await settle(tester);
      ride(c, 12);
      await settle(tester);
      expect(c.read(modePickerOpenProvider), isFalse);
    },
  );

  testWidgets(
    'navigation swaps the stats card for the turn card, and its close ends it',
    (tester) async {
      final c = await boot(tester);
      expect(find.byKey(const ValueKey('apex-stats')), findsOneWidget);
      c
          .read(vehicleProvider.notifier)
          .setNavDirection('Turn left onto 4th Cross', distance: '200 m');
      await settle(tester);
      expect(find.byKey(const ValueKey('apex-nav')), findsOneWidget);
      expect(text('apex-nav-distance'), '200 m');
      await tester.tap(find.byKey(const ValueKey('nav-close')).first);
      await settle(tester);
      expect(c.read(vehicleProvider).navActive, isFalse);
    },
  );

  testWidgets('media transport works on the move', (tester) async {
    final c = await boot(tester);
    c.read(vehicleProvider.notifier).setMediaPlaying(true);
    ride(c, 40);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('np-play')));
    await settle(tester);
    expect(c.read(vehicleProvider).mediaPlaying, isFalse);
  });

  testWidgets(
    'the shortcut (GET MAPS) refuses on the move; APPS opens Apps at a stop',
    (tester) async {
      final c = await boot(tester);
      c.read(shortcutChoiceProvider.notifier).choose('maps');
      ride(c, 25);
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('shortcut-key')));
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isFalse);
      ride(c, 0);
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byKey(const ValueKey('apps-key')));
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isTrue);
    },
  );

  testWidgets(
    'the passcode unlocks through square keys, no name on the lock screen',
    (tester) async {
      final c = await boot(tester, unlock: false);
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byType(Keypad), findsOneWidget);
      final keyBox = tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byType(Keypad),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .first;
      expect((keyBox.decoration! as BoxDecoration).shape, BoxShape.rectangle);
      for (final d in VehicleNotifier.defaultPasscode.split('')) {
        await tester.tap(
          find.descendant(of: find.byType(Keypad), matching: find.text(d)),
        );
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.pump(const Duration(seconds: 3));
      expect(c.read(vehicleProvider).locked, isFalse);
    },
  );

  // The orange is text too (P, page titles, the nav distance, MAPS), and the
  // palette tests do not see it: it is the theme's own colour.
  test(
    'Apex\'s orange reads as text on each palette\'s grounds, and stays orange',
    () {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance(), lb = b.computeLuminance();
        return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
      }

      expect(apexBrandIn(apexNight), apexBrand);
      for (final s in apexTheme.palettes) {
        final p = s.palette, brand = apexBrandIn(p);
        expect(contrast(brand, p.ink), greaterThanOrEqualTo(4.5), reason: s.id);
        expect(
          contrast(brand, p.inkLift),
          greaterThanOrEqualTo(4.5),
          reason: s.id,
        );
        expect(
          HSLColor.fromColor(brand).hue,
          inInclusiveRange(18, 30),
          reason: '${s.id}: still Apex orange',
        );
      }
    },
  );
}
