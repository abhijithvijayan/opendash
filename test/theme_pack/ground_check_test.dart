import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/pack_colors.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/theme_pack/ground_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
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

  test('a white picture is refused where translucent glass cannot hold text contrast', () {
    final r = checkGroundUnder(
      PackCore.classicProtected,
      [night],
      flat(255, 255, 255),
      where: 'own picture',
    );
    expect(
      r.refusals.map((x) => x.where),
      containsAll([
        'own picture.widget-pages',
        'own picture.trip-odometer',
        'own picture.trip-value',
        'own picture.trip-aside',
      ]),
    );
    expect(r.scrims.keys, contains('speed'));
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
          'brightness',
          'face-time',
          'face-date',
          'face-battery',
          'face-range',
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
        const Rect.fromLTRB(96, 130, 676, 524),
      );
    },
  );
}
