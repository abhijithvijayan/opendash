// Format 1 is fixed (theme store spec, §10: when the ports are done). Every
// set of names the reader accepts (keys, kinds, choices), every binding and
// every control is pinned in format_one.json, so any change to what a pack
// may say is deliberate: a new name there is a format change, and format 1
// packs already in riders' hands must still read the same. The reference is
// research/design/theme-pack-format-1.md.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/pack_scenes.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll(RegExp(r'\s//[^\n]*$', multiLine: true), '');

final _sets = RegExp(r"\{((?:\s*'[^']*'\s*,)*\s*'[^']*'\s*,?\s*)\}");
final _word = RegExp(r"'([^']*)'");

/// What format 1 is, read from the reader itself.
Map<String, Object> formatNow() {
  final out = <String, Object>{};
  for (final f in ['lib/theme_pack/pack_format.dart', 'lib/theme_pack/pack_scenes.dart']) {
    out[f] = [
      for (final m in _sets.allMatches(_read(f))) ({for (final w in _word.allMatches(m.group(1)!)) w.group(1)!}.toList()..sort()),
    ];
  }
  out['bindings'] = [for (final m in RegExp(r"'([a-zA-Z.0-9]+)': _([tf])\(").allMatches(_read('lib/theme_pack/pack_bindings.dart'))) '${m.group(1)}:${m.group(2)}']
    ..sort();
  final core = _read('lib/theme_pack/core_data.dart');
  out['controls'] = [for (final m in RegExp(r"'(\w+)': Size").allMatches(core)) m.group(1)!]..sort();
  out['families'] = RegExp(r'families = \[([^\]]*)\]').firstMatch(core)!.group(1)!;
  return out;
}

void main() {
  test('format 1 is what it was when it was fixed', () {
    final pinned = jsonDecode(File('test/theme_pack/format_one.json').readAsStringSync());
    expect(jsonDecode(jsonEncode(formatNow())), pinned,
        reason: 'a change to what a pack may say is a format change: make it deliberately, and pin it here only with the owner');
  });

  test('the pin reads the live names, not a copy of them', () {
    final now = formatNow();
    expect(now['bindings'], hasLength(packBindings.length));
    expect((now['controls']! as List).toSet(), PackCore.controlFloors.keys.toSet());
    expect((now['lib/theme_pack/pack_scenes.dart']! as List).any((s) => (s as List).toSet().containsAll(PackWhen.kinds)), isTrue);
    expect((now['lib/theme_pack/pack_format.dart']! as List).any((s) => (s as List).toSet().containsAll(PackArt.names)), isTrue);
  });

  test('a pack of format 2 is told it needs a newer OpenDash', () {
    final j = jsonDecode(File('test/theme_pack/fixtures/minimal.odtheme').readAsStringSync()) as Map<String, dynamic>;
    j['format'] = 2;
    expect(parsePack(utf8.encode(jsonEncode(j))).refusals.single.rule, PackRule.format);
  });
}
