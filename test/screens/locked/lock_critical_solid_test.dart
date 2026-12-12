// A rider's own lock picture under Apex and Classic, white or bright and
// busy: the check passes it, and what core draws in the fault red stands on
// a solid pill in the palette's ink wherever no glass holds it.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/ground.dart';
import 'package:opendash/state/theme_choice.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/pack_colors.dart';
import 'package:opendash/theme_pack/ground_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/engine/wallpaper_glass.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../conformance/support.dart';
import '../../helpers/apex.dart';
import '../../support/accepted_terms.dart';
import '../../theme_pack/ground_check_test.dart' show busyBright, flat;

/// [p] as a PNG, so the ground loads as on the scooter.
Uint8List png(PackPicture p) {
  Uint8List chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    final crc = _crc(body);
    return Uint8List.fromList([
      ..._u32(data.length),
      ...body,
      ..._u32(crc),
    ]);
  }

  final raw = <int>[
    for (var y = 0; y < p.height; y++) ...[
      0,
      ...p.rgba.sublist(y * p.width * 4, (y + 1) * p.width * 4),
    ],
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [..._u32(p.width), ..._u32(p.height), 8, 6, 0, 0, 0]),
    ...chunk('IDAT', ZLibCodec().encode(raw)),
    ...chunk('IEND', const []),
  ]);
}

List<int> _u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];

int _crc(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

void main() {
  final profile = profiles.first;
  late Directory files;
  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    PrefsService.resetForTest();
    await PrefsService.init();
    files = Directory.systemTemp.createTempSync('lock-critical');
  });
  tearDown(() {
    PrefsService.resetForTest();
    files.deleteSync(recursive: true);
  });

  for (final (themeName, theme) in <(String, DashSkin Function())>[
    ('Apex', () => apexTheme),
    ('Classic', () => classicTheme),
  ]) {
    for (final (name, picture) in [
      ('white', flat(255, 255, 255)),
      ('busy bright', busyBright()),
    ]) {
      testWidgets('$themeName over a $name lock picture: the red stands on solid ink', (tester) async {
        final skin = theme();
        final d = await Dash.boot(tester, profile, theme: skin);
        // Night: the palette whose red the white picture leaves no glass for.
        d.container.read(dayNightStylesProvider.notifier).setAppearance(Appearance.dark, source: 'test');
        await d.settle();
        final palette = d.container.read(uiThemeProvider);
        final layout = skin.host.lock;
        final r = checkGroundUnder(
          PackCore.lockRegionsFor(layout.layout.name, faceLeft: layout.faceLeft),
          [PackPalette('own', packColorsOf(palette))],
          picture,
          where: 'lock',
        );
        expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
        final solid = {
          for (final k in r.scrims.keys)
            if (k.endsWith(PackCore.solidMark)) k.replaceFirst(PackCore.solidMark, ''),
        };
        final file = File('${files.path}/own.png')..writeAsBytesSync(png(picture));
        ThemeChoice.setGroundsFor(skin.id, {
          'lock': {
            'file': file.path,
            'side': 'both',
            'scrims': {for (final e in r.scrims.entries) 'lock.${e.key}': e.value},
          },
        });
        d.container.read(groundsRevisionProvider.notifier).bump();
        d.vehicle.setBattery(5);
        d.vehicle.setLocked(true);
        await d.settle();
        expect(find.byType(LockedScreen), findsOneWidget);

        final ground = d.container.read(lockGroundProvider)! as ImageBackground;
        final ink = ground.ink;
        expect(
          {for (final s in ground.scrims) if (s.solid) s.id},
          solid,
        );
        if (themeName == 'Apex' && name == 'white') {
          expect(solid, PackCore.solidBacked);
        }

        Iterable<SolidPill> pills() => tester.widgetList<SolidPill>(find.byType(SolidPill));
        // Emergency: the ink, solid, where the check needs it; glass otherwise.
        final emergency = find.byKey(const ValueKey('lock-emergency-solid'));
        if (solid.contains('emergency')) {
          final box = tester.widget<DecoratedBox>(emergency).decoration as BoxDecoration;
          expect(box.color, ink.withValues(alpha: 1));
        } else {
          expect(emergency, findsNothing);
        }
        // The low battery's figure (5 %, in the red): the ground fits a
        // solid pill under it.
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        final soc = tester.getRect(find.byKey(const ValueKey('lock-soc')));
        final under = [
          for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && '${(w.key! as ValueKey<String>).value}'.startsWith('solid-pill-')).evaluate())
            tester.getRect(find.byWidget(e.widget)),
        ];
        expect(under.any((r) => r.contains(soc.center)), solid.contains('face-figures'), reason: '$soc $under');
        if (under.isNotEmpty) {
          final box = tester.widget<DecoratedBox>(
            find.descendant(of: find.byKey(const ValueKey('solid-pill-0')), matching: find.byType(DecoratedBox)),
          ).decoration as BoxDecoration;
          expect(box.color, ink.withValues(alpha: 1));
        }
        for (final p in tester.widgetList<SolidPill>(find.byType(SolidPill)).where((p) => p.on)) {
          expect(p.color, ink.withValues(alpha: 1));
        }

        // A wrong passcode: the dots and the line under them.
        Finder key(String digit) => find.descendant(of: find.byType(Keypad), matching: find.text(digit));
        for (var i = 0; i < 6; i++) {
          await tester.tap(key('9'));
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 200));
        final hint = tester.widget<SolidPill>(find.byKey(const ValueKey('wrong-pin-hint-solid')));
        expect(hint.on, solid.contains('pin-hint'));
        expect(hint.color.a, 1);
        expect(
          find.byKey(const ValueKey('pin-dot-solid')),
          solid.contains('pin-dots') ? findsNWidgets(PinDots.count) : findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 2));
      });
    }
  }
}
