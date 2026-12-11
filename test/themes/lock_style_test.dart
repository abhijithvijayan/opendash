// The lock screen under every theme: the theme lays out the face and
// styles the keys; the passcode, Emergency, the standby view, the clock's
// rules and the touch log are core's.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/locked/emergency_sheet.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/passcode_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';

class _Vehicle extends VehicleNotifier {
  void put(VehicleData Function(VehicleData v) f) => state = f(state);
}

final _firmware = DateTime.utc(2024, 9, 3, 13, 47, 28);

void main() {
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(TrustedClock.resetForTest);

  Finder k(String id) => find.byKey(ValueKey(id));

  test('the keypad core draws is the size the style lays out', () {
    expect(LockStyle.keypadSize, const Size(Keypad.width, Keypad.height));
    expect(LockedScreen.keypadRect, const LockStyle().keypadRect, reason: "Classic's keys stay where they were");
  });

  test('a lock style that crowds the keys or leaves the canvas is refused', () {
    expect(const LockStyle().validate(), isEmpty);
    expect(const LockStyle(keypadCentreX: 1100).validate(), contains('the keypad must stay 24 px inside the canvas'));
    expect(const LockStyle(keypadCentreX: 700).validate(), contains('the face needs 400 px left of the keypad'));
    expect(const LockStyle(faceLeft: 10).validate(), contains('the face must stay 24 px inside the canvas'));
    expect(const LockStyle(emergencyHeight: 40).validate(), contains('Emergency is drawn 56 to 112 px tall'));
    expect(const HostChoices(lock: LockStyle(emergencyHeight: 120)).validate(), isNotEmpty, reason: 'the registry refuses it');
    for (final t in themeRegistry) {
      final s = t.host.lock;
      if (s.footerFace) {
        expect(s.faceRect.top - s.keypadRect.bottom, greaterThanOrEqualTo(48), reason: t.id);
      } else {
        expect(s.keypadRect.left - s.faceRect.right, greaterThanOrEqualTo(LockStyle.keypadClearance), reason: t.id);
      }
    }
  });

  for (final theme in themeRegistry) {
    group('${theme.name} lock screen', () {
      late ProviderContainer c;
      _Vehicle v() => c.read(vehicleProvider.notifier) as _Vehicle;

      Future<void> boot(WidgetTester tester, {Size size = const Size(1280, 768), double dpr = 1}) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = dpr;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(ProviderScope(
          overrides: [vehicleProvider.overrideWith(_Vehicle.new), chosenSkinProvider.overrideWithValue(theme)],
          child: const OpenDashApp(),
        ));
        c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
        await tester.pump(const Duration(seconds: 3));
        c.read(vehicleProvider.notifier).setLocked(true);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.byType(LockedScreen), findsOneWidget);
      }

      // Design pixels: the canvas is fitted to the window.
      Rect rect(WidgetTester tester, Finder f) {
        final r = tester.getRect(f);
        final scale = 1280 / tester.getSize(find.byType(LockedScreen)).width;
        final o = tester.getTopLeft(find.byType(LockedScreen));
        return Rect.fromLTRB((r.left - o.dx) * scale, (r.top - o.dy) * scale, (r.right - o.dx) * scale, (r.bottom - o.dy) * scale);
      }

      testWidgets('the passcode unlocks through its keys', (tester) async {
        await boot(tester);
        for (final d in VehicleNotifier.defaultPasscode.split('')) {
          await tester.tap(find.descendant(of: find.byType(Keypad), matching: find.text(d)));
          await tester.pump(const Duration(milliseconds: 400));
        }
        await tester.pump(const Duration(seconds: 3));
        expect(c.read(vehicleProvider).locked, isFalse);
      });

      testWidgets('Emergency is a 112 px target, clear of the keys and the face, and opens even when locked out', (tester) async {
        await boot(tester);
        final s = theme.host.lock;
        final e = rect(tester, k('lock-emergency'));
        expect(e.height, greaterThanOrEqualTo(DashTouch.critical - 0.5));
        expect(e.width, greaterThanOrEqualTo(DashTouch.critical - 0.5));
        expect(const Rect.fromLTWH(0, 0, 1280, 768).contains(e.topLeft) && e.bottom <= 768.5 && e.right <= 1280.5, isTrue, reason: '$e');
        expect(e.overlaps(s.keypadRect), isFalse);
        if (s.emergencySharesChargingSpace) {
          expect(e.center.dx, closeTo(s.keypadRect.center.dx, 0.5));
          expect(e.top, closeTo(s.keypadRect.bottom, 0.5));
          for (final label in [k('lock-date'), k('lock-time')]) {
            if (label.evaluate().isNotEmpty) expect(e.overlaps(rect(tester, label)), isFalse);
          }
        } else {
          expect(e.overlaps(s.faceRect.deflate(0.5)), isFalse);
        }
        expect(find.byKey(const ValueKey('lock-emergency')).hitTestable(), findsOneWidget);

        for (var i = 0; i < VehicleNotifier.maxPasscodeAttempts; i++) {
          for (final d in '000000'.split('')) {
            await tester.tap(find.descendant(of: find.byType(Keypad), matching: find.text(d)));
            await tester.pump(const Duration(milliseconds: 120));
          }
          await tester.pump(const Duration(seconds: 1));
        }
        expect(c.read(passcodeProvider).lockedOut, isTrue);
        await tester.tap(k('lock-emergency'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(EmergencySheet), findsOneWidget);
      });

      testWidgets('an untrusted clock shows --:-- and no date', (tester) async {
        TrustedClock.resetForTest();
        TrustedClock.configure(firmwareBuildMs: _firmware.millisecondsSinceEpoch, elapsedRealtimeMs: 25000);
        TrustedClock.wall = () => _firmware.add(const Duration(seconds: 30)).toLocal();
        await boot(tester);
        expect(find.text('--:--'), findsOneWidget);
        for (final day in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']) {
          expect(find.textContaining(RegExp(day, caseSensitive: false)), findsNothing, reason: day);
        }
        expect(k('lock-date').evaluate().map((e) => (e.widget as Text).data), everyElement(isEmpty));
      });

      testWidgets('a trusted clock shows the day and the date', (tester) async {
        TrustedClock.wall = () => DateTime(2026, 11, 28, 9, 41);
        await boot(tester);
        expect(find.textContaining(RegExp(r'saturday,? (28 november|november 28)', caseSensitive: false)), findsOneWidget);
      });

      testWidgets('no name anywhere on it', (tester) async {
        await boot(tester);
        v().put((d) => d.copyWith(profileUserName: 'Asha Menon', btDeviceName: 'Asha phone', callerName: 'Asha'));
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.textContaining(RegExp('asha', caseSensitive: false)), findsNothing);
      });

      testWidgets('touches in the keys are logged without a place, outside with one', (tester) async {
        await boot(tester);
        await tester.tap(find.descendant(of: find.byType(Keypad), matching: find.text('5')));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tapAt(tester.getTopLeft(find.byType(LockedScreen)) + const Offset(30, 300));
        await tester.pump(const Duration(milliseconds: 500));
        final touches = [for (final e in AnalyticsLogger.instance.recent('ui', 'lock_touch')) e['data'] as Map];
        expect(touches.where((d) => d['in_keypad'] == true), hasLength(1));
        expect(touches.firstWhere((d) => d['in_keypad'] == true).containsKey('x'), isFalse);
        expect(touches.where((d) => d['in_keypad'] == false && d['x'] != null), isNotEmpty);
        expect(rect(tester, find.byType(Keypad)), LockedScreen.keypadRectFor(theme.host.lock), reason: 'the logged rect is the drawn one');
      });

      testWidgets('the standby view replaces the keypad', (tester) async {
        await boot(tester);
        v().lockRest.value = LockRest.standby;
        v().put((d) => d.copyWith(scooterAsleep: true));
        await tester.pump(const Duration(milliseconds: 700));
        expect(k('lock-asleep'), findsOneWidget);
        expect(find.byType(Keypad), findsNothing);
        expect(k('lock-emergency'), findsNothing);
        await tester.tap(k('lock-asleep'));
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.byType(Keypad), findsOneWidget);
      });

      for (final profile in profiles) {
        testWidgets('the face stays in its room, clear of the keys, no text under 18, at ${profile.name}', (tester) async {
          TrustedClock.wall = () => DateTime(2026, 11, 26, 12, 59);
          await boot(tester, size: profile.pixels, dpr: profile.dpi / 160);
          c.read(vehicleProvider.notifier).setCharging(true);
          await tester.pump(const Duration(milliseconds: 700));
          expect(find.byType(LockedScreen), findsOneWidget, reason: 'a locked scooter on the charger keeps the lock screen');
          expect(k('lock-charge-status'), findsOneWidget);
          expect(k('lock-time'), findsOneWidget);
          expect(tester.takeException(), isNull);
          final s = theme.host.lock;
          final keys = s.keypadRect;
          for (final id in ['lock-time', 'lock-date', 'lock-soc', 'lock-range', 'lock-range-caption', 'lock-charge-status']) {
            if (k(id).evaluate().isEmpty) continue;
            final r = rect(tester, k(id));
            if (s.footerFace) {
              expect(tester.getRect(k(id)).top, greaterThan(tester.getRect(find.byType(Keypad)).bottom), reason: '$id $r');
            } else {
              expect(keys.left - r.right, greaterThanOrEqualTo(LockStyle.keypadClearance - 0.5), reason: '$id $r');
            }
          }
          for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
            p.text.visitChildren((span) {
              final size = span.style?.fontSize ?? p.text.style?.fontSize;
              if ((span.style?.fontFamily ?? '').contains('Icons')) return true;
              if (span is TextSpan && (span.text ?? '').trim().isNotEmpty && size != null) {
                expect(size, greaterThanOrEqualTo(18), reason: span.text);
              }
              return true;
            });
          }
        });
      }
    });
  }
}
