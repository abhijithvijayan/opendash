import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/helper_status.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/toast_state.dart';

import '../support/accepted_terms.dart';

void main() {
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    AccessNotifier.debugAskAfterUnlock = true;
  });
  tearDown(() => AccessNotifier.debugAskAfterUnlock = false);

  /// A parked, unlocked scooter. [welcomed] is whether the once-per-install
  /// prompt has been through already (prefs do not persist in tests).
  void access(void Function(FakeAsync async, ProviderContainer c, MockPlatformService platform, AccessNotifier n) body,
      {void Function(MockPlatformService platform)? before, bool locked = false}) {
    fakeAsync((async) {
      final platform = MockPlatformService();
      before?.call(platform);
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
      for (final p in [sessionProvider, toastProvider, appManagerProvider, mockAppProvider, accessProvider]) {
        c.listen(p, (_, _) {});
      }
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked)
        ..setLocked(locked);
      async.flushMicrotasks();
      body(async, c, platform, c.read(accessProvider.notifier));
      c.dispose();
    });
  }

  AccessView view(ProviderContainer c) => c.read(accessProvider);

  test('with everything allowed nothing is asked, and what waited runs at once', () {
    access((async, c, platform, n) {
      expect(view(c).request, isNull);
      expect(view(c).missing, isEmpty);
      var ran = 0;
      n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music], required: {Access.overlay}, then: () => ran++);
      async.flushMicrotasks();
      expect(ran, 1);
      expect(view(c).request, isNull);
    });
  });

  test('after an install everything that is off is put to the rider once, and Allow switches it all on', () {
    access(before: (p) {
      p
        ..overlayAllowed = false
        ..installAllowed = false
        ..notificationAccess = false
        ..usageAccess = false
        ..defaultHome = false
        ..islandBackOn = false
        ..writeSettings = false;
    }, (async, c, platform, n) {
      // A build that carries no helper does not list it.
      final asked = [for (final a in Access.values) if (a != Access.helper) a];
      final request = view(c).request!;
      expect(request.title, 'Set up OpenDash');
      expect(request.accesses, asked);
      expect(view(c).missing, asked);
      n.allow();
      async.flushMicrotasks();
      expect(view(c).request, isNull, reason: 'all granted: nothing left to show');
      expect(view(c).missing, isEmpty);
      expect(AnalyticsLogger.instance.recent('access', 'grant'), hasLength(asked.length));
    });
  });

  group('OpenDash Helper', () {
    void helper(ProviderContainer c, {int installed = -1, bool on = false}) =>
        c.read(helperStatusProvider.notifier).report({'connected': on, 'a11y': on, 'installed': installed, 'bundled': 2});

    test('carried: the island\'s own Back is neither listed nor asked for; Allow installs the helper, then switches it on', () {
      access(before: (p) => p.islandBackOn = false, (async, c, platform, n) {
        helper(c);
        n.review();
        async.flushMicrotasks();
        final request = view(c).request!;
        expect(request.accesses, contains(Access.helper));
        expect(request.accesses, isNot(contains(Access.back)));
        n.allow();
        async.flushMicrotasks();
        expect(platform.helperInstalls, 1);
        expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], contains('helper'));
        // Android starts its service once it is installed and switched on.
        helper(c, installed: 2, on: true);
        n.refresh();
        async.flushMicrotasks();
        expect(view(c).has(Access.helper), isTrue);
      });
    });

    test('installed and current: Allow only switches it on, nothing is installed', () {
      access((async, c, platform, n) {
        helper(c, installed: 2);
        n.review();
        async.flushMicrotasks();
        n.allow();
        async.flushMicrotasks();
        expect(platform.helperInstalls, 0);
      });
    });

    test('an older helper than the one carried is offered again', () {
      access((async, c, platform, n) {
        helper(c, installed: 1, on: true);
        n.refresh();
        async.flushMicrotasks();
        expect(view(c).has(Access.helper), isFalse);
        expect(c.read(helperStatusProvider).needsInstall, isTrue);
      });
    });
  });

  test('not while locked', () {
    access(locked: true, before: (p) => p.overlayAllowed = false, (async, c, platform, n) {
      expect(view(c).request, isNull);
    });
  });

  test('what the command service does not grant stays listed, with the way to Android\'s page', () {
    access(before: (p) {
      p
        ..overlayAllowed = false
        ..grantsRefused = true;
    }, (async, c, platform, n) {
      n.allow();
      async.flushMicrotasks();
      expect(view(c).request, isNotNull);
      expect(view(c).has(Access.overlay), isFalse, reason: 'believed only once Android reports it');
      n.openPage(Access.overlay);
      async.flushMicrotasks();
      expect(platform.overlayScreens, 1);
      expect(c.read(outsideAppProvider)?.id, 'system-access-overlay', reason: 'the island is the way back');
    });
  });

  test('a required access left off stops what waited; an optional one does not, and is not asked for again', () {
    access(before: (p) {
      p
        ..overlayAllowed = false
        ..notificationAccess = false
        ..grantsRefused = true;
    }, (async, c, platform, n) {
      n.done(); // the once-per-install prompt
      var ran = 0;
      n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music], required: {Access.overlay}, then: () => ran++);
      async.flushMicrotasks();
      expect(view(c).request, isNotNull);
      n.done();
      expect(ran, 0);
      expect(c.read(toastProvider)!.message, contains('Show over other apps'));

      platform.overlayAllowed = true;
      n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music], required: {Access.overlay}, then: () => ran++);
      async.flushMicrotasks();
      expect(view(c).request, isNotNull, reason: 'music is still off and has not been asked about in a flow');
      n.done();
      expect(ran, 1, reason: 'CarPlay opens without the music access');
    });
  });

  test('setting off closes the prompt and nothing that waited runs', () {
    access(before: (p) => p.overlayAllowed = false, (async, c, platform, n) {
      expect(view(c).request, isNotNull);
      c.read(vehicleProvider.notifier).setSpeed(20);
      async.elapse(const Duration(seconds: 3));
      expect(view(c).request, isNull);
    });
  });

  group('what counts as turning an access down', () {
    const carplay = [Access.install, Access.overlay, Access.music, Access.front];
    void missing(MockPlatformService p) => p
      ..installAllowed = false
      ..notificationAccess = false;

    test('switching everything off in the set-up prompt, then "Not now" before CarPlay, decides nothing', () {
      access(before: missing, (async, c, platform, n) {
        // After exactly this, CarPlay installed without a word
        // about its music access.
        n.allow(skip: {Access.install, Access.music});
        async.flushMicrotasks();
        expect(view(c).request, isNull);
        var ran = 0;
        n.ask(title: 'Before CarPlay is installed', accesses: carplay, required: {Access.install}, then: () => ran++);
        async.flushMicrotasks();
        expect(view(c).request!.startOff, isEmpty, reason: 'on by default: nothing was turned down in context');
        n.done();
        expect(ran, 0);

        // Install apps is granted through another app's prompt.
        platform.installAllowed = true;
        n.ask(title: 'Before CarPlay is installed', accesses: carplay, required: {Access.install}, then: () => ran++);
        async.flushMicrotasks();
        expect(view(c).request, isNotNull, reason: 'the music access is still to be asked about');
        expect(ran, 0);
      });
    });

    test('switched off with Continue before the app: not asked again, and shown switched off', () {
      access(before: missing, (async, c, platform, n) {
        n.done();
        var ran = 0;
        n.ask(title: 'Before CarPlay is installed', accesses: carplay, required: {Access.install}, then: () => ran++);
        async.flushMicrotasks();
        n.allow(skip: {Access.music});
        async.flushMicrotasks();
        expect(ran, 1);
        expect(platform.notificationAccess, isFalse);

        n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music, Access.front], required: {Access.overlay}, then: () => ran++);
        async.flushMicrotasks();
        expect(ran, 2, reason: 'straight through');
        expect(view(c).request, isNull);

        platform.overlayAllowed = false;
        n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music, Access.front], required: {Access.overlay}, then: () => ran++);
        async.flushMicrotasks();
        expect(view(c).request!.startOff, {Access.music}, reason: 'up for another reason: the earlier choice shows');
      });
    });

    test('"Not now" where the app can go ahead: it goes ahead, and is not asked again this session', () {
      access(before: (p) => p.notificationAccess = false, (async, c, platform, n) {
        n.done();
        var ran = 0;
        n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music], required: {Access.overlay}, then: () => ran++);
        async.flushMicrotasks();
        n.done();
        expect(ran, 1);
        n.ask(title: 'Before CarPlay opens', accesses: const [Access.overlay, Access.music], required: {Access.overlay}, then: () => ran++);
        async.flushMicrotasks();
        expect(ran, 2);
        expect(view(c).request, isNull);
      });
    });

    // Seen on a scooter: "Not now" to music before Android Auto, then
    // CarPlay opened three seconds later with no prompt at all, music still
    // off.
    test('"Not now" before one app is not an answer for another', () {
      access(before: (p) => p.notificationAccess = false, (async, c, platform, n) {
        n.done();
        var auto = 0, carplay = 0;
        void askAuto(String title) => n.ask(
            title: title, scope: 'android-auto', accesses: const [Access.install, Access.overlay, Access.music], required: {Access.install}, then: () => auto++);
        void askCarplay() => n.ask(
            title: 'Before CarPlay opens', scope: 'carplay', accesses: const [Access.overlay, Access.music], required: {Access.overlay}, then: () => carplay++);

        askAuto('Before Android Auto is installed');
        async.flushMicrotasks();
        expect(view(c).request!.scope, 'android-auto');
        n.done();
        expect(auto, 1);

        askCarplay();
        async.flushMicrotasks();
        expect(view(c).request, isNotNull, reason: 'CarPlay has not been asked about its music access');
        expect(carplay, 0);
        expect(view(c).request!.title, 'Before CarPlay opens');
        n.done();
        expect(carplay, 1);

        // Each app's own "Not now" holds for that app, whichever of its
        // prompts comes next, until the next start.
        askAuto('Before Android Auto opens');
        askCarplay();
        async.flushMicrotasks();
        expect(view(c).request, isNull);
        expect((auto, carplay), (2, 2));

        // The review still lists it.
        n.review();
        async.flushMicrotasks();
        expect(view(c).request!.accesses, contains(Access.music));
        n.done();
      });
    });
  });

  group("the island's Back after a force-stop", () {
    // Android drops an accessibility service when its app is force-stopped,
    // and the companion app force-stops OpenDash to restart it, install,
    // hand over a theme and pull a report (seen on the emulator: the
    // setting read null afterwards).
    Future<void> prefs(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.accessWelcomed: true, ...values});
      await PrefsService.init();
    }

    tearDown(PrefsService.resetForTest);

    // 2026-12-14, a Gen 3 after a memory crash: Android kept both services
    // listed as "Not working". The rider had them on; putting them back
    // needs no question.
    test('once it was on and is found off, it is put back without a question', () async {
      await prefs({PrefsKeys.islandBackWanted: true});
      access(before: (p) => p.islandBackOn = false, (async, c, platform, n) {
        async.flushMicrotasks();
        expect(platform.islandBackOn, isTrue);
        expect(view(c).request, isNull);
        expect(_data(AnalyticsLogger.instance.recent('access', 'repair').single), {'access': 'back', 'sent': true, 'on': true});
      });
    });

    // On the emulator after a crash dialog: Android also dropped the home
    // app, and its prompt held the repair back.
    test('repaired under the home prompt too', () async {
      await prefs({PrefsKeys.islandBackWanted: true});
      access(before: (p) => p
        ..islandBackOn = false
        ..defaultHome = false, (async, c, platform, n) {
        async.flushMicrotasks();
        expect(platform.islandBackOn, isTrue);
        expect(view(c).request!.title, 'OpenDash is not the home app');
      });
    });

    test('where the quiet repair cannot put it back, it is asked about, and Continue puts it back', () async {
      await prefs({PrefsKeys.islandBackWanted: true});
      access(before: (p) => p
        ..islandBackOn = false
        ..grantsRefused = true, (async, c, platform, n) {
        async.flushMicrotasks();
        platform.grantsRefused = false;
        final request = view(c).request!;
        expect(request.title, "The island's Back button went off");
        expect(request.accesses, [Access.back]);
        n.allow();
        async.flushMicrotasks();
        expect(platform.islandBackOn, isTrue);
        expect(view(c).request, isNull);
      });
    });

    test('never on: not asked', () async {
      await prefs({});
      access(before: (p) => p.islandBackOn = false, (async, c, platform, n) {
        expect(view(c).request, isNull);
      });
    });

    test('seen on, it is remembered', () async {
      await prefs({});
      access((async, c, platform, n) {
        expect(n.backWanted, isTrue);
        expect(PrefsService.getBool(PrefsKeys.islandBackWanted, false), isTrue);
      });
    });

    test('switched off in that prompt, it is not asked about again', () async {
      await prefs({PrefsKeys.islandBackWanted: true});
      access(before: (p) => p
        ..islandBackOn = false
        ..grantsRefused = true, (async, c, platform, n) {
        async.flushMicrotasks();
        platform.grantsRefused = false;
        n.allow(skip: {Access.back});
        async.flushMicrotasks();
        expect(platform.islandBackOn, isFalse);
        expect(n.backWanted, isFalse);
        expect(PrefsService.getBool(PrefsKeys.islandBackWanted, false), isFalse);
      });
    });
  });

  group('OpenDash Helper offered by itself', () {
    // A beta rider updated through OpenDash's own updater and never got the
    // helper: it was offered once ever, only at an unlock, after the home
    // and Back prompts, and before Kotlin had said a helper was carried.
    var now = DateTime(2026, 12, 2, 10);
    setUp(() {
      TrustedClock.resetForTest();
      now = DateTime(2026, 12, 2, 10);
      TrustedClock.wall = () => now;
    });
    tearDown(() {
      TrustedClock.resetForTest();
      PrefsService.resetForTest();
    });

    Future<void> prefs(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.accessWelcomed: true, ...values});
      await PrefsService.init();
    }

    void report(ProviderContainer c, {int installed = -1, int bundled = 2, bool on = false, bool running = false}) =>
        c.read(helperStatusProvider.notifier).report({'connected': on, 'a11y': on, 'running': running, 'installed': installed, 'bundled': bundled});

    /// One start of OpenDash on a parked, unlocked scooter: Kotlin reports
    /// the helper after the first frame.
    void start(FakeAsync async, void Function(ProviderContainer c, MockPlatformService platform, AccessNotifier n) body,
        {int installed = -1, int bundled = 2, VehicleState vehicle = VehicleState.parked, void Function(MockPlatformService p)? before}) {
      final platform = MockPlatformService();
      before?.call(platform);
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
      for (final p in [sessionProvider, toastProvider, appManagerProvider, mockAppProvider, accessProvider]) {
        c.listen(p, (_, _) {});
      }
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(vehicle)
        ..setLocked(false);
      async.flushMicrotasks();
      report(c, installed: installed, bundled: bundled);
      async.flushMicrotasks();
      body(c, platform, c.read(accessProvider.notifier));
      c.dispose();
    }

    void relock(FakeAsync async, ProviderContainer c) {
      c.read(vehicleProvider.notifier).setLocked(true);
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setLocked(false);
      async.flushMicrotasks();
    }

    test('the beta rider: offered once, "Not now" from an older build, a newer helper is offered again', () async {
      await prefs({'helper.offered': true});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          final request = view(c).request!;
          expect(request.title, 'Add Dashboard and Back over every app');
          expect(request.accesses, [Access.helper]);
          expect(AnalyticsLogger.instance.recent('access', 'helper_offer').single['data'], containsPair('why', 'first'));
          n.allow();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 1, reason: "through Android's confirmation");
        });
      });
    });

    test('after an update, already unlocked and parked: offered when the helper reports, no unlock needed', () async {
      await prefs({PrefsKeys.helperWanted: true});
      fakeAsync((async) {
        start(installed: 1, async, (c, platform, n) {
          expect(view(c).request!.title, 'Update OpenDash Helper');
          n.allow();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 1);
          expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], contains('helper'));
        });
      });
    });

    // 2026-12-14, a Gen 3 after a memory crash: the helper was listed as
    // "Not working". The rider had it on: put back without a question.
    test('on before and found off: put back quietly, and nothing is asked while it comes back', () async {
      await prefs({PrefsKeys.helperWanted: true});
      fakeAsync((async) {
        start(installed: 2, async, (c, platform, n) {
          async.flushMicrotasks();
          expect(_data(AnalyticsLogger.instance.recent('access', 'repair').single), containsPair('access', 'helper'));
          expect(view(c).request, isNull);
          async.elapse(const Duration(seconds: 2));
          report(c, installed: 2, on: true);
          async.elapse(AccessNotifier.repairSettles);
          expect(view(c).request, isNull);
        });
      });
    });

    test('put back quietly but still off: asked about, once', () async {
      await prefs({PrefsKeys.helperWanted: true});
      fakeAsync((async) {
        start(installed: 2, async, (c, platform, n) {
          async.flushMicrotasks();
          expect(view(c).request, isNull);
          async.elapse(AccessNotifier.repairSettles);
          expect(view(c).request!.title, 'Dashboard and Back over apps went off');
          expect(AnalyticsLogger.instance.recent('access', 'repair'), hasLength(1));
        });
      });
    });

    test('offers the helper when stopped speed settles after the parked state arrives', () async {
      await prefs({});
      final previous = RidingLockout.settle;
      RidingLockout.settle = RidingLockout.settleOnScooter;
      addTearDown(() => RidingLockout.settle = previous);
      fakeAsync((async) {
        start(vehicle: VehicleState.ready, async, (c, platform, n) {
          final v = c.read(vehicleProvider.notifier);
          v.setSpeed(10);
          async.flushMicrotasks();
          v.setSpeed(0);
          v.setVehicleState(VehicleState.parked);
          async.flushMicrotasks();
          expect(view(c).request, isNull);
          async.elapse(RidingLockout.settle);
          expect(view(c).request?.accesses, [Access.helper]);
        });
      });
    });

    test('not in READY: offered when the scooter is parked again', () async {
      await prefs({});
      fakeAsync((async) {
        start(vehicle: VehicleState.ready, async, (c, platform, n) {
          expect(view(c).request, isNull);
          c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
          async.flushMicrotasks();
          expect(view(c).request!.accesses, [Access.helper]);
        });
      });
    });

    test('"Not now" holds until the next start, then for a week, the second time until a newer helper', () async {
      await prefs({});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          expect(view(c).request, isNotNull);
          n.done();
          async.flushMicrotasks();
          expect(view(c).request, isNull);
          relock(async, c);
          expect(view(c).request, isNull, reason: 'held this start');
          expect(AnalyticsLogger.instance.recent('access', 'helper_declined').single['data'], containsPair('until', 'days'));
        });
        start(async, (c, platform, n) => expect(view(c).request, isNull, reason: 'held for a week'));
        now = now.add(const Duration(days: 8));
        start(async, (c, platform, n) {
          expect(view(c).request, isNotNull, reason: 'a week on, once more');
          n.done();
          async.flushMicrotasks();
        });
        now = now.add(const Duration(days: 30));
        start(async, (c, platform, n) => expect(view(c).request, isNull, reason: 'twice: until a newer helper'));
        start(bundled: 3, async, (c, platform, n) => expect(view(c).request!.title, 'Add Dashboard and Back over every app'));
      });
    });

    test('switched off and Continue: not offered again until a newer helper', () async {
      await prefs({});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          n.allow(skip: {Access.helper});
          async.flushMicrotasks();
          expect(platform.helperInstalls, 0);
          expect(view(c).request, isNull);
        });
        now = now.add(const Duration(days: 30));
        start(async, (c, platform, n) => expect(view(c).request, isNull));
        start(bundled: 3, async, (c, platform, n) => expect(view(c).request, isNotNull));
      });
    });

    test('after the home app prompt in the same start, not starved behind it', () async {
      await prefs({});
      fakeAsync((async) {
        start(before: (p) => p.defaultHome = false, async, (c, platform, n) {
          expect(view(c).request!.title, 'OpenDash is not the home app');
          n.done();
          async.flushMicrotasks();
          expect(view(c).request!.title, 'Add Dashboard and Back over every app');
        });
      });
    });

    test('on, it is remembered and a "Not now" from before is forgotten', () async {
      await prefs({PrefsKeys.helperDeclinedVersion: 2, PrefsKeys.helperRefused: true});
      fakeAsync((async) {
        start(installed: 2, async, (c, platform, n) {
          report(c, installed: 2, on: true);
          async.flushMicrotasks();
          expect(PrefsService.getBool(PrefsKeys.helperWanted, false), isTrue);
          expect(PrefsService.getInt(PrefsKeys.helperDeclinedVersion, -1), -1);
        });
      });
    });

    test('Settings → Updates: installs, or only switches it on, whatever was said to the prompt', () async {
      await prefs({PrefsKeys.helperDeclinedVersion: 2, PrefsKeys.helperRefused: true});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          expect(view(c).request, isNull);
          n.setUpHelper();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 1);
          expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], ['helper']);
        });
        start(installed: 2, async, (c, platform, n) {
          n.setUpHelper();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 0, reason: 'current: only its accessibility switch');
        });
        start(installed: 2, before: (p) => p.grantsRefused = true, async, (c, platform, n) {
          n.setUpHelper();
          async.flushMicrotasks();
          expect(platform.systemPages, contains('accessibility'), reason: "not switched on: Android's own page");
        });
      });
    });

    // 2026-12-15, a Gen 3 rider: Turn on did nothing. The command said
    // it was done, so Android's page was never opened, and the helper never
    // answered. Now the helper is given a few seconds, then the page opens.
    test('Settings → Updates: switched on but the helper does not answer, Android\'s page opens', () async {
      await prefs({});
      fakeAsync((async) {
        start(installed: 2, async, (c, platform, n) {
          n.setUpHelper();
          async.flushMicrotasks();
          expect(platform.systemPages, isEmpty, reason: 'it may still be coming');
          async.elapse(AccessNotifier.repairSettles);
          expect(platform.systemPages, contains('accessibility'));
        });
      });
    });

    test('Settings → Updates: the helper answers in time, no page', () async {
      await prefs({});
      fakeAsync((async) {
        start(installed: 2, async, (c, platform, n) {
          n.setUpHelper();
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 2));
          report(c, installed: 2, on: true);
          async.elapse(AccessNotifier.repairSettles);
          expect(platform.systemPages, isEmpty);
        });
      });
    });

    // The same rider: Android had the helper on and working, OpenDash's link
    // to it never came up, and OpenDash said it went off, and kept saying it
    // after he switched it on by hand.
    test('Android says the helper runs: not "went off", whatever the link says', () async {
      await prefs({PrefsKeys.helperWanted: true});
      fakeAsync((async) {
        start(installed: 2, async, (c, platform, n) {
          async.elapse(AccessNotifier.repairSettles);
          expect(view(c).request!.title, 'Dashboard and Back over apps went off');
          report(c, installed: 2, running: true);
          async.flushMicrotasks();
          expect(view(c).request, isNull, reason: 'the prompt goes by itself');
          expect(view(c).has(Access.helper), isTrue);
        });
      });
    });

    test('Settings → Updates does nothing while locked', () async {
      await prefs({PrefsKeys.helperRefused: true, PrefsKeys.helperDeclinedVersion: 2});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          c.read(vehicleProvider.notifier).setLocked(true);
          async.flushMicrotasks();
          n.setUpHelper();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 0);
        });
      });
    });

    test('Settings → Updates opens Accessibility after install when command grant is refused', () async {
      await prefs({});
      fakeAsync((async) {
        start(
          before: (p) => p.grantsRefused = true,
          async,
          (c, platform, n) {
            platform.onInstallHelper = () async {
              report(c, installed: 2, bundled: 2, on: false);
              return HelperInstall.installed;
            };
            n.setUpHelper();
            async.flushMicrotasks();
            expect(platform.helperInstalls, 1);
            expect(platform.systemPages, contains('accessibility'));
          },
        );
      });
    });

    test('openPage for missing helper installs without leaving an outside system flow', () async {
      await prefs({});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          n.openPage(Access.helper);
          async.flushMicrotasks();
          expect(platform.helperInstalls, 1);
          expect(c.read(outsideAppProvider), isNull);
        });
      });
    });

    // The scooter, 2026-12-05: Android's confirmation hid behind the
    // dashboard and never answered. The prompt stayed "Setting up…" and some
    // 40 taps on Allow and on Settings → Updates did nothing.
    test('an install Android never answers ends, and the next tap asks again', () async {
      await prefs({});
      fakeAsync((async) {
        start(before: (p) => p.neverAnswer = true, async, (c, platform, n) {
          expect(view(c).request!.title, 'Add Dashboard and Back over every app');
          n.allow();
          async.flushMicrotasks();
          expect(view(c).busy, isTrue);
          expect(platform.helperInstalls, 1);

          n.allow();
          n.openPage(Access.helper);
          n.setUpHelper();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 1, reason: 'a second tap while it is handed over is not sent');

          async.elapse(AccessNotifier.helperInstallWaits);
          expect(view(c).busy, isFalse);
          expect(view(c).failed, {Access.helper});
          expect(view(c).helperInstall, HelperInstall.waiting);
          expect(AnalyticsLogger.instance.recent('access', 'helper_install').last['data'], containsPair('result', 'waiting'));

          platform.neverAnswer = false;
          n.allow();
          async.flushMicrotasks();
          expect(platform.helperInstalls, 2);
          expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], ['helper']);
        });
      });
    });

    test('Settings → Updates: a confirmation left without an answer is told, and Install brings it back', () async {
      await prefs({});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          n.done();
          async.flushMicrotasks();
          platform.onInstallHelper = () async => HelperInstall.waiting;
          n.setUpHelper(retry: 'Update');
          async.flushMicrotasks();
          expect(platform.helperInstalls, 1);
          expect(c.read(toastProvider)!.message, 'Install screen closed. Tap Update to reopen');
          expect(AnalyticsLogger.instance.recent('access', 'grant'), isEmpty);

          platform.onInstallHelper = null;
          n.setUpHelper(retry: 'Update');
          async.flushMicrotasks();
          expect(platform.helperInstalls, 2);
          expect([for (final e in AnalyticsLogger.instance.recent('access', 'grant')) (e['data']! as Map)['access']], ['helper']);
        });
      });
    });

    test('Settings → Updates: a cancel at Android\'s screen is the rider\'s answer, said nothing about', () async {
      await prefs({});
      fakeAsync((async) {
        start(async, (c, platform, n) {
          n.done();
          async.flushMicrotasks();
          final before = c.read(toastProvider);
          platform.onInstallHelper = () async => HelperInstall.cancelled;
          n.setUpHelper();
          async.flushMicrotasks();
          expect(c.read(toastProvider), before);
          platform.onInstallHelper = () async => HelperInstall.refused;
          n.setUpHelper();
          async.flushMicrotasks();
          expect(c.read(toastProvider)!.message, 'Helper not installed. Tap Install to retry');
        });
      });
    });

    test('Kotlin\'s answers reach Dart by name', () {
      for (final h in HelperInstall.values) {
        expect(HelperInstall.of(h.name), h);
      }
      expect(HelperInstall.of(null), HelperInstall.failed);
      expect(HelperInstall.of(true), HelperInstall.failed);
    });
  });
}

Map<String, Object?> _data(Map<String, Object?> e) => (e['data'] as Map).cast<String, Object?>();
