import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';

import '../conformance/support.dart';

Map<String, dynamic> _full() =>
    jsonDecode(File('test/theme_pack/fixtures/full.odtheme').readAsStringSync())
        as Map<String, dynamic>;

Pack _parse(Map<String, dynamic> j) {
  final r = parsePack(utf8.encode(jsonEncode(j)));
  expect(r.refusals, isEmpty);
  return r.pack!;
}

PackPicture _flat(int w, int h, Color c) {
  final b = Uint8List(w * h * 4);
  for (var i = 0; i < b.length; i += 4) {
    b[i] = (c.r * 255).round();
    b[i + 1] = (c.g * 255).round();
    b[i + 2] = (c.b * 255).round();
    b[i + 3] = 255;
  }
  return PackPicture(w, h, b);
}

void main() {
  setUpAll(loadDashFonts);

  test('a picture a ground uses is made for the panel; one only an element uses, for its rect', () {
    final pack = _parse(_full());
    expect(pictureRoom(pack, 'badge'), (
      size: const Size(1280, 768),
      fit: 'cover',
    ));
    final j = _full();
    (j['backgrounds'] as List).removeLast();
    final only = _parse(j);
    expect(pictureRoom(only, 'badge'), (
      size: const Size(40, 40),
      fit: 'contain',
    ));
  });

  test('a picture kept whole is measured only where it is drawn, and filled text stays readable', () {
    final j = _full();
    (j['backgrounds'] as List).removeLast();
    final elements = (j['dash'] as Map)['elements'] as List;
    // A wide white picture in a tall rect, a label in the empty band under it.
    elements.removeWhere((e) {
      final element = e as Map;
      return element['shape'] == 'poly' || element['kind'] == 'image';
    });
    elements.add({
      'kind': 'image',
      'asset': 'badge',
      'rect': [700, 628, 90, 120],
      'fit': 'contain',
    });
    elements.add({
      'kind': 'label',
      'text': 'Low',
      'rect': [700, 718, 90, 30],
      'size': 20,
      'color': 'bone',
    });
    final pack = _parse(j);
    const white = Color(0xFFFFFFFF);
    final contained = checkPackFully(
      pack,
      pictures: {'badge': _flat(90, 22, white)},
    );
    String low(Map<String, double> m) =>
        m.keys.firstWhere((k) => k.contains('label "Low"'), orElse: () => '');
    expect(contained.refusals, isEmpty);
    expect(contained.scrims[low(contained.scrims)] ?? 0, 0);
    final filled = checkPackFully(
      pack,
      pictures: {'badge': _flat(90, 120, white)},
    );
    expect(filled.refusals, hasLength(1), reason: filled.refusals.join('\n'));
    expect(filled.refusals.single.rule, PackRule.picture);
    expect(filled.refusals.single.where, contains('label "Low"'));
  });
}
