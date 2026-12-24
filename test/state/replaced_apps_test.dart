import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/replaced_apps.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/replaced_catalog.dart';

void main() {
  late DateTime day;
  late MockPlatformService platform;
  late ProviderContainer c;

  CatalogApp app(String id) => appCatalog.firstWhere((a) => a.id == id);

  ProviderContainer make() {
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    c.listen(replacedCardProvider, (_, _) {});
    c.listen(appManagerProvider, (_, _) {});
    c.read(vehicleProvider.notifier).setLocked(false);
    return c;
  }

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    TrustedClock.resetForTest();
    day = DateTime(2026, 12, 24, 10);
    TrustedClock.wall = () => day;
    CatalogStore.debugUseBundled(replacedCatalogJson());
    platform = MockPlatformService()..setInstalled(headunitPackage);
    c = make();
    await c.read(appManagerProvider.notifier).refresh();
  });

  tearDown(() {
    c.dispose();
    TrustedClock.resetForTest();
    PrefsService.resetForTest();
    CatalogStore.debugUseBundled(File('test/fixtures/catalog/bundled.json').readAsStringSync());
  });

  List<Map> events() => [for (final e in AnalyticsLogger.instance.recent('apps', 'replaced_card')) e['data']! as Map];
  ReplacedCardNotifier n() => c.read(replacedCardProvider.notifier);

  group('the sheet', () {
    List<SheetApp> sheet({required Set<String> installed, OutsideApps outside = const OutsideApps()}) => sheetApps(
          catalog: appCatalog,
          present: (a) => installed.contains(a.package),
          outside: outside,
          launchable: const [],
          stock: false,
        );

    test('a replaced app on the scooter is marked, with what replaced it; the replacement is a plain tile', () {
      final tiles = sheet(installed: {headunitPackage, openAutoPackage});
      final old = tiles.singleWhere((a) => a.id == 'android-auto');
      expect(old.replaced, isTrue);
      expect(old.replacedBy?.id, 'openauto');
      final fresh = tiles.singleWhere((a) => a.id == 'openauto');
      expect(fresh.replaced, isFalse);
      expect(fresh.replacedBy, isNull);
      expect(tiles.where((a) => a.id != 'android-auto').any((a) => a.replaced), isFalse);
    });

    test('no mark when the replacement is not in the catalogue', () {
      CatalogStore.debugUseBundled(File('test/fixtures/catalog/bundled.json').readAsStringSync());
      final old = CatalogApp.fromJson({...app('android-auto').toJson(), 'replacedBy': 'openauto'});
      final tiles = sheetApps(catalog: [old], present: (_) => true, outside: const OutsideApps(), launchable: const [], stock: false);
      expect(tiles.single.replaced, isFalse);
    });

    test('a copy the catalogue warns about keeps the warning, never the Replaced mark', () {
      const copy = InstalledApp(package: 'x.y', label: 'Copy');
      final flagged = SheetApp(
        id: 'x.y',
        label: 'Copy',
        group: AppsGroup.tools,
        warned: const WarnedApp(app: copy, id: 's1mods', name: 'S1 Mods', reason: 'r'),
        replacedBy: app('openauto'),
      );
      expect(flagged.flagged, isTrue);
      expect(flagged.replaced, isFalse);
    });
  });

  group('the card', () {
    test('a tap asks first, and logs only the id and what was done', () {
      expect(n().ask(app('android-auto'), app('openauto')), isTrue);
      expect(c.read(replacedCardProvider)?.oldName, 'Headunit Revived');
      expect(c.read(replacedCardProvider)?.newName, 'Android Auto (OpenAuto)');
      n().dismiss();
      expect(c.read(replacedCardProvider), isNull);
      expect(events(), [
        {'id': 'android-auto', 'action': 'shown'},
        {'id': 'android-auto', 'action': 'dismiss'},
      ]);
    });

    test('Open anyway is remembered for a week, across a restart, then the card comes once more', () {
      n().ask(app('android-auto'), app('openauto'));
      expect(n().open()?.old.id, 'android-auto');
      expect(n().ask(app('android-auto'), app('openauto')), isFalse, reason: 'it opens straight from its tile');
      c.dispose();
      c = make();
      day = day.add(const Duration(days: 6));
      expect(n().ask(app('android-auto'), app('openauto')), isFalse, reason: 'six days on, after a restart');
      day = day.add(const Duration(days: 1));
      expect(n().ask(app('android-auto'), app('openauto')), isTrue, reason: 'a week on');
      expect(events().map((e) => e['action']), ['shown', 'open', 'skipped', 'skipped', 'shown']);
    });

    test('Open while the clock is not trusted holds for this run only', () {
      TrustedClock.debugSetLastGood(DateTime(2026, 12, 20));
      TrustedClock.wall = () => DateTime(2024, 1, 1);
      expect(TrustedClock.trusted, isFalse);
      n().ask(app('android-auto'), app('openauto'));
      n().open();
      expect(n().openedRecently('android-auto'), isTrue);
      c.dispose();
      c = make();
      expect(n().openedRecently('android-auto'), isFalse);
    });

    test('after Get, the card comes back with Remove first once the replacement is installed, and only while the sheet is up', () async {
      c.read(appLauncherOpenProvider.notifier).open();
      n().ask(app('android-auto'), app('openauto'));
      expect(n().get()?.replacement.id, 'openauto');
      expect(c.read(replacedCardProvider), isNull);
      c.read(appLauncherOpenProvider.notifier).close();
      platform.setInstalled(openAutoPackage);
      await c.read(appManagerProvider.notifier).refresh();
      expect(c.read(replacedCardProvider), isNull, reason: 'no sheet to show it on');
      c.read(appLauncherOpenProvider.notifier).open();
      expect(c.read(replacedCardProvider)?.old.id, 'android-auto');
      expect(c.read(appManagerProvider)['openauto']?.present, isTrue);
      expect(events().map((e) => e['action']), ['shown', 'get', 'offer_remove']);
    });

    test('the card goes with the sheet, and when the old app goes', () async {
      c.read(appLauncherOpenProvider.notifier).open();
      n().ask(app('android-auto'), app('openauto'));
      c.read(appLauncherOpenProvider.notifier).close();
      expect(c.read(replacedCardProvider), isNull);
      c.read(appLauncherOpenProvider.notifier).open();
      n().ask(app('android-auto'), app('openauto'));
      platform.setInstalled(headunitPackage, installed: false);
      await c.read(appManagerProvider.notifier).refresh();
      expect(c.read(replacedCardProvider), isNull);
      expect(events().map((e) => e['action']), ['shown', 'closed', 'shown', 'gone']);
    });

    test('Remove hands back the card for the uninstall, and forgets a Get', () async {
      c.read(appLauncherOpenProvider.notifier).open();
      n().ask(app('android-auto'), app('openauto'));
      n().get();
      n().ask(app('android-auto'), app('openauto'));
      expect(n().remove()?.old.package, headunitPackage);
      platform.setInstalled(openAutoPackage);
      await c.read(appManagerProvider.notifier).refresh();
      expect(c.read(replacedCardProvider), isNull, reason: 'the rider already chose');
    });
  });
}
