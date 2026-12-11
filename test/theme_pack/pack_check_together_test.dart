// What a pack shows together: decoration over a readout, grounds that come
// and go, states that happen at once, and a lock picture where it really is.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/pack_scenes.dart';

import '../conformance/support.dart';

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();

Map<String, dynamic> full() => jsonDecode(_full) as Map<String, dynamic>;
List<dynamic> dash(Map<String, dynamic> j) =>
    (j['dash'] as Map)['elements'] as List;
Map<String, dynamic> bound(Map<String, dynamic> j, String bind) =>
    dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['bind'] == bind);

PackPicture flat(int v) => PackPicture(
  8,
  8,
  Uint8List.fromList([
    for (var i = 0; i < 64; i++) ...[v, v, v, 255],
  ]),
);

/// White in columns [from]..[to] of 100, black elsewhere.
PackPicture band(int from, int to, {int value = 255}) => PackPicture(
  100,
  10,
  Uint8List.fromList([
    for (var y = 0; y < 10; y++)
      for (var x = 0; x < 100; x++)
        ...(x >= from && x < to ? [value, value, value, 255] : [0, 0, 0, 255]),
  ]),
);

List<PackRefusal> check(
  Map<String, dynamic> j, {
  Map<String, PackPicture> more = const {},
}) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return checkPack(p.pack!, pictures: {'badge': flat(44), ...more});
}

Pack packOf(Map<String, dynamic> j) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return p.pack!;
}

/// The dark side over a white picture, the light side left plain.
void whiteWall(Map<String, dynamic> j) {
  (j['assets'] as Map)['wall'] = (j['assets'] as Map)['badge'];
  j['backgrounds'] = [
    {
      'id': 'wall',
      'name': 'Wall',
      'dark': {'image': 'wall'},
      'light': {'color': 'ink'},
    },
  ];
}

const speedRect = [480, 300, 320, 180];

void main() {
  setUpAll(loadDashFonts);

  group('decoration drawn over what must be read', () {
    test('a filled shape after the speed, over it', () {
      final j = full();
      dash(j).add({
        'kind': 'shape',
        'shape': 'rect',
        'rect': speedRect,
        'fill': 'bone',
      });
      final r = check(j);
      expect(
        r.where(
          (x) => x.rule == PackRule.overlap && x.where.contains('shape rect'),
        ),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
    test('a picture after the speed, over it', () {
      final j = full();
      dash(j).add({'kind': 'image', 'asset': 'badge', 'rect': speedRect});
      final r = check(j);
      expect(
        r.where((x) => x.rule == PackRule.overlap && x.where.contains('image')),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
    test('a thick line after the unit, through it', () {
      final j = full();
      dash(j).add({
        'kind': 'shape',
        'shape': 'line',
        'rect': [560, 510, 160, 20],
        'stroke': 'bone',
        'strokeWidth': 20,
      });
      final r = check(j);
      expect(
        r.where(
          (x) => x.rule == PackRule.overlap && x.where.contains('shape line'),
        ),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
    test('an outline around the unit, drawn after it, is a frame', () {
      final j = full();
      dash(j).add({
        'kind': 'shape',
        'shape': 'rrect',
        'rect': [552, 492, 176, 56],
        'stroke': 'slate',
        'strokeWidth': 2,
        'radius': 4,
      });
      expect(check(j), isEmpty);
    });
    test(
      'a shape listed after the mode picker would cover it when it opens',
      () {
        final j = full();
        dash(j).add({
          'kind': 'control',
          'name': 'modePicker',
          'rect': [420, 224, 300, 400],
        });
        expect(
          check(j).where((x) => x.rule == PackRule.overlap),
          isEmpty,
          reason: 'the picker itself opens over what is there',
        );
        dash(j).add({
          'kind': 'shape',
          'shape': 'rect',
          'rect': [420, 224, 300, 400],
          'fill': 'inkLift',
        });
        final r = check(j);
        expect(
          r.where(
            (x) =>
                x.rule == PackRule.overlap &&
                x.where.contains('shape rect') &&
                x.message.contains('modePicker'),
          ),
          isNotEmpty,
          reason: r.join('\n'),
        );
      },
    );
    test('a riding-only shape over a parked-only label never meets it', () {
      final j = full();
      dash(j).add({
        'kind': 'label',
        'text': 'Stop',
        'rect': [400, 120, 100, 40],
        'size': 24,
        'color': 'ash',
        'when': 'parked',
      });
      dash(j).add({
        'kind': 'shape',
        'shape': 'rect',
        'rect': [400, 120, 100, 40],
        'fill': 'inkLift',
        'when': 'riding',
      });
      expect(check(j), isEmpty);
    });
  });

  group('a ground that comes and goes', () {
    test('a bone panel under the bone speed, only on the move', () {
      final j = full();
      dash(j).insert(1, {
        'kind': 'shape',
        'shape': 'rect',
        'rect': speedRect,
        'fill': 'bone',
        'when': 'riding',
      });
      final r = check(j);
      expect(
        r.where(
          (x) =>
              x.rule == PackRule.contrast &&
              x.where.contains('hero.text') &&
              x.message.contains('bone on'),
        ),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
    test('a panel that never shows with the label is no ground of its', () {
      final j = full();
      dash(j).insert(1, {
        'kind': 'shape',
        'shape': 'rect',
        'rect': [400, 120, 100, 40],
        'fill': 'bone',
        'when': 'riding',
      });
      dash(j).add({
        'kind': 'label',
        'text': 'Stop',
        'rect': [400, 120, 100, 40],
        'size': 24,
        'color': 'bone',
        'when': 'parked',
      });
      expect(check(j), isEmpty);
    });
  });

  group('a shape covers only what it fills', () {
    test(
      'local glass keeps the speed readable over a white photo with a shape',
      () {
        final j = full();
        whiteWall(j);
        final r = checkPackFully(
          packOf(j),
          pictures: {'badge': flat(44), 'wall': band(31, 69)},
        );
        expect(
          r.refusals.where((x) => x.where.contains('hero.text')),
          isEmpty,
          reason: r.refusals.join('\n'),
        );
        expect(
          r.scrims.entries.any(
            (e) => e.key.contains('hero.text') && e.value > 0,
          ),
          isTrue,
        );
      },
    );

    test('local glass keeps the speed readable over pure white', () {
      final j = full();
      whiteWall(j);
      final r = checkPackFully(
        packOf(j),
        pictures: {'badge': flat(44), 'wall': flat(255)},
      );
      expect(
        r.refusals.where((x) => x.where.contains('hero.text')),
        isEmpty,
        reason: r.refusals.join('\n'),
      );
      expect(
        r.scrims.entries.any((e) => e.key.contains('hero.text') && e.value > 0),
        isTrue,
      );
    });
    test(
      'local glass keeps the speed readable over the uncovered part of a photo',
      () {
        final j = full();
        whiteWall(j);
        dash(j).insert(1, {
          'kind': 'shape',
          'shape': 'poly',
          'rect': [470, 290, 340, 200],
          'fill': 'ink',
          'points': [
            [0, 0],
            [2, 0],
            [0, 2],
          ],
        });
        final r = checkPackFully(
          packOf(j),
          pictures: {'badge': flat(44), 'wall': band(31, 69)},
        );
        expect(
          r.refusals.where((x) => x.where.contains('hero.text')),
          isEmpty,
          reason: r.refusals.join('\n'),
        );
      },
    );
    test('local glass keeps the speed readable outside a circular shape', () {
      final j = full();
      whiteWall(j);
      // The speed's corners lie outside the ellipse inscribed in this rect.
      dash(j).insert(1, {
        'kind': 'shape',
        'shape': 'circle',
        'rect': [470, 290, 340, 200],
        'fill': 'ink',
      });
      final r = checkPackFully(
        packOf(j),
        pictures: {'badge': flat(44), 'wall': band(31, 69)},
      );
      expect(
        r.refusals.where((x) => x.where.contains('hero.text')),
        isEmpty,
        reason: r.refusals.join('\n'),
      );
    });
    test('a panel of ink under the whole speed does hide it', () {
      final j = full();
      whiteWall(j);
      dash(j).insert(1, {
        'kind': 'shape',
        'shape': 'rect',
        'rect': [470, 290, 340, 200],
        'fill': 'ink',
      });
      final r = check(j, more: {'wall': flat(255)});
      expect(
        r.where((x) => x.where.contains('hero.text')),
        isEmpty,
        reason: r.join('\n'),
      );
    });
  });

  group('a must-have in every mode', () {
    test('the speed only in ECO', () {
      final j = full();
      bound(j, 'hero.text')['when'] = 'mode:ECO';
      final r = check(j);
      expect(
        r.where(
          (x) => x.rule == PackRule.mustHave && x.message.contains('hero.text'),
        ),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
  });

  group('states that happen at once', () {
    const clear = [300, 700, 250, 40];
    test('a media title and a parked-only label in one place', () {
      final j = full();
      dash(j).add({
        'kind': 'readout',
        'bind': 'media.title',
        'rect': clear,
        'size': 24,
        'color': 'bone',
        'when': 'mediaHasTrack',
      });
      dash(j).add({
        'kind': 'label',
        'text': 'Parked',
        'rect': clear,
        'size': 24,
        'color': 'bone',
        'when': 'parked',
      });
      final r = check(j);
      expect(
        r.where((x) => x.rule == PackRule.overlap),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
    test('a nav readout and a media title in one place', () {
      final j = full();
      dash(j).add({
        'kind': 'readout',
        'bind': 'media.title',
        'rect': clear,
        'size': 24,
        'color': 'bone',
        'when': 'mediaHasTrack',
      });
      dash(j).add({
        'kind': 'readout',
        'bind': 'nav.distance',
        'rect': clear,
        'size': 24,
        'color': 'bone',
        'when': 'navActive',
      });
      final r = check(j);
      expect(
        r.where((x) => x.rule == PackRule.overlap),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });
    test('every way of moving, navigating and playing is a scene', () {
      final seen = {
        for (final s in PackScene.values)
          if (s.face == PackFace.dash && !s.alert && !s.call)
            (s.moving, s.nav, s.media),
      };
      expect(seen, hasLength(8));
    });
  });

  group('a lock picture fills the screen, not the face', () {
    void lockPicture(Map<String, dynamic> j) {
      (j['assets'] as Map)['lockpic'] = (j['assets'] as Map)['badge'];
      (j['lock'] as Map)['background'] = {'image': 'lockpic'};
      ((j['lock'] as Map)['elements'] as List).removeAt(0);
    }

    // The battery is at face x 0..200, which is screen x 96..296: columns 7.5..23 of 100.
    test('a white band beside the battery is not under it', () {
      final j = full();
      lockPicture(j);
      // Black under the day side's dark text fails on its own account.
      final r = check(
        j,
        more: {'lockpic': band(28, 34)},
      ).where((x) => x.palette == 'night');
      expect(r, isEmpty, reason: r.join('\n'));
    });
    test('a white band under the battery is refused when the translucent cap cannot protect contrast', () {
      final j = full();
      lockPicture(j);
      final r = checkPackFully(
        packOf(j),
        pictures: {'badge': flat(44), 'lockpic': band(10, 20)},
      );
      expect(
        r.refusals.where((x) => x.where.contains('lock.soc')),
        isNotEmpty,
        reason: r.refusals.join('\n'),
      );
    });
  });

  group('a ground in the live accent', () {
    test(
      'bone on an accent panel is held against each accent, not against bone',
      () {
        final j = full();
        dash(j).insert(2, {
          'kind': 'shape',
          'shape': 'rect',
          'rect': [120, 336, 200, 72],
          'fill': 'accent',
        });
        final r = check(j)
            .where((x) => x.where.contains('battery.soc'))
            .toList();
        expect(r, isNotEmpty);
        expect(
          r.where((x) => x.message.contains('1.00:1')),
          isEmpty,
          reason: r.join('\n'),
        );
        expect(
          r.where((x) => x.message.contains('in ECO')),
          isNotEmpty,
          reason: r.join('\n'),
        );
      },
    );
    test(
      'accent text on an accent panel is held only against the same accent',
      () {
        final j = full();
        dash(j).insert(2, {
          'kind': 'shape',
          'shape': 'rect',
          'rect': [120, 416, 200, 32],
          'fill': 'accent',
        });
        dash(j)
                .cast<Map<String, dynamic>>()
                .firstWhere((e) => e['text'] == 'Battery')['color'] =
            'accent';
        final r = check(j).where((x) => x.where.contains('"Battery"')).toList();
        // Each accent on itself: seven refusals at 1.00:1, never ECO on SPORT.
        expect(
          r.where((x) => !x.message.contains('1.00:1')),
          isEmpty,
          reason: r.join('\n'),
        );
        expect(r, hasLength(14), reason: r.join('\n'));
      },
    );
  });

  test(
    'brand in a palette without one is the live accent, as core draws it',
    () {
      final j = full();
      for (final p in j['palettes'] as List) {
        ((p as Map)['colors'] as Map).remove('brand');
      }
      dash(j).insert(2, {
        'kind': 'shape',
        'shape': 'rect',
        'rect': [120, 336, 200, 72],
        'fill': 'brand',
      });
      final r = check(j).where((x) => x.where.contains('battery.soc')).toList();
      expect(
        r.where((x) => x.message.contains('in ECO')),
        isNotEmpty,
        reason: r.join('\n'),
      );
    },
  );
}
