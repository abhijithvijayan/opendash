import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/art/motion_art.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';
import '../theme_pack/fixture_packs.dart';

/// The text a keyed pack element draws, and its colour.
(String, Color?) _text(WidgetTester tester, String key) {
  final t = tester.widget<Text>(
    find
        .descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text))
        .first,
  );
  return (t.data!, t.style?.color);
}

String _key(Pack pack, bool Function(PackElement) test) {
  final all = <PackElement>[];
  void walk(List<PackElement> l) {
    for (final e in l) {
      all.add(e);
      if (e is PackControl) walk(e.inner.toList());
      if (e is PackPages) e.pages.forEach(walk);
    }
  }

  walk([
    ...(pack.dash as PackElements).elements,
    ...?pack.charging,
    ...?pack.lock?.elements,
  ]);
  return packElementKey(all.firstWhere(test));
}

void main() {
  setUpAll(loadDashFonts);
  final theme = fixtureTheme('full.odtheme');
  final pack = theme.layout!;
  String bound(String b) => _key(pack, (e) => e is PackReadout && e.bind == b);

  test(
    'a layout pack is a theme of its own: its host, its regions, no base',
    () {
      expect(theme.base, isNull);
      // Core's pull-down, whatever the pack asked for.
      expect(theme.host.quickControls, QuickControlsPull.topPull);
      expect(theme.host.appsEntry, {AppsEntry.swipeUp, AppsEntry.clusterKey});
      expect(theme.host.shade, isNotNull);
      expect(theme.ownPicture, isTrue);
      expect(
        theme.protectedRegions.map((r) => r.id),
        contains(contains('readout hero.text')),
      );
      expect(theme.preview(theme.defaultNight.palette), isNotNull);
    },
  );

  testWidgets(
    'the dash draws each element where the pack put it, read through the kit',
    (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme);
      d.vehicle
        ..setVehicleState(VehicleState.ready)
        ..setSpeed(42);
      await d.settle();
      expect(d.container.read(activeSkinProvider).id, theme.id);
      expect(_text(tester, bound('hero.text')).$1, '42');
      final hero = d.rect(bound('hero.text'))!;
      for (final (got, want) in [
        (hero.left, 480.0),
        (hero.top, 300.0),
        (hero.width, 320.0),
        (hero.height, 180.0),
      ]) {
        expect(got, closeTo(want, 0.01));
      }
      for (final k in [
        'mode-badge',
        'trip-key',
        'temps-key',
        'apps-key',
        'pack-right-dot-0',
        'pack-right-dot-1',
      ]) {
        expect(d.rect(k), isNotNull, reason: k);
      }
      expect(find.byKey(const ValueKey('motion-art')), findsOneWidget);
      expect(find.byType(ArtLayer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'core\'s state colours win over the pack\'s: a battery at 5 % is drawn critical',
    (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme);
      d.vehicle.setBattery(5);
      await d.settle();
      final p = d.container.read(activeSkinProvider).defaultNight.palette;
      final (text, color) = _text(tester, bound('battery.soc'));
      expect(text, '5%');
      expect(color, isNot(p.bone));
      expect(
        color,
        anyOf(
          p.critical,
          d.container.read(activeSkinProvider).defaultDay!.palette.critical,
        ),
      );
    },
  );

  testWidgets(
    'what lies in the alert\'s reach gives way while a banner is up',
    (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme);
      expect(d.rect(bound('clock')), isNotNull);
      d.vehicle
        ..setFault(true)
        ..setFaultCode('P0A1F');
      await d.settle();
      expect(d.rect('alert-banner'), isNotNull);
      expect(d.rect(bound('clock')), isNull);
      expect(d.rect(bound('hero.text')), isNotNull);
    },
  );

  testWidgets('an element with a when shows only then', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: theme);
    await tester.tap(find.byKey(const ValueKey('pack-right-dot-1')));
    await d.settle();
    final title = bound('media.title');
    expect(d.rect(title), isNull);
    d.vehicle.setMediaPlaying(true);
    await d.settle();
    expect(d.rect(title), isNotNull);
  });

  testWidgets('the charging face and the lock face are the pack\'s', (
    tester,
  ) async {
    final d = await Dash.boot(tester, profiles.first, theme: theme);
    d.vehicle.setCharging(true);
    await d.settle();
    expect(d.rect(bound('charging.soc')), isNotNull);
    d.vehicle
      ..setCharging(false)
      ..setLocked(true);
    await d.settle();
    expect(d.rect(bound('lock.time')), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picture element is the stored picture, drawn by core', (
    tester,
  ) async {
    await Dash.boot(tester, profiles.first, theme: theme);
    final images = tester
        .widgetList<Image>(find.byType(Image))
        .where((i) => i.image is FileImage)
        .toList();
    expect(
      images.map((i) => (i.image as FileImage).file.path),
      contains('/no-such-file/badge.png'),
    );
  });

  for (final picture in [false, true]) {
    testWidgets(
      'the scrim the check found is drawn under its element ${picture ? 'over a picture' : 'and not over a gradient'}',
      (tester) async {
        final hero = (pack.dash as PackElements).elements
            .whereType<PackReadout>()
            .firstWhere((e) => e.bind == 'hero.text');
        final scrimmed = fixtureTheme('full.odtheme', scrims: {hero.path: 0.3});
        await Dash.boot(
          tester,
          profiles.first,
          theme: scrimmed,
          overrides: [
            if (picture)
              groundProvider.overrideWith(
                (ref) => const ImageBackground('/no-such-file/sky.png'),
              ),
          ],
        );
        final scrim = find.byKey(
          ValueKey('wallpaper-glass-${packElementKey(hero)}'),
        );
        expect(scrim, picture ? findsOneWidget : findsNothing);
        if (picture) {
          expect(
            tester.widget<WallpaperGlass>(scrim).strength,
            closeTo(0.3, 0.01),
          );
        }
      },
    );
  }

  testWidgets(
    'over a picture every reading takes the lightest glass any reading needs, a trip laid in a row too',
    (tester) async {
      // The fixture's trip, laid in a row as the gallery's themes lay theirs.
      final json =
          jsonDecode(File('test/theme_pack/fixtures/full.odtheme').readAsStringSync())
              as Map<String, dynamic>;
      final trip = ((json['dash'] as Map)['elements'] as List).firstWhere(
        (e) => e['kind'] == 'control' && e['name'] == 'trip',
      ) as Map<String, dynamic>;
      trip['style'] = {'flow': 'left'};
      trip['reset'] = [
        {'kind': 'glyph', 'name': 'reset', 'rect': [0, 0, 28, 28], 'color': 'ash'},
      ];
      final rowed = parsePack(utf8.encode(jsonEncode(json))).pack!;
      final readouts = (rowed.dash as PackElements).elements.whereType<PackReadout>();
      final hero = readouts.firstWhere((e) => e.bind == 'hero.text');
      final unit = readouts.firstWhere((e) => e.bind == 'hero.unit');
      final figure =
          (rowed.dash as PackElements).elements
                  .whereType<PackControl>()
                  .firstWhere((e) => e.name == 'trip')
                  .figure
                  .single
              as PackReadout;
      Finder plate(PackElement e) =>
          find.byKey(ValueKey('wallpaper-glass-${packElementKey(e)}'));
      for (final scrims in [
        {hero.path: 0.6, figure.path: 0.3},
        <String, double>{},
      ]) {
        final theme = PackRegistry.fromPack(
          'pack:local/${rowed.id}',
          rowed,
          {for (final a in rowed.assets.keys) a: '/no-such-file/$a.png'},
          scrims,
        )!;
        await Dash.boot(
          tester,
          profiles.first,
          theme: theme,
          overrides: [
            groundProvider.overrideWith(
              (ref) => const ImageBackground('/no-such-file/sky.png'),
            ),
          ],
        );
        if (scrims.isEmpty) {
          // A picture no reading needs glass over keeps all of them bare.
          for (final e in [hero, unit, figure]) {
            expect(plate(e), findsNothing);
          }
          continue;
        }
        expect(tester.widget<WallpaperGlass>(plate(hero)).strength, closeTo(0.6, 0.01));
        // The trip's figure, drawn in the row, on the glass the check found.
        expect(tester.widget<WallpaperGlass>(plate(figure)).strength, closeTo(0.3, 0.01));
        // The unit holds by its halo: it takes the lightest glass beside it.
        expect(tester.widget<WallpaperGlass>(plate(unit)).strength, closeTo(0.3, 0.01));
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    "Classic's charging screen over a picture backs its text with the strongest glass",
    (tester) async {
      final d = await Dash.boot(
        tester,
        profiles.first,
        theme: classicTheme,
        overrides: [
          groundProvider.overrideWith(
            (ref) => const ImageBackground('/no-such-file/sky.png'),
          ),
        ],
      );
      d.vehicle.setCharging(true);
      await d.settle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      // No check measured this face over the picture, and its captions are
      // dim: at 0.7 they were lost over a bright photo.
      final plates = tester.widgetList<WallpaperGlass>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w.key is ValueKey && '${(w.key! as ValueKey).value}'.startsWith('auto-scrim-'),
          ),
          matching: find.byType(WallpaperGlass),
        ),
      );
      expect(plates, isNotEmpty);
      expect(plates.map((p) => p.strength).toSet(), {PackCore.scrimMax});
    },
  );

  group('a pack with core\'s options from PR #16', () {
    final strip = fixtureTheme('strip.odtheme');
    test('its host says them', () {
      final h = strip.host;
      expect(
        (h.statusStrip, h.strip.clear, h.strip.onCharging),
        (StripEdge.bottom, true, true),
      );
      expect(h.strip.slots, {StripSlot.leading, StripSlot.centre});
      expect((h.lock.layout, h.lock.palette), (LockLayout.centre, 'night'));
      expect(
        strip.groundRegions.map((r) => r.id),
        contains(StripStyle.regionId),
      );
    });

    testWidgets(
      'its slots draw in the strip, the trunk there only on the charging face',
      (tester) async {
        final d = await Dash.boot(tester, profiles.first, theme: strip);
        final soc = d.rect('pack-host.strip.slots.leading[0]')!;
        expect(
          StripStyle.leadingRect.inflate(0.5).contains(soc.topLeft) &&
              StripStyle.leadingRect.inflate(0.5).contains(soc.bottomRight),
          isTrue,
          reason: '$soc',
        );
        expect(
          _text(tester, 'pack-host.strip.slots.leading[0]').$1,
          endsWith('%'),
        );
        expect(d.rect('pack-host.strip.slots.centre[0]'), isNotNull);
        final fallbackTrunk = d.rect('dash-trunk')!;
        expect(fallbackTrunk, PackCore.trunkKeyRect);
        expect(find.byKey(const ValueKey('dash-trunk')), findsOneWidget);
        d.vehicle.setCharging(true);
        await d.settle();
        await d.settle();
        final trunk = d.rect('dash-trunk')!;
        expect(
          StripStyle.centreRect.inflate(0.5).contains(trunk.topLeft) &&
              StripStyle.centreRect.inflate(0.5).contains(trunk.bottomRight),
          isTrue,
          reason: '$trunk',
        );
        expect(find.byKey(const ValueKey('dash-trunk')), findsOneWidget);
      },
    );

    testWidgets(
      'core\'s own Trunk key goes on the move, as Classic\'s does, and is back at the stop; a key the pack placed stays, dimmed',
      (tester) async {
        final d = await Dash.boot(tester, profiles.first, theme: strip);
        final trunk = find.byKey(const ValueKey('dash-trunk'));
        expect(trunk, findsOneWidget);
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setSpeed(40);
        await d.settle();
        expect(trunk, findsNothing);
        d.vehicle.setSpeed(0);
        await tester.pump(const Duration(seconds: 3));
        await d.settle();
        expect(d.rect('dash-trunk'), PackCore.trunkKeyRect);

        await tester.pumpWidget(const SizedBox());
        final json =
            jsonDecode(File('test/theme_pack/fixtures/strip.odtheme').readAsStringSync())
                as Map<String, dynamic>;
        ((json['dash'] as Map)['elements'] as List).add({
          'kind': 'control',
          'name': 'trunkKey',
          'rect': [16, 488, 96, 80],
        });
        final placed = parsePack(utf8.encode(jsonEncode(json))).pack!;
        expect(placed.hasDashboardTrunk, isTrue);
        final own = await Dash.boot(
          tester,
          profiles.first,
          theme: PackRegistry.fromPack(
            'pack:local/${placed.id}',
            placed,
            {for (final a in placed.assets.keys) a: '/no-such-file/$a.png'},
            const {},
          )!,
        );
        expect(trunk, findsOneWidget);
        own.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setSpeed(40);
        await own.settle();
        expect(trunk, findsOneWidget);
      },
    );

    testWidgets('its lock face lies in the band under the centred keys', (
      tester,
    ) async {
      final d = await Dash.boot(tester, profiles.first, theme: strip);
      d.vehicle.setLocked(true);
      await d.settle();
      final face = d.rect('lock-face')!;
      expect(face, LockStyle.centreFace);
      final keypad = const LockStyle(layout: LockLayout.centre).keypadRect;
      expect(d.rect('lock-emergency')!.right, lessThanOrEqualTo(keypad.left));
    });
  });
}
