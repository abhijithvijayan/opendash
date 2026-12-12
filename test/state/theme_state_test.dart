import 'package:fake_async/fake_async.dart';
import 'package:material_ui/material_ui.dart' show TimeOfDay;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/sun_times.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // The suite's noon (flutter_test_config.dart), put back after a test pins
  // its own: the wall clock made later tests fail after sunset.
  final suiteClock = AutoThemeScheduler.clock;
  group('AutoDarkMode modes', () {
    test('defaults to time-based and keeps the enabled shorthand', () {
      const d = AutoDarkMode();
      expect(d.mode, AutoThemeMode.timeBased);
      expect(d.enabled, isTrue);
      expect(d.copyWith(mode: AutoThemeMode.off).enabled, isFalse);
      expect(d.ambientLightThreshold, 40);
      expect(d.ambientDarkThreshold, 25);
      expect(const AutoDarkMode(mode: AutoThemeMode.ambientSensor).enabled, isTrue);
    });

    test('setEnabled maps onto time-based and off', () {
      final c = ProviderContainer();
      final n = c.read(autoDarkModeProvider.notifier);
      n.setEnabled(true);
      expect(c.read(autoDarkModeProvider).mode, AutoThemeMode.timeBased);
      n.setMode(AutoThemeMode.ambientSensor);
      expect(c.read(autoDarkModeProvider).mode, AutoThemeMode.ambientSensor);
      n.setEnabled(false);
      expect(c.read(autoDarkModeProvider).mode, AutoThemeMode.off);
      c.dispose();
    });

    test('JSON carries the mode and reads the legacy enabled flag', () {
      expect(const AutoDarkMode(mode: AutoThemeMode.ambientSensor).toJson()['mode'], 'ambientSensor');
      expect(AutoDarkMode.fromJsonObject({'enabled': true, 'darkAfter': '18:30', 'lightAfter': '06:30'}).mode, AutoThemeMode.timeBased);
      // While no light reading is acted on, a saved sensor choice reads as
      // the schedule it falls back to, and is not offered.
      expect(AutoDarkMode.fromJsonObject({'mode': 'ambientSensor', 'darkAfter': '18:30', 'lightAfter': '06:30'}).mode, AutoThemeMode.timeBased);
      expect(AutoThemeMode.offered, [AutoThemeMode.off, AutoThemeMode.timeBased]);
      VehicleData.actOnAmbient = true;
      addTearDown(() => VehicleData.actOnAmbient = false);
      expect(AutoDarkMode.fromJsonObject({'mode': 'ambientSensor', 'darkAfter': '18:30', 'lightAfter': '06:30'}).mode, AutoThemeMode.ambientSensor);
      expect(AutoThemeMode.offered, AutoThemeMode.values);
      expect(AutoDarkMode.fromJsonObject({'mode': 'sideways', 'darkAfter': '18:30', 'lightAfter': '06:30'}).mode, AutoThemeMode.off);
    });
  });

  group('ambient sensor auto theme', () {
    late ProviderContainer c;
    late AutoThemeScheduler s;

    // The sensor path, kept for a scooter with a real sensor.
    setUp(() => VehicleData.actOnAmbient = true);
    tearDown(() => VehicleData.actOnAmbient = false);

    setUp(() {
      // Pin the clock so time-based evaluation is deterministic
      // (previously the test depended on wall-clock hour and flaked in the
      // small hours of the morning).
      AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 22, 0);
      c = ProviderContainer();
      c.read(themeProvider.notifier).setTheme(DashTheme.ember);
      c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.ambientSensor);
      s = c.read(autoThemeProvider.notifier);
    });

    tearDown(() {
      c.dispose();
      AutoThemeScheduler.clock = suiteClock;
    });

    test('crossing 40% switches to light, falling below 25% switches back', () {
      s.evaluateAmbient(24);
      s.evaluateAmbient(39);
      expect(c.read(themeProvider), DashTheme.ember, reason: 'inside the hysteresis band');
      s.evaluateAmbient(41);
      expect(c.read(themeProvider), DashTheme.light);
      s.evaluateAmbient(26);
      expect(c.read(themeProvider), DashTheme.light, reason: 'inside the hysteresis band');
      s.evaluateAmbient(24);
      expect(c.read(themeProvider), DashTheme.ember);
    });

    test('does not flap between 25 and 40', () {
      s.evaluateAmbient(24);
      for (final a in [30, 38, 26, 35, 39]) {
        s.evaluateAmbient(a);
        expect(c.read(themeProvider), DashTheme.ember);
      }
      s.evaluateAmbient(45);
      for (final a in [38, 27, 33, 26]) {
        s.evaluateAmbient(a);
        expect(c.read(themeProvider), DashTheme.light);
      }
    });

    test('follows the vehicle ambient sensor', () {
      final v = c.read(vehicleProvider.notifier);
      v.setAmbient(80);
      expect(c.read(themeProvider), DashTheme.light);
      v.setAmbient(10);
      expect(c.read(themeProvider), DashTheme.ember);
    });

    test('a sensor that only echoes the screen brightness: the schedule decides', () {
      final v = c.read(vehicleProvider.notifier);
      AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 12, 0);
      v.setAmbient(5);
      expect(c.read(themeProvider), DashTheme.ember, reason: 'a proven reading of 5 is dark');
      v.setAmbientUsable(false);
      expect(c.read(themeProvider), DashTheme.light, reason: 'noon is light hours, whatever the echo says');
      AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 22, 0);
      v.setAmbientUsable(true);
      v.setAmbient(90);
      expect(c.read(themeProvider), DashTheme.light);
      v.setAmbientUsable(false);
      expect(c.read(themeProvider), DashTheme.ember, reason: '22:00 is dark hours');
    });

    test('time-based mode ignores the sensor and the clock still works', () {
      c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.timeBased);
      s.evaluateAmbient(90);
      expect(c.read(themeProvider), DashTheme.ember);
      s.evaluate(const TimeOfDay(hour: 12, minute: 0));
      expect(c.read(themeProvider), DashTheme.light);
      c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.off);
      s.evaluateAmbient(5);
      expect(c.read(themeProvider), DashTheme.light, reason: 'off never switches');
    });
  });

  group('a theme picked by hand', () {
    late ProviderContainer c;
    AutoThemeScheduler s() => c.read(autoThemeProvider.notifier);
    TimeOfDay at(int h, [int m = 0]) => TimeOfDay(hour: h, minute: m);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
      AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 22, 0);
      c = ProviderContainer();
      c.read(themeProvider.notifier).setTheme(DashTheme.ember);
      c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.timeBased);
      s().evaluate(at(22));
    });

    tearDown(() {
      c.dispose();
      PrefsService.resetForTest();
      AutoThemeScheduler.clock = suiteClock;
    });

    test('waits with the motor on, in reverse or in park assist, and switches at the stop', () {
      final v = c.read(vehicleProvider.notifier);
      for (final hold in <void Function(bool)>[
        (on) => v.setVehicleState(on ? VehicleState.ready : VehicleState.parked),
        (on) => v.debugSetMotion(reverse: on),
        (on) => v.debugSetMotion(parkAssist: on),
      ]) {
        AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 22, 0);
        s().evaluate(at(22));
        expect(c.read(themeProvider), DashTheme.ember);
        hold(true);
        AutoThemeScheduler.clock = () => DateTime(2026, 1, 2, 7, 0);
        s().evaluate(at(7));
        expect(c.read(themeProvider), DashTheme.ember, reason: 'no switch under the rider');
        hold(false);
        expect(c.read(themeProvider), DashTheme.light, reason: 'the stop brings the switch');
      }
    });

    test('a change to the auto setting applies at once, even riding', () {
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
      AutoThemeScheduler.clock = () => DateTime(2026, 1, 1, 12, 0);
      c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.off);
      c.read(autoDarkModeProvider.notifier).setMode(AutoThemeMode.timeBased);
      expect(c.read(themeProvider), DashTheme.light);
    });

    test('holds through the minutes that follow, until the schedule next switches', () {
      c.read(themeProvider.notifier).setTheme(DashTheme.light);
      for (final t in [at(22, 1), at(22, 2), at(23, 30), at(3)]) {
        s().evaluate(t);
        expect(c.read(themeProvider), DashTheme.light, reason: 'picked at night, still night at $t');
      }
      s().evaluate(at(7));
      expect(c.read(themeProvider), DashTheme.light, reason: 'morning: light by the schedule too');
      s().evaluate(at(22));
      expect(c.read(themeProvider), DashTheme.ember, reason: 'the next evening the schedule takes over again');
    });

    test('a dark theme picked by day holds until evening, then light the next morning', () {
      s().evaluate(at(12));
      expect(c.read(themeProvider), DashTheme.light);
      c.read(themeProvider.notifier).setTheme(DashTheme.dark);
      s().evaluate(at(12, 1));
      s().evaluate(at(17));
      expect(c.read(themeProvider), DashTheme.dark);
      s().evaluate(at(22));
      s().evaluate(at(7));
      expect(c.read(themeProvider), DashTheme.light);
    });

    test('the light theme the rider last picked is the one restored at sunrise', () {
      s().evaluate(at(12));
      expect(c.read(themeProvider), DashTheme.light);
      // The rider prefers the high-contrast light theme over stock Light.
      c.read(themeProvider.notifier).setTheme(DashTheme.glacierLight);
      // Evening falls back to the last dark theme (Ember, from setUp)...
      s().evaluate(at(22));
      expect(c.read(themeProvider), DashTheme.ember);
      // ...and the next morning restores their light choice, not stock Light.
      s().evaluate(at(7));
      expect(c.read(themeProvider), DashTheme.glacierLight);
    });

    test('holds across a restart in the same stretch of the schedule', () async {
      c.read(themeProvider.notifier).setTheme(DashTheme.light);
      c.dispose();
      c = ProviderContainer();
      c.read(autoThemeProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(themeProvider), DashTheme.light, reason: 'still night: the pick stands');
      s().evaluate(at(22, 5));
      expect(c.read(themeProvider), DashTheme.light);
    });

    test('a sunrise or sunset that passed while off ends the pick', () async {
      c.read(themeProvider.notifier).setTheme(DashTheme.light);
      c.dispose();
      AutoThemeScheduler.clock = () => DateTime(2026, 1, 2, 22, 0);
      c = ProviderContainer();
      c.read(autoThemeProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(themeProvider), DashTheme.ember, reason: 'off through the next morning: the schedule decides');
    });

    test('a day style picked at night is shown for a moment, then waits for the morning', () {
      fakeAsync((async) {
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
        async.flushTimers(flushPeriodicTimers: false);
        expect(c.read(dayNightStylesProvider).day, DashTheme.glacierLight);
        expect(c.read(themeProvider), DashTheme.ember, reason: 'shown for ${DayNightStyles.previewFor.inSeconds} s, then night again');
        s().evaluate(at(7));
        expect(c.read(themeProvider), DashTheme.glacierLight);
      });
    });

    test('the picked style is on screen while it is shown', () {
      fakeAsync((async) {
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
        async.elapse(const Duration(seconds: 1));
        expect(c.read(themeProvider), DashTheme.glacierLight, reason: 'seen, not only saved for later');
        async.elapse(DayNightStyles.previewFor);
        expect(c.read(themeProvider), DashTheme.ember);
      });
    });

    test('a day style picked at night counts down 15 s on screen, with no toast', () {
      fakeAsync((async) {
        c.read(toastProvider.notifier).dismiss();
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
        expect(DayNightStyles.previewFor, const Duration(seconds: 15));
        expect(c.read(toastProvider), isNull, reason: 'the preview bar says it; no toast on top');
        var p = c.read(stylePreviewProvider)!;
        expect((p.style, p.returning, p.secondsLeft), (DashTheme.glacierLight, 'Dark', 15));
        async.elapse(const Duration(seconds: 3));
        expect(c.read(stylePreviewProvider)!.secondsLeft, 12);
        async.elapse(const Duration(seconds: 11));
        p = c.read(stylePreviewProvider)!;
        expect(p.secondsLeft, 1);
        expect(c.read(themeProvider), DashTheme.glacierLight);
        async.elapse(const Duration(seconds: 1));
        expect(c.read(stylePreviewProvider), isNull);
        expect(c.read(themeProvider), DashTheme.ember);
        expect(c.read(toastProvider), isNull, reason: 'the bar already counted Dark back in');
      });
    });

    test('a night style picked during a day preview is on screen at once, with one toast', () {
      fakeAsync((async) {
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
        async.elapse(const Duration(seconds: 2));
        c.read(dayNightStylesProvider.notifier).setNight(DashTheme.midnight);
        expect(c.read(stylePreviewProvider), isNull);
        expect(c.read(themeProvider), DashTheme.midnight);
        expect(c.read(toastProvider)?.message, 'Style: Midnight');
        async.elapse(const Duration(seconds: 20));
        expect(c.read(themeProvider), DashTheme.midnight);
      });
    });

    test('ending a preview now, or locking, puts the night style back at once', () {
      fakeAsync((async) {
        c.read(vehicleProvider.notifier).setLocked(false);
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
        async.elapse(const Duration(seconds: 2));
        c.read(stylePreviewProvider.notifier).end('rider');
        expect(c.read(themeProvider), DashTheme.ember);
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.light);
        expect(c.read(themeProvider), DashTheme.light);
        c.read(vehicleProvider.notifier).setLocked(true);
        expect(c.read(stylePreviewProvider), isNull);
        expect(c.read(themeProvider), DashTheme.ember);
      });
    });

    test('a style tap gives one toast at most', () {
      fakeAsync((async) {
        final shown = <String>[];
        c.listen(toastProvider, (_, t) {
          if (t != null) shown.add(t.message);
        });
        c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
        expect(shown, isEmpty, reason: 'a preview: the bar, no toast');
        async.elapse(const Duration(seconds: 16));
        expect(shown, isEmpty);
        c.read(dayNightStylesProvider.notifier).setNight(DashTheme.midnight);
        expect(shown, ['Style: Midnight']);
        shown.clear();
        c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.light, source: 'test');
        expect(shown, ['Appearance: Light']);
        shown.clear();
        c.read(dayNightStylesProvider.notifier).setAppearance(Appearance.auto, source: 'test');
        expect(shown, ['Appearance: Auto']);
      });
    });

    test('a night style picked at night is on screen at once', () {
      c.read(dayNightStylesProvider.notifier).setNight(DashTheme.midnight);
      expect(c.read(themeProvider), DashTheme.midnight);
      s().evaluate(at(7));
      s().evaluate(at(22));
      expect(c.read(themeProvider), DashTheme.midnight);
    });

    test('a light style is never a night style, nor a dark one a day style', () {
      c.read(dayNightStylesProvider.notifier).setNight(DashTheme.light);
      c.read(dayNightStylesProvider.notifier).setDay(DashTheme.dark);
      expect(c.read(dayNightStylesProvider).night, DashTheme.ember);
      expect(c.read(dayNightStylesProvider).day, DashTheme.light);
    });

    test('both choices survive a restart', () async {
      c.read(dayNightStylesProvider.notifier).setDay(DashTheme.glacierLight);
      c.read(dayNightStylesProvider.notifier).setNight(DashTheme.carbonGt);
      c.dispose();
      c = ProviderContainer();
      expect(c.read(dayNightStylesProvider).day, DashTheme.glacierLight);
      expect(c.read(dayNightStylesProvider).night, DashTheme.carbonGt);
    });

    test('sunset to sunrise: the scooter\'s times, 06:00 and 18:00 until it sends them, the rider\'s own once set', () {
      const auto = AutoDarkMode();
      expect(auto.followSun, isTrue);
      final none = AutoThemeScheduler.bounds(auto, const SunTimes());
      expect((none.light, none.dark), (const TimeOfDay(hour: 6, minute: 0), const TimeOfDay(hour: 18, minute: 0)));
      final sun = AutoThemeScheduler.bounds(auto, SunTimes.parse('2026-12-02 06:31:00', '2026-12-02 17:52:00'));
      expect((sun.light, sun.dark), (const TimeOfDay(hour: 6, minute: 31), const TimeOfDay(hour: 17, minute: 52)));
      expect(AutoThemeScheduler.isLightHours(const TimeOfDay(hour: 17, minute: 55), sun), isFalse, reason: 'after sunset, before the old 18:30');
      final own = AutoThemeScheduler.bounds(auto.copyWith(followSun: false), SunTimes.parse('2026-12-02 06:31:00', '2026-12-02 17:52:00'));
      expect((own.light, own.dark), (auto.lightAfter, auto.darkAfter));
    });

    test('saved before the sun was the schedule: untouched times become the sun, changed ones stay', () {
      expect(AutoDarkMode.fromJsonObject({'mode': 'timeBased', 'darkAfter': '18:30', 'lightAfter': '06:30'}).followSun, isTrue);
      expect(AutoDarkMode.fromJsonObject({'mode': 'timeBased', 'darkAfter': '20:00', 'lightAfter': '06:30'}).followSun, isFalse);
      expect(AutoDarkMode.fromJsonObject({'mode': 'timeBased', 'darkAfter': '18:30', 'lightAfter': '06:30', 'followSun': false}).followSun, isFalse);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(autoDarkModeProvider.notifier).setDarkAfter(const TimeOfDay(hour: 19, minute: 0));
      expect(c.read(autoDarkModeProvider).followSun, isFalse, reason: 'a time set by hand is the rider\'s schedule');
    });

    test('switch times between two moments', () {
      const d = AutoDarkMode();
      final mode = (light: d.lightAfter, dark: d.darkAfter);
      final night = DateTime(2026, 1, 1, 22);
      expect(AutoThemeScheduler.switchedBetween(night, DateTime(2026, 1, 2, 3), mode), isFalse);
      expect(AutoThemeScheduler.switchedBetween(night, DateTime(2026, 1, 2, 9), mode), isTrue);
      expect(AutoThemeScheduler.switchedBetween(night, DateTime(2026, 1, 3, 22), mode), isTrue);
      expect(AutoThemeScheduler.switchedBetween(night, night, mode), isFalse);
    });

    test('changing the auto setting applies the schedule at once', () {
      c.read(themeProvider.notifier).setTheme(DashTheme.light);
      c.read(autoDarkModeProvider.notifier).setDarkAfter(const TimeOfDay(hour: 21, minute: 0));
      expect(c.read(themeProvider), DashTheme.ember);
    });
  });
}
