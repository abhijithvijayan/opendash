import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/cruise_watch.dart';

void main() {
  test('a press that does not engage toasts after the arm window', () {
    final w = CruiseWatch();
    expect(w.onUpdate(pressed: false, engaged: false, availability: 4, nowMs: 0), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 0), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 1499), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 1500), "Cruise can't turn on");
  });

  test('message is reason-aware per availability ordinal', () {
    String? fire(int? a) {
      final w = CruiseWatch();
      w.onUpdate(pressed: true, engaged: false, availability: a, nowMs: 0);
      return w.onUpdate(pressed: true, engaged: false, availability: a, nowMs: 1500);
    }

    expect(fire(2), 'Cruise not available in this mode');
    expect(fire(3), 'Cruise: speed out of range');
    expect(fire(4), "Cruise can't turn on");
    expect(fire(null), "Cruise can't turn on");
  });

  test('cruise engaging within the window cancels the toast', () {
    final w = CruiseWatch();
    w.onUpdate(pressed: true, engaged: false, availability: 0, nowMs: 0);
    expect(w.onUpdate(pressed: true, engaged: true, availability: 1, nowMs: 800), isNull);
    expect(w.onUpdate(pressed: true, engaged: true, availability: 1, nowMs: 1500), isNull);
    expect(w.onUpdate(pressed: true, engaged: true, availability: 1, nowMs: 3000), isNull);
  });

  test('a press while cruise is active (disengage) never toasts', () {
    final w = CruiseWatch();
    w.onUpdate(pressed: false, engaged: true, availability: 1, nowMs: 0);
    expect(w.onUpdate(pressed: true, engaged: true, availability: 1, nowMs: 10), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 2000), isNull);
  });

  test('a burst of presses within the cooldown yields one toast', () {
    final w = CruiseWatch();
    // first press -> toast
    w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 0);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 1500), "Cruise can't turn on");
    // release, press again well within the 5s cooldown
    w.onUpdate(pressed: false, engaged: false, availability: 4, nowMs: 2000);
    w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 2100);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 3600), isNull);
  });

  test('no press, no toast', () {
    final w = CruiseWatch();
    expect(w.onUpdate(pressed: false, engaged: false, availability: 4, nowMs: 5000), isNull);
    expect(w.onUpdate(pressed: false, engaged: false, availability: 4, nowMs: 9000), isNull);
  });

  // HHMIS INT_VEHICLE_CRUISE_MODE_STATUS 2 / 3, which stock answers with
  // its refusal beep.
  test('the service\'s refusal says why, and the press it answers does not toast again', () {
    final w = CruiseWatch();
    w.onUpdate(pressed: true, engaged: false, availability: null, nowMs: 0);
    expect(w.onRefused(2, nowMs: 200), 'Cruise not available in this mode');
    expect(w.onUpdate(pressed: true, engaged: false, availability: null, nowMs: 1500), isNull);
    expect(w.onRefused(3, nowMs: 1000), isNull, reason: 'cooldown');
    expect(w.onRefused(3, nowMs: 6000), 'Cruise: speed out of range');
  });

  // Gen 3 log 2026-12-15: "Cruise can't turn on" after every smart park on
  // and off. The held cruise button is smart park or reverse there.
  test('a press for something else (held, smart park, reverse, a stop) never toasts', () {
    final w = CruiseWatch();
    w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 0);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, otherUse: true, nowMs: 800), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 1500), isNull);
    expect(w.onUpdate(pressed: false, engaged: false, availability: 4, nowMs: 2000), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, otherUse: true, nowMs: 2100), isNull);
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 2200), isNull,
        reason: 'still the same press: no new edge');
    expect(w.onUpdate(pressed: true, engaged: false, availability: 4, nowMs: 4000), isNull);
  });
}
