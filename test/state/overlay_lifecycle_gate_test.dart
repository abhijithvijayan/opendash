import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/app_surface.dart';

// main.dart's AppLifecycleListener runs every callback through this gate:
// the overlay Apps sheet's resume and the hand-back pause after it are not
// the dashboard's (audit 2026-12-12 I1, 22c22b3 asked the overlay last).
void main() {
  test('the overlay sheet resuming the lent engine is not the dash in front, and its hand-back pause is not leaving', () {
    var overlay = false;
    final gate = OverlayLifecycleGate(() => overlay);
    expect(gate.resume(), isTrue, reason: 'the dashboard itself');
    expect(gate.pause(), isTrue);
    overlay = true;
    expect(gate.resume(), isFalse, reason: 'asked before anything that means in front');
    expect(gate.inactive(), isFalse);
    overlay = false;
    expect(gate.inactive(), isFalse, reason: 'still the borrowed engine coming back');
    expect(gate.pause(), isFalse, reason: 'the engine handed back to a dashboard still behind');
    expect(gate.resume(), isTrue);
    expect(gate.pause(), isTrue);
  });

  test('a dashboard resume straight after the sheet clears the borrow', () {
    var overlay = true;
    final gate = OverlayLifecycleGate(() => overlay);
    expect(gate.resume(), isFalse);
    overlay = false;
    expect(gate.resume(), isTrue);
    expect(gate.inactive(), isTrue);
    expect(gate.pause(), isTrue, reason: 'the next pause is the dashboard leaving');
  });
}
