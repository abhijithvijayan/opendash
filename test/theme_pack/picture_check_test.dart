import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/color_maths.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';

import '../conformance/support.dart';

const ink = Color(0xFF05070A);
const bone = Color(0xFFECEEF1);

PackPicture flat(int w, int h, int r, int g, int b) => PackPicture(
  w,
  h,
  Uint8List.fromList([
    for (var i = 0; i < w * h; i++) ...[r, g, b, 255],
  ]),
);

PackPicture checker(int w, int h, {int grey = 150}) => PackPicture(
  w,
  h,
  Uint8List.fromList([
    for (var y = 0; y < h; y++)
      for (var x = 0; x < w; x++)
        ...((x + y).isEven ? [5, 7, 10, 255] : [grey, grey, grey, 255]),
  ]),
);

/// What [scrimFor] promises, measured again from the pixels: at most 5 % below the floor.
bool holds(
  PackPicture p,
  Color fg,
  double floor,
  double scrim, {
  bool riding = false,
}) {
  var low = 0;
  for (var i = 0; i < p.width * p.height; i++) {
    double ch(int c, double inkC) =>
        (c * (riding ? 0.7 : 1) / 255) * (1 - scrim) + inkC * scrim;
    final c = Color.from(
      alpha: 1,
      red: ch(p.rgba[i * 4], ink.r),
      green: ch(p.rgba[i * 4 + 1], ink.g),
      blue: ch(p.rgba[i * 4 + 2], ink.b),
    );
    if (contrast(fg, c) < floor) low++;
  }
  return low <= (p.width * p.height * 0.05).floor();
}

final _minimal = File('test/theme_pack/fixtures/minimal.odtheme')
    .readAsStringSync();
final _png = base64.encode([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]);

Pack minimalOverPicture() {
  final j = jsonDecode(_minimal) as Map<String, dynamic>;
  j['assets'] = {
    'sky': {'type': 'image/png', 'data': _png},
  };
  j['background'] = {'image': 'sky'};
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return p.pack!;
}

void main() {
  setUpAll(loadDashFonts);
  const room = Rect.fromLTWH(0, 0, 1280, 768);
  const rect = Rect.fromLTWH(100, 100, 200, 100);

  test('a picture of the ink needs no scrim', () {
    expect(
      scrimFor(
        flat(64, 64, 5, 7, 10),
        rect,
        room: room,
        ink: ink,
        foreground: bone,
        floor: 4.5,
      ),
      0,
    );
  });

  test('a white picture can be shaded through to the theme surface for a grey caption', () {
    final picture = flat(64, 64, 255, 255, 255);
    final scrim = scrimFor(
      picture,
      rect,
      room: room,
      ink: ink,
      foreground: const Color(0xFF8A919C),
      floor: 4.5,
    )!;
    expect(scrim, greaterThan(0.6));
    expect(scrim, lessThanOrEqualTo(PackCore.scrimMax));
    expect(holds(picture, const Color(0xFF8A919C), 4.5, scrim), isTrue);
  });

  test('a busy picture gets the least scrim that holds, in steps of 5 %', () {
    final p = checker(64, 64);
    final s = scrimFor(
      p,
      room,
      room: room,
      ink: ink,
      foreground: bone,
      floor: 4.5,
    )!;
    expect(s, greaterThan(0));
    expect((s / 0.05 - (s / 0.05).round()).abs(), lessThan(1e-9));
    expect(holds(p, bone, 4.5, s), isTrue);
    expect(holds(p, bone, 4.5, s - 0.05), isFalse);
  });

  test(
    'wallpaper contrast uses the same treatment while riding and stopped',
    () {
      const lightInk = Color(0xFFF2F2F2), dark = Color(0xFF0D0D0D);
      final p = flat(16, 16, 150, 150, 150);
      final first = scrimFor(
        p,
        room,
        room: room,
        ink: lightInk,
        foreground: dark,
        floor: 4.5,
      );
      final second = scrimFor(
        p,
        room,
        room: room,
        ink: lightInk,
        foreground: dark,
        floor: 4.5,
      );
      expect(second, first);
    },
  );

  group('a picture that is not what it says', () {
    for (final (what, picture) in [
      ('wider than the panel', flat(1281, 1, 5, 7, 10)),
      ('fewer bytes than its size', PackPicture(4, 4, Uint8List(10))),
    ]) {
      test(what, () {
        final r = checkPack(minimalOverPicture(), pictures: {'sky': picture});
        expect(r.map((x) => x.rule).toSet(), {
          PackRule.picture,
        }, reason: r.join('\n'));
        expect(r.first.where, contains('sky'));
      });
    }

    test('not decoded at all', () {
      final r = checkPack(minimalOverPicture());
      expect(r.map((x) => x.rule).toSet(), {PackRule.picture});
    });
  });

  test('a white dashboard background passes with a scrim measured for each reading area', () {
    final pack = minimalOverPicture();
    final pictures = {'sky': flat(32, 32, 255, 255, 255)};
    expect(checkPack(pack, pictures: pictures), isEmpty);
    final scrims = scrimsFor(pack, pictures);
    expect(scrims.keys, contains(contains('classic.speed')));
    expect(scrims.values.any((s) => s > 0), isTrue);
    expect(
      scrims.values.every((s) => s >= 0 && s <= PackCore.scrimMax),
      isTrue,
    );
  });

  test('a near-ink picture under Classic passes with no scrim', () {
    final pictures = {'sky': flat(32, 32, 10, 12, 16)};
    expect(checkPack(minimalOverPicture(), pictures: pictures), isEmpty);
    final scrims = scrimsFor(minimalOverPicture(), pictures);
    expect(scrims, isNotEmpty);
    expect(scrims.values.every((s) => s == 0), isTrue);
  });

  test(
    'a scrim is found for a readout over a busy picture, and the pack passes',
    () {
      final j = jsonDecode(
        File('test/theme_pack/fixtures/full.odtheme').readAsStringSync(),
      ) as Map<String, dynamic>;
      final p = parsePack(utf8.encode(jsonEncode(j))).pack!;
      final pictures = {'badge': checker(64, 64, grey: 48)};
      expect(
        checkPack(p, pictures: pictures),
        isEmpty,
        reason: checkPack(p, pictures: pictures).join('\n'),
      );
      final scrims = scrimsFor(p, pictures);
      expect(scrims.keys, contains(contains('hero.text')));
      expect(
        scrims.values.every((s) => s >= 0 && s <= PackCore.scrimMax),
        isTrue,
      );
      expect(scrims.values.any((s) => s > 0), isTrue);
    },
  );
}
