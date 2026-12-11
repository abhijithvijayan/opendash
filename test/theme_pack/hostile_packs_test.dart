import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';

import '../conformance/support.dart';

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();
Map<String, dynamic> full() => jsonDecode(_full) as Map<String, dynamic>;
final pictures = {'badge': PackPicture(8, 8, Uint8List.fromList([for (var i = 0; i < 64; i++) ...[40, 44, 52, 255]]))};

/// Parsed and, if it parses, checked: never a throw, never slow.
List<PackRefusal> judge(List<int> bytes) {
  final p = parsePack(bytes);
  return p.pack == null ? p.refusals : checkPack(p.pack!, pictures: pictures);
}

void bounded(String what, List<int> Function() bytes, {PackRule? rule}) {
  test(what, () {
    final b = bytes();
    final watch = Stopwatch()..start();
    late List<PackRefusal> r;
    expect(() => r = judge(b), returnsNormally);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    if (rule != null) expect(r.map((x) => x.rule).toSet(), {rule}, reason: r.take(5).join('\n'));
  });
}

/// Every key path down to [depth], as the paths into a JSON tree.
Iterable<List<Object>> paths(Object? node, List<Object> at, int depth) sync* {
  if (depth == 0) return;
  if (node is Map) {
    for (final k in node.keys) {
      yield [...at, k];
      yield* paths(node[k], [...at, k], depth - 1);
    }
  } else if (node is List) {
    for (var i = 0; i < node.length && i < 3; i++) {
      yield [...at, i];
      yield* paths(node[i], [...at, i], depth - 1);
    }
  }
}

void main() {
  setUpAll(loadDashFonts);

  bounded('3 MB of brackets', () => List.filled(3 * 1024 * 1024, 0x5B), rule: PackRule.unreadable);
  bounded('valid JSON nested 14 deep', () => utf8.encode('${'[' * 14}${']' * 14}'), rule: PackRule.unreadable);
  bounded('base64 with a bad tail', () {
    final j = full();
    ((j['assets'] as Map)['badge'] as Map)['data'] = '${((j['assets'] as Map)['badge'] as Map)['data']}@@';
    return utf8.encode(jsonEncode(j));
  }, rule: PackRule.badValue);
  bounded('2 MB of zeros that say they are a PNG', () {
    final j = full();
    ((j['assets'] as Map)['badge'] as Map)['data'] = base64.encode(Uint8List(2 * 1024 * 1024));
    return utf8.encode(jsonEncode(j));
  }, rule: PackRule.badValue);
  bounded('a licensed key beside a perfect pack', () => utf8.encode(jsonEncode(full()..['licensed'] = {'publisher': 'AAAA'})),
      rule: PackRule.licensed);

  test('a thousand overlaps are told as fifty, and how many more', () {
    final j = full();
    final elements = (j['dash'] as Map)['elements'] as List;
    for (var i = 0; i < 45; i++) {
      elements.add({'kind': 'readout', 'bind': 'clock', 'rect': [320, 120, 200, 48], 'size': 30, 'color': 'bone'});
    }
    final r = judge(utf8.encode(jsonEncode(j)));
    expect(r, hasLength(51));
    expect(r.last.rule, PackRule.cap);
    expect(r.last.message, matches(RegExp(r'^And \d+ more\.')));
  });

  test('every key of the full pack, replaced by anything, is judged without a throw', () {
    final base = full();
    final watch = Stopwatch()..start();
    var cases = 0;
    for (final path in paths(base, const [], 4)) {
      for (final value in <Object?>[null, [], {}, 'x', -1, 987654321.5]) {
        final j = jsonDecode(_full) as Map<String, dynamic>;
        Object node = j;
        for (final k in path.take(path.length - 1)) {
          node = node is Map ? node[k] as Object : (node as List)[k as int] as Object;
        }
        if (node is Map) {
          node[path.last] = value;
        } else {
          (node as List)[path.last as int] = value;
        }
        final text = jsonEncode(j).replaceAll('987654321.5', '1e999');
        expect(() => judge(utf8.encode(text)), returnsNormally, reason: '$path = $value');
        cases++;
      }
    }
    expect(cases, greaterThan(500));
    expect(watch.elapsed, lessThan(const Duration(seconds: 90)));
  });
}
