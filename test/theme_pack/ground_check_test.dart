import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/pack_colors.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/theme_pack/ground_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';
import 'package:opendash/themes/engine/theme_api.dart';

import '../helpers/apex.dart';

PackPicture flat(int r, int g, int b) => PackPicture(
  16,
  16,
  Uint8List.fromList([
    for (var i = 0; i < 256; i++) ...[r, g, b, 255],
  ]),
);

List<CoreRegion> regionsOf(DashSkin t) => [
  for (final r in t.protectedRegions) CoreRegion(r.id, r.rect, r.kind.name),
];

final night = PackPalette('dark', packColorsOf(DashTheme.dark));

/// A bright, busy picture: sky, sun-lit sand and a few saturated patches.
PackPicture busyBright() {
  const w = 128, h = 77;
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      final n = (x * 73 + y * 151 + (x * y) % 37) % 56;
      final (r, g, b) = switch ((x ~/ 9 + y ~/ 7) % 5) {
        0 => (255, 255 - n, 200 - n),
        1 => (200 + n, 230, 255),
        2 => (255, 160 + n, 60),
        3 => (250 - n, 250 - n, 250 - n),
        _ => (120 + n * 2, 220, 120 + n),
      };
      px[o] = r;
      px[o + 1] = g;
      px[o + 2] = b;
      px[o + 3] = 255;
    }
  }
  return PackPicture(w, h, px);
}
final day = PackPalette('light', packColorsOf(apexDay));

void main() {
  test('a near-ink picture needs no scrim under Classic or Apex', () {
    for (final regions in [PackCore.classicProtected, regionsOf(apexTheme)]) {
      final r = checkGroundUnder(regions, [night], flat(8, 10, 14));
      expect(r.refusals, isEmpty);
      expect(r.scrims.keys.toSet(), {for (final x in regions) x.id});
      expect(r.scrims.values.every((s) => s == 0), isTrue);
    }
  });

  test('local glass keeps text readable over a white picture', () {
    final r = checkGroundUnder(
      PackCore.classicProtected,
      [night],
      flat(255, 255, 255),
      where: 'own picture',
    );
    expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
    expect(r.scrims.keys, contains('speed'));
    expect(r.scrims.values.any((strength) => strength > 0), isTrue);
    expect(r.scrims.values.every((s) => s <= PackCore.scrimMax), isTrue);
  });

  test('the rider may add to the scrim, up to all of it', () {
    final base = checkGroundUnder(PackCore.classicProtected, [
      night,
    ], flat(60, 60, 60));
    final more = checkGroundUnder(
      PackCore.classicProtected,
      [night],
      flat(60, 60, 60),
      extra: 0.2,
    );
    for (final id in base.scrims.keys) {
      expect(
        more.scrims[id],
        closeTo((base.scrims[id]! + 0.2).clamp(0, 1), 1e-9),
      );
    }
  });

  test('both palettes of a theme are held, each under its own ink', () {
    final r = checkGroundUnder(PackCore.classicProtected, [
      night,
      day,
    ], flat(128, 128, 128));
    expect(r.refusals.map((x) => x.palette).toSet(), isNot(contains(null)));
  });

  test(
    'the lock regions measure individual keys and each part of the face',
    () {
      expect(
        {for (final r in PackCore.lockRegions) r.id},
        {
          for (var row = 0; row < 4; row++)
            for (var col = 0; col < 3; col++)
              if (row != 3 || col != 0) 'keypad-$row-$col',
          'emergency',
          'way-out',
          'heading',
          'message',
          'pin-dots',
          'pin-hint',
          'brightness',
          'version',
          'face-time',
          'face-date',
          'face-figures',
          'face-charge',
        },
      );
      expect(
        PackCore.lockRegions.firstWhere((r) => r.id == 'keypad-0-0').rect,
        const Rect.fromLTWH(772, 160, 112, 112),
      );
      expect(
        PackCore.lockRegions
            .where((r) => r.id.startsWith('face-'))
            .map((r) => r.rect)
            .reduce((a, b) => a.expandToInclude(b)),
        const Rect.fromLTRB(96, 120, 676, 502),
      );
    },
  );

  group('the fault red on the lock over a bright picture', () {
    final palettes = {
      'Classic': [night, day],
      'Apex': [
        PackPalette('apex', packColorsOf(apexNight)),
        PackPalette('apex-light', packColorsOf(apexDay)),
      ],
    };
    for (final MapEntry(key: theme, value: pals) in palettes.entries) {
      for (final (name, picture) in [
        ('white', flat(255, 255, 255)),
        ('busy bright', busyBright()),
      ]) {
        for (final layout in ['side', 'centre']) {
          test('$theme, $name, $layout: passes, the red items on solid ink', () {
            final r = checkGroundUnder(
              PackCore.lockRegionsFor(layout),
              pals,
              picture,
              where: 'lock',
            );
            expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
            final solid = {
              for (final k in r.scrims.keys)
                if (k.endsWith(PackCore.solidMark))
                  k.substring(0, k.length - PackCore.solidMark.length),
            };
            // Only the regions core backs, and only for the red.
            expect(PackCore.solidBacked.containsAll(solid), isTrue);
            // Solid exactly where no glass holds a palette's red.
            final regions = PackCore.lockRegionsFor(layout);
            final needed = {
              for (final region in regions)
                if (region.inks.containsKey(PackCore.solidInk))
                  for (final p in pals)
                    if (scrimFor(
                          picture,
                          region.rect,
                          ink: p.colors.ink,
                          foreground: p.colors.critical,
                          floor: region.inks[PackCore.solidInk]!,
                        ) ==
                        null)
                      region.id,
            };
            expect(solid, needed);
            // The regression: Apex's red over white never reaches 4.5:1
            // through 0.9 of glass.
            if (theme == 'Apex' && name == 'white') {
              expect(solid, PackCore.solidBacked);
            }
            // The rest stays translucent glass: no other key reaches past it.
            expect(
              r.scrims.entries
                  .where((e) => !e.key.contains('#'))
                  .every((e) => e.value <= PackCore.scrimMax),
              isTrue,
            );
          });
        }
      }
    }

    test('nothing else is solid-backed: an ash word still refuses where glass fails', () {
      // A region in ash (not the red) over a picture no glass holds stays a refusal.
      final ashOnly = [
        const CoreRegion('pin-hint', Rect.fromLTRB(440, 128, 840, 158), 'text', inks: {'ash': 4.5}),
      ];
      final glare = PackPalette('dark', packColorsOf(DashTheme.dark));
      final r = checkGroundUnder(ashOnly, [glare], flat(255, 255, 255));
      expect(r.scrims.keys.where((k) => k.endsWith(PackCore.solidMark)), isEmpty);
      expect(PackCore.solidBacks('lock.pin-hint', 'ash'), isFalse);
      expect(PackCore.solidBacks('classic.speed', 'critical'), isFalse);
      expect(PackCore.solidBacks('lock.emergency', 'critical'), isTrue);
    });
  });
}
