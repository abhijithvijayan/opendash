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
const room = Rect.fromLTWH(0, 0, 1280, 768);
const rect = Rect.fromLTWH(100, 100, 200, 100);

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
        ...(((x ~/ 4 + y ~/ 4).isEven)
            ? [5, 7, 10, 255]
            : [grey, grey, grey, 255]),
  ]),
);

/// What [scrimFor] promises, measured over its local blur and glass opacity.
bool glassHolds(PackPicture p, Color fg, double floor, double strength) {
  final sx = p.width / room.width, sy = p.height / room.height;
  final radiusX = (PackCore.glassBlur * sx).round().clamp(1, p.width);
  final radiusY = (PackCore.glassBlur * sy).round().clamp(1, p.height);
  final opacity = PackCore.glassOpacity(strength);
  var low = 0;
  for (var i = 0; i < p.width * p.height; i++) {
    final x = i % p.width, y = i ~/ p.width;
    var r = 0.0, g = 0.0, b = 0.0;
    const weights = [1.0, 2.0, 1.0];
    for (var iy = -1; iy <= 1; iy++) {
      for (var ix = -1; ix <= 1; ix++) {
        final px = (x + ix * radiusX).clamp(0, p.width - 1).toInt();
        final py = (y + iy * radiusY).clamp(0, p.height - 1).toInt();
        final offset = (py * p.width + px) * 4;
        final weight = weights[iy + 1] * weights[ix + 1];
        r += p.rgba[offset] / 255 * weight;
        g += p.rgba[offset + 1] / 255 * weight;
        b += p.rgba[offset + 2] / 255 * weight;
      }
    }
    final c = Color.from(
      alpha: 1,
      red: r / 16 * (1 - opacity) + ink.r * opacity,
      green: g / 16 * (1 - opacity) + ink.g * opacity,
      blue: b / 16 * (1 - opacity) + ink.b * opacity,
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

  test('local glass keeps grey captions readable over a white picture', () {
    final picture = flat(64, 64, 255, 255, 255);
    final strength = scrimFor(
      picture,
      rect,
      room: room,
      ink: ink,
      foreground: const Color(0xFF8A919C),
      floor: 4.5,
    );
    expect(strength, isNotNull);
    expect(
      glassHolds(picture, const Color(0xFF8A919C), 4.5, strength!),
      isTrue,
    );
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
    expect(glassHolds(p, bone, 4.5, s), isTrue);
    expect(glassHolds(p, bone, 4.5, s - 0.05), isFalse);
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

  test('local glass preserves dashboard readability over a white picture', () {
    final pack = minimalOverPicture();
    final pictures = {'sky': flat(32, 32, 255, 255, 255)};
    final checked = checkPackFully(pack, pictures: pictures);
    expect(checked.refusals, isEmpty, reason: checked.refusals.join('\n'));
    expect(checked.scrims.values.any((strength) => strength > 0), isTrue);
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

  group('a transparent pixel shows what lies under it', () {
    PackPicture clear(int w, int h, {int alpha = 0}) => PackPicture(
      w,
      h,
      Uint8List.fromList([
        for (var i = 0; i < w * h; i++) ...[0, 0, 0, alpha],
      ]),
    );
    const paper = Color(0xFFF2F2F2), type = Color(0xFF0D0D0D);

    test('the ink, for a ground picture, not black', () {
      expect(
        scrimFor(
          clear(16, 16),
          rect,
          room: room,
          ink: paper,
          foreground: type,
          floor: 4.5,
        ),
        0,
      );
      expect(
        scrimFor(
          flat(16, 16, 0, 0, 0),
          rect,
          room: room,
          ink: paper,
          foreground: type,
          floor: 4.5,
        ),
        greaterThan(0),
      );
    });

    test('what it is laid over, when given', () {
      double? over(Color c) => scrimFor(
        clear(16, 16),
        rect,
        room: room,
        ink: ink,
        foreground: bone,
        floor: 4.5,
        under: (_) => c,
      );
      expect(over(ink), 0);
      expect(over(const Color(0xFFFFFFFF)), greaterThan(0));
    });

    test('half of each, at half alpha or half opacity', () {
      final half = clear(4, 4, alpha: 128);
      final at = pictureOver(half, room, (_) => const Color(0xFFFFFFFF));
      expect(at(const Offset(10, 10)).r, closeTo(127 / 255, 0.01));
      final white = flat(4, 4, 255, 255, 255);
      final faded = pictureOver(
        white,
        room,
        (_) => const Color(0xFF000000),
        opacity: 0.5,
      );
      expect(faded(const Offset(10, 10)).g, closeTo(0.5, 0.01));
      expect(
        scrimFor(
          white,
          rect,
          room: room,
          ink: ink,
          foreground: bone,
          floor: 4.5,
          opacity: 0,
        ),
        0,
      );
    });

    test('outside its room, only what is under it', () {
      final at = pictureOver(
        flat(4, 4, 255, 0, 0),
        const Rect.fromLTWH(0, 0, 100, 100),
        (_) => const Color(0xFF0000FF),
      );
      expect(at(const Offset(50, 50)), const Color(0xFFFF0000));
      expect(at(const Offset(150, 50)), const Color(0xFF0000FF));
    });

    test('a pack picture element lets its ground show through', () {
      final j = jsonDecode(
        File('test/theme_pack/fixtures/full.odtheme').readAsStringSync(),
      ) as Map<String, dynamic>;
      final elements = (j['dash'] as Map)['elements'] as List;
      final image = elements.cast<Map<String, dynamic>>().firstWhere(
        (e) => e['kind'] == 'image',
      );
      image['rect'] = [400, 140, 480, 60];
      final at = elements.indexOf(image) + 1;
      elements.insert(at, {
        'kind': 'label',
        'text': 'Over',
        'rect': [420, 150, 200, 32],
        'size': 24,
        'color': 'bone',
      });
      final p = parsePack(utf8.encode(jsonEncode(j)));
      expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
      final pictures = {'badge': clear(48, 6)};
      final checked = checkPackFully(p.pack!, pictures: pictures);
      expect(checked.refusals, isEmpty, reason: checked.refusals.join('\n'));
      expect(checked.scrims['dash.elements[$at] (label "Over")'], 0);
    });
  });
}
