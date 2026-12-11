import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/engine/wallpaper_glass.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash/services/prefs_service.dart';

import '../conformance/support.dart';

class _Held extends RidingLockout {
  @override
  bool build() => false;
  void hold(bool on) => state = on;
}

const _ink = Color(0xFF05070A);
const _picture = ImageBackground(
  '/nowhere/own.png',
  ink: _ink,
  scrims: [ScrimRegion(Rect.fromLTWH(10, 10, 100, 50), 0.4)],
);

Future<ProviderContainer> pumpLayer(
  WidgetTester tester,
  BackgroundSpec spec,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [ridingLockoutProvider.overrideWith(_Held.new)],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 1280,
            height: 768,
            child: BackgroundLayer(spec),
          ),
        ),
      ),
    ),
  );
  return ProviderScope.containerOf(
    tester.element(find.byType(BackgroundLayer)),
  );
}

void main() {
  group('a picture ground', () {
    testWidgets(
      'draws the picture, ink while it loads, and a scrim where the check asked',
      (tester) async {
        await pumpLayer(tester, _picture);
        expect(find.byType(Image), findsOneWidget);
        expect(find.byKey(const ValueKey('ground-ink')), findsOneWidget);
        final glass = tester.widget<WallpaperGlass>(
          find.byKey(const ValueKey('wallpaper-glass-0')),
        );
        expect(glass.strength, 0.4);
        expect(PackCore.glassOpacity(glass.strength), lessThan(0.5));
        expect(
          tester.getRect(find.byKey(const ValueKey('scrim-0'))),
          const Rect.fromLTWH(10, 10, 100, 50).inflate(8),
        );
      },
    );

    testWidgets('keeps the wallpaper visible while riding', (tester) async {
      final c = await pumpLayer(tester, _picture);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byKey(const ValueKey('riding-dim')), findsNothing);
      (c.read(ridingLockoutProvider.notifier) as _Held).hold(true);
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(WallpaperGlass), findsOneWidget);
      (c.read(ridingLockoutProvider.notifier) as _Held).hold(false);
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('the lock\'s picture is available through the same renderer', (
      tester,
    ) async {
      final c = await pumpLayer(tester, _picture);
      (c.read(ridingLockoutProvider.notifier) as _Held).hold(true);
      await tester.pump();
      expect(find.byKey(const ValueKey('riding-dim')), findsNothing);
    });
  });

  group('which ground', () {
    final classic = classicTheme;
    final palette = classic.defaultNight.palette;
    const own = {
      'dash': {
        'file': '/files/themes/own/classic-dash.png',
        'scrims': {'speed': 0.3, 'trip-odometer': 0.1},
      },
      'lock': {
        'file': '/files/themes/own/classic-lock.png',
        'scrims': {'keypad-0-0': 0.5},
      },
    };

    test(
      'the rider\'s own picture, with its scrims on the theme\'s regions',
      () {
        final g = groundFor(classic, palette, own) as ImageBackground;
        expect(g.path, '/files/themes/own/classic-dash.png');
        expect(g.ink, palette.ink);
        expect(g.scrims, hasLength(2));
        final speed = classic.protectedRegions
            .firstWhere((r) => r.id == 'speed')
            .rect;
        expect(
          g.scrims.map((s) => (s.rect, s.opacity)),
          containsAll([(speed, 0.3)]),
        );
        expect(g.scrims, hasLength(2));
      },
    );

    test('a picture for the dark side is not drawn under a day palette', () {
      final day = classic.defaultDay!.palette;
      expect(
        groundFor(classic, day, {
          'dash': {'file': '/d.png', 'side': 'dark'},
        }),
        isNot(isA<ImageBackground>()),
      );
      expect(
        groundFor(classic, palette, {
          'dash': {'file': '/d.png', 'side': 'dark'},
        }),
        isA<ImageBackground>(),
      );
    });

    test(
      'the theme\'s own ground when there is none, or the theme takes none',
      () {
        expect(groundFor(classic, palette, const {}), isA<SolidBackground>());
        final cockpit = themeById('cockpit');
        expect(
          groundFor(cockpit, cockpit.defaultNight.palette, own),
          isNot(isA<ImageBackground>()),
        );
      },
    );

    test('a scrim for a region the theme does not have, or out of range, is dropped', () {
      final g = groundFor(classic, palette, {
        'dash': {
          'file': '/f.png',
          'scrims': {'speed': 1.4, 'nope': 0.2, 'trip-odometer': 'x'},
        },
      }) as ImageBackground;
      expect(g.scrims, isEmpty);
    });

    test('the lock\'s own picture, with its scrims on the lock regions', () {
      final g = lockGroundFor(classic, palette, own) as ImageBackground;
      final keypad = PackCore.lockRegions
          .firstWhere((r) => r.id == 'keypad-0-0')
          .rect;
      expect(g.scrims.single.rect, keypad);
      expect(g.scrims.single.opacity, 0.5);
      expect(lockGroundFor(classic, palette, const {}), isNull);
    });
  });

  group('stored with the theme\'s choice', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsService.resetForTest();
      await PrefsService.init();
    });

    test('kept across a switch to another theme and back', () {
      ThemeChoice.load().withGrounds({
        'dash': {
          'file': '/a.png',
          'scrims': {'speed': 0.2},
        },
      }).save();
      expect(ThemeChoice.groundsFor('classic')['dash'], isNotNull);
      ThemeChoice.load().switchTo('apex').save();
      expect(ThemeChoice.groundsFor('classic')['dash'], isNotNull);
      expect(ThemeChoice.groundsFor('apex'), isEmpty);
      ThemeChoice.load().switchTo('classic').save();
      expect((ThemeChoice.load().grounds['dash'] as Map)['file'], '/a.png');
    });
  });

  group('the lock screen', () {
    setUpAll(loadDashFonts);
    testWidgets(
      'lays its picture under everything, and only a picture gets one',
      (tester) async {
        final d = await Dash.boot(
          tester,
          profiles.first,
          overrides: [lockGroundProvider.overrideWithValue(_picture)],
        );
        d.vehicle.setLocked(true);
        await d.settle();
        expect(find.byKey(const ValueKey('lock-ground')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('lock-ground')),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('no ground of its own without one', (tester) async {
      final d = await Dash.boot(tester, profiles.first);
      d.vehicle.setLocked(true);
      await d.settle();
      expect(find.byKey(const ValueKey('lock-ground')), findsNothing);
    });
  });
}
