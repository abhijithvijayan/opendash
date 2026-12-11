import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `lib/theme_pack/` is copied verbatim into the companion and run by the
/// gallery's CI: it may lean on nothing of OpenDash's but itself.
void main() {
  final dir = Directory('lib/theme_pack');

  test('the folder exists', () => expect(dir.existsSync(), isTrue));

  test('it imports only dart:, Flutter painting and its own folder', () {
    final directive = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
    final bad = <String>[];
    for (final f in dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in directive.allMatches(f.readAsStringSync())) {
        final uri = m.group(1)!;
        final ok = uri.startsWith('dart:') || uri == 'package:flutter/painting.dart' || (!uri.contains(':') && !uri.contains('/'));
        if (!ok) bad.add('${f.path}: $uri');
      }
    }
    expect(bad, isEmpty);
  });
}
