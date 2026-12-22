import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';

import '../conformance/support.dart';

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();

Map<String, dynamic> full() => jsonDecode(_full) as Map<String, dynamic>;
List<dynamic> dash(Map<String, dynamic> j) => (j['dash'] as Map)['elements'] as List;
Map<String, dynamic> bound(Map<String, dynamic> j, String bind) => dash(j).cast<Map<String, dynamic>>().firstWhere((e) => e['bind'] == bind);
Map<String, dynamic> palette(Map<String, dynamic> j, String id) =>
    (j['palettes'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['id'] == id);

/// The fixture's one picture, as OpenDash would hand it over: 8x8 of a dark grey.
final pictures = {'badge': PackPicture(8, 8, Uint8List.fromList([for (var i = 0; i < 64; i++) ...[40, 44, 52, 255]]))};

List<PackRefusal> check(Map<String, dynamic> j) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return checkPack(p.pack!, pictures: pictures);
}

void setExtra(Map<String, dynamic> j, String name, String night, String day) {
  palette(j, 'night')['extras'] = {...palette(j, 'night')['extras'] as Map, name: night};
  palette(j, 'day')['extras'] = {...palette(j, 'day')['extras'] as Map, name: day};
}

void main() {
  setUpAll(loadDashFonts);

  test('the full pack passes', () {
    final r = check(full());
    expect(r, isEmpty, reason: r.join('\n'));
  });

  test('two mode accents a rider cannot tell apart', () {
    final j = full();
    ((palette(j, 'night')['colors'] as Map))['sport'] = '#FF7A1C';
    ((palette(j, 'night')['colors'] as Map))['hyper'] = '#FF7A1A';
    final r = check(j);
    expect(r, isNotEmpty);
    expect(r.every((x) => x.rule == PackRule.palette && x.palette == 'night'), isTrue, reason: r.join('\n'));
    expect(r.map((x) => x.message).join(), contains('SPORT~HYPER'));
  });

  test('an extra the colour of the fault red', () {
    final j = full();
    setExtra(j, 'alarm', '#FF3B4E', '#C8102E');
    final r = check(j);
    expect(r.map((x) => (x.rule, x.palette)).toSet(), {(PackRule.palette, 'night'), (PackRule.palette, 'day')});
    expect(r.first.message, contains('alarm'));
  });

  test('a caption on a card of the pack\'s own colour too close to it', () {
    final j = full();
    setExtra(j, 'card', '#6A7180', '#6A7180');
    final shape = {'kind': 'shape', 'shape': 'rrect', 'rect': [80, 404, 232, 52], 'fill': 'card', 'radius': 8};
    dash(j).insert(2, shape);
    final r = check(j);
    final caption = r.where((x) => x.where.contains('label "Battery"')).toList();
    expect(caption, isNotEmpty, reason: r.join('\n'));
    expect(caption.every((x) => x.rule == PackRule.contrast), isTrue);
    expect(caption.first.message, contains('shape rrect'));
  });

  test('a readout core may draw in the warning colour, on a ground the warning does not read on', () {
    final j = full();
    setExtra(j, 'sand', '#D0D0D0', '#303030');
    dash(j).insert(2, {'kind': 'shape', 'shape': 'rect', 'rect': [80, 330, 232, 84], 'fill': 'sand'});
    final soc = bound(j, 'battery.soc');
    soc['color'] = 'ink';
    final r = check(j).where((x) => x.where.contains('battery.soc')).toList();
    expect(r, isNotEmpty);
    expect(r.every((x) => x.rule == PackRule.contrast), isTrue);
    expect(r.map((x) => x.message).join(), contains('warning'));
    expect(r.map((x) => x.message).join(), isNot(contains('ink on')));
  });

  test('a gradient that turns dark under the day palette\'s text', () {
    final j = full();
    setExtra(j, 'deep', '#05070A', '#101418');
    (((j['backgrounds'] as List).first as Map)['gradient'] as Map)['colors'] = ['ink', 'deep'];
    final r = check(j);
    final day = r.where((x) => x.palette == 'day' && x.rule == PackRule.contrast).toList();
    expect(day, isNotEmpty, reason: r.join('\n'));
    expect(r.where((x) => x.palette == 'night'), isEmpty, reason: r.join('\n'));
    // Near the top the gradient is still the light ink.
    expect(day.where((x) => x.where.contains('(readout clock)')), isEmpty);
    expect(day.where((x) => x.where.contains('hero.unit')), isNotEmpty);
  });
}
