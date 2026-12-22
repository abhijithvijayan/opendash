import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/apps_passcode.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/passcode_gate.dart';

void main() {
  final maps = appCatalog.firstWhere((a) => a.id == 'maps');

  test('groups: ride apps, audio apps, the rest', () {
    expect(groupOf(InstalledApp(package: maps.package, label: 'Maps'), maps), AppsGroup.ride);
    expect(groupOf(const InstalledApp(package: 'org.vlc', label: 'VLC', audio: true), null), AppsGroup.music);
    expect(groupOf(const InstalledApp(package: 'org.x', label: 'X'), null), AppsGroup.tools);
    for (final id in systemAppIds) {
      final e = appCatalog.firstWhere((a) => a.id == id);
      expect(groupOf(InstalledApp(package: e.package, label: e.name), e), AppsGroup.system, reason: id);
    }
  });

  test('the catalogue may name the group: Square is Music, though it may stay up while riding and Android files it nowhere', () {
    final file = jsonDecode(File('catalog/catalog.json').readAsStringSync()) as Map<String, dynamic>;
    final square = CatalogApp.fromJson(
      (file['apps'] as List).cast<Map<String, dynamic>>().firstWhere((a) => a['id'] == 'square'),
    );
    expect(square.usableWhileRiding, isTrue);
    expect(groupOf(InstalledApp(package: square.package, label: 'Square'), square), AppsGroup.music);
    // A group that is not one, or All or System, is ignored.
    for (final g in ['all', 'system', 'nonsense']) {
      final e = CatalogApp.fromJson({...square.toJson(), 'group': g});
      expect(groupOf(InstalledApp(package: e.package, label: 'Square'), e), AppsGroup.ride, reason: g);
    }
  });

  test('a search looks in every group; a group shows its own', () {
    const apps = [
      SheetApp(id: 'a', label: 'Alpha', group: AppsGroup.music),
      SheetApp(id: 'b', label: 'Beta', group: AppsGroup.tools),
    ];
    expect(shownIn(apps, AppsGroup.ride, 'alp').map((a) => a.id), ['a']);
    expect(shownIn(apps, AppsGroup.tools, '').map((a) => a.id), ['b']);
    expect(shownIn(apps, AppsGroup.all, '').length, 2);
  });

  group('over another app', handOverTests);
}

void handOverTests() {
  late MockPlatformService platform;
  late ProviderContainer c;
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService();
    c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
    c.listen(overlaySheetProvider, (_, _) {});
    c.listen(accessProvider, (_, _) {});
    c.read(vehicleProvider.notifier).setLocked(false);
  });

  Future<void> up() async {
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.island), isTrue);
  }

  List<String> order(Set<String> of) => platform.callOrder.where(of.contains).toList();

  test('Dashboard in the overlay sheet closes the overlay before bringing the dash forward', () async {
    await up();
    await c.read(overlaySheetProvider.notifier).dashboard();
    expect(order({'closeAppsOverlay', 'bringToFront'}), ['closeAppsOverlay', 'bringToFront']);
    expect(c.read(overlaySheetProvider), isNull);
  });

  test('Back closes the sheet then presses Android Back', () async {
    await up();
    await c.read(overlaySheetProvider.notifier).back();
    expect(order({'closeAppsOverlay', 'islandBack'}), ['closeAppsOverlay', 'islandBack']);
  });

  for (final then in SheetHandOver.values) {
    test('${then.name} from the overlay goes to the dash and runs there', () async {
      await up();
      await c.read(overlaySheetProvider.notifier).toDash(focus: 'maps', then: then, id: 'maps');
      expect(order({'closeAppsOverlay', 'bringToFront'}), ['closeAppsOverlay', 'bringToFront']);
      // Themes: Apps gives way once Settings has opened on its themes.
      expect(c.read(appLauncherOpenProvider), then != SheetHandOver.themes);
      if (then == SheetHandOver.themes) {
        expect(c.read(themeLibraryOpenProvider), isTrue);
      } else {
        expect(c.read(appsFocusProvider), 'maps');
      }
      expect(
        [for (final e in AnalyticsLogger.instance.recent('apps', 'sheet_handover')) e['data']].last,
        {'then': then.name},
      );
      await pumpEventQueue();
    });
  }

  test('the sheet never opens riding or locked', () async {
    c.read(vehicleProvider.notifier).setLocked(true);
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.nav), isFalse);
    expect(platform.overlayCalls, isEmpty);
  });

  test('closing twice closes once', () async {
    await up();
    await c.read(overlaySheetProvider.notifier).close('a');
    await c.read(overlaySheetProvider.notifier).close('b');
    expect(platform.overlayCalls, ['open', 'close']);
  });

  test('an Android-hidden overlay falls back to Apps on the dashboard', () async {
    await up();
    c.read(overlaySheetProvider.notifier).closedByKotlin('hidden');
    await pumpEventQueue();
    expect(c.read(overlaySheetProvider), isNull);
    expect(c.read(appLauncherOpenProvider), isTrue);
    expect(platform.broughtToFront, 1);
  });

  // The Wi-Fi panel only paused the dashboard; Back there brought it forward
  // with the sheet left over it, engine lent (audit 2026-12-12 I2).
  for (final reason in OverlaySheet.dashInFront) {
    test('the dashboard coming forward under the sheet ($reason) keeps Apps open, on the dash', () async {
      await up();
      c.read(overlaySheetProvider.notifier).closedByKotlin(reason);
      await pumpEventQueue();
      expect(c.read(overlaySheetProvider), isNull);
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(platform.broughtToFront, 0, reason: 'it is already in front');
      expect(AnalyticsLogger.instance.recent('apps', 'sheet_fallback').last['data'], {'from': 'island', 'reason': reason});
    });
  }

  // The helper's Dashboard over the sheet reopened Apps on the dash three
  // times in one ride (owner's Gen 1, 2026-12-12): Kotlin says `dashboard`
  // when the rider asked for it.
  test('the dashboard the rider asked for comes up with no sheet', () async {
    await up();
    c.read(overlaySheetProvider.notifier).closedByKotlin('dashboard');
    await pumpEventQueue();
    expect(c.read(overlaySheetProvider), isNull);
    expect(c.read(appLauncherOpenProvider), isFalse);
    expect(platform.broughtToFront, 0);
    expect(AnalyticsLogger.instance.recent('apps', 'sheet_fallback'), isEmpty);
  });

  // A passcode app opened from the sheet over another app asked for the PIN
  // behind that app (rider report, 2026-12-12).
  test('a passcode app brings the dash forward, and the passcode is asked there', () async {
    final settings = appCatalog.firstWhere((a) => a.passcode);
    platform.setInstalled(settings.package);
    c.listen(passcodeGateProvider, (_, _) {});
    await up();
    await c.read(overlaySheetProvider.notifier).launch(settings);
    await pumpEventQueue();
    expect(order({'closeAppsOverlay', 'bringToFront'}), ['closeAppsOverlay', 'bringToFront']);
    expect(c.read(passcodeGateProvider).open, isTrue);
    expect(c.read(passcodeGateProvider).purpose, contains(settings.name));
  });

  test('with the passcode off for apps, it opens over the app as any other', () async {
    final settings = appCatalog.firstWhere((a) => a.passcode);
    platform.setInstalled(settings.package);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    c.read(appsPasscodeProvider.notifier).state = false;
    await up();
    await c.read(overlaySheetProvider.notifier).launch(settings);
    await pumpEventQueue();
    expect(platform.broughtToFront, 0);
  });

  test('a touch outside closes the sheet and opens nothing', () async {
    await up();
    c.read(overlaySheetProvider.notifier).closedByKotlin('outside');
    await pumpEventQueue();
    expect(c.read(appLauncherOpenProvider), isFalse);
  });

  test('locked meanwhile, the dashboard coming forward does not reopen Apps', () async {
    await up();
    c.read(vehicleProvider.notifier).setLocked(true);
    c.read(overlaySheetProvider.notifier).closedByKotlin('activity_resume');
    await pumpEventQueue();
    expect(c.read(appLauncherOpenProvider), isFalse);
  });

  test('Back logs whether anything pressed it', () async {
    platform.islandBackOn = false;
    await up();
    await c.read(overlaySheetProvider.notifier).back();
    expect(AnalyticsLogger.instance.recent('apps', 'sheet_back').single['data'], {'pressed': false});
  });

  test('Kotlin\'s refusal is kept for the island to act on', () async {
    platform.overlayOpens = false;
    platform.overlayRefusal = 'own_page';
    expect(await c.read(overlaySheetProvider.notifier).open(SheetOrigin.nav), isFalse);
    expect(c.read(overlaySheetProvider.notifier).refusal, 'own_page');
  });

  test('a sheet nobody touches in 15 s may not be on screen: it closes, and the rider stays where they were', () {
    expect(OverlaySheet.unseenAfter, const Duration(seconds: 15), reason: 'a rider reading for 8 s was moved (2026-12-07)');
    fakeAsync((async) {
      c.read(overlaySheetProvider.notifier).open(SheetOrigin.nav);
      async.flushMicrotasks();
      expect(c.read(overlaySheetProvider), SheetOrigin.nav);
      async.elapse(OverlaySheet.unseenAfter - const Duration(milliseconds: 1));
      expect(c.read(overlaySheetProvider), SheetOrigin.nav);
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(c.read(overlaySheetProvider), isNull);
      expect(order({'closeAppsOverlay', 'bringToFront'}), ['closeAppsOverlay'], reason: 'no jump to the dashboard (owner, 2026-12-12)');
      expect(c.read(appLauncherOpenProvider), isFalse);
      expect(AnalyticsLogger.instance.recent('apps', 'sheet_unseen'), hasLength(1));
      expect(c.read(overlaySheetProvider.notifier).closedUnseenRecently, isTrue);
      async.elapse(OverlaySheet.againWithin);
      expect(c.read(overlaySheetProvider.notifier).closedUnseenRecently, isFalse);
    });
  });

  test('a touched sheet is on screen: it stays, and the next one is watched again', () {
    fakeAsync((async) {
      c.read(overlaySheetProvider.notifier).open(SheetOrigin.nav);
      async.flushMicrotasks();
      c.read(overlaySheetProvider.notifier).touched();
      expect(c.read(overlaySheetSeenProvider), isTrue);
      async.elapse(const Duration(seconds: 30));
      expect(c.read(overlaySheetProvider), SheetOrigin.nav);
      c.read(overlaySheetProvider.notifier).close('close');
      async.flushMicrotasks();
      expect(c.read(overlaySheetSeenProvider), isFalse);
      c.read(overlaySheetProvider.notifier).open(SheetOrigin.nav);
      async.flushMicrotasks();
      async.elapse(OverlaySheet.unseenAfter);
      async.flushMicrotasks();
      expect(c.read(overlaySheetProvider), isNull);
    });
  });

  test('a sheet closed before then leaves nothing behind', () {
    fakeAsync((async) {
      c.read(overlaySheetProvider.notifier).open(SheetOrigin.nav);
      async.flushMicrotasks();
      c.read(overlaySheetProvider.notifier).close('outside');
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 30));
      expect(platform.callOrder, isNot(contains('bringToFront')));
      expect(AnalyticsLogger.instance.recent('apps', 'sheet_unseen'), isEmpty);
    });
  });

  test('an installed app keeps its tile while its update waits or downloads; one never installed has none', () {
    for (final s in [AppStatus.installed, AppStatus.updateAvailable]) {
      expect(hasTile(s, launchable: false), isTrue, reason: s.name);
    }
    for (final s in [AppStatus.queued, AppStatus.downloading, AppStatus.ready, AppStatus.installing]) {
      expect(hasTile(s, launchable: true), isTrue, reason: s.name);
      expect(hasTile(s, launchable: false), isFalse, reason: s.name);
    }
    expect(hasTile(AppStatus.notInstalled, launchable: true), isFalse);
    expect(hasTile(null, launchable: true), isFalse);
  });
}
