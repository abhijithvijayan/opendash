import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/rider_prefs.dart';
import 'package:opendash/state/apps_sheet_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/remove_apps.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

const modKey = 'abababababababababababababababababababababababababababababababab';

Map<String, Object?> flag({String reason = 'Switches the scooter to service mode.'}) => {
      'id': 's1mods',
      'name': 'S1 Mods',
      'reason': reason,
      'leavesChanged': 'Removing it does not switch service mode off.',
      'signers': [modKey],
    };

String catalogWith(Map<String, Object?> f) {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  return jsonEncode({...doc, 'flagged': [f]});
}

const a = InstalledApp(package: 'com.mod.a', label: 'A home', signers: [modKey]);
const b = InstalledApp(package: 'com.mod.b', label: 'B player', signers: [modKey]);
const cc = InstalledApp(package: 'com.mod.c', label: 'C ball', signers: [modKey]);
const notes = InstalledApp(package: 'org.notes', label: 'Notes');

void main() {
  group('removable', () {
    test('never OpenDash, its helper, the scooter\'s software, OTA Shield, Android\'s own, the keyboard or the launcher', () {
      for (final p in [
        'in.abhijithvijayan.opendash',
        'in.abhijithvijayan.opendash.helper',
        'com.olaelectric.hmiclient',
        'com.ola.anything',
        'com.android.hmiserverapp',
        'com.hxmst.otablocker',
        'com.android.systemui',
      ]) {
        expect(removable(InstalledApp(package: p, label: 'x')), isFalse, reason: p);
      }
      expect(removable(const InstalledApp(package: 'org.clock', label: 'Clock', system: true)), isFalse);
      expect(removable(notes, ime: 'org.notes'), isFalse);
      expect(removable(notes, launcher: 'org.notes'), isFalse);
      final stock = appCatalog.firstWhere((e) => e.id == CatalogApp.stockDashboardId);
      expect(removable(InstalledApp(package: stock.package, label: 'x'), entry: stock), isFalse);
      expect(removable(notes), isTrue);
      expect(removable(a), isTrue);
    });
  });

  late ProviderContainer c;
  late MockPlatformService platform;
  var made = false;

  ProviderContainer make({Map<String, Object?>? f}) {
    final container = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      catalogPublicKeyProvider.overrideWithValue(''),
      bundledCatalogProvider.overrideWithValue(catalogWith(f ?? flag())),
    ]);
    for (final p in [sessionProvider, toastProvider, appManagerProvider, mockAppProvider, appLauncherOpenProvider, settingsScreenOpenProvider]) {
      container.listen(p, (_, _) {});
    }
    container.listen(outsideAppsProvider, (_, _) {});
    container.listen(removeAppsProvider, (_, _) {});
    container.listen(keptAppsProvider, (_, _) {});
    container.read(vehicleProvider.notifier).setConnected(true);
    container.read(vehicleProvider.notifier).setLocked(false);
    return container;
  }

  void setUp_({List<InstalledApp> apps = const [a, b, cc, notes], Map<String, Object?>? f}) {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService();
    for (final x in apps) {
      platform.addLaunchable(x);
    }
    made = true;
    c = make(f: f);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });

  tearDown(() {
    if (made) c.dispose();
    made = false;
    PrefsService.resetForTest();
  });

  List<Map> events(String evt) => [for (final e in AnalyticsLogger.instance.recent('apps', evt)) e['data']! as Map];
  RemoveApps n() => c.read(removeAppsProvider.notifier);
  RemoveReview s() => c.read(removeAppsProvider);

  /// Android's dialog over OpenDash, then the rider's Cancel.
  void cancelDialog(FakeAsync async) {
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
    async.elapse(const Duration(seconds: 2));
    c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
    async.elapse(RemoveApps.grace + RemoveApps.poll * 2);
  }

  test('the review opens with nothing ticked, and is logged as a count', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      n().openReview();
      expect(s().open, isTrue);
      expect(s().selected, isEmpty);
      expect(events('remove_review').single, {'count': 3});
      n().removeSelected();
      async.elapse(const Duration(seconds: 5));
      expect(platform.uninstallRequests, isEmpty, reason: 'nothing ticked, nothing asked');
      n().toggle('com.mod.b');
      expect(s().selected, {'com.mod.b'});
      n().toggle('com.mod.b');
      expect(s().selected, isEmpty);
      n().toggle('org.notes');
      expect(s().selected, isEmpty, reason: 'only the listed apps can be ticked');
      n().selectAll();
      expect(s().selected, {'com.mod.a', 'com.mod.b', 'com.mod.c'});
    });
  });

  test('the review is refused riding or locked', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setSpeed(10);
      async.flushMicrotasks();
      n().openReview();
      expect(s().open, isFalse);
      expect(events('remove_refused').single, {'reason': 'riding'});
      c.read(vehicleProvider.notifier).setSpeed(0);
      c.read(vehicleProvider.notifier).setLocked(true);
      async.flushMicrotasks();
      n().openReview();
      expect(s().open, isFalse);
    });
  });

  test('one dialog at a time, each answered before the next, with k of N', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      platform.uninstallTakes = const Duration(seconds: 3);
      n()
        ..openReview()
        ..selectAll();
      n().removeSelected();
      async.flushMicrotasks();
      expect(platform.uninstallRequests, ['com.mod.a']);
      expect(s().walk!.at, 1);
      expect(s().walk!.total, 3);
      async.elapse(const Duration(seconds: 2));
      expect(platform.uninstallRequests, ['com.mod.a'], reason: 'not before the first is answered');
      async.elapse(const Duration(seconds: 2));
      expect(platform.uninstallRequests, ['com.mod.a', 'com.mod.b']);
      expect(s().walk!.at, 2);
      expect(s().walk!.removed, 1);
      async.elapse(const Duration(seconds: 10));
      expect(platform.uninstallRequests, ['com.mod.a', 'com.mod.b', 'com.mod.c']);
      expect(s().walking, isFalse);
      expect(s().walk!.removed, 3);
      expect(c.read(outsideAppsProvider).warned, isEmpty);
      expect(events('remove').single, {'selected': 3, 'removed': 3, 'cancelled': 0, 'flagged': ['s1mods']});
    });
  });

  test('Cancel in Android\'s dialog stops the walk and keeps that app', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      platform.uninstallConfirms = false;
      n()
        ..openReview()
        ..selectAll();
      n().removeSelected();
      async.flushMicrotasks();
      cancelDialog(async);
      async.elapse(const Duration(seconds: 5));
      expect(platform.uninstallRequests, ['com.mod.a'], reason: 'the rest are not asked');
      expect(s().walking, isFalse);
      expect(s().walk!.cancelled, 1);
      expect(s().walk!.stopped, 'cancelled');
      expect(s().selected, {'com.mod.b', 'com.mod.c'});
      final kept = c.read(keptAppsProvider.notifier);
      expect(kept.kept(c.read(outsideAppsProvider).warned.firstWhere((w) => w.app.package == 'com.mod.a')), isTrue);
      expect(events('remove').single, {'selected': 3, 'removed': 0, 'cancelled': 1, 'flagged': ['s1mods'], 'stopped': 'cancelled'});
    });
  });

  test('Stop ends the walk after the app in hand', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      platform.uninstallTakes = const Duration(milliseconds: 1500);
      n()
        ..openReview()
        ..selectAll();
      n().removeSelected();
      async.flushMicrotasks();
      n().stop();
      async.elapse(const Duration(seconds: 10));
      expect(platform.uninstallRequests, ['com.mod.a']);
      expect(s().walk!.removed, 1);
      expect(s().walk!.stopped, 'stopped');
    });
  });

  test('riding off stops the walk before the next dialog', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      platform.uninstallTakes = const Duration(milliseconds: 1500);
      n()
        ..openReview()
        ..selectAll();
      n().removeSelected();
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setSpeed(12);
      async.elapse(const Duration(seconds: 10));
      expect(platform.uninstallRequests, ['com.mod.a']);
      expect(s().walking, isFalse);
      expect(s().open, isFalse);
    });
  });

  test('a removal is refused on the move or locked, with nothing opened', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setLocked(true);
      async.flushMicrotasks();
      n().removeOne('com.mod.a');
      async.elapse(const Duration(seconds: 3));
      expect(platform.uninstallRequests, isEmpty);
      expect(events('remove_refused').single, {'reason': 'locked'});
    });
  });

  test('Keep: still marked, not ticked by Select all, until the reason changes', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      final warned = c.read(outsideAppsProvider).warned;
      n().openReview();
      for (final w in warned) {
        n().keep(w);
      }
      n().selectAll();
      expect(s().selected, isEmpty);
      n().toggle('com.mod.a');
      expect(s().selected, {'com.mod.a'}, reason: 'a kept app can still be ticked by hand');
      expect(jsonDecode(PrefsService.getString(PrefsKeys.appsKept, '{}')), hasLength(3));
      expect(RiderPrefs.device, contains(PrefsKeys.appsKept));
      c.dispose();

      // A new run: kept apps stay marked, and Apps opens on the rider's group.
      c = make();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      expect(c.read(appsSectionProvider), isNot(AppSection.warned));
      expect(c.read(outsideAppsProvider).warned, hasLength(3), reason: 'still marked');
      c.dispose();

      // The catalogue says something new: asked about again.
      c = make(f: flag(reason: 'Switches the scooter to service mode and turns off its checks.'));
      async.flushMicrotasks();
      final kept = c.read(keptAppsProvider.notifier);
      expect(c.read(outsideAppsProvider).warned.any(kept.kept), isFalse);
    });
  });

  test('a removed app is forgotten from the kept list', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      final w = c.read(outsideAppsProvider).warned.first;
      n().keep(w);
      n().removeOne(w.app.package);
      async.elapse(const Duration(seconds: 3));
      expect(c.read(keptAppsProvider), isEmpty);
    });
  });

  test('any other app is removed the same way, and the log names no package', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      n().removeOne('org.notes');
      async.elapse(const Duration(seconds: 3));
      expect(platform.uninstallRequests, ['org.notes']);
      expect(events('remove').single, {'selected': 1, 'removed': 1, 'cancelled': 0});
      final logged = jsonEncode(AnalyticsLogger.instance.recent('apps'));
      expect(logged, isNot(contains('org.notes')));
      expect(logged, isNot(contains('com.mod.')));
    });
  });

  test('a protected app is never sent to Android\'s dialog, however it is asked for', () {
    fakeAsync((async) {
      setUp_(apps: [a, notes, const InstalledApp(package: 'com.hxmst.otablocker', label: 'OTA Shield')]);
      platform.recent = const RecentRead(apps: [], ime: 'org.notes');
      async.flushMicrotasks();
      c.read(appLauncherOpenProvider.notifier).open();
      n().removeOne('com.hxmst.otablocker');
      n().removeOne('org.notes');
      async.elapse(const Duration(seconds: 3));
      expect(platform.uninstallRequests, isEmpty);
    });
  });

  test('over another app the walk is handed to the dashboard with its ticks', () {
    fakeAsync((async) {
      setUp_();
      async.flushMicrotasks();
      c.listen(overlaySheetProvider, (_, _) {});
      c.read(overlaySheetProvider.notifier).open(SheetOrigin.island);
      async.flushMicrotasks();
      n()
        ..openReview()
        ..toggle('com.mod.b');
      n().handOverSelected();
      async.elapse(const Duration(seconds: 3));
      expect(c.read(overlaySheetProvider), isNull);
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(platform.uninstallRequests, ['com.mod.b']);
      expect(s().open, isTrue);
    });
  });
}
