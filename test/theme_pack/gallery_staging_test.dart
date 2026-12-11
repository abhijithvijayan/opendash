// Packs staged for the gallery (gallery-staging/) stay outside the APK.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_format.dart';

void main() {
  test('nothing staged for the gallery is an asset of the app', () {
    expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('gallery-staging')));
  });

  test('a pack cannot replace the bundled Wild Mood theme', () {
    final bytes = File('gallery-staging/wild-mood/wild-mood.odtheme').readAsBytesSync();
    for (final fromGallery in [false, true]) {
      final parsed = parsePack(bytes, fromGallery: fromGallery);
      expect(parsed.pack, isNull);
      expect(parsed.refusals.map((refusal) => refusal.toString()),
          contains(contains('"wild-mood" is a built-in theme')));
    }
  });
}
