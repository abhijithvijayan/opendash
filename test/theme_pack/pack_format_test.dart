import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_format.dart';

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();
final _minimal = File('test/theme_pack/fixtures/minimal.odtheme')
    .readAsStringSync();

Map<String, dynamic> full() => jsonDecode(_full) as Map<String, dynamic>;
List<dynamic> dashOf(Map<String, dynamic> j) =>
    (j['dash'] as Map)['elements'] as List;

List<PackRefusal> refusals(Object json) =>
    parsePack(utf8.encode(json is String ? json : jsonEncode(json))).refusals;

/// [change] applied to the full fixture draws exactly one refusal, of [rule], whose path contains [where].
void refuses(
  String what,
  void Function(Map<String, dynamic>) change,
  PackRule rule,
  String where,
) {
  test(what, () {
    final j = full();
    change(j);
    final r = refusals(j);
    expect(r, hasLength(1), reason: r.join('\n'));
    expect(r.single.rule, rule);
    expect(r.single.where, contains(where));
    expect(r.single.message, isNotEmpty);
  });
}

Map<String, dynamic> label(String text) => {
  'kind': 'label',
  'text': text,
  'rect': [96, 600, 160, 24],
  'size': 20,
  'color': 'ash',
};

void main() {
  test('the system Classic pack already owns its Trunk key', () {
    final parsed = parsePack(
      File('assets/system/classic.odtheme').readAsBytesSync(),
      fromSystemClassic: true,
    );
    expect(parsed.refusals, isEmpty);
    expect(parsed.pack!.hasDashboardTrunk, isTrue);
  });

  test('a nav-idle Trunk leaves the core fallback for navigation only', () {
    final j = jsonDecode(_minimal) as Map<String, dynamic>;
    j['dash'] = {
      'elements': [
        {
          'kind': 'control',
          'name': 'trunkKey',
          'rect': [0, 0, 112, 80],
          'when': 'navIdle',
        },
      ],
    };
    final parsed = parsePack(utf8.encode(jsonEncode(j)));
    expect(parsed.refusals, isEmpty);
    expect(parsed.pack!.hasDashboardTrunk, isFalse);
    expect(parsed.pack!.hasNavIdleDashboardTrunk, isTrue);
  });

  test('the minimal pack parses', () {
    final p = parsePack(utf8.encode(_minimal));
    expect(p.refusals, isEmpty);
    expect(p.pack!.id, 'dusk');
    expect(p.pack!.dash, isA<PackBase>());
  });

  test('the full pack parses, every kind of element in it', () {
    final p = parsePack(utf8.encode(_full));
    expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
    final pack = p.pack!;
    expect(pack.palettes, hasLength(2));
    expect(pack.backgrounds, hasLength(2));
    expect(pack.appearance, 'both');
    expect(pack.palettes.first.colors.extras['ring'], isNotNull);
    final kinds = {
      for (final e in (pack.dash as PackElements).elements) e.runtimeType,
    };
    expect(kinds, {
      PackArt,
      PackShape,
      PackImageElement,
      PackGauge,
      PackReadout,
      PackControl,
      PackLabel,
      PackPages,
    });
    expect(pack.charging, hasLength(5));
    expect(pack.lock!.elements, hasLength(2));
    expect(pack.credits.thirdParty, hasLength(2));
  });

  test('one background is a list of one', () {
    final p = parsePack(utf8.encode(_minimal)).pack!;
    expect(p.backgrounds.single.id, 'default');
  });

  group('the pinned limits', () {
    refuses(
      'a capital in the id',
      (j) => j['id'] = 'Dusk',
      PackRule.badValue,
      'id',
    );
    refuses('a built-in id', (j) => j['id'] = 'apex', PackRule.badValue, 'id');
    refuses(
      'an id too long',
      (j) => j['id'] = 'a' * 25,
      PackRule.badValue,
      'id',
    );
    refuses('version 0', (j) => j['version'] = 0, PackRule.badValue, 'version');
    refuses('format 2', (j) => j['format'] = 2, PackRule.format, 'format');
    refuses(
      'nine palettes',
      (j) {
        final p = (j['palettes'] as List).first as Map;
        j['palettes'] = [
          for (var i = 0; i < 9; i++) {...p, 'id': 'p$i'},
        ];
        j['appearance'] = 'dark';
      },
      PackRule.cap,
      'palettes',
    );
    refuses(
      'nine extras',
      (j) {
        ((j['palettes'] as List).first as Map)['extras'] = {
          for (var i = 0; i < 9; i++) 'x$i': '#5B6CFF',
        };
      },
      PackRule.cap,
      'extras',
    );
    refuses(
      'two pictures named alike but for their capitals',
      (j) {
        final a = (j['assets'] as Map)['badge'];
        j['assets'] = {'badge': a, 'Badge': a};
      },
      PackRule.badValue,
      'assets',
    );
    refuses(
      'nine assets',
      (j) {
        final a = (j['assets'] as Map)['badge'];
        j['assets'] = {for (var i = 0; i < 8; i++) 'a$i': a, 'badge': a};
      },
      PackRule.cap,
      'assets',
    );
    refuses(
      'nine backgrounds',
      (j) {
        j['backgrounds'] = [
          for (var i = 0; i < 9; i++)
            {'id': 'b$i', 'name': 'B', 'color': 'ink'},
        ];
      },
      PackRule.cap,
      'backgrounds',
    );
    refuses(
      '81 elements',
      (j) {
        final d = dashOf(j);
        while (d.length < 81) {
          d.add({
            'kind': 'shape',
            'shape': 'rect',
            'rect': [0, 0, 10, 10],
            'fill': 'slate',
          });
        }
      },
      PackRule.cap,
      'dash',
    );
    refuses(
      'five pages',
      (j) {
        final pages = dashOf(j).firstWhere((e) => e['kind'] == 'pages') as Map;
        pages['children'] = [for (var i = 0; i < 5; i++) []];
      },
      PackRule.cap,
      'pages',
    );
    refuses(
      'a label of 13 characters',
      (j) => dashOf(j).add(label('Abcdefghijklm')),
      PackRule.label,
      'label',
    );
    refuses(
      '17 labels',
      (j) {
        for (var i = 0; i < 16; i++) {
          dashOf(j).add(label('Word'));
        }
      },
      PackRule.cap,
      'labels',
    );
    refuses(
      'a label with a digit',
      (j) => dashOf(j).add(label('Trip 2')),
      PackRule.label,
      'label',
    );
    refuses(
      'a poly of 33 points',
      (j) {
        (dashOf(j).firstWhere((e) => e['shape'] == 'poly') as Map)['points'] = [
          for (var i = 0; i < 33; i++) [i, 0],
        ];
      },
      PackRule.cap,
      'points',
    );
    refuses(
      '17 third-party credits',
      (j) {
        final c = (j['credits'] as Map)['thirdParty'] as List;
        while (c.length < 17) {
          c.add(c.first);
        }
      },
      PackRule.cap,
      'thirdParty',
    );
    refuses(
      'pages inside pages',
      (j) {
        final pages = dashOf(j).firstWhere((e) => e['kind'] == 'pages') as Map;
        ((pages['children'] as List).first as List).add({
          ...jsonDecode(jsonEncode(pages)) as Map,
          'id': 'inner',
        });
      },
      PackRule.badValue,
      'pages',
    );
    refuses(
      'a colour with alpha',
      (j) {
        (((j['palettes'] as List).first as Map)['colors'] as Map)['ash'] =
            '#808A919C';
      },
      PackRule.badValue,
      'ash',
    );
    refuses(
      'an element in the fault red',
      (j) => (dashOf(j)[10] as Map)['color'] = 'critical',
      PackRule.badValue,
      'color',
    );
    refuses(
      'a family not bundled',
      (j) => (dashOf(j)[7] as Map)['family'] = 'Comic Sans',
      PackRule.badValue,
      'family',
    );
    refuses(
      'a colour the pack never named',
      (j) => (dashOf(j)[10] as Map)['color'] = 'teal',
      PackRule.badValue,
      'color',
    );
    refuses(
      'a picture that is not an asset',
      (j) => (dashOf(j)[5] as Map)['asset'] = 'nope',
      PackRule.badValue,
      'asset',
    );
  });

  group('what this build does not know refuses the whole pack', () {
    void unknown(
      String what,
      void Function(Map<String, dynamic>) change,
      PackRule rule,
    ) {
      test(what, () {
        final j = full();
        change(j);
        final r = refusals(j);
        expect(r.map((x) => x.rule), [rule]);
        expect(r.single.message, contains('needs a newer OpenDash'));
        expect(parsePack(utf8.encode(jsonEncode(j))).pack, isNull);
      });
    }

    unknown(
      'an unknown top-level key',
      (j) => j['sparkle'] = true,
      PackRule.unknownKey,
    );
    unknown(
      'an unknown key in an element',
      (j) => (dashOf(j)[7] as Map)['sparkle'] = 3,
      PackRule.unknownKey,
    );
    unknown(
      'an unknown kind',
      (j) => dashOf(j).add({
        'kind': 'script',
        'rect': [0, 0, 1, 1],
      }),
      PackRule.unknownKind,
    );
    unknown(
      'an unknown binding',
      (j) => (dashOf(j)[7] as Map)['bind'] = 'hero.speedTimesTwo',
      PackRule.unknownBinding,
    );
    unknown(
      'an unknown art',
      (j) => (dashOf(j)[0] as Map)['name'] = 'fireworks',
      PackRule.unknownKind,
    );
  });

  group('core\'s options as data', () {
    Map<String, dynamic> bottom() => jsonDecode(
      jsonEncode(
        full()
          ..['host'] = {
            'statusStrip': 'bottom',
            'quickControls': 'rightEdge',
            'appsEntry': ['swipeUp'],
            'strip': {
              'clear': true,
              'onCharging': true,
              'slots': {
                'leading': [
                  {
                    'kind': 'readout',
                    'bind': 'battery.soc',
                    'rect': [0, 8, 200, 56],
                    'size': 40,
                    'color': 'bone',
                  },
                ],
                'centre': [
                  {
                    'kind': 'readout',
                    'bind': 'charging.stale',
                    'rect': [0, 8, 200, 56],
                    'size': 24,
                    'color': 'bone',
                    'when': 'charging',
                  },
                  {
                    'kind': 'control',
                    'name': 'trunkKey',
                    'rect': [216, 0, 96, 72],
                    'when': 'charging',
                  },
                ],
              },
            },
            'lock': {'layout': 'centre', 'palette': 'night'},
          },
      ),
    ) as Map<String, dynamic>;
    Map slot(Map<String, dynamic> j, String name) =>
        (((j['host'] as Map)['strip'] as Map)['slots'] as Map);

    test('the strip and the lock are read by name', () {
      final p = parsePack(utf8.encode(jsonEncode(bottom())));
      expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
      final h = p.pack!.host;
      expect(
        (h.stripClear, h.stripOnCharging, h.lockLayout, h.lockPalette),
        (true, true, 'centre', 'night'),
      );
      expect(h.slots.keys, ['leading', 'centre']);
      expect(h.slots['centre']!.last, isA<PackControl>());
    });

    void slotRefuses(
      String what,
      void Function(Map<String, dynamic>) change,
      String where,
    ) {
      test(what, () {
        final j = bottom();
        change(j);
        final r = refusals(j);
        expect(r, hasLength(1), reason: r.join('\n'));
        expect(r.single.where, contains(where));
      });
    }

    slotRefuses(
      'a slot that is not core\'s',
      (j) => slot(j, '')['middle'] = [],
      'host.strip.slots.middle',
    );
    slotRefuses(
      'a shape in a slot',
      (j) => (slot(j, '')['leading'] as List).add({
        'kind': 'shape',
        'shape': 'rect',
        'fill': 'ash',
        'rect': [0, 0, 8, 8],
      }),
      'host.strip.slots.leading[1]',
    );
    slotRefuses(
      'the mode badge in a slot',
      (j) => (slot(j, '')['leading'] as List).add({
        'kind': 'control',
        'name': 'modeBadge',
        'rect': [0, 0, 80, 72],
      }),
      'host.strip.slots.leading[1]',
    );
    slotRefuses(
      'a charging reading in the strip without when: charging',
      (j) => ((slot(j, '')['centre'] as List).first as Map).remove('when'),
      'host.strip.slots.centre[0]',
    );
    slotRefuses(
      'a lock palette the pack does not have',
      (j) => ((j['host'] as Map)['lock'] as Map)['palette'] = 'dawn',
      'host.lock.palette',
    );
    test('a lock palette for each appearance is read by side', () {
      final j = bottom();
      ((j['host'] as Map)['lock'] as Map)['palette'] = {
        'dark': 'night',
        'light': 'day',
      };
      final p = parsePack(utf8.encode(jsonEncode(j)));
      expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
      final h = p.pack!.host;
      expect((h.lockPalette, h.lockPaletteLight), ('night', 'day'));
    });
    slotRefuses(
      'a light lock palette that is dark',
      (j) => ((j['host'] as Map)['lock'] as Map)['palette'] = {
        'dark': 'night',
        'light': 'night',
      },
      'host.lock.palette.light',
    );
    slotRefuses(
      'a lock palette for one appearance only',
      (j) => ((j['host'] as Map)['lock'] as Map)['palette'] = {'dark': 'night'},
      'host.lock.palette',
    );
    slotRefuses(
      'a lock palette for each appearance the pack does not have',
      (j) => ((j['host'] as Map)['lock'] as Map)['palette'] = {
        'dark': 'dusk',
        'light': 'day',
      },
      'host.lock.palette',
    );
    slotRefuses(
      'a lock layout core does not draw',
      (j) => ((j['host'] as Map)['lock'] as Map)['layout'] = 'top',
      'host.lock.layout',
    );
    slotRefuses(
      'more than eight in a slot',
      (j) => (slot(j, '')['leading'] as List).addAll([
        for (var i = 0; i < 8; i++)
          {
            'kind': 'readout',
            'bind': 'clock',
            'rect': [0, 0, 8, 8],
            'size': 20,
            'color': 'ash',
          },
      ]),
      'host.strip.slots.leading',
    );
  });

  test('a licensed pack is refused', () {
    final j = full()..['licensed'] = {'publisher': 'AAAA'};
    final r = refusals(j);
    expect(r.map((x) => x.rule), [PackRule.licensed]);
  });

  group('numbers that are not sizes', () {
    for (final rect in [
      [0, 0, 987654321.5, 10],
      [0, 0, -5, 10],
      [0, 0, 0, 10],
      [0, 0, '10', 10],
      [0, 0, 10],
      'big',
    ]) {
      test('rect $rect', () {
        final j = full();
        (dashOf(j)[7] as Map)['rect'] = rect;
        // Written as text, 1e999 reads as infinity.
        final text = jsonEncode(j).replaceAll('987654321.5', '1e999');
        final r = refusals(text);
        expect(r, hasLength(1), reason: r.join('\n'));
        expect(r.single.rule, PackRule.badValue);
        expect(r.single.where, contains('hero.text'));
      });
    }
  });

  group('text that is not what it looks like', () {
    refuses(
      'Arabic-Indic digits in a label',
      (j) => dashOf(j).add(label('٣٤')),
      PackRule.label,
      'label',
    );
    refuses(
      'full-width digits in a label',
      (j) => dashOf(j).add(label('ＴＲＩＰ１')),
      PackRule.label,
      'label',
    );
    refuses(
      'a right-to-left override in the name',
      (j) => j['name'] = 'Dusk\u202E',
      PackRule.badValue,
      'name',
    );
    refuses(
      'a newline in the blurb',
      (j) => j['blurb'] = 'Soft\nrings',
      PackRule.badValue,
      'blurb',
    );
    refuses(
      'a zero-width space in a credit',
      (j) => (j['credits'] as Map)['author'] = 'Op​enDash',
      PackRule.badValue,
      'author',
    );
  });

  group('a pack that says one thing and is another', () {
    refuses(
      'both sides, two dark palettes',
      (j) {
        ((j['palettes'] as List)[1] as Map)['light'] = false;
      },
      PackRule.appearance,
      'appearance',
    );
    refuses(
      'a PNG that is a JPEG',
      (j) {
        ((j['assets'] as Map)['badge'] as Map)['data'] = base64.encode([
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0,
          0,
          0,
          0,
        ]);
      },
      PackRule.badValue,
      'badge',
    );
    refuses(
      'base64 that is not',
      (j) {
        ((j['assets'] as Map)['badge'] as Map)['data'] = '%%%';
      },
      PackRule.badValue,
      'badge',
    );
  });

  test('a file past 4 MB is refused before it is read', () {
    final bytes = List.filled(4 * 1024 * 1024 + 1, 0x7B);
    final r = parsePack(bytes).refusals;
    expect(r.map((x) => x.rule), [PackRule.tooBig]);
    expect(r.single.message, contains('4 MB'));
    expect(
      parsePack(List.filled(3 * 1024 * 1024 + 1, 0x7B)).refusals.map((x) => x.rule),
      isNot(contains(PackRule.tooBig)),
    );
  });

  test('a picture set of eight: eight pictures, eight backgrounds', () {
    final j = full();
    final a = (j['assets'] as Map)['badge'];
    j['assets'] = {for (var i = 0; i < 7; i++) 'a$i': a, 'badge': a};
    j['backgrounds'] = [
      for (var i = 0; i < 8; i++)
        {'id': 'b$i', 'name': 'B$i', 'image': i < 7 ? 'a$i' : 'badge'},
    ];
    final p = parsePack(utf8.encode(jsonEncode(j)));
    expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
    expect(p.pack!.backgrounds, hasLength(8));
  });

  test('the head unit fetches a pack as big as a pack may be', () {
    final kt = File(
      'android/app/src/main/kotlin/in/abhijithvijayan/opendash/PlatformPlugin.kt',
    ).readAsStringSync();
    final cap = RegExp(r'FETCH_BYTES_CAP = (\d+)L shl 20').firstMatch(kt)!;
    expect(int.parse(cap[1]!) << 20, PackCore.maxBytes);
  });

  test('nesting past 12 is unreadable, and costs nothing', () {
    final watch = Stopwatch()..start();
    final r = parsePack(utf8.encode('${'[' * 5000}${']' * 5000}')).refusals;
    expect(r.map((x) => x.rule), [PackRule.unreadable]);
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
  });

  test('not UTF-8 is unreadable', () {
    expect(parsePack([0xC3, 0x28, 0xFF]).refusals.map((x) => x.rule), [
      PackRule.unreadable,
    ]);
  });

  group('picture sets: a palette on each background', () {
    List backgroundsOf(Map<String, dynamic> j) => j['backgrounds'] as List;
    void pair(Map<String, dynamic> j, [Object? second]) {
      final b = backgroundsOf(j);
      (b[0] as Map)['palette'] = {'dark': 'night', 'light': 'day'};
      (b[1] as Map)['palette'] = second ?? {'dark': 'night', 'light': 'day'};
    }

    test('each background carries its palettes', () {
      final j = full();
      pair(j);
      final p = parsePack(utf8.encode(jsonEncode(j)));
      expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
      final b = p.pack!.backgrounds.first;
      expect((b.darkPalette, b.lightPalette), ('night', 'day'));
      final night = p.pack!.palettes.firstWhere((x) => x.id == 'night');
      expect(b.wornWith(night), isTrue);
    });

    test('a pack without them parses as before, every palette on every background', () {
      final p = parsePack(utf8.encode(_full)).pack!;
      expect(p.backgrounds.any((b) => b.paired), isFalse);
      for (final b in p.backgrounds) {
        for (final x in p.palettes) {
          expect(b.wornWith(x), isTrue);
        }
      }
    });

    test('a one-sided pack names its palette as a string', () {
      final j = full();
      final dark = (j['palettes'] as List).first as Map<String, dynamic>;
      j['palettes'] = [
        dark,
        {...dark, 'id': 'deep'},
      ];
      j['appearance'] = 'dark';
      final b = backgroundsOf(j);
      (b[0] as Map)['palette'] = 'night';
      (b[1] as Map)['palette'] = 'deep';
      final p = parsePack(utf8.encode(jsonEncode(j)));
      expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
      expect(p.pack!.backgrounds[1].darkPalette, 'deep');
      expect(p.pack!.backgrounds[1].lightPalette, isNull);
      final night = p.pack!.palettes.first;
      expect(p.pack!.backgrounds[1].wornWith(night), isFalse);
    });

    refuses(
      'a palette the pack does not have',
      (j) => pair(j, {'dark': 'nope', 'light': 'day'}),
      PackRule.badValue,
      'backgrounds[1].palette.dark',
    );
    refuses(
      'a light palette for the dark side',
      (j) => pair(j, {'dark': 'day', 'light': 'day'}),
      PackRule.badValue,
      'backgrounds[1].palette.dark',
    );
    test('one id where the pack has both sides is a picture that is the same day and night', () {
      final j = full();
      pair(j, 'night');
      final p = parsePack(utf8.encode(jsonEncode(j)));
      expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
      final b = p.pack!.backgrounds[1];
      expect((b.darkPalette, b.lightPalette), ('night', null));
      expect(b.wornWith(p.pack!.palettes.firstWhere((x) => x.id == 'day')), isFalse, reason: 'never judged or drawn under the light palette');
      expect(p.pack!.backgrounds[0].lightPalette, 'day', reason: 'the others keep both');
    });
    refuses(
      'only one side of a two-sided pack',
      (j) => pair(j, {'dark': 'night'}),
      PackRule.badValue,
      'backgrounds[1].palette',
    );
    test('a palette on some backgrounds and not others', () {
      final j = full();
      (backgroundsOf(j)[0] as Map)['palette'] = {
        'dark': 'night',
        'light': 'day',
      };
      final r = refusals(j);
      expect(r, hasLength(1), reason: r.join('\n'));
      expect(r.single.where, 'backgrounds');
    });
    refuses(
      'a palette on the one background',
      (j) {
        j.remove('backgrounds');
        j['background'] = {'color': 'ink', 'palette': 'night'};
      },
      PackRule.unknownKey,
      'background',
    );
  });
}
