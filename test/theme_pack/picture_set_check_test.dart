import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';

import '../conformance/support.dart';
import 'cases_test.dart' show decoded;
import 'fixture_packs.dart';

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();

/// The full fixture as a dark picture set of two: `night`, whose `wall` is
/// its own bone (nothing reads over it), and `deep`, whose `wall` is its ink.
/// `lit` is a ground of `wall`, `plain` of ink.
Map<String, dynamic> pack({Object? lit, Object? plain}) {
  final j = jsonDecode(_full) as Map<String, dynamic>;
  final night = (j['palettes'] as List).first as Map<String, dynamic>;
  final colors = night['colors'] as Map<String, dynamic>;
  j['appearance'] = 'dark';
  j['palettes'] = [
    {...night, 'extras': {...night['extras'] as Map, 'wall': colors['bone']}},
    {...night, 'id': 'deep', 'extras': {...night['extras'] as Map, 'wall': colors['ink']}},
  ];
  j['backgrounds'] = [
    {'id': 'lit', 'name': 'Lit', 'color': 'wall', 'palette': ?lit},
    {'id': 'plain', 'name': 'Plain', 'color': 'ink', 'palette': ?plain},
  ];
  return j;
}

final _pictures = {'badge': PackPicture(8, 8, Uint8List.fromList([for (var i = 0; i < 64; i++) ...[40, 44, 52, 255]]))};

List<PackRefusal> check(Map<String, dynamic> j) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return checkPack(p.pack!, pictures: _pictures);
}

bool overWall(PackRefusal r, String palette) => r.palette == palette && r.message.contains('wall');

void main() {
  setUpAll(loadDashFonts);

  test('without palettes, every palette is judged over every background', () {
    final r = check(pack());
    expect(r.where((x) => overWall(x, 'night')), isNotEmpty, reason: r.join('\n'));
    expect(r.where((x) => overWall(x, 'deep')), isEmpty);
  });

  test('paired, a background is judged only under its own palette', () {
    final r = check(pack(lit: 'deep', plain: 'night'));
    expect(r, isEmpty, reason: r.join('\n'));
  });

  test('paired with the palette it cannot be read under, it is refused', () {
    final r = check(pack(lit: 'night', plain: 'deep'));
    expect(r.where((x) => overWall(x, 'night')), isNotEmpty, reason: r.join('\n'));
  });

  test('a palette no background is paired with is judged over its ink, as core draws it', () {
    final r = check(pack(lit: 'deep', plain: 'deep'));
    expect(r, isEmpty, reason: r.join('\n'));
  });

  testWidgets('the picture set fixture passes with its pictures as OpenDash makes them', (tester) async {
    final pack = fixturePack('pictures.odtheme');
    expect(pack.backgrounds, hasLength(3));
    expect(pack.backgrounds.every((b) => b.paired), isTrue);
    await tester.runAsync(() async {
      final r = checkPackFully(pack, pictures: await decoded(pack));
      expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
    });
  });
}
