import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/theme_boot_guard.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> kept(String theme, {String? palette}) async {
  SharedPreferences.setMockInitialValues({});
  await PrefsService.init();
  final choice = ThemeChoice.defaultsFor(themeById(theme));
  (palette == null ? choice : choice.copyWith(palette: palette)).save();
}

/// A boot as `main` does it: the guard first, then a fresh container.
ProviderContainer boot({String? hung, bool themeHandoffPending = false}) {
  ThemeBootGuard.atBoot(hung: hung, themeHandoffPending: themeHandoffPending);
  final c = ProviderContainer();
  c.read(themeBootGuardProvider);
  return c;
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(PrefsService.resetForTest);

  test('a boot on Classic counts nothing against it', () async {
    await kept('classic');
    for (var i = 0; i < ThemeBootGuard.limit + 1; i++) {
      boot().dispose();
    }
    expect(ThemeChoice.load().theme, 'classic');
    expect(AnalyticsLogger.instance.recent('theme', 'set_aside'), isEmpty);
  });

  test('a theme that never lasts a session is set aside: the next boot is Classic, and says so once', () async {
    await kept('apex');
    for (var i = 0; i < ThemeBootGuard.limit; i++) {
      // Killed before it was stable: a hang, a kill, a power cut.
      final c = boot();
      expect(c.read(activeSkinProvider).id, 'apex');
      c.dispose();
    }

    final c = boot();
    addTearDown(c.dispose);
    await Future<void>.delayed(Duration.zero);

    expect(ThemeChoice.load().theme, 'classic');
    expect(c.read(activeSkinProvider).id, 'classic');
    expect(AnalyticsLogger.instance.recent('theme', 'set_aside').single['data'], {'theme': 'apex', 'boots': ThemeBootGuard.limit});
    expect(c.read(toastProvider)?.message, 'Apex stopped working; back on Classic');

    final again = boot();
    addTearDown(again.dispose);
    await Future<void>.delayed(Duration.zero);
    expect(again.read(toastProvider), isNull);
  });

  test("Apex's own palettes are kept for when the rider picks it again", () async {
    await kept('apex', palette: 'apex-light');
    for (var i = 0; i < ThemeBootGuard.limit + 1; i++) {
      boot().dispose();
    }
    expect(ThemeChoice.load().theme, 'classic');
    expect(ThemeChoice.load().switchTo('apex').palette, 'apex-light');
  });

  test('a session the theme lasts in clears the count', () {
    fakeAsync((async) {
      kept('apex');
      async.flushMicrotasks();
      for (var i = 0; i < ThemeBootGuard.limit + 2; i++) {
        final c = boot();
        async.elapse(ThemeBootGuard.stableAfter);
        expect(c.read(activeSkinProvider).id, 'apex', reason: 'boot $i');
        c.dispose();
      }
    });
  });

  test('going to sleep with the theme up clears the count', () async {
    await kept('apex');
    for (var i = 0; i < ThemeBootGuard.limit + 2; i++) {
      final c = boot();
      c.read(sessionProvider.notifier).sleep();
      c.read(themeBootGuardProvider);
      expect(c.read(activeSkinProvider).id, 'apex', reason: 'boot $i');
      c.dispose();
    }
  });

  test('a session the theme failed in proves nothing: it fails often enough, and it is set aside', () {
    fakeAsync((async) {
      kept('apex');
      async.flushMicrotasks();
      for (var i = 0; i < ThemeBootGuard.limit; i++) {
        final c = boot();
        c.read(themeFailureProvider.notifier).fail(c.read(activeSkinProvider), StateError('every time'));
        async.elapse(ThemeBootGuard.stableAfter * 2);
        c.dispose();
      }
      final c = boot();
      expect(c.read(activeSkinProvider).id, 'classic');
      c.dispose();
    });
  });

  test('another theme kept starts its own count', () async {
    await kept('apex');
    for (var i = 0; i < ThemeBootGuard.limit; i++) {
      boot().dispose();
    }
    ThemeChoice.load().switchTo('classic').save();
    boot().dispose();
    ThemeChoice.load().switchTo('apex').save();
    final c = boot();
    addTearDown(c.dispose);
    expect(c.read(activeSkinProvider).id, 'apex');
  });

  test('a companion theme restart does not count as a failed boot', () async {
    await kept('apex');
    for (var i = 0; i < ThemeBootGuard.limit; i++) {
      boot().dispose();
    }

    final c = boot(themeHandoffPending: true);
    addTearDown(c.dispose);
    expect(ThemeChoice.load().theme, 'apex');
    expect(c.read(activeSkinProvider).id, 'apex');
    expect(AnalyticsLogger.instance.recent('theme', 'set_aside'), isEmpty);
  });

  group('a dash that froze and never came back (the Android watchdog)', () {
    test('counts against the theme on screen, however long it had run: twice, and it is set aside', () {
      fakeAsync((async) {
        kept('apex');
        async.flushMicrotasks();
        // A long ride each time, so the boot count is cleared.
        var c = boot();
        async.elapse(ThemeBootGuard.stableAfter);
        c.dispose();
        c = boot(hung: 'apex');
        async.elapse(ThemeBootGuard.stableAfter);
        expect(c.read(activeSkinProvider).id, 'apex');
        c.dispose();
        c = boot(hung: 'apex');
        async.flushMicrotasks();
        expect(c.read(activeSkinProvider).id, 'classic');
        expect(AnalyticsLogger.instance.recent('theme', 'set_aside').single['data'], {'theme': 'apex', 'hangs': ThemeBootGuard.limit});
        c.dispose();
      });
    });

    test('a freeze on Classic, or on a theme no longer kept, counts nothing against the kept one', () async {
      await kept('apex');
      for (var i = 0; i < ThemeBootGuard.limit + 1; i++) {
        final c = boot(hung: i.isEven ? 'classic' : 'test-gone');
        c.read(sessionProvider.notifier).sleep();
        c.read(themeBootGuardProvider);
        expect(c.read(activeSkinProvider).id, 'apex', reason: 'boot $i');
        c.dispose();
      }
    });
  });
}
