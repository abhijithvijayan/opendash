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
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/flagged_prompt.dart';
import 'package:opendash/state/outside_apps.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/remove_apps.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

const modKey = 'abababababababababababababababababababababababababababababababab';

Map<String, Object?> flag({String reason = 'Switches the scooter to service mode.', String? severity}) => {
      'id': 's1mods',
      'name': 'S1 Mods',
      'reason': reason,
      'leavesChanged': 'Removing it does not undo service mode.',
      'severity': ?severity,
      'signers': [modKey],
    };

String catalogWith(Map<String, Object?> f) {
  final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
  return jsonEncode({...doc, 'flagged': [f]});
}

const a = InstalledApp(package: 'com.mod.a', label: 'A home', signers: [modKey]);
const b = InstalledApp(package: 'com.mod.b', label: 'B player', signers: [modKey]);
const notes = InstalledApp(package: 'org.notes', label: 'Notes');

void main() {
  late ProviderContainer c;
  late MockPlatformService platform;
  var made = false;
  var day = DateTime(2026, 12, 6, 10);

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
    container.listen(flaggedPromptProvider, (_, _) {});
    container.listen(flaggedPromptPendingProvider, (_, _) {});
    container.listen(flaggedPromptAnsweredProvider, (_, _) {});
    container.read(vehicleProvider.notifier).setConnected(true);
    container.read(vehicleProvider.notifier).setLocked(false);
    return container;
  }

  void start({List<InstalledApp> apps = const [a, notes], Map<String, Object?>? f}) {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService();
    for (final x in apps) {
      platform.addLaunchable(x);
    }
    made = true;
    c = make(f: f);
  }

  /// The same head unit started again: what was stored stays.
  void restart({Map<String, Object?>? f}) {
    c.dispose();
    c = make(f: f);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    TrustedClock.resetForTest();
    day = DateTime(2026, 12, 6, 10);
    TrustedClock.wall = () => day;
  });

  tearDown(() {
    if (made) c.dispose();
    made = false;
    TrustedClock.resetForTest();
    PrefsService.resetForTest();
  });

  List<String> due() => [for (final w in c.read(flaggedPromptProvider)) w.app.package];
  FlaggedPrompt n() => c.read(flaggedPromptProvider.notifier);
  List<Map> events(String evt) => [for (final e in AnalyticsLogger.instance.recent('flagged', evt)) e['data']! as Map];
  void relock(FakeAsync async) {
    c.read(vehicleProvider.notifier).setLocked(true);
    async.flushMicrotasks();
    c.read(vehicleProvider.notifier).setLocked(false);
    async.flushMicrotasks();
  }

  void untrusted() {
    TrustedClock.debugSetLastGood(DateTime(2026, 11, 14, 14));
    TrustedClock.wall = () => DateTime(2024, 9, 3, 19, 17);
  }

  test('a flagged app found at start is owed a card; the rider\'s other apps are not, nor logged', () {
    fakeAsync((async) {
      start();
      async.flushMicrotasks();
      expect(due(), ['com.mod.a']);
      expect(c.read(flaggedPromptPendingProvider), {'s1mods'});
      expect(c.read(flaggedPromptAnsweredProvider), isEmpty);
      n().shown(c.read(flaggedPromptProvider));
      expect(events('shown').single, {'id': 's1mods', 'count': 1, 'severity': 'warn'});
      expect(jsonEncode(AnalyticsLogger.instance.recent('flagged', null)), isNot(contains('org.notes')));
    });
  });

  test('an app installed later is asked about once Android says it came', () {
    fakeAsync((async) {
      start(apps: const [notes]);
      async.flushMicrotasks();
      expect(due(), isEmpty);
      platform.addLaunchable(a);
      platform.emitPackage(a.package, 'added');
      async.flushMicrotasks();
      expect(due(), ['com.mod.a']);
    });
  });

  test('several flagged apps: one card for all of them', () {
    fakeAsync((async) {
      start(apps: const [a, b, notes]);
      async.flushMicrotasks();
      expect(due(), ['com.mod.a', 'com.mod.b']);
      n().shown(c.read(flaggedPromptProvider));
      expect(events('shown').single, {'id': 's1mods', 'count': 2, 'severity': 'warn'});
    });
  });

  test('Not now, trusted clock: not again that day, again the next', () {
    fakeAsync((async) {
      start();
      async.flushMicrotasks();
      n().notNow();
      expect(due(), isEmpty);
      expect(events('action').single, {'action': 'not_now', 'id': 's1mods', 'count': 1});
      expect(c.read(flaggedPromptPendingProvider), isEmpty);
      expect(c.read(flaggedPromptAnsweredProvider), {'s1mods'});
      relock(async);
      expect(due(), isEmpty, reason: 'the same day');
      restart();
      async.flushMicrotasks();
      expect(due(), isEmpty, reason: 'the same day, a new run');
      day = day.add(const Duration(days: 1));
      relock(async);
      expect(due(), ['com.mod.a']);
      expect(c.read(flaggedPromptAnsweredProvider), isEmpty);
      final stored = jsonDecode(PrefsService.getString(PrefsKeys.flaggedAnswered, '{}')) as Map;
      expect(stored.keys, ['s1mods']);
      expect(RiderPrefs.device, contains(PrefsKeys.flaggedAnswered));
    });
  });

  test('Not now, untrusted clock: once a run', () {
    fakeAsync((async) {
      untrusted();
      start();
      async.flushMicrotasks();
      expect(due(), ['com.mod.a']);
      n().notNow();
      relock(async);
      expect(due(), isEmpty, reason: 'not again this run');
      restart();
      async.flushMicrotasks();
      expect(due(), ['com.mod.a'], reason: 'a new run');
    });
  });

  test('remove severity: back at every session, with a line in the strip at unlock', () {
    fakeAsync((async) {
      start(f: flag(severity: 'remove'));
      async.flushMicrotasks();
      expect(due(), ['com.mod.a']);
      n().notNow();
      expect(due(), isEmpty, reason: 'not again this session');
      c.read(toastProvider.notifier).dismiss();
      relock(async);
      expect(due(), ['com.mod.a'], reason: 'a new session, the same day');
      expect(c.read(toastProvider)?.message, 'S1 Mods should be removed');
      expect(c.read(toastProvider)?.type, ToastType.warning);
    });
  });

  test('the strip line is not repeated after Not now in that session, nor after Keep it', () {
    fakeAsync((async) {
      start(f: flag(severity: 'remove'));
      async.flushMicrotasks();
      c.read(toastProvider.notifier).dismiss();
      n().notNow();
      platform.addLaunchable(notes);
      platform.emitPackage(notes.package, 'added');
      async.flushMicrotasks();
      expect(c.read(toastProvider), isNull, reason: 'answered this session');
      relock(async);
      expect(c.read(toastProvider)?.message, 'S1 Mods should be removed', reason: 'a new session');
      c.read(toastProvider.notifier).dismiss();
      n().keep();
      relock(async);
      expect(c.read(toastProvider), isNull, reason: 'kept');
    });
  });

  test('a warn flag says nothing in the strip', () {
    fakeAsync((async) {
      start();
      async.flushMicrotasks();
      relock(async);
      expect(c.read(toastProvider), isNull);
    });
  });

  test('Keep it on a warn flag: never asked again while the flag is the same; asked once more when it changes', () {
    fakeAsync((async) {
      start();
      async.flushMicrotasks();
      n().keep();
      expect(events('action').single['action'], 'keep');
      expect(c.read(flaggedPromptAnsweredProvider), {'s1mods'});
      expect(c.read(flaggedPromptPendingProvider), isEmpty);
      expect(c.read(keptAppsProvider.notifier).kept(c.read(outsideAppsProvider).warned.single), isTrue, reason: 'marked kept in Apps');
      expect(c.read(outsideAppsProvider).warned, hasLength(1), reason: 'still listed in Apps → Warnings');
      day = day.add(const Duration(days: 400));
      restart();
      async.flushMicrotasks();
      expect(due(), isEmpty);
      restart(f: flag(reason: 'Switches the scooter to service mode and turns off its checks.'));
      async.flushMicrotasks();
      expect(due(), ['com.mod.a'], reason: 'a new reason');
      n().keep();
      restart(f: flag(reason: 'Switches the scooter to service mode and turns off its checks.', severity: 'remove'));
      async.flushMicrotasks();
      expect(due(), ['com.mod.a'], reason: 'a new severity');
    });
  });

  test('Keep it on a remove flag: asked again after 30 days', () {
    fakeAsync((async) {
      start(f: flag(severity: 'remove'));
      async.flushMicrotasks();
      n().keep();
      day = day.add(const Duration(days: FlaggedPrompt.keepRemoveDays - 1));
      relock(async);
      expect(due(), isEmpty);
      expect(c.read(flaggedPromptAnsweredProvider), {'s1mods'});
      day = day.add(const Duration(days: 1));
      relock(async);
      expect(due(), ['com.mod.a']);
    });
  });

  test('Remove opens Android\'s dialog for that app; gone, the state clears and the rider is told', () {
    fakeAsync((async) {
      start();
      async.flushMicrotasks();
      n().notNow();
      day = day.add(const Duration(days: 1));
      relock(async);
      n().remove();
      async.flushMicrotasks();
      expect(platform.uninstallRequests, ['com.mod.a']);
      expect(events('action').last['action'], 'remove');
      async.elapse(const Duration(milliseconds: 1500));
      expect(c.read(outsideAppsProvider).warned, isEmpty);
      expect(events('removed').single, {'id': 's1mods'});
      expect(c.read(toastProvider)?.message, 'S1 Mods removed');
      expect(jsonDecode(PrefsService.getString(PrefsKeys.flaggedAnswered, '{}')), isEmpty);
    });
  });

  test('Cancel in Android\'s dialog: nothing more that session', () {
    fakeAsync((async) {
      start(f: flag(severity: 'remove'));
      async.flushMicrotasks();
      platform.uninstallConfirms = false;
      n().remove();
      async.flushMicrotasks();
      c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
      async.elapse(const Duration(seconds: 2));
      c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
      async.elapse(const Duration(seconds: 5));
      expect(c.read(outsideAppsProvider).warned, hasLength(1));
      expect(due(), isEmpty);
      relock(async);
      expect(due(), ['com.mod.a'], reason: 'remove: the next session');
    });
  });

  test('Review opens Apps on its warnings', () {
    fakeAsync((async) {
      start(apps: const [a, b]);
      async.flushMicrotasks();
      n().review();
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(c.read(appsSectionProvider), AppSection.warned);
      expect(events('action').single, {'action': 'review', 'id': 's1mods', 'count': 2});
      expect(due(), isEmpty);
    });
  });

  test('flaggedPromptPendingProvider: the ids owed a card, none once answered or kept', () {
    fakeAsync((async) {
      start(f: flag(severity: 'remove'));
      async.flushMicrotasks();
      expect(c.read(flaggedPromptPendingProvider), {'s1mods'});
      n().keep();
      expect(c.read(flaggedPromptPendingProvider), isEmpty);
      relock(async);
      expect(c.read(flaggedPromptPendingProvider), isEmpty, reason: 'kept, within 30 days');
    });
  });

  test('flaggedPromptAnsweredProvider: the ids answered this period, kept ones included', () {
    fakeAsync((async) {
      start(f: flag(severity: 'remove'));
      async.flushMicrotasks();
      expect(c.read(flaggedPromptAnsweredProvider), isEmpty);
      n().notNow();
      expect(c.read(flaggedPromptAnsweredProvider), {'s1mods'});
      day = day.add(const Duration(days: 1));
      relock(async);
      expect(c.read(flaggedPromptAnsweredProvider), isEmpty, reason: 'a new session and day');
      n().keep();
      day = day.add(const Duration(days: 2));
      relock(async);
      expect(c.read(flaggedPromptAnsweredProvider), {'s1mods'}, reason: 'kept');
    });
  });

  test('an app Android cannot remove is not asked about', () {
    fakeAsync((async) {
      start(apps: const [InstalledApp(package: 'com.mod.sys', label: 'Sys', signers: [modKey], system: true)]);
      async.flushMicrotasks();
      expect(c.read(outsideAppsProvider).warned, hasLength(1));
      expect(due(), isEmpty);
    });
  });
}
