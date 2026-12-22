import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/pack_registry.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/state/theme_migration.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

void main() {
  late Directory files;
  late PackStore store;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The check measures with the faces the scooter draws: the test font's
    // square glyphs put Cockpit's dial numerals under its keys.
    await loadDashFonts();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      PrefsKeys.ridersKnown: 'aaaaaaaa,bbbbbbbb',
      PrefsKeys.riderOwner: 'aaaaaaaa',
      PrefsKeys.riderLast: 'aaaaaaaa',
      'rider.aaaaaaaa.${PrefsKeys.themeChoice}': jsonEncode({
        'v': 1,
        'theme': 'apex',
        'palette': 'apex-light',
        'day': 'apex-light',
        'night': 'apex',
        'overrides': {
          'accents': {'SPORT': 0xFF123456},
        },
        'others': {
          'cockpit': {'v': 1, 'theme': 'cockpit', 'palette': 'cockpit-light'},
        },
      }),
      'rider.bbbbbbbb.${PrefsKeys.themeChoice}': jsonEncode({
        'v': 1,
        'theme': 'blades',
        'palette': 'blades-light',
        'day': 'blades-light',
        'night': 'blades',
        'overrides': {'accents': {}},
      }),
    });
    PrefsService.resetForTest();
    await PrefsService.init();
    PackRegistry.clear();
    files = Directory.systemTemp.createTempSync('theme-migration');
    store = PackStore(files);
  });

  tearDown(() {
    PackRegistry.clear();
    files.deleteSync(recursive: true);
  });

  test('offline migration restores active and remembered themes from every rider profile', () async {
    expect(PrefsService.riderNamespaces, {'aaaaaaaa', 'bbbbbbbb'});
    expect(ThemeMigration.savedThemeIds(), {'apex', 'cockpit', 'blades'});

    await ThemeMigration.atBoot(store: store);

    expect(store.index().map((p) => p.storedId).toSet(), {
      'apex',
      'cockpit',
      'blades',
    });
    expect(store.index().every((p) => p.gallery), isTrue);
    expect(
      PrefsService.getInt(PrefsKeys.themeMigration, 0),
      ThemeMigration.version,
    );

    PackRegistry.atBoot(store: store);
    expect(themeById('apex').palette('apex-light'), isNotNull);
    expect(themeById('cockpit').palette('cockpit-light'), isNotNull);
    expect(themeById('blades').palette('blades-light'), isNotNull);
    expect(
      jsonDecode(
        PrefsService.getStringForRider('aaaaaaaa', PrefsKeys.themeChoice, '{}'),
      )['overrides']['accents']['SPORT'],
      0xFF123456,
      reason:
          'migration leaves each profile’s saved palette and accents intact',
    );
  });

  test(
    'a pre-profile theme choice is migrated from pending rider settings',
    () async {
      SharedPreferences.setMockInitialValues({
        PrefsKeys.themeChoice: jsonEncode({
          'v': 1,
          'theme': 'apex',
          'palette': 'apex-light',
          'day': 'apex-light',
          'night': 'apex',
          'overrides': {'accents': {}},
        }),
      });
      PrefsService.resetForTest();
      await PrefsService.init();

      expect(PrefsService.riderNamespaces, {'pending'});
      expect(ThemeMigration.savedThemeIds(), {'apex'});

      await ThemeMigration.atBoot(store: store);

      expect(store.index().map((p) => p.storedId), ['apex']);
      PackRegistry.atBoot(store: store);
      expect(themeById('apex').id, 'apex');
    },
  );

  test(
    'a completed migration does not reinstall a theme the rider later removes',
    () async {
      await ThemeMigration.atBoot(store: store);
      store.remove('apex');

      await ThemeMigration.atBoot(store: store);

      expect(store.index().any((p) => p.storedId == 'apex'), isFalse);
    },
  );

  test(
    'gallery migration themes do not consume user-installed theme slots',
    () {
      for (var i = 0; i < 12; i++) {
        expect(
          store.write(
            'pack:local/test-$i',
            Uint8List.fromList([i]),
            const {},
            const {},
            name: 'Test',
            version: 1,
            origin: 'Yours',
            build: 1,
          ),
          isNull,
        );
      }

      expect(
        store.write(
          'apex',
          Uint8List.fromList([99]),
          const {},
          const {},
          name: 'Apex',
          version: 1,
          origin: 'Gallery',
          build: 1,
          gallery: true,
        ),
        isNull,
      );
    },
  );
}
