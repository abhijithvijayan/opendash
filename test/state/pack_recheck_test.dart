import 'package:opendash/themes/engine/theme_api.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_states.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

/// Reads the colour back out of the PNG it was "encoded" into.
class _StoredCodec extends PictureCodec {
  const _StoredCodec();
  @override
  Future<CodedPicture?> recode(Uint8List bytes, {Size size = const Size(1280, 768), String fit = 'cover', Size limit = const Size(1280, 768)}) async {
    final rgb = bytes.length >= 7 ? bytes.sublist(4, 7) : const [8, 10, 14];
    return CodedPicture(PackPicture(16, 10, Uint8List.fromList([for (var i = 0; i < 160; i++) ...[...rgb, 255]])), bytes);
  }
}

class _Riding extends RidingLockout {
  @override
  bool build() => true;
}

final _png = base64.encode([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1]);

Uint8List packBytes() {
  final j = jsonDecode(File('test/theme_pack/fixtures/minimal.odtheme').readAsStringSync()) as Map<String, dynamic>;
  j['assets'] = {'sky': {'type': 'image/png', 'data': _png}};
  j['background'] = {'image': 'sky'};
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

void main() {
  late Directory files;
  late ProviderContainer c;
  const id = 'pack:local/dusk';

  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('recheck');
    BuildInfo.number = 2;
  });
  tearDown(() {
    c.dispose();
    PackRegistry.clear();
    BuildInfo.number = null;
    files.deleteSync(recursive: true);
  });

  ProviderContainer boot(List<int> storedRgb, {List<CatalogWithdrawnPack>? withdrawn, bool riding = false}) {
    final store = PackStore(files);
    store.write(id, packBytes(), {'sky': Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, ...storedRgb])}, const {},
        name: 'Dusk', version: 1, origin: 'Yours', build: 1);
    PackRegistry.atBoot(store: store);
    ThemeChoice.load().switchTo(id).save();
    c = ProviderContainer(overrides: [
      packStoreProvider.overrideWithValue(store),
      pictureCodecProvider.overrideWithValue(const _StoredCodec()),
      if (withdrawn != null) catalogWithdrawnPacksProvider.overrideWithValue(withdrawn),
      if (riding) ridingLockoutProvider.overrideWith(_Riding.new),
    ]);
    c.read(vehicleProvider.notifier).setLocked(false);
    return c;
  }

  test('a pack that still passes is marked as checked on this build', () async {
    boot(const [8, 10, 14]);
    await c.read(packInboxProvider.notifier).recheck();
    expect(PackStore(files).index().single.checkedBuild, 2);
    expect(themeById(id).id, id);
  });

  test('a pack with a changed picture is set aside: Classic, and the rider told once', () async {
    boot(const [8, 10, 14]);
    final store = PackStore(files);
    File('${store.folderOf(store.index().single).path}/sky.png').writeAsBytesSync([0]);
    expect(c.read(storedThemeIdProvider), id);
    await c.read(packInboxProvider.notifier).recheck();
    await pumpEventQueue();
    expect(store.index().single.setAside, isTrue);
    expect(themeById(id).id, 'classic');
    expect(c.read(storedThemeIdProvider), 'classic');
    expect(c.read(themeWithdrawalProvider)?.name, 'Dusk');
  });

  test('set aside, then passing on a later build: back, and its waiting dialog goes with nothing to tell', () async {
    boot(const [8, 10, 14]);
    // Watched, as the dash's prompt turn watches it.
    c.listen(themeWithdrawalProvider, (_, _) {});
    final store = PackStore(files);
    final sky = File('${store.folderOf(store.index().single).path}/sky.png');
    final bytes = sky.readAsBytesSync();
    sky.writeAsBytesSync([0]);
    await c.read(packInboxProvider.notifier).recheck();
    await pumpEventQueue();
    expect(c.read(themeWithdrawalProvider)?.name, 'Dusk');

    sky.writeAsBytesSync(bytes);
    BuildInfo.number = 3;
    await c.read(packInboxProvider.notifier).recheck();
    await pumpEventQueue();
    expect(store.index().single.setAside, isFalse);
    expect(c.read(themeWithdrawalProvider), isNull);
    expect(PrefsService.getString(PrefsKeys.themeWithdrawnPending, ''), '');
  });

  test('the scrims this build finds are the ones kept, and they still verify', () async {
    boot(const [8, 10, 14]);
    final store = PackStore(files);
    expect(store.read(store.index().single)!.scrims, isEmpty);
    await c.read(packInboxProvider.notifier).recheck();
    final e = store.index().single;
    expect(store.read(e)!.scrims, isNotEmpty);
    expect((themeById(id).background(themeById(id).defaultNight.palette) as ImageBackground).scrims, isNotNull);
  });

  test('a picture changed on the scooter, at the same size, is caught once the dash is up', () async {
    BuildInfo.number = 1;
    boot(const [8, 10, 14]);
    final store = PackStore(files);
    File('${store.folderOf(store.index().single).path}/sky.png').writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 255, 255, 255]);
    PackRegistry.atBoot(store: store);
    expect(themeById(id).id, id, reason: 'a start goes by size alone');
    await c.read(packInboxProvider.notifier).recheck();
    await pumpEventQueue();
    expect(store.index().single.setAside, isTrue);
    expect(themeById(id).id, 'classic');
  });

  test('one an earlier build set aside gets another go, and comes back when this build passes it', () async {
    boot(const [8, 10, 14]);
    final store = PackStore(files);
    store.setAside(id, true);
    PackRegistry.drop(id);
    await c.read(packInboxProvider.notifier).recheck();
    expect(store.index().single.setAside, isFalse);
    expect(store.index().single.checkedBuild, 2);
    expect(themeById(id).id, id);
  });

  test('one set aside that still fails stays aside, and is not judged again on this build', () async {
    boot(const [8, 10, 14]);
    final store = PackStore(files);
    File('${store.folderOf(store.index().single).path}/sky.png').writeAsBytesSync([0]);
    store.setAside(id, true);
    PackRegistry.drop(id);
    await c.read(packInboxProvider.notifier).recheck();
    expect(store.index().single.setAside, isTrue);
    expect(store.index().single.checkedBuild, 2);
  });

  test('on the move nothing is set aside: it waits for the stop', () async {
    boot(const [255, 255, 255], riding: true);
    await c.read(packInboxProvider.notifier).recheck();
    expect(PackStore(files).index().single.setAside, isFalse);
    expect(c.read(storedThemeIdProvider), id);
  });

  test('nothing is checked again on the build it was checked on', () async {
    BuildInfo.number = 1;
    boot(const [255, 255, 255]);
    await c.read(packInboxProvider.notifier).recheck();
    expect(PackStore(files).index().single.setAside, isFalse);
  });

  group('a pack the catalogue withdraws', () {
    test('by its file: set aside at a stop, Classic, the rider told once with the catalogue\'s words', () async {
      boot(const [8, 10, 14], withdrawn: [CatalogWithdrawnPack.file(sha256Hex(packBytes()), message: 'Unreadable at night')]);
      c.read(themeWithdrawalProvider);
      await pumpEventQueue();
      expect(PackStore(files).index().single.setAside, isTrue);
      expect(themeById(id).id, 'classic');
      expect(c.read(storedThemeIdProvider), 'classic');
      expect(c.read(themeWithdrawalProvider)?.message, 'Unreadable at night');
    });

    test('by its publisher\'s space and id, up to a version', () async {
      boot(const [8, 10, 14], withdrawn: [const CatalogWithdrawnPack.pack('local', 'dusk', maxVersion: 1)]);
      c.read(themeWithdrawalProvider);
      await pumpEventQueue();
      expect(PackStore(files).index().single.setAside, isTrue);
    });

    test('not a later version, not another publisher\'s pack of that id', () async {
      boot(const [8, 10, 14], withdrawn: [
        const CatalogWithdrawnPack.pack('local', 'dusk', maxVersion: 0),
        const CatalogWithdrawnPack.pack('0123456789abcdef', 'dusk'),
      ]);
      c.read(themeWithdrawalProvider);
      await pumpEventQueue();
      expect(PackStore(files).index().single.setAside, isFalse);
      expect(c.read(storedThemeIdProvider), id);
    });

    test('never on the move', () async {
      boot(const [8, 10, 14], withdrawn: [const CatalogWithdrawnPack.pack('local', 'dusk')], riding: true);
      c.read(themeWithdrawalProvider);
      await pumpEventQueue();
      expect(PackStore(files).index().single.setAside, isFalse);
      expect(c.read(storedThemeIdProvider), id);
    });

    test('at boot, before anything reads the theme, from the catalogue the boot path trusts', () async {
      final store = PackStore(files);
      store.write(id, packBytes(), {'sky': Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 8, 10, 14])}, const {},
          name: 'Dusk', version: 1, origin: 'Yours', build: 1);
      PackRegistry.atBoot(store: store);
      ThemeChoice.load().switchTo(id).save();
      final catalog = jsonEncode({
        'schema': 1,
        'issued': 1,
        'apps': [],
        'withdrawnPacks': [
          {'space': 'local', 'id': 'dusk', 'message': 'Taken off'},
        ],
      });
      ThemeWithdrawal.atBoot(bundledJson: catalog, store: store);
      expect(store.index().single.setAside, isTrue);
      expect(themeById(id).id, 'classic');
      expect(ThemeChoice.load().theme, 'classic');
      c = ProviderContainer();
    });
  });
}
