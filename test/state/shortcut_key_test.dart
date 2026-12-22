import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/shortcut_key.dart';
import 'package:shared_preferences/shared_preferences.dart';

CatalogApp app(String id) => appCatalog.firstWhere((a) => a.id == id);

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(PrefsService.resetForTest);

  final bundled = parseCatalog(CatalogStore.bundledJson)!;
  tearDown(() => CatalogStore.set(mergeCatalog(bundled, bundled)));

  late MockPlatformService platform;

  Future<ProviderContainer> start({
    List<String> installed = const [],
    Map<String, Object> prefs = const {},
    String theme = 'apex',
    String? bundledJson,
    String catalogKey = '',
    bool beta = false,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    await PrefsService.init();
    platform = MockPlatformService();
    for (final id in installed) {
      platform.setInstalled(app(id).package);
    }
    final c = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      chosenSkinProvider.overrideWithValue(themeById(theme)),
      catalogPublicKeyProvider.overrideWithValue(catalogKey),
      betaChannelProvider.overrideWithValue(beta),
      if (bundledJson != null) bundledCatalogProvider.overrideWithValue(bundledJson),
    ]);
    addTearDown(c.dispose);
    c.listen(shortcutAppProvider, (_, _) {});
    await c.read(appManagerProvider.notifier).refresh();
    return c;
  }

  group('choices', () {
    test('the apps that make sense as one tap: the ride apps first, nothing behind the passcode or built in', () async {
      final c = await start();
      final choices = c.read(shortcutChoicesProvider);
      expect([for (final a in choices) a.id], ['android-auto', 'carplay', 'maps', 'brave', 'browser', 'newpipe', 'weather', 'localsend']);
      for (final a in choices) {
        expect(a.passcode || a.systemApp || a.hidden || a.comingSoon, isFalse, reason: a.id);
      }
    });

    test('not a withdrawn app or one for a newer OpenDash, for a rider who does not have it', () async {
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      final json = jsonEncode({
        ...doc,
        'apps': [
          for (final e in (doc['apps']! as List).cast<Map<String, Object?>>())
            e['id'] == 'weather'
                ? {...e, 'revoked': true}
                : e['id'] == 'browser'
                    ? {...e, 'minOpenDash': 999999}
                    : e,
        ],
      });
      final c = await start(bundledJson: json, prefs: {PrefsKeys.shortcutKey: 'weather'});
      await pumpEventQueue();
      final ids = [for (final a in c.read(shortcutChoicesProvider)) a.id];
      expect(ids, isNot(contains('weather')));
      expect(ids, isNot(contains('browser')));
      expect(ids, contains('brave'));
      expect(c.read(shortcutAppProvider), isNull);
      expect(c.read(shortcutIsLockProvider), isFalse, reason: 'a stored withdrawn app leaves no key, never Lock');
    });

    for (final beta in [false, true]) {
      test('a beta app is ${beta ? '' : 'not '}a choice for a ${beta ? 'beta' : 'stable'} rider', () async {
        final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
        final json = jsonEncode({
          ...doc,
          'apps': [
            for (final e in (doc['apps']! as List).cast<Map<String, Object?>>())
              e['id'] == 'weather' ? {...e, 'channel': 'beta', 'minOpenDash': 0} : e,
          ],
        });
        final c = await start(bundledJson: json, beta: beta);
        await pumpEventQueue();
        expect([for (final a in c.read(shortcutChoicesProvider)) a.id].contains('weather'), beta);
      });
    }

    test('Google Maps, which OpenDash never downloads, is a choice once the rider has it', () async {
      // Tests run on a frozen catalogue older than this entry.
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      final entry = (jsonDecode(File('catalog/catalog.json').readAsStringSync())['apps'] as List)
          .cast<Map<String, Object?>>()
          .firstWhere((a) => a['id'] == 'google-maps');
      final c = await start(bundledJson: jsonEncode({
        ...doc,
        'apps': [...(doc['apps']! as List).where((a) => (a as Map)['id'] != 'google-maps'), entry],
      }));
      await pumpEventQueue();
      final maps = c.read(catalogProvider).firstWhere((a) => a.id == 'google-maps');
      expect([for (final a in c.read(shortcutChoicesProvider)) a.id], isNot(contains('google-maps')), reason: 'nothing to get it from');
      platform.setInstalled(maps.package);
      platform.installedInfos[maps.package] =
          ApkInfo(package: maps.package, versionCode: 1, versionName: '11.99', signer: maps.signer, signers: [maps.signer]);
      await c.read(appManagerProvider.notifier).refresh();
      final ids = [for (final a in c.read(shortcutChoicesProvider)) a.id];
      expect(ids, contains('google-maps'));
      expect(ids.indexOf('google-maps'), lessThan(ids.indexOf('brave')), reason: 'with the apps for the ride');
      c.read(shortcutChoiceProvider.notifier).choose('google-maps');
      expect(c.read(shortcutAppProvider)?.id, 'google-maps');
    });

    test('they follow the catalogue as it is fetched', () async {
      const dir = 'test/fixtures/catalog';
      String fx(String name) => File('$dir/$name').readAsStringSync();
      final c = await start(catalogKey: fx('test_key.pub.b64').trim());
      await pumpEventQueue();
      expect([for (final a in c.read(shortcutChoicesProvider)) a.id], contains('weather'));
      platform.fetchAnswers[kCatalogUrl] = (status: 200, etag: null, body: fx('no_weather.json'));
      platform.fetchAnswers['$kCatalogUrl.sig'] = (status: 200, etag: null, body: fx('no_weather.json.sig'));
      await c.read(catalogProvider.notifier).refresh();
      await pumpEventQueue();
      expect([for (final a in c.read(shortcutChoicesProvider)) a.id], isNot(contains('weather')));
    });
  });

  group('never chosen: Lock, whatever is installed; Classic none', () {
    for (final installed in [<String>[], ['maps', 'carplay'], ['android-auto']]) {
      test('installed $installed: Lock, no app on the key', () async {
        final c = await start(installed: installed);
        expect(c.read(shortcutIsLockProvider), isTrue);
        expect(c.read(shortcutAppProvider), isNull);
      });
    }

    test('Classic: no key at all', () async {
      final c = await start(installed: ['maps'], theme: 'classic');
      expect(c.read(shortcutIsLockProvider), isFalse);
      expect(c.read(shortcutAppProvider), isNull);
    });

    test('nothing is stored for a default', () async {
      await start(installed: ['carplay']);
      expect(PrefsService.getString(PrefsKeys.shortcutKey, ''), '');
    });
  });

  group('chosen', () {
    test('a choice is stored, logged and read back on the next start', () async {
      final c = await start(installed: ['maps']);
      c.read(shortcutChoiceProvider.notifier).choose('browser');
      expect(c.read(shortcutAppProvider)?.id, 'browser');
      expect(PrefsService.getString(PrefsKeys.shortcutKey, ''), 'browser');
      expect(AnalyticsLogger.instance.recent('settings', 'change').last['data'], containsPair('key', 'shortcutKey'));
      final again = await start(installed: ['maps'], prefs: {PrefsKeys.shortcutKey: 'browser'});
      expect(again.read(shortcutAppProvider)?.id, 'browser');
    });

    test('an app that is not installed may be chosen', () async {
      final c = await start();
      c.read(shortcutChoiceProvider.notifier).choose('carplay');
      expect(c.read(shortcutAppProvider)?.id, 'carplay');
    });

    test('None: no key, not even Lock', () async {
      final c = await start(installed: ['maps']);
      c.read(shortcutChoiceProvider.notifier).choose(shortcutNone);
      expect(c.read(shortcutAppProvider), isNull);
      expect(c.read(shortcutIsLockProvider), isFalse);
      expect(PrefsService.getString(PrefsKeys.shortcutKey, ''), shortcutNone);
    });

    test('never chosen, Classic shows none; a choice shows on Classic too', () async {
      final c = await start(installed: ['maps'], theme: 'classic');
      expect(c.read(shortcutAppProvider), isNull);
      c.read(shortcutChoiceProvider.notifier).choose('maps');
      expect(c.read(shortcutAppProvider)?.id, 'maps');
    });

    test('Lock: always a choice, installed or not, stored and read back like an app; no app on the key', () async {
      final c = await start();
      c.read(shortcutChoiceProvider.notifier).choose(shortcutLock);
      expect(c.read(shortcutIsLockProvider), isTrue);
      expect(c.read(shortcutAppProvider), isNull);
      expect(PrefsService.getString(PrefsKeys.shortcutKey, ''), shortcutLock);
      expect(AnalyticsLogger.instance.recent('settings', 'change').last['data'], containsPair('key', 'shortcutKey'));
      final again = await start(theme: 'classic', prefs: {PrefsKeys.shortcutKey: shortcutLock});
      expect(again.read(shortcutChoiceProvider), shortcutLock);
      expect(again.read(shortcutIsLockProvider), isTrue);
      expect(again.read(shortcutAppProvider), isNull);
    });

    test('a stored id no longer offered leaves no key, never Lock', () async {
      final c = await start(installed: ['carplay'], prefs: {PrefsKeys.shortcutKey: 'terminal'});
      expect(c.read(shortcutAppProvider), isNull);
      expect(c.read(shortcutIsLockProvider), isFalse);
    });

    // SK4: at boot every app reads as not installed until the first look.
    test('an app on the key waits for the first look at the apps, never Lock meanwhile', () async {
      SharedPreferences.setMockInitialValues({PrefsKeys.shortcutKey: 'maps'});
      await PrefsService.init();
      final p = MockPlatformService()..setInstalled(app('maps').package);
      final c = ProviderContainer(overrides: [
        platformServiceProvider.overrideWithValue(p),
        chosenSkinProvider.overrideWithValue(themeById('apex')),
      ]);
      addTearDown(c.dispose);
      c.listen(shortcutAppProvider, (_, _) {});
      expect(c.read(shortcutIsLockProvider), isFalse);
      expect(c.read(shortcutAppProvider), isNull, reason: 'held, not "Get Maps"');
      await pumpEventQueue();
      expect(c.read(appsScannedProvider), isTrue);
      expect(c.read(shortcutAppProvider)?.id, 'maps');
      expect(c.read(shortcutIsLockProvider), isFalse);
    });
  });
}
