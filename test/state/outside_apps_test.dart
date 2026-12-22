import 'dart:io';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/remove_apps.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/shortcut_key.dart';
import 'package:opendash/state/toast_state.dart';

const modKey = 'abababababababababababababababababababababababababababababababab';

final flagged = <Map<String, Object?>>[
  {
    'id': 's1mods',
    'name': 'S1 Mods',
    'reason': 'Switches the scooter to service mode.',
    'signers': [modKey],
    'packagePrefixes': ['com.mod.'],
  },
];

/// The frozen catalogue with [flagged] in it, and one outside entry.
String bundledWithFlagged() {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  return jsonEncode({...doc, 'flagged': flagged});
}

const home = InstalledApp(package: 'com.mod.hmi', label: 'S1 HMI', signers: [modKey]);
const renamed = InstalledApp(package: 'org.renamed.player', label: 'Player', signers: [modKey]);
const notes = InstalledApp(package: 'org.notes', label: 'notes');
const clock = InstalledApp(package: 'com.android.deskclock', label: 'Clock', system: true);
const stock = InstalledApp(package: 'com.olaelectric.hmiclient', label: 'HMI');

void main() {
  group('sortOutside', () {
    final maps = appCatalog.firstWhere((a) => a.id == 'maps');
    const ownMaps = CatalogApp(
      id: 'own-maps',
      name: 'Maps',
      package: 'org.example.maps',
      description: 'd',
      releaseUrl: '',
      license: '',
      signer: 'cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd',
      usableWhileRiding: true,
    );
    final catalog = [...appCatalog, ownMaps];

    test('warns by key or by name, whatever else is true of the app', () {
      final sorted = sortOutside(
        [home, renamed, const InstalledApp(package: 'com.mod.x', label: 'X', system: true)],
        catalog: catalog,
        flagged: flagged,
      );
      expect(sorted.warned.map((w) => w.app.package), ['org.renamed.player', 'com.mod.hmi', 'com.mod.x']);
      expect(sorted.warned.first.id, 's1mods');
      expect(sorted.warned.first.reason, flagged.first['reason']);
      expect(sorted.other, isEmpty);
    });

    test('leaves out the system, the stock software and the catalogue\'s own apps', () {
      final sorted = sortOutside(
        [notes, clock, stock, InstalledApp(package: maps.package, label: 'Maps')],
        catalog: catalog,
        flagged: flagged,
      );
      expect(sorted.warned, isEmpty);
      expect(sorted.other.map((a) => a.package), ['org.notes']);
    });

    test('an outside entry is the catalogue\'s only when its developer signed it', () {
      final signed = InstalledApp(package: ownMaps.package, label: 'Maps', signers: [ownMaps.signer]);
      final other = InstalledApp(package: ownMaps.package, label: 'Maps', signers: ['ef' * 32]);
      expect(sortOutside([signed], catalog: catalog, flagged: flagged).other, isEmpty);
      expect(sortOutside([other], catalog: catalog, flagged: flagged).other.single.package, ownMaps.package);
    });

    test('in name order', () {
      final sorted = sortOutside(
        [const InstalledApp(package: 'b', label: 'beta'), const InstalledApp(package: 'a', label: 'Alpha')],
        catalog: catalog,
        flagged: flagged,
      );
      expect(sorted.other.map((a) => a.label), ['Alpha', 'beta']);
    });

    // Retired 2026-12-15: OpenDash keeps firmware updates off by itself.
    test('OTA Shield is asked to be removed, with its reason, as one tile', () {
      final doc = parseCatalog(File('catalog/catalog.json').readAsStringSync())!;
      final entry = CatalogApp.fromJson(doc.apps.firstWhere((e) => e['id'] == 'ota-shield'));
      final shield = InstalledApp(package: entry.package, label: 'OTA Shield', signers: [entry.signer]);
      final sorted = sortOutside([shield], catalog: appCatalog, flagged: doc.flagged);
      final w = sorted.warned.single;
      expect(w.id, 'ota-shield');
      expect(w.severity, 'remove');
      expect(w.reason, contains('no longer maintained'));
      expect(removable(shield, entry: entry), isTrue);
      expect(entry.revoked, isTrue);
      final tiles = sheetApps(catalog: [entry], present: (a) => a.id == 'ota-shield', outside: sorted, launchable: [shield], stock: false);
      expect(tiles.where((t) => t.package == entry.package).single.warned, same(w));
    });
  });

  late ProviderContainer c;
  late MockPlatformService platform;
  var made = false;

  void setUp_({List<InstalledApp> apps = const [home, notes]}) {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService();
    for (final a in apps) {
      platform.addLaunchable(a);
    }
    made = true;
    c = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      catalogPublicKeyProvider.overrideWithValue(''),
      bundledCatalogProvider.overrideWithValue(bundledWithFlagged()),
    ]);
    for (final p in [sessionProvider, toastProvider, appManagerProvider, mockAppProvider, appLauncherOpenProvider, settingsScreenOpenProvider]) {
      c.listen(p, (_, _) {});
    }
    c.listen(outsideAppsProvider, (_, _) {});
    c.listen(warnedOpenProvider, (_, _) {});
    c.listen(passcodeGateProvider, (_, _) {});
    c.read(vehicleProvider.notifier).setConnected(true);
    c.read(vehicleProvider.notifier).setLocked(false);
  }

  tearDown(() {
    if (made) c.dispose();
    made = false;
  });

  void passcode() {
    for (final d in [1, 2, 3, 4, 5, 6]) {
      c.read(passcodeGateProvider.notifier).enterDigit(d);
    }
  }

  List<Map> events(String evt) => [for (final e in AnalyticsLogger.instance.recent('apps', evt)) e['data']! as Map];

  test('found at start, logged by the catalogue\'s id and a count, never a name', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      final s = c.read(outsideAppsProvider);
      expect(s.warned.single.app.package, 'com.mod.hmi');
      expect(s.other.single.package, 'org.notes');
      expect(events('outside').single, {'flagged': ['s1mods'], 'other': 1});
      final logged = jsonEncode(AnalyticsLogger.instance.recent('apps'));
      expect(logged, isNot(contains('com.mod.hmi')));
      expect(logged, isNot(contains('S1 HMI')));
      expect(logged, isNot(contains('org.notes')));
    });
  });

  test('never on the island, the shortcut key or the list of recent apps', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      final choices = shortcutChoicesFor(c.read(catalogProvider), c.read(appManagerProvider), beta: true);
      expect(choices.map((a) => a.package), isNot(contains('com.mod.hmi')));
      expect(choices.map((a) => a.package), isNot(contains('org.notes')));
      c.read(appManagerProvider.notifier).launchOutside(notes, id: 'other');
      async.flushMicrotasks();
      final opened = c.read(outsideAppProvider)!;
      expect(opened.package, 'org.notes');
      expect(islandSwitchable(opened), isFalse);
      expect(c.read(appManagerProvider.notifier).recent, isEmpty);
      expect(events('opened').last, {'id': 'other', 'auto_return': true});
    });
  });

  test('another app opens only at a stop, and riding off brings the dashboard back', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      final v = c.read(vehicleProvider.notifier);
      v.setSpeed(12);
      c.read(appManagerProvider.notifier).launchOutside(notes, id: 'other');
      async.flushMicrotasks();
      expect(c.read(mockAppProvider), isNull);
      v.setSpeed(0);
      async.flushMicrotasks();
      c.read(appManagerProvider.notifier).launchOutside(notes, id: 'other');
      async.flushMicrotasks();
      expect(c.read(mockAppProvider)?.package, 'org.notes');
      v.setSpeed(15);
      async.flushMicrotasks();
      expect(platform.broughtToFront, 1);
    });
  });

  group('Open anyway', () {
    WarnedApp warned() => c.read(outsideAppsProvider).warned.single;

    test('asks for the passcode, then counts ten seconds before it opens', () {
      fakeAsync((async) {
        setUp_();
        async.flushMicrotasks();
        c.read(appLauncherOpenProvider.notifier).open();
        final n = c.read(warnedOpenProvider.notifier);
        n.ask(warned());
        async.flushMicrotasks();
        expect(c.read(passcodeGateProvider).open, isTrue);
        expect(c.read(warnedOpenProvider), isNull);
        passcode();
        async.elapse(const Duration(seconds: 1));
        expect(c.read(warnedOpenProvider)!.left, inInclusiveRange(WarnedOpenNotifier.hold - 1, WarnedOpenNotifier.hold));
        n.open();
        async.flushMicrotasks();
        expect(c.read(mockAppProvider), isNull, reason: 'not before the count is done');
        async.elapse(const Duration(seconds: WarnedOpenNotifier.hold));
        expect(c.read(warnedOpenProvider)!.ready, isTrue);
        n.open();
        async.flushMicrotasks();
        expect(c.read(mockAppProvider)?.package, 'com.mod.hmi');
        expect(c.read(warnedOpenProvider), isNull);
        expect(events('flagged_opened').single, {'id': 's1mods'});
        expect(c.read(outsideAppProvider)!.id, 'flagged-s1mods');
      });
    });

    test('is refused on the move, and riding off ends the warning', () {
      fakeAsync((async) {
        setUp_();
        async.flushMicrotasks();
        c.read(appLauncherOpenProvider.notifier).open();
        final v = c.read(vehicleProvider.notifier);
        v.setSpeed(10);
        c.read(warnedOpenProvider.notifier).ask(warned());
        async.flushMicrotasks();
        expect(c.read(passcodeGateProvider).open, isFalse);
        v.setSpeed(0);
        async.flushMicrotasks();
        c.read(appLauncherOpenProvider.notifier).open();
        c.read(warnedOpenProvider.notifier).ask(warned());
        passcode();
        async.elapse(const Duration(seconds: 3));
        expect(c.read(warnedOpenProvider), isNotNull);
        v.setSpeed(8);
        async.flushMicrotasks();
        expect(c.read(ridingLockoutProvider), isTrue);
        expect(c.read(warnedOpenProvider), isNull);
        async.elapse(const Duration(seconds: 20));
        expect(c.read(mockAppProvider), isNull);
      });
    });

    test('counts only while OpenDash\'s own screen is up', () {
      fakeAsync((async) {
        setUp_();
        async.flushMicrotasks();
        c.read(appLauncherOpenProvider.notifier).open();
        c.read(warnedOpenProvider.notifier).ask(warned());
        passcode();
        async.flushMicrotasks();
        final at = c.read(warnedOpenProvider)!.left;
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.elapse(const Duration(seconds: 30));
        expect(c.read(warnedOpenProvider)?.left, at);
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        async.elapse(const Duration(seconds: 2));
        expect(c.read(warnedOpenProvider)!.left, lessThan(at));
      });
    });

    test('Cancel and closing Apps end it', () {
      fakeAsync((async) {
        setUp_();
        async.flushMicrotasks();
        c.read(appLauncherOpenProvider.notifier).open();
        c.read(warnedOpenProvider.notifier).ask(warned());
        passcode();
        async.flushMicrotasks();
        c.read(warnedOpenProvider.notifier).cancel('cancel');
        expect(c.read(warnedOpenProvider), isNull);
        c.read(warnedOpenProvider.notifier).ask(warned());
        passcode();
        async.flushMicrotasks();
        c.read(appLauncherOpenProvider.notifier).close();
        async.flushMicrotasks();
        expect(c.read(warnedOpenProvider), isNull);
      });
    });
  });

  test('Remove opens Android\'s own uninstall, and the app gone is logged by id', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(removeAppsProvider.notifier).removeOne('com.mod.hmi');
      async.elapse(const Duration(seconds: 3));
      expect(platform.uninstallRequests, ['com.mod.hmi']);
      expect(c.read(outsideAppsProvider).warned, isEmpty);
      expect(events('remove').single, {'selected': 1, 'removed': 1, 'cancelled': 0, 'flagged': ['s1mods']});
      expect(events('flagged_removed').single, {'id': 's1mods'});
    });
  });

  test('Remove is refused on the move', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setSpeed(10);
      c.read(removeAppsProvider.notifier).removeOne('com.mod.hmi');
      async.elapse(const Duration(seconds: 3));
      expect(platform.uninstallRequests, isEmpty);
    });
  });

  test('Apps does not open on its warnings by itself: they stay marked, the review opens them', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      async.flushMicrotasks();
      expect(c.read(appsSectionProvider), AppSection.ride);
      expect(c.read(outsideAppsProvider).warned, isNotEmpty);
    });
  });

  test('an outside catalogue app counts as installed only when its developer signed it', () {
    fakeAsync((async) {
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      final entry = {
        'id': 'own-maps',
        'name': 'My Maps',
        'package': 'org.example.maps',
        'description': 'd',
        'signer': 'cd' * 32,
        'usableWhileRiding': true,
      };
      final before = CatalogStore.bundledJson;
      CatalogStore.debugUseBundled(jsonEncode({...doc, 'apps': [...doc['apps']! as List, entry]}));
      addTearDown(() => CatalogStore.debugUseBundled(before));
      setUp_(apps: const []);
      platform.setInstalled('org.example.maps');
      platform.installedInfos['org.example.maps'] =
          ApkInfo(package: 'org.example.maps', versionCode: 1, versionName: '1', signer: 'ef' * 32);
      c.read(appManagerProvider.notifier).refresh();
      async.flushMicrotasks();
      expect(c.read(appManagerProvider)['own-maps'], AppStatus.notInstalled);
      platform.installedInfos['org.example.maps'] =
          ApkInfo(package: 'org.example.maps', versionCode: 1, versionName: '1', signer: 'cd' * 32);
      c.read(appManagerProvider.notifier).refresh();
      async.flushMicrotasks();
      expect(c.read(appManagerProvider)['own-maps'], AppStatus.installed);
      final app = appCatalog.firstWhere((a) => a.id == 'own-maps');
      expect(app.section, AppSection.ride);
      expect(islandSwitchable(app), isTrue);
    });
  });

  test('an outside app signed with a rotated key still counts by the key in its history', () {
    fakeAsync((async) {
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      final entry = (jsonDecode(File('catalog/catalog.json').readAsStringSync())['apps'] as List)
          .cast<Map<String, Object?>>()
          .firstWhere((a) => a['id'] == 'google-maps');
      final before = CatalogStore.bundledJson;
      CatalogStore.debugUseBundled(jsonEncode({
        ...doc,
        'apps': [...(doc['apps']! as List).where((a) => (a as Map)['id'] != 'google-maps'), entry],
      }));
      addTearDown(() => CatalogStore.debugUseBundled(before));
      setUp_(apps: const []);
      final maps = appCatalog.firstWhere((a) => a.id == 'google-maps');
      expect(maps.outside, isTrue, reason: 'listed, never offered or downloaded');
      expect(maps.section, AppSection.ride);
      platform.setInstalled(maps.package);
      // Android 13 reports the key Google rotated to; the entry names the
      // one it rotated from, which Android 10 reports.
      platform.installedInfos[maps.package] = ApkInfo(
        package: maps.package,
        versionCode: 1,
        versionName: '11.99.0501',
        signer: '7ce83c1b71f3d572fed04c8d40c5cb10ff75e6d87d9df6fbd53f0468c2905053',
        signers: ['7ce83c1b71f3d572fed04c8d40c5cb10ff75e6d87d9df6fbd53f0468c2905053', maps.signer],
      );
      c.read(appManagerProvider.notifier).refresh();
      async.flushMicrotasks();
      expect(c.read(appManagerProvider)['google-maps'], AppStatus.installed);
      platform.installedInfos[maps.package] =
          ApkInfo(package: maps.package, versionCode: 1, versionName: '1', signer: 'ef' * 32, signers: ['ef' * 32]);
      c.read(appManagerProvider.notifier).refresh();
      async.flushMicrotasks();
      expect(c.read(appManagerProvider)['google-maps'], AppStatus.notInstalled, reason: 'any other copy under the name');
    });
  });
}
