import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-12-06: the greeting came once per process per rider, so it rarely
/// showed and was never logged. Now: at an unlock after 30 minutes locked,
/// or at the rider's first unlock of the day by the trusted clock.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    TrustedClock.resetForTest();
  });
  tearDown(() {
    PrefsService.resetForTest();
    TrustedClock.resetForTest();
    AnalyticsLogger.instance.monoOverride = null;
  });

  List<Object?> whys() => [for (final e in AnalyticsLogger.instance.recent('greeting', 'shown')) (e['data']! as Map)['why']];

  void run(void Function(FakeAsync async, ProviderContainer c, VehicleNotifier v, void Function(Duration) wait) body, {DateTime? start}) {
    fakeAsync((async) {
      AnalyticsLogger.instance.resetForTest();
      AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
      final t0 = start ?? DateTime(2026, 12, 6, 8);
      TrustedClock.wall = () => t0.add(async.elapsed);
      final c = ProviderContainer();
      c.listen(sessionProvider, (_, _) {});
      c.listen(greetingProvider, (_, _) {});
      final v = c.read(vehicleProvider.notifier)..setConnected(true);
      void wait(Duration d) => async.elapse(d);
      body(async, c, v, wait);
      c.dispose();
    });
  }

  test('the first unlock of the day greets, for three seconds; a short stop does not', () {
    run((async, c, v, wait) {
      v.setLocked(false);
      expect(c.read(greetingProvider), 'Good morning, Owner');
      expect(whys(), ['first_today']);
      wait(GreetingNotifier.showFor);
      expect(c.read(greetingProvider), isNull);
      v.setLocked(true);
      wait(const Duration(minutes: 10));
      v.setLocked(false);
      expect(c.read(greetingProvider), isNull);
      expect(whys(), ['first_today']);
    });
  });

  test('after 30 minutes locked it greets again, and the next day too', () {
    run((async, c, v, wait) {
      v.setLocked(false);
      wait(const Duration(seconds: 5));
      v.setLocked(true);
      wait(GreetingNotifier.lockedLongEnough);
      v.setLocked(false);
      expect(c.read(greetingProvider), startsWith('Good morning'));
      expect(whys(), ['first_today', 'locked_long']);
      expect((AnalyticsLogger.instance.recent('greeting', 'shown').last['data']! as Map)['locked_min'], 30);
      wait(const Duration(seconds: 5));
      // Ridden till 23:50, then a 20-minute stop across midnight: the first
      // unlock of the new day.
      wait(const Duration(hours: 15, minutes: 20));
      v.setLocked(true);
      wait(const Duration(minutes: 20));
      v.setLocked(false);
      expect(whys(), ['first_today', 'locked_long', 'first_today']);
    });
  });

  test('an untrusted clock decides nothing by the day: the first unlock of the run greets, then a long lock, without the hour', () {
    run((async, c, v, wait) {
      TrustedClock.configure(firmwareBuildMs: DateTime(2027).millisecondsSinceEpoch, elapsedRealtimeMs: 0);
      expect(TrustedClock.trusted, isFalse);
      v.setLocked(false);
      expect(c.read(greetingProvider), 'Hello, Owner');
      wait(const Duration(seconds: 5));
      v.setLocked(true);
      wait(const Duration(seconds: 10));
      v.setLocked(false);
      expect(c.read(greetingProvider), isNull, reason: 'once this run, not at every unlock');
      v.setLocked(true);
      wait(const Duration(minutes: 31));
      v.setLocked(false);
      expect(c.read(greetingProvider), 'Hello, Owner');
      expect(whys(), ['first_run', 'locked_long']);
      expect(PrefsService.getString(PrefsKeys.greetedAt, ''), isEmpty, reason: 'no time recorded off a wrong clock');
    });
  });

  test('the pref keeps a few riders, by a hash, never their ids', () {
    run((async, c, v, wait) {
      final n = c.read(greetingProvider.notifier);
      for (var i = 0; i < 12; i++) {
        n.greet(rider: 'rider-namespace-$i');
      }
      final kept = PrefsService.getString(PrefsKeys.greetedAt, '');
      expect(kept.split(','), hasLength(GreetingNotifier.ridersKept));
      expect(kept, isNot(contains('rider-namespace')));
      expect(whys(), hasLength(12));
      n.greet(rider: 'rider-namespace-11');
      expect(whys(), hasLength(12), reason: 'already greeted today');
    });
  });
}
