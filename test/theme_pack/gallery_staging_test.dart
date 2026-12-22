// Packs staged for the gallery (gallery-staging/): never in the APK, and
// each passes the check as the scooter would run it, pictures and all.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';

import '../conformance/support.dart';

void main() {
  setUpAll(loadDashFonts);

  test('nothing staged for the gallery is an asset of the app', () {
    expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('gallery-staging')));
  });

  testWidgets('Wild Mood passes the check, its pictures made as the scooter makes them', (tester) async {
    final parsed = parsePack(File('gallery-staging/wild-mood/wild-mood.odtheme').readAsBytesSync());
    expect(parsed.refusals, isEmpty, reason: parsed.refusals.join('\n'));
    final pack = parsed.pack!;
    final pictures = await tester.runAsync(() async {
      const codec = EnginePictureCodec();
      return {
        for (final MapEntry(:key, :value) in pack.assets.entries)
          key: (await codec.recode(value.data, size: pictureRoom(pack, key).size, fit: pictureRoom(pack, key).fit))!.rgba,
      };
    });
    final checked = checkPackFully(pack, pictures: pictures!);
    expect(checked.refusals, isEmpty, reason: checked.refusals.join('\n'));
    expect(pack.version, 7);
    expect(pack.credits.license, 'GPL-3.0');
    // Every mark is drawn from shapes: no icon files, so nobody else to credit.
    expect(pack.credits.thirdParty, isEmpty);
    expect(pack.assets.keys, unorderedEquals(['foliage', 'foliageDay', 'ride', 'charge']));
    expect(pack.appearance, 'both');
    expect(pack.host.statusStrip, 'top');
    expect(pack.host.quickControls, 'topPull');
    expect(pack.host.nav, 'cluster');
    expect(pack.host.lockLayout, 'centre');
    expect(pack.charging, isNotNull);
  });
}
