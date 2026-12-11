import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/picture_check.dart';
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';
import 'fixture_packs.dart';

/// What OpenDash makes of each picture of [pack] at install.
Future<Map<String, PackPicture>> decoded(Pack pack) async {
  const codec = EnginePictureCodec();
  return {
    for (final MapEntry(:key, :value) in pack.assets.entries)
      key: (await codec.recode(value.data, size: pictureRoom(pack, key).size, fit: pictureRoom(pack, key).fit))!.rgba,
  };
}

Future<Uint8List> _picture(Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 50, 30), Paint()..color = c);
  final img = await rec.endRecording().toImage(50, 30);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

List<PackElement> _all(List<PackElement> l) => [
      for (final e in l) ...[
        e,
        if (e is PackControl) ..._all(e.inner.toList()),
        if (e is PackPages) for (final p in e.pages) ..._all(p),
      ],
    ];

void main() {
  setUpAll(loadDashFonts);
  final pack = fixturePack('cases.odtheme');
  final dash = _all((pack.dash as PackElements).elements);

  test('the reference pack says every case PR #12 showed', () {
    expect(dash.whereType<PackGauge>().where((g) => g.kind == 'arc').map((g) => g.bind), ['hero.dial', 'power.fraction']);
    expect(pack.backgrounds, hasLength(4));
    expect(pack.backgrounds.where((b) => b.dark is PackImage || b.light is PackImage), isNotEmpty);
    expect(pack.ownPicture, isTrue);
    expect(pack.lock!.background!.dark, isA<PackImage>());
    final badge = dash.whereType<PackControl>().singleWhere((c) => c.name == 'modeBadge');
    expect(badge.child.whereType<PackReadout>().single.bind, 'mode.label');
    expect(dash.whereType<PackImageElement>(), isNotEmpty);
    expect(dash.whereType<PackShape>().where((s) => s.shape == 'poly'), isNotEmpty);
    expect(dash.whereType<PackGauge>().map((g) => g.kind).toSet(), {'arc', 'bar', 'segments'});
  });

  testWidgets('it passes the check with its pictures as OpenDash makes them', (tester) async {
    await tester.runAsync(() async {
      final r = checkPackFully(pack, pictures: await decoded(pack));
      expect(r.refusals, isEmpty);
    });
  });

  testWidgets('it installs from the companion, and takes the rider\'s own picture for the dash and the lock', (tester) async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    PackRegistry.clear();
    final inbox = Directory.systemTemp.createTempSync('inbox'), files = Directory.systemTemp.createTempSync('files');
    addTearDown(() {
      inbox.deleteSync(recursive: true);
      files.deleteSync(recursive: true);
    });
    final c = ProviderContainer(overrides: [
      packInboxDirProvider.overrideWithValue(inbox),
      packStoreProvider.overrideWithValue(PackStore(files)),
    ]);
    addTearDown(c.dispose);
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.runAsync(() async {
      final bytes = File('test/theme_pack/fixtures/cases.odtheme').readAsBytesSync();
      final sha = sha256Hex(bytes);
      Directory('${inbox.path}/theme-packs').createSync(recursive: true);
      File('${inbox.path}/theme-packs/$sha.odtheme').writeAsBytesSync(bytes);
      File('${inbox.path}/theme-pack-pending.json')
          .writeAsStringSync('{"v":1,"packs":[{"sha256":"$sha","space":"local","sourceName":"Mine"}],"try":null}');
      await c.read(packInboxProvider.notifier).look();
      const id = 'pack:local/reference-cases';
      expect(themeById(id), isA<PackTheme>());

      final dash = await _picture(const Color(0xFF101418)), lock = await _picture(const Color(0xFF181410));
      Directory('${inbox.path}/own-picture').createSync(recursive: true);
      File('${inbox.path}/own-picture/${sha256Hex(dash)}.img').writeAsBytesSync(dash);
      File('${inbox.path}/own-picture/${sha256Hex(lock)}.img').writeAsBytesSync(lock);
      File('${inbox.path}/own-picture-pending.json').writeAsStringSync(
          '{"v":1,"theme":"$id","dash":"${sha256Hex(dash)}","lock":"${sha256Hex(lock)}","extra":0,"side":"dark"}');
      await c.read(packInboxProvider.notifier).look();
      final grounds = ThemeChoice.groundsFor(id);
      expect(grounds['dash'], isA<Map>());
      expect(grounds['lock'], isA<Map>());
    });
  });
}
