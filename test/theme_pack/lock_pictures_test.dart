import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';

import '../conformance/support.dart';
import 'cases_test.dart' show decoded;

Map<String, dynamic> _json(String file) =>
    jsonDecode(File('test/theme_pack/fixtures/$file').readAsStringSync())
        as Map<String, dynamic>;

Pack _parse(Map<String, dynamic> j) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return p.pack!;
}

/// The picture set fixture's pictures are 160x96 for the 1280x768 panel.
/// [px] paints each pixel.
PackPicture _paint(List<int> Function(int x, int y) px) => PackPicture(
  160,
  96,
  Uint8List.fromList([
    for (var y = 0; y < 96; y++)
      for (var x = 0; x < 160; x++) ...px(x, y),
  ]),
);

/// Near-ink everywhere but a white patch on the lock's top middle key
/// (x 936-1000, y 160-208), outside the dial's ring: no Classic region lies
/// there, so the dash reads.
final _keysBand = _paint(
  (x, y) => x >= 117 && x < 125 && y >= 20 && y < 26
      ? [255, 255, 255, 255]
      : [10, 24, 14, 255],
);

/// [palette]'s caption grey just over its floor on the ink, so that a
/// bright picture under it cannot be read even through the thickest glass.
void _marginalAsh(Map<String, dynamic> j, String palette) {
  final p = (j['palettes'] as List).cast<Map<String, dynamic>>().firstWhere(
    (p) => p['id'] == palette,
  );
  p['colors'] = {...p['colors'] as Map, 'ash': '#7D7D7D'};
}

/// The full layout fixture as a picture set of two, `one` and `two`, each
/// with its own pair of palettes, and no lock background of its own.
Map<String, dynamic> _layoutSet({Object? lockPalette}) {
  final j = _json('full.odtheme');
  final palettes = (j['palettes'] as List).cast<Map<String, dynamic>>();
  final badge = (j['assets'] as Map)['badge'];
  j['palettes'] = [
    ...palettes,
    for (final p in palettes)
      {...p, 'id': '${p['id']}2', 'name': '${p['name'] ?? p['id']} 2'},
  ];
  j['assets']['one'] = badge;
  j['assets']['two'] = badge;
  j['backgrounds'] = [
    {
      'id': 'one',
      'name': 'One',
      'image': 'one',
      'palette': {'dark': 'night', 'light': 'day'},
    },
    {
      'id': 'two',
      'name': 'Two',
      'image': 'two',
      'palette': {'dark': 'night2', 'light': 'day2'},
    },
  ];
  (j['lock'] as Map).remove('background');
  if (lockPalette != null) {
    ((j['host'] as Map)['lock'] ??= <String, dynamic>{})['palette'] =
        lockPalette;
  }
  return j;
}

Set<(String, String)> _pairs(Pack p) => {
  for (final (b, l) in p.lockPictures) (b.id, l.id),
};

void main() {
  setUpAll(loadDashFonts);

  group('which pictures the lock shows, and under which palette', () {
    test('a picture set with no lock background: each under its own', () {
      final p = _parse(_json('pictures.odtheme'));
      expect(p.lockFollowsPicture, isTrue);
      expect(_pairs(p), {
        for (final b in ['harbour', 'fern', 'ember']) ...{
          (b, '$b-night'),
          (b, '$b-day'),
        },
      });
    });

    test('a lock background of its own: the lock does not follow', () {
      final j = _json('pictures.odtheme');
      j['lock'] = {
        'background': {
          'dark': {'image': 'harbourDark'},
          'light': {'image': 'harbourLight'},
        },
      };
      final p = _parse(j);
      expect(p.lockFollowsPicture, isFalse);
      expect(p.lockPictures, isEmpty);
    });

    test('backgrounds without palettes: the lock does not follow', () {
      final p = _parse(_json('full.odtheme'));
      expect(p.lockFollowsPicture, isFalse);
    });

    test('lock.palette: every picture under it, on its side', () {
      final p = _parse(_layoutSet(lockPalette: 'night2'));
      expect(_pairs(p), {('one', 'night2'), ('two', 'night2')});
    });

    test('lock.palette for each appearance: each picture under the side\'s', () {
      final p = _parse(
        _layoutSet(lockPalette: {'dark': 'night2', 'light': 'day'}),
      );
      expect(_pairs(p), {
        ('one', 'night2'),
        ('two', 'night2'),
        ('one', 'day'),
        ('two', 'day'),
      });
    });

    test('no lock.palette in a layout: each under its own', () {
      final p = _parse(_layoutSet());
      expect(_pairs(p), {
        ('one', 'night'),
        ('one', 'day'),
        ('two', 'night2'),
        ('two', 'day2'),
      });
    });
  });

  group('the check', () {
    testWidgets(
      'judges every picture on the lock layout, with the scrims the lock needs',
      (tester) async {
        final pack = _parse(_json('pictures.odtheme'));
        await tester.runAsync(() async {
          final r = checkPackFully(pack, pictures: await decoded(pack));
          expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
          for (final region in PackCore.lockRegions) {
            expect(r.scrims, contains('lock.${region.id}'));
          }
        });
      },
    );

    testWidgets(
      'refuses a picture the lock cannot be read over, though the dash can',
      (tester) async {
        final j = _json('pictures.odtheme');
        _marginalAsh(j, 'fern-night');
        final pack = _parse(j);
        await tester.runAsync(() async {
          final pictures = {...await decoded(pack), 'fernDark': _keysBand};
          final r = checkPack(pack, pictures: pictures);
          expect(r, isNotEmpty);
          expect(
            r.every((x) => x.where.startsWith('lock.keypad-')),
            isTrue,
            reason: r.join('\n'),
          );
          expect(r.map((x) => x.palette).toSet(), {'fern-night'});
          expect(r.first.message, contains('On the lock screen over "Fern"'));
        });
      },
    );

    testWidgets(
      'with a lock background of its own, the pictures are not judged there',
      (tester) async {
        final j = _json('pictures.odtheme');
        _marginalAsh(j, 'fern-night');
        j['lock'] = {
          'background': {
            'dark': {'image': 'harbourDark'},
            'light': {'image': 'harbourLight'},
          },
        };
        final pack = _parse(j);
        await tester.runAsync(() async {
          final pictures = {...await decoded(pack), 'fernDark': _keysBand};
          final r = checkPackFully(pack, pictures: pictures);
          expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
        });
      },
    );

    test('a picture is judged on the lock under the lock palette, not its own', () {
      final white = _paint((x, y) => [255, 255, 255, 255]);
      final calm = _paint((x, y) => [10, 12, 16, 255]);
      final pictures = {'badge': calm, 'one': calm, 'two': white};
      Iterable<PackRefusal> onLock(Object? lockPalette) {
        final j = _layoutSet(lockPalette: lockPalette);
        _marginalAsh(j, 'night');
        return checkPack(_parse(j), pictures: pictures)
            .where((x) => x.message.startsWith('On the lock'));
      }

      expect(onLock(null), isEmpty);
      final r = onLock('night');
      expect(r, isNotEmpty);
      expect(r.map((x) => x.palette).toSet(), {'night'});
      expect(r.every((x) => x.message.contains('"Two"')), isTrue);
    });
  });
}
