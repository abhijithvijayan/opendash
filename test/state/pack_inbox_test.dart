import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/state/catalog_state.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/picture_codec.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/state/gallery_state.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/rider_state.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

/// Every picture as a flat colour, the PNG a few marked bytes.
class FakeCodec extends PictureCodec {
  const FakeCodec(this.rgb);
  final List<int> rgb;
  @override
  Future<CodedPicture?> recode(
    Uint8List bytes, {
    Size size = const Size(1280, 768),
    String fit = 'cover',
    Size limit = const Size(1280, 768),
  }) async {
    if (bytes.isEmpty || bytes.first == 0) return null;
    return CodedPicture(
      PackPicture(
        16,
        10,
        Uint8List.fromList([
          for (var i = 0; i < 160; i++) ...[...rgb, 255],
        ]),
      ),
      Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, ...rgb]),
    );
  }
}

class _Held extends RidingLockout {
  @override
  bool build() => false;
  void hold(bool on) => state = on;
}

final _png = base64.encode([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1]);
final _unreadablePng = base64.encode([0]);

Uint8List packBytes({
  int version = 1,
  String dash = 'classic',
  bool picture = true,
  bool unreadablePicture = false,
}) {
  final j = jsonDecode(
    File('test/theme_pack/fixtures/minimal.odtheme').readAsStringSync(),
  ) as Map<String, dynamic>;
  j['version'] = version;
  if (picture) {
    j['assets'] = {
      'sky': {
        'type': 'image/png',
        'data': unreadablePicture ? _unreadablePng : _png,
      },
    };
    j['background'] = {'image': 'sky'};
  }
  if (dash != 'classic') {
    j['dash'] = jsonDecode(
      File('test/theme_pack/fixtures/full.odtheme').readAsStringSync(),
    )['dash'];
  }
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

void main() {
  late Directory inbox, files;
  late ProviderContainer c;

  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    PackRegistry.clear();
    inbox = Directory.systemTemp.createTempSync('inbox');
    files = Directory.systemTemp.createTempSync('files');
  });
  tearDown(() {
    c.dispose();
    inbox.deleteSync(recursive: true);
    files.deleteSync(recursive: true);
  });

  ProviderContainer boot({
    List<int> rgb = const [8, 10, 14],
    List<CatalogWithdrawnPack>? withdrawn,
  }) {
    c = ProviderContainer(
      overrides: [
        packInboxDirProvider.overrideWithValue(inbox),
        packStoreProvider.overrideWithValue(PackStore(files)),
        pictureCodecProvider.overrideWithValue(FakeCodec(rgb)),
        ridingLockoutProvider.overrideWith(_Held.new),
        if (withdrawn != null)
          catalogWithdrawnPacksProvider.overrideWithValue(withdrawn),
      ],
    );
    c.read(vehicleProvider.notifier).setLocked(false);
    return c;
  }

  String send(
    Uint8List bytes, {
    bool tryIt = true,
    String space = 'local',
    String? request,
  }) {
    final sha = sha256Hex(bytes);
    Directory('${inbox.path}/theme-packs').createSync(recursive: true);
    File('${inbox.path}/theme-packs/$sha.odtheme').writeAsBytesSync(bytes);
    File('${inbox.path}/theme-pack-pending.json').writeAsStringSync(
      jsonEncode({
        'v': 1,
        'packs': [
          {'sha256': sha, 'space': space, 'sourceName': 'My phone'},
        ],
        'try': tryIt ? sha : null,
        'request': ?request,
      }),
    );
    return sha;
  }

  void sendPicture(
    String theme,
    Uint8List bytes, {
    String part = 'dash',
    double extra = 0,
    String side = 'dark',
    String? request,
  }) {
    final sha = sha256Hex(bytes);
    Directory('${inbox.path}/own-picture').createSync(recursive: true);
    File('${inbox.path}/own-picture/$sha.img').writeAsBytesSync(bytes);
    File('${inbox.path}/own-picture-pending.json').writeAsStringSync(
      jsonEncode({
        'v': 1,
        'theme': theme,
        part: sha,
        'extra': extra,
        'side': side,
        'request': ?request,
      }),
    );
  }

  Map<String, dynamic> receipt() => jsonDecode(
    File('${inbox.path}/theme-handoff-result.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  bool inboxEmpty() =>
      inbox.listSync(recursive: true).whereType<File>().isEmpty;

  test('a good picture pack is installed, listed and tried', () async {
    boot();
    send(packBytes());
    await c.read(packInboxProvider.notifier).look();
    expect(themeById('pack:local/dusk').name, 'Dusk');
    expect(PackStore(files).index().single.origin, 'Yours');
    expect(c.read(themeTrialProvider)?.to, 'pack:local/dusk');
    expect(inboxEmpty(), isTrue);
  });

  // The owner's log, 2026-12-22: Horizons sat on Checking with nothing to
  // say where the time went.
  test('an install is timed once, step by step, and counts its pictures as it goes', () async {
    AnalyticsLogger.instance.resetForTest();
    boot();
    send(packBytes());
    await c.read(packInboxProvider.notifier).look();
    final timing = AnalyticsLogger.instance.recent('theme', 'install_timing').single['data']! as Map;
    expect(timing['id'], isNotNull);
    expect(timing['pictures'], 1);
    for (final k in ['hashMs', 'parseMs', 'recodeMs', 'recodeMaxMs', 'judgeMs', 'writeMs', 'loadMs']) {
      expect(timing[k], isA<int>(), reason: k);
    }

    final counted = <(int, int)>[];
    final got = await c.read(packInboxProvider.notifier).installBytes(
      packBytes(version: 2),
      space: 'local',
      sourceName: 'My phone',
      onPicture: (done, of) => counted.add((done, of)),
    );
    expect(got, isNotNull);
    expect(counted, [(0, 1), (1, 1)]);
  });

  test(
    'a companion pack send receives a correlated acceptance and trial receipt',
    () async {
      boot();
      final request = 'a' * 32;
      final sha = send(packBytes(), request: request);
      await c.read(packInboxProvider.notifier).look();
      expect(receipt(), {
        'v': 1,
        'request': request,
        'kind': 'packs',
        'items': [
          {'sha256': sha, 'accepted': true, 'state': 'installed'},
        ],
        'trial': 'started',
      });
    },
  );

  test('a companion pack send receives the scooter refusal reason for an unreadable image', () async {
    boot();
    final request = 'b' * 32;
    send(packBytes(unreadablePicture: true), request: request);
    await c.read(packInboxProvider.notifier).look();
    final result = receipt();
    expect(result['request'], request);
    expect(result['kind'], 'packs');
    expect((result['items'] as List).single['accepted'], isFalse);
    expect((result['items'] as List).single['reason'], isNotEmpty);
    expect(result['trial'], 'not_started');
  });

  test('a pack the catalogue withdrew is not installed again', () async {
    boot(withdrawn: [const CatalogWithdrawnPack.pack('local', 'dusk')]);
    send(packBytes());
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index(), isEmpty);
    expect(inboxEmpty(), isTrue);
  });

  test(
    'a file whose bytes are not what the pending list says is refused',
    () async {
      boot();
      final sha = send(packBytes());
      File('${inbox.path}/theme-packs/$sha.odtheme')
          .writeAsBytesSync(packBytes(version: 2));
      await c.read(packInboxProvider.notifier).look();
      expect(PackStore(files).index(), isEmpty);
      expect(inboxEmpty(), isTrue);
    },
  );

  Uint8List fullBytes() =>
      File('test/theme_pack/fixtures/full.odtheme').readAsBytesSync();

  test('a layout pack is checked, installed, drawn from its own elements and tried', () async {
    boot();
    send(fullBytes());
    await c.read(packInboxProvider.notifier).look();
    final t = themeById('pack:local/dusk-full');
    expect(t, isA<PackTheme>());
    expect((t as PackTheme).layout, isNotNull);
    expect(t.pictures.keys, ['badge']);
    expect(c.read(themeTrialProvider)?.to, 'pack:local/dusk-full');
    expect(inboxEmpty(), isTrue);
  });

  test('a pack on another pack\'s layout waits for a newer OpenDash', () async {
    boot();
    final j = jsonDecode(utf8.decode(packBytes())) as Map<String, dynamic>;
    j['dash'] = {'base': 'someone-else'};
    send(Uint8List.fromList(utf8.encode(jsonEncode(j))));
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index(), isEmpty);
    expect(inboxEmpty(), isTrue);
  });

  test('a rider\'s own picture under a layout pack is checked against its elements', () async {
    boot();
    send(fullBytes(), tryIt: false);
    await c.read(packInboxProvider.notifier).look();
    sendPicture(
      'pack:local/dusk-full',
      Uint8List.fromList([1, 2, 3]),
      extra: 0.1,
    );
    await c.read(packInboxProvider.notifier).look();
    final dash = ThemeChoice.groundsFor('pack:local/dusk-full')['dash'] as Map;
    final scrims = (dash['scrims'] as Map).cast<String, num>();
    expect(scrims.keys, contains(contains('readout hero.text')));
    expect(scrims.values.every((s) => s >= 0.1), isTrue);
    final ids = {
      for (final r in themeById('pack:local/dusk-full').protectedRegions) r.id,
    };
    expect(
      ids.containsAll(scrims.keys),
      isTrue,
      reason: 'each scrim lands on an element',
    );
  });

  test('an unreadable picture under a layout pack is refused', () async {
    boot();
    send(fullBytes(), tryIt: false);
    await c.read(packInboxProvider.notifier).look();
    expect(themeById('pack:local/dusk-full'), isA<PackTheme>());
    c.dispose();
    boot();
    sendPicture('pack:local/dusk-full', Uint8List.fromList([0]));
    await c.read(packInboxProvider.notifier).look();
    expect(ThemeChoice.groundsFor('pack:local/dusk-full')['dash'], isNull);
  });

  test('an unreadable picture is refused, nothing kept', () async {
    boot();
    send(packBytes(unreadablePicture: true));
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index(), isEmpty);
    expect(themeById('pack:local/dusk').id, 'classic');
  });

  test('a pack that needs a newer OpenDash is refused', () async {
    boot();
    BuildInfo.number = 100;
    addTearDown(() => BuildInfo.number = null);
    final j = jsonDecode(utf8.decode(packBytes())) as Map<String, dynamic>;
    j['minOpenDash'] = 101;
    send(Uint8List.fromList(utf8.encode(jsonEncode(j))));
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index(), isEmpty);
    j['minOpenDash'] = 100;
    send(Uint8List.fromList(utf8.encode(jsonEncode(j))));
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index(), hasLength(1));
  });

  test('the same version again is refused', () async {
    boot();
    send(packBytes(), tryIt: false);
    await c.read(packInboxProvider.notifier).look();
    send(packBytes(), tryIt: false);
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index().single.version, 1);
    expect(PackStore(files).staged(), isNull);
  });

  group('a newer version of an installed pack', () {
    const id = 'pack:local/dusk';
    Future<void> installed() async {
      boot();
      send(packBytes(), tryIt: false);
      await c.read(packInboxProvider.notifier).look();
    }

    test(
      'is never put in its place: it is tried beside it, whoever keeps it',
      () async {
        await installed();
        expect(
          c.read(storedThemeIdProvider),
          'classic',
          reason: 'not this rider\'s theme',
        );
        send(packBytes(version: 2), tryIt: false);
        await c.read(packInboxProvider.notifier).look();
        final store = PackStore(files);
        expect(
          store.index().single.version,
          1,
          reason: 'nothing replaced before Keep',
        );
        expect(
          store.read(store.index().single),
          isNotNull,
          reason: 'the version in use is whole',
        );
        expect(store.staged()?.version, 2);
        expect(c.read(themeTrialProvider)?.to, PackRegistry.nextId(id));
      },
    );

    test('Keep takes the new one; Go back leaves the old', () async {
      await installed();
      send(packBytes(version: 2), tryIt: false);
      await c.read(packInboxProvider.notifier).look();
      c.read(themeTrialProvider.notifier).revert('go_back');
      expect(PackStore(files).index().single.version, 1);
      expect(PackStore(files).staged(), isNull);

      send(packBytes(version: 2), tryIt: false);
      await c.read(packInboxProvider.notifier).look();
      c.read(themeTrialProvider.notifier).keep();
      expect(PackStore(files).index().single.version, 2);
      expect(c.read(storedThemeIdProvider), id);
    });

    test('that cannot be tried now is dropped, never kept unseen', () async {
      await installed();
      c.read(vehicleProvider.notifier).setSpeed(20);
      send(packBytes(version: 2), tryIt: false);
      await c.read(packInboxProvider.notifier).look();
      expect(c.read(themeTrialProvider), isNull);
      expect(PackStore(files).index().single.version, 1);
      expect(PackStore(files).staged(), isNull);
    });

    test('one set aside is in nobody\'s use: the same version takes its place at once', () async {
      await installed();
      PackStore(files).setAside(id, true);
      PackRegistry.drop(id);
      send(packBytes(), tryIt: false);
      await c.read(packInboxProvider.notifier).look();
      final p = PackStore(files).index().single;
      expect((p.version, p.setAside), (1, false));
      expect(PackStore(files).staged(), isNull);
      expect(themeById(id).id, id);
    });
  });

  group('a rider\'s own picture', () {
    const id = 'pack:local/dusk-full';
    Future<Map> placed() async {
      boot();
      send(fullBytes(), tryIt: false);
      await c.read(packInboxProvider.notifier).look();
      sendPicture(id, Uint8List.fromList([1, 2, 3]));
      await c.read(packInboxProvider.notifier).look();
      return ThemeChoice.groundsFor(id)['dash'] as Map;
    }

    test('is kept with the hash of the file OpenDash wrote', () async {
      final own = await placed();
      expect(
        own['sha'],
        sha256Hex(File(own['file'] as String).readAsBytesSync()),
      );
    });

    test('goes with its pack when the pack is removed', () async {
      final own = await placed();
      final file = File(own['file'] as String);
      expect(file.existsSync(), isTrue);
      c.read(packInboxProvider.notifier).remove(id);
      expect(file.existsSync(), isFalse);
      expect(ThemeChoice.groundsFor(id)['dash'], isNull);
    });

    test(
      'put in its place by another hand, it is taken off at the recheck',
      () async {
        final own = await placed();
        File(own['file'] as String)
            .writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 9, 9, 9]);
        await c.read(packInboxProvider.notifier).recheck();
        expect(ThemeChoice.groundsFor(id)['dash'], isNull);
      },
    );

    test(
      'is held to its hash again when the rider it belongs to comes back',
      () async {
        final own = await placed();
        File(own['file'] as String)
            .writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 9, 9, 9]);
        c.read(riderEpochProvider.notifier).bump();
        for (
          var i = 0;
          i < 100 && ThemeChoice.groundsFor(id)['dash'] != null;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(ThemeChoice.groundsFor(id)['dash'], isNull);
      },
    );

    test('untouched, it stays through a recheck on the same build', () async {
      final own = await placed();
      await c.read(packInboxProvider.notifier).recheck();
      expect((ThemeChoice.groundsFor(id)['dash'] as Map)['file'], own['file']);
    });

    test('judged on another build, or under a pack that has changed since, has its scrims found again', () async {
      final own = await placed();
      ThemeChoice.setGroundsFor(id, {
        'dash': {...own, 'scrims': const <String, double>{}, 'build': -1},
      });
      await c.read(packInboxProvider.notifier).recheck();
      final now = ThemeChoice.groundsFor(id)['dash'] as Map;
      expect(now['scrims'], own['scrims']);
      expect(now['build'], own['build']);
    });
  });

  test(
    'a pack\'s id from a publisher or the rider is only "pack" in the log',
    () {
      expect(logThemeId('pack:local/dusk'), 'pack');
      expect(logThemeId('pack:0123456789abcdef/dusk'), 'pack');
      expect(logThemeId('pack:local/dusk@next'), 'pack');
      expect(logThemeId('apex'), 'apex');
      expect(
        logThemeId('pack:$galleryPackSpace/dusk'),
        'pack:$galleryPackSpace/dusk',
      );
    },
  );

  test('held while riding, installed at the stop', () async {
    boot();
    (c.read(ridingLockoutProvider.notifier) as _Held).hold(true);
    send(packBytes(), tryIt: false);
    await c.read(packInboxProvider.notifier).look();
    expect(PackStore(files).index(), isEmpty);
    (c.read(ridingLockoutProvider.notifier) as _Held).hold(false);
    await pumpEventQueue();
    await c.read(packInboxProvider.notifier).settled;
    expect(PackStore(files).index(), hasLength(1));
  });

  test(
    'a rider\'s own picture under Classic is checked, stored and set',
    () async {
      boot();
      sendPicture('classic', Uint8List.fromList([1, 2, 3]), extra: 0.1);
      await c.read(packInboxProvider.notifier).look();
      final dash = ThemeChoice.groundsFor('classic')['dash'] as Map;
      expect(File(dash['file'] as String).existsSync(), isTrue);
      expect(
        (dash['scrims'] as Map).values.every((s) => (s as num) >= 0.1),
        isTrue,
      );
      expect(inboxEmpty(), isTrue);
    },
  );

  test('a companion picture send receives the scooter refusal for an unreadable image', () async {
    boot();
    final request = 'c' * 32;
    sendPicture(
      'classic',
      Uint8List.fromList([0]),
      side: 'both',
      request: request,
    );
    await c.read(packInboxProvider.notifier).look();
    final result = receipt();
    expect(result['request'], request);
    expect(result['kind'], 'picture');
    final item = (result['items'] as List).single;
    expect(item['part'], 'dash');
    expect(item['accepted'], isFalse);
    expect(item['reason'], isNotEmpty);
  });

  test('a dark picture is refused for both palettes when translucent glass cannot keep day text readable', () async {
    boot();
    sendPicture(
      'classic',
      Uint8List.fromList([1, 2, 3]),
      side: 'both',
      request: 'd' * 32,
    );
    await c.read(packInboxProvider.notifier).look();
    expect(ThemeChoice.groundsFor('classic')['dash'], isNull);
    final item = (receipt()['items'] as List).single as Map;
    expect(item['part'], 'dash');
    expect(item['accepted'], isFalse);
    expect(item['reason'], isNotEmpty);
    expect(
      File('${inbox.path}/own-picture-pending.json').existsSync(),
      isFalse,
    );
  });

  test('an own picture for the lock is measured against the lock', () async {
    boot();
    sendPicture('classic', Uint8List.fromList([1, 2, 3]), part: 'lock');
    await c.read(packInboxProvider.notifier).look();
    final lock = ThemeChoice.groundsFor('classic')['lock'] as Map;
    expect(
      (lock['scrims'] as Map).keys,
      containsAll(['keypad-0-0', 'emergency']),
    );
  });

  test('a theme that takes no picture refuses one', () async {
    boot();
    sendPicture('cockpit', Uint8List.fromList([1, 2, 3]));
    await c.read(packInboxProvider.notifier).look();
    expect(ThemeChoice.groundsFor('cockpit'), isEmpty);
    expect(inboxEmpty(), isTrue);
  });

  group('the pending files, read as anything', () {
    test('packs', () {
      expect(
        readPackPending(
          '{"v":1,"packs":[{"sha256":"${'a' * 64}","space":"local","sourceName":"x"}],"try":null}',
        ),
        isNotNull,
      );
      expect(
        readPackPending(
          '{"v":1,"packs":[{"sha256":"../x","space":"local","sourceName":"x"}]}',
        ),
        isNull,
      );
      expect(
        readPackPending(
          '{"v":1,"packs":[{"sha256":"${'a' * 64}","space":"Evil","sourceName":"x"}]}',
        ),
        isNull,
      );
      expect(readPackPending('{"v":2,"packs":[]}'), isNull);
    });
    test('pictures', () {
      expect(
        readOwnPicturePending(
          '{"v":1,"theme":"classic","dash":"${'b' * 64}","extra":0.2}',
        ),
        isNotNull,
      );
      expect(
        readOwnPicturePending(
          '{"v":1,"theme":"classic","dash":"${'b' * 64}","extra":0.9}',
        ),
        isNull,
      );
      expect(readOwnPicturePending('{"v":1,"theme":"classic"}'), isNull);
    });
  });

  // The owner, 2026-12-21: the scooter was locked on its charger, the
  // phone asked twice and gave up; the answer came at the unlock.
  test('a rating pairing from the phone is answered while locked, where a theme still waits; never on the move', () async {
    boot();
    File pair() => File('${inbox.path}/theme-rating-pair-pending.json');
    File answer() => File('${inbox.path}/theme-rating-pair-result.json');
    void ask() => pair().writeAsStringSync(jsonEncode({'v': 2, 'request': '1' * 32, 'voter': 'c' * 64}));
    c.read(vehicleProvider.notifier).setLocked(true);
    final packs = File('${inbox.path}/theme-pack-pending.json')..writeAsStringSync('{}');
    ask();
    await c.read(packInboxProvider.notifier).look();
    expect(pair().existsSync(), isFalse);
    expect(jsonDecode(answer().readAsStringSync()), containsPair('paired', true));
    expect(packs.existsSync(), isTrue);
    packs.deleteSync();
    answer().deleteSync();
    (c.read(ridingLockoutProvider.notifier) as _Held).hold(true);
    ask();
    await c.read(packInboxProvider.notifier).look();
    expect(pair().existsSync(), isTrue);
    expect(answer().existsSync(), isFalse);
  });
}
