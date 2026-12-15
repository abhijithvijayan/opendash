import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';
import 'package:opendash/theme_pack/pack_scenes.dart';
import 'package:opendash/themes/engine/theme_api.dart';

import '../conformance/support.dart';

final _full = File('test/theme_pack/fixtures/full.odtheme').readAsStringSync();
final _minimal = File('test/theme_pack/fixtures/minimal.odtheme')
    .readAsStringSync();

Map<String, dynamic> full() => jsonDecode(_full) as Map<String, dynamic>;
List<dynamic> dash(Map<String, dynamic> j) =>
    (j['dash'] as Map)['elements'] as List;
Map<String, dynamic> el(Map<String, dynamic> j, bool Function(Map) test) =>
    dash(j).cast<Map<String, dynamic>>().firstWhere(test);
Map<String, dynamic> bound(Map<String, dynamic> j, String bind) =>
    el(j, (e) => e['bind'] == bind);

Pack parsed(Map<String, dynamic> j) {
  final p = parsePack(utf8.encode(jsonEncode(j)));
  expect(p.refusals, isEmpty, reason: p.refusals.join('\n'));
  return p.pack!;
}

final pictures = {
  'badge': PackPicture(
    8,
    8,
    Uint8List.fromList([
      for (var i = 0; i < 64; i++) ...[40, 44, 52, 255],
    ]),
  ),
};

List<PackRefusal> check(Map<String, dynamic> j) =>
    checkPack(parsed(j), pictures: pictures);

void refuses(
  String what,
  void Function(Map<String, dynamic>) change,
  PackRule rule,
  String where, {
  PackScene? scene,
}) {
  test(what, () {
    final j = full();
    change(j);
    final r = check(j);
    expect(r, hasLength(1), reason: r.join('\n'));
    expect(r.single.rule, rule, reason: r.single.toString());
    expect(r.single.where, contains(where));
    if (scene != null) expect(r.single.scene, scene);
  });
}

void passes(String what, void Function(Map<String, dynamic>) change) {
  test(what, () {
    final j = full();
    change(j);
    final r = check(j);
    expect(r, isEmpty, reason: r.join('\n'));
  });
}

void main() {
  setUpAll(loadDashFonts);

  test(
    'the full pack passes',
    () => expect(check(full()), isEmpty, reason: check(full()).join('\n')),
  );
  test('the minimal pack passes', () {
    final r = checkPack(parsePack(utf8.encode(_minimal)).pack!);
    expect(r, isEmpty, reason: r.join('\n'));
  });

  group('on the canvas', () {
    refuses(
      'past the right edge',
      (j) => bound(j, 'hero.unit')['rect'] = [1250, 580, 160, 40],
      PackRule.offCanvas,
      'hero.unit',
    );
    refuses(
      'a page\'s element on the dots',
      (j) {
        final pages = el(j, (e) => e['kind'] == 'pages');
        (((pages['children'] as List).first as List).first as Map)['rect'] = [
          0,
          230,
          300,
          80,
        ];
      },
      PackRule.offCanvas,
      'range.value',
    );
    refuses(
      'a control\'s child outside it',
      (j) {
        final badge = el(j, (e) => e['name'] == 'modeBadge');
        ((badge['child'] as List).first as Map)['rect'] = [0, 0, 260, 80];
      },
      PackRule.offCanvas,
      'mode.label',
    );
    refuses(
      'a lock element outside the face',
      (j) {
        (((j['lock'] as Map)['elements'] as List).first as Map)['rect'] = [
          0,
          0,
          700,
          96,
        ];
      },
      PackRule.offCanvas,
      'lock.time',
    );
  });

  group('clear of core', () {
    refuses(
      'a label in the tell-tale row',
      (j) => el(j, (e) => e['text'] == 'Battery')['rect'] = [96, 76, 200, 32],
      PackRule.underCore,
      'label "Battery"',
      scene: PackScene.parked,
    );
    refuses(
      'the temperatures under the nav bar, navigating',
      (j) => el(j, (e) => e['name'] == 'temps')['rect'] = [96, 600, 200, 80],
      PackRule.underCore,
      'temps',
      scene: PackScene.navActive,
    );
    refuses(
      'a wallpaper readout under core’s fallback Trunk key',
      (j) {
        dash(j).removeWhere((e) => (e as Map)['name'] == 'trunkKey');
        dash(j).add({
          'kind': 'label',
          'text': 'Battery',
          'rect': [0, 500, 112, 30],
          'size': 20,
          'color': 'bone',
        });
      },
      PackRule.underCore,
      'label "Battery"',
      scene: PackScene.parked,
    );
    passes(
      'a shape under the strip',
      (j) => dash(j).add({
        'kind': 'shape',
        'shape': 'rect',
        'rect': [0, 0, 1280, 72],
        'fill': 'inkLift',
      }),
    );
    passes('the clock under the banner\'s reach is faded, not covered', (j) {});
  });

  group('nothing overlapping', () {
    refuses(
      'the battery on the mode badge',
      (j) => bound(j, 'battery.soc')['rect'] = [96, 250, 200, 72],
      PackRule.overlap,
      'battery.soc',
    );
    refuses(
      'the unit across the dial\'s ring',
      (j) => bound(j, 'hero.unit')['rect'] = [400, 540, 120, 40],
      PackRule.overlap,
      'hero.unit',
    );
    passes('two readouts of different modes in one place', (j) {
      for (final m in ['ECO', 'SPORT']) {
        dash(j).add({
          'kind': 'label',
          'text': 'Go',
          'rect': [400, 120, 100, 40],
          'size': 24,
          'color': 'ash',
          'when': 'mode:$m',
        });
      }
    });
    refuses(
      'two readouts of one mode in one place',
      (j) {
        for (final _ in [1, 2]) {
          dash(j).add({
            'kind': 'label',
            'text': 'Go',
            'rect': [400, 120, 100, 40],
            'size': 24,
            'color': 'ash',
            'when': 'mode:ECO',
          });
        }
      },
      PackRule.overlap,
      'label "Go"',
    );
    passes('parked and riding readouts in one place', (j) {
      dash(j).add({
        'kind': 'label',
        'text': 'Stop',
        'rect': [400, 120, 100, 40],
        'size': 24,
        'color': 'ash',
        'when': 'parked',
      });
      dash(j).add({
        'kind': 'label',
        'text': 'Go',
        'rect': [400, 120, 100, 40],
        'size': 24,
        'color': 'ash',
        'when': 'riding',
      });
    });
  });

  group('text fits, and is big enough', () {
    // SMART PARK (0.6.0-beta.28) is wider than the CHARGING packs were
    // sized by; core draws it smaller to fit, as any text that is not free.
    void modeSlot(Map<String, dynamic> j, int width) {
      final badge = el(j, (e) => e['name'] == 'modeBadge');
      badge['rect'] = [96, 240, width, 80];
      ((badge['child'] as List)[0] as Map)['rect'] = [0, 0, width, 80];
    }

    passes('the mode slot narrower than SMART PARK, drawn smaller above the floor', (j) => modeSlot(j, 160));
    refuses(
      'the mode slot so narrow SMART PARK would go under the floor',
      (j) => modeSlot(j, 120),
      PackRule.textFit,
      'mode.label',
    );
    refuses(
      'the speed in too narrow a rect',
      (j) => bound(j, 'hero.text')['rect'] = [480, 300, 160, 180],
      PackRule.textFit,
      'hero.text',
    );
    refuses(
      'a label too small anywhere',
      (j) => el(j, (e) => e['text'] == 'Battery')['size'] = 18,
      PackRule.textFloor,
      'label "Battery"',
    );
    refuses(
      'the range too small to read on the move',
      (j) {
        final pages = el(j, (e) => e['kind'] == 'pages');
        (((pages['children'] as List).first as List).first as Map)['size'] = 24;
      },
      PackRule.textFloor,
      'range.value',
      scene: PackScene.riding,
    );
  });

  group('touch', () {
    refuses(
      'a narrow Apps key',
      (j) => el(j, (e) => e['name'] == 'appsKey')['rect'] = [960, 120, 60, 80],
      PackRule.touchFloor,
      'appsKey',
    );
    refuses(
      'a narrow trip reset',
      (j) {
        ((el(j, (e) => e['name'] == 'trip')['reset'] as List).first
            as Map)['rect'] = [
          240,
          0,
          60,
          64,
        ];
      },
      PackRule.touchFloor,
      'trip',
    );
  });

  group('must-haves, in every scene', () {
    refuses(
      'no battery',
      (j) => dash(j).remove(bound(j, 'battery.soc')),
      PackRule.mustHave,
      'dash',
      scene: PackScene.parked,
    );
    refuses(
      'the speed only at a stop',
      (j) => bound(j, 'hero.text')['when'] = 'parked',
      PackRule.mustHave,
      'dash',
      scene: PackScene.riding,
    );
    refuses(
      'the mode only on a page',
      (j) {
        dash(j).remove(el(j, (e) => e['name'] == 'modeBadge'));
        final pages = el(j, (e) => e['kind'] == 'pages');
        ((pages['children'] as List)[1] as List).add({
          'kind': 'readout',
          'bind': 'mode.label',
          'rect': [0, 150, 300, 40],
          'size': 26,
          'color': 'mode',
        });
      },
      PackRule.mustHave,
      'dash',
    );
    refuses(
      'the battery where the banner reaches',
      (j) => bound(j, 'battery.soc')['rect'] = [320, 150, 180, 64],
      PackRule.mustHave,
      'battery.soc',
    );
  });

  group('art', () {
    refuses(
      'two arts',
      (j) => dash(j).insert(1, {
        'kind': 'art',
        'name': 'ember',
        'rect': [0, 0, 1280, 768],
      }),
      PackRule.cap,
      'art',
    );
    refuses(
      'art not on the whole canvas',
      (j) => (dash(j).first as Map)['rect'] = [0, 0, 640, 768],
      PackRule.cap,
      'art',
    );
    refuses(
      'art over an element',
      (j) => dash(j).add(dash(j).removeAt(0)),
      PackRule.cap,
      'art',
    );
  });

  refuses(
    'a host core cannot draw',
    (j) {
      final host = j['host'] as Map;
      host['statusStrip'] = 'top';
      host['strip'] = {'clear': true};
    },
    PackRule.badValue,
    'host',
  );

  test('a pack\'s host is refused exactly when core\'s HostChoices are', () {
    for (final strip in StripEdge.values) {
      for (final pull in QuickControlsPull.values) {
        for (final anchor in TelltaleAnchor.values) {
          for (final shade in [false, true]) {
            for (final entries in [
              <AppsEntry>{},
              {AppsEntry.swipeUp},
              {AppsEntry.clusterKey},
              AppsEntry.values.toSet(),
            ]) {
              for (final (slots, clear, onCharging) in [
                (false, false, false),
                (true, false, false),
                (false, true, false),
                (false, false, true),
              ]) {
                for (final layout in LockLayout.values) {
                  final core = HostChoices(
                    statusStrip: strip,
                    quickControls: pull,
                    telltales: anchor,
                    shade: shade ? const ShadeStyle() : null,
                    appsEntry: entries,
                    strip: StripStyle(
                      slots: slots ? const {StripSlot.centre} : const {},
                      clear: clear,
                      onCharging: onCharging,
                    ),
                    lock: LockStyle(layout: layout),
                  );
                  final pack = PackHost(
                    statusStrip: strip.name,
                    quickControls: pull.name,
                    telltales: anchor.name,
                    shade: shade,
                    appsEntry: {for (final e in entries) e.name},
                    slots: slots ? const {'centre': []} : const {},
                    stripClear: clear,
                    stripOnCharging: onCharging,
                    lockLayout: layout.name,
                  );
                  expect(
                    pack.validate().isEmpty,
                    core.validate().isEmpty,
                    reason:
                        '$strip $pull $anchor $shade $entries $slots $clear $onCharging $layout',
                  );
                }
              }
            }
          }
        }
      }
    }
  });

  group('core\'s options from PR #16', () {
    /// The full fixture with the strip along the bottom: the right edge's
    /// handle needs the pages and the trip 4 px further left.
    Map<String, dynamic> bottom({
      Map<String, dynamic>? strip,
      Map<String, dynamic>? lock,
    }) {
      final j = full();
      j['host'] = {
        'statusStrip': 'bottom',
        'quickControls': 'rightEdge',
        'appsEntry': ['swipeUp', 'clusterKey'],
        'strip': ?strip,
        'lock': ?lock,
      };
      for (final e in dash(j).cast<Map<String, dynamic>>()) {
        if (e['kind'] == 'pages' || e['name'] == 'trip') {
          e['rect'] = [
            936,
            (e['rect'] as List)[1],
            300,
            (e['rect'] as List)[3],
          ];
        }
      }
      return jsonDecode(jsonEncode(j)) as Map<String, dynamic>;
    }

    Map<String, dynamic> slots({
      List<Map<String, dynamic>>? leading,
      List<Map<String, dynamic>>? centre,
      bool onCharging = false,
      bool clear = false,
    }) => {
      'slots': {'leading': ?leading, 'centre': ?centre},
      'onCharging': onCharging,
      'clear': clear,
    };
    Map<String, dynamic> soc([List<num> rect = const [0, 8, 200, 56]]) => {
      'kind': 'readout',
      'bind': 'battery.soc',
      'rect': rect,
      'size': 40,
      'color': 'bone',
    };
    Map<String, dynamic> trunk([List<num> rect = const [216, 0, 96, 72]]) => {
      'kind': 'control',
      'name': 'trunkKey',
      'rect': rect,
      'when': 'charging',
    };

    void checks(
      String what,
      Map<String, dynamic> j, {
      PackRule? rule,
      String? where,
    }) {
      test(what, () {
        final r = check(j);
        if (rule == null) {
          expect(r, isEmpty, reason: r.join('\n'));
        } else {
          expect(r, isNotEmpty);
          expect(
            r.every((x) => x.rule == rule && x.where.contains(where!)),
            isTrue,
            reason: r.join('\n'),
          );
        }
      });
    }

    checks('the strip at the bottom, no options', bottom());
    test('the strip fixture passes, every option at once', () {
      final r = checkPack(
        parsePack(
          File('test/theme_pack/fixtures/strip.odtheme').readAsBytesSync(),
        ).pack!,
        pictures: pictures,
      );
      expect(r, isEmpty, reason: r.join('\n'));
    });
    test('art, a shape or a picture under a clear strip', () {
      final r = check(bottom(strip: slots(clear: true)));
      expect(
        {
          for (final x in r)
            if (x.rule == PackRule.underCore) x.where.split(' (').last,
        },
        {'art pulse)', 'shape circle)', 'image)'},
        reason: r.join('\n'),
      );
    });
    checks(
      'a readout in the leading slot and the trunk in the centre on the charging face',
      bottom(
        strip: slots(
          leading: [soc()],
          centre: [
            soc([0, 8, 200, 56]),
            trunk(),
          ],
          onCharging: true,
        ),
      ),
    );
    checks(
      'a slot\'s element past its slot',
      bottom(
        strip: slots(
          leading: [
            soc([40, 8, 200, 56]),
          ],
        ),
      ),
      rule: PackRule.offCanvas,
      where: 'host.strip.slots.leading',
    );
    checks(
      'a key in a slot under the strip\'s floor',
      bottom(
        strip: slots(
          centre: [
            trunk([0, 0, 72, 72]),
          ],
          onCharging: true,
        ),
      ),
      rule: PackRule.touchFloor,
      where: 'host.strip.slots.centre',
    );
    checks(
      'two in a slot over each other',
      bottom(
        strip: slots(
          centre: [
            soc(),
            soc([100, 8, 200, 56]),
          ],
        ),
      ),
      rule: PackRule.overlap,
      where: 'host.strip.slots.centre',
    );
    checks(
      'a figure in a slot under the riding floor',
      bottom(strip: slots(leading: [soc()..['size'] = 22])),
      rule: PackRule.textFloor,
      where: 'host.strip.slots.leading',
    );
    checks(
      'the strip on charging with no charging face of the pack\'s',
      bottom(strip: slots(onCharging: true))..remove('charging'),
      rule: PackRule.badValue,
      where: 'host.strip.onCharging',
    );
    checks(
      'a slot\'s text that the strip\'s ink cannot hold',
      bottom(strip: slots(leading: [soc()..['color'] = 'slate'])),
      rule: PackRule.contrast,
      where: 'host.strip.slots.leading',
    );

    test('a clear strip is held to the ground under it: core\'s words over a gradient that turns light under it are refused', () {
      final j = bottom(strip: slots(clear: true));
      final grounds = j['backgrounds'] as List;
      for (final b in grounds.cast<Map<String, dynamic>>()) {
        b
          ..remove('gradient')
          ..remove('dark')
          ..remove('light')
          ..['gradient'] = {
            'colors': ['ink', 'ink', 'bone'],
            'stops': [0, 0.9, 1],
          };
      }
      final r = check(j);
      expect(
        r.where(
          (x) => x.where == 'host.strip.clear' && x.rule == PackRule.contrast,
        ),
        isNotEmpty,
        reason: r.join('\n'),
      );
    });

    test('a clear strip over a picture finds the scrim it needs', () {
      final j = bottom(strip: slots(clear: true));
      j['backgrounds'] = [
        {'id': 'pic', 'name': 'Picture', 'image': 'badge'},
      ];
      final grey = PackPicture(
        1280,
        768,
        Uint8List.fromList([
          for (var i = 0; i < 1280 * 768; i++) ...[120, 120, 120, 255],
        ]),
      );
      final result = checkPackFully(
        parsed(j),
        pictures: {...pictures, 'badge': grey},
      );
      expect(
        result.scrims['host.strip.clear'],
        greaterThan(0),
        reason: result.refusals.join('\n'),
      );
    });

    checks(
      'the centred lock with a face in its band',
      bottom(lock: {'layout': 'centre'})
        ..['lock'] = {
          'elements': [
            {
              'kind': 'readout',
              'bind': 'lock.time',
              'rect': [0, 0, 400, 80],
              'size': 56,
              'color': 'bone',
            },
          ],
        },
    );
    checks(
      'a lock face too tall for the centred band',
      bottom(lock: {'layout': 'centre'}),
      rule: PackRule.offCanvas,
      where: 'lock',
    );
  });
}
