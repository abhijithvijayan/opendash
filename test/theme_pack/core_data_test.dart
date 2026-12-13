import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/screens/dashboard/dashboard_screen.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/theme_pack/pack_scenes.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/widgets/controls/control_panel.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';
import 'package:opendash/widgets/controls/edge_handle.dart';
import 'package:opendash/widgets/indicators/telltale_strip.dart';
import 'package:opendash/widgets/overlays/alert_overlay.dart';
import 'package:opendash/widgets/overlays/call_overlay.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import '../conformance/dashboard_layout_test.dart' show tapsFor;
import '../conformance/support.dart';

/// A cluster that draws nothing, so all that is measured is core.
class _Probe extends DashSkin {
  const _Probe(this.host);
  @override
  final HostChoices host;
  @override
  String get id => 'probe';
  @override
  String get name => 'Probe';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  Widget buildCluster(ClusterKit kit) => const SizedBox.expand();
}

/// A probe that fills each slot of the bottom strip with a keyed box.
class _Slots extends _Probe {
  const _Slots(super.host);
  @override
  Widget? buildStripSlot(
    StripSlot slot,
    ClusterKit kit, {
    bool charging = false,
  }) => SizedBox.expand(key: ValueKey('slot-${slot.name}'));
}

/// Each line of text drawn under [of] and shown, as its ink lies on the
/// canvas: the box a plate is fitted to.
List<(String, Rect)> _inkedText(Dash d, Finder of) {
  final scale = 1280 / (d.profile.pixels.width / (d.profile.dpi / 160));
  bool shown(RenderObject o) {
    for (RenderObject? p = o; p != null; p = p.parent) {
      if (p is RenderOpacity && p.opacity == 0) return false;
      if (p is RenderAnimatedOpacity && p.opacity.value == 0) return false;
    }
    return true;
  }

  return [
    for (final e in find
        .descendant(of: of, matching: find.byType(RichText))
        .evaluate())
      if (e.renderObject case final RenderParagraph p
          when p.hasSize && shown(p) && p.text.toPlainText().trim().isNotEmpty)
        if (p.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: p.text.toPlainText().length),
            )
            case final boxes when boxes.isNotEmpty)
          () {
            final b = boxes
                .map((x) => x.toRect())
                .reduce((a, b) => a.expandToInclude(b));
            final ink = Rect.fromLTRB(b.left, b.top + 0.16 * b.height, b.right, b.bottom - 0.08 * b.height);
            return (
              p.text.toPlainText(),
              Rect.fromPoints(p.localToGlobal(ink.topLeft) * scale, p.localToGlobal(ink.bottomRight) * scale),
            );
          }(),
  ];
}

/// Text of [texts] that no region of [regions] holds: measured where its
/// plate is fitted, the region its middle is in, and lying within it.
List<String> _loose(List<(String, Rect)> texts, List<CoreRegion> regions) => [
  for (final (text, ink) in texts)
    // The region the word lies most in: where two regions meet (the side
    // lock's clock over its date), a word a pixel higher on another
    // rasteriser must not be judged by its neighbour (Linux CI, 2026-12-13).
    if (([
              for (final r in regions)
                if (r.rect.inflate(8).contains(ink.center) &&
                    (r.ring?.contains(ink.center) ?? true))
                  r,
            ]..sort((a, b) => _overlap(b.rect, ink).compareTo(_overlap(a.rect, ink))))
            .firstOrNull
        case final home
        when home == null ||
            !home.rect.inflate(10).contains(ink.topLeft) ||
            !home.rect.inflate(10).contains(ink.bottomRight))
      '"$text" $ink in ${home?.id}',
];

double _overlap(Rect a, Rect b) {
  final i = a.intersect(b);
  return i.width <= 0 || i.height <= 0 ? 0 : i.width * i.height;
}

bool _near(Rect? a, Rect b) =>
    a != null &&
    [
      (a.left, b.left),
      (a.top, b.top),
      (a.right, b.right),
      (a.bottom, b.bottom),
    ].every((p) => (p.$1 - p.$2).abs() < 0.5);

const _bothSlots = HostChoices(
  statusStrip: StripEdge.bottom,
  strip: StripStyle(slots: {StripSlot.leading, StripSlot.centre}),
);

const _hosts = {
  'top pull with shade': HostChoices(
    quickControls: QuickControlsPull.topPull,
    shade: ShadeStyle(),
  ),
  'right edge': HostChoices(),
  'top-right pull': HostChoices(quickControls: QuickControlsPull.topRightPull),
  'bottom strip': HostChoices(statusStrip: StripEdge.bottom),
  'tell-tales after the lamps, apps key': HostChoices(
    quickControls: QuickControlsPull.topPull,
    telltales: TelltaleAnchor.statusLeft,
    appsEntry: {AppsEntry.clusterKey},
  ),
  'tell-tales in the strip': HostChoices(telltales: TelltaleAnchor.inStatus),
};

List<CoreLayer> _standing(HostChoices h, PackScene s) => PackCore.standing(
  stripAtBottom: h.statusStrip == StripEdge.bottom,
  telltales: h.telltales.name,
  quickControls: h.quickControls.name,
  nav: h.nav.name,
  appsEntry: {for (final a in h.appsEntry) a.name},
  scene: s,
);

void main() {
  test('the floors are core\'s', () {
    expect(PackCore.textFloor, DashType.floor);
    expect(PackCore.ridingLabel, DashType.ridingLabel);
    expect(PackCore.ridingValue, DashType.ridingValue);
    expect(PackCore.touchMin, DashTouch.min);
    expect(PackCore.touchControl, DashTouch.control);
    expect(PackCore.touchPrimary, DashTouch.primary);
    expect(PackCore.touchCritical, DashTouch.critical);
  });

  test('the families are the bundled ones', () {
    final declared = RegExp(r'^\s*- family: (.+)$', multiLine: true)
        .allMatches(File('pubspec.yaml').readAsStringSync())
        .map((m) => m.group(1)!.trim())
        .toSet();
    expect(PackCore.families.toSet(), declared);
  });

  test('the built-in ids are the registry\'s', () {
    expect(PackCore.builtInIds, {for (final t in themeRegistry) t.id});
  });

  test('Classic\'s protected regions', () {
    expect(
      [
        for (final r in PackCore.classicProtected)
          (r.id, r.rect, r.kind, r.inks, r.ring),
      ],
      [
        for (final r in classicTheme.protectedRegions)
          (r.id, r.rect, r.kind.name, r.inks, r.ring),
      ],
    );
  });

  group('Classic\'s regions hold what it draws over a picture', () {
    setUpAll(loadDashFonts);
    final dial = PackCore.classicProtected.firstWhere(
      (r) => r.id == 'dial-arc',
    );
    final ticks = PackCore.classicProtected.firstWhere(
      (r) => r.id == 'dial-ticks',
    );
    final numerals = PackCore.classicProtected.firstWhere(
      (r) => r.id == 'dial-numerals',
    );
    // Where the system pack puts the dial.
    const dialAt = Offset(300, 90);

    for (final ring in [dial, ticks, numerals]) {
      test('${ring.id}\'s rect is its ring\'s bounds', () {
        final b = ring.ring!.bounds;
        expect(ring.rect, Rect.fromLTRB(b.left.floorToDouble(), b.top.floorToDouble(), b.right.ceilToDouble(), b.bottom.ceilToDouble()));
        expect(ring.ring!.center, dialAt + SpeedDial.center);
      });
    }

    // The dial's glass stays off the keys left of it, and apart from the
    // power row's plate under it.
    test('the dial\'s glass keeps clear of the keys and the power row', () {
      final keys = PackCore.classicProtected.firstWhere((r) => r.id == 'left-keys').rect;
      final power = PackCore.classicProtected.firstWhere((r) => r.id == 'power').rect;
      for (final (max, miles) in [(80, false), (200, false), (40, true), (120, true)]) {
        final g = dialGlass(max, useMiles: miles);
        for (final path in [g.band, g.ticks, g.plates]) {
          final drawn = path.shift(dialAt);
          for (final (what, keep) in [('the keys', keys), ('the trunk key', PackCore.trunkKeyRect)]) {
            for (var y = keep.top; y < keep.bottom; y += 2) {
              for (var x = keep.left; x < keep.right; x += 2) {
                expect(drawn.contains(Offset(x, y)), isFalse, reason: '$what at $x,$y, $max');
              }
            }
          }
          // The power row's words start well inside its rect.
          for (var y = power.top; y <= power.bottom; y += 2) {
            for (var x = power.left + 24; x <= power.right - 24; x += 2) {
              expect(drawn.contains(Offset(x, y)), isFalse, reason: 'the power row at $x,$y');
            }
          }
        }
      }
    });

    test('the glass the dial draws lies in the rings measured', () {
      for (final (max, miles) in [(80, false), (200, false), (40, true), (120, true)]) {
        final g = dialGlass(max, useMiles: miles);
        for (final (what, path, ring) in [('band', g.band, dial), ('tick', g.ticks, ticks)]) {
          final drawn = path.shift(dialAt);
          final b = drawn.getBounds();
          for (var y = b.top; y <= b.bottom; y += 2) {
            for (var x = b.left; x <= b.right; x += 2) {
              if (drawn.contains(Offset(x, y))) {
                expect(ring.ring!.contains(Offset(x, y)), isTrue, reason: '$what at $x,$y');
              }
            }
          }
        }
      }
    });

    // Every scale a scooter can bring, in km/h and in miles.
    for (final (miles, max) in [
      for (var m = 80; m <= 200; m += 20) (false, m),
      for (var m = 40; m <= 120; m += 20) (true, m),
    ]) {
      test('the rings hold the arc, every tick and numeral of 0-$max ${miles ? 'mph' : 'km/h'}', () {
        final ring = dial.ring!;
        final maxKmh = miles ? max * kmPerMile : max.toDouble();
        void holds(Offset local, String what) => expect(
          ring.contains(dialAt + local),
          isTrue,
          reason: '$what at ${dialAt + local}',
        );
        const c = SpeedDial.center, r = SpeedDial.radius;
        for (var i = 0; i <= 64; i++) {
          final a = (150 + 240 * i / 64) * math.pi / 180;
          final at = Offset(math.cos(a), math.sin(a));
          holds(c + at * (r - 6), 'the arc');
          holds(c + at * (r + 6), 'the arc');
        }
        for (var v = 0; v <= max; v += 5) {
          final kmh = miles ? v * kmPerMile : v.toDouble();
          final a = (150 + kmh / maxKmh * 240) * math.pi / 180;
          final at = Offset(math.cos(a), math.sin(a));
          for (final d in [10.0, 26.0]) {
            expect(ticks.ring!.contains(dialAt + c + at * (r + d)), isTrue, reason: 'tick $v');
          }
          if (v % (miles ? 10 : 20) != 0) continue;
          final tp = TextPainter(
            text: TextSpan(text: '$v', style: DashText.scale),
            textDirection: TextDirection.ltr,
          )..layout();
          final box = (scaleNumeralCenter(kmh, tp.size, maxKmh: maxKmh) -
                  Offset(tp.width / 2, tp.height / 2)) &
              tp.size;
          // Its ink, as a plate measures one line.
          final ink = Rect.fromLTRB(
            box.left,
            box.top + 0.16 * box.height,
            box.right,
            box.bottom - 0.08 * box.height,
          );
          for (final p in [ink.topLeft, ink.topRight, ink.bottomLeft, ink.bottomRight, ink.center]) {
            expect(numerals.ring!.contains(dialAt + p), isTrue, reason: 'numeral $v at ${dialAt + p}');
          }
        }
      });
    }

    for (final profile in profiles) {
      for (final (scene, set) in <(String, void Function(Dash))>[
        ('ready', (d) => d.vehicle.setVehicleState(VehicleState.ready)),
        ('parked', (d) => d.vehicle.setVehicleState(VehicleState.parked)),
        (
          'riding',
          (d) => d.vehicle
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(48)
            ..setPower(8.5),
        ),
        (
          'regenerating',
          (d) => d.vehicle
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(48)
            ..setPower(-6.5),
        ),
        (
          'reversing',
          (d) => d.vehicle
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(4)
            ..debugSetMotion(reverse: true),
        ),
        (
          'cruising',
          (d) => d.vehicle
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(48)
            ..setCruise(CruiseMode.active),
        ),
      ]) {
        testWidgets(
          'every word on the cluster lies in a region at ${profile.name}, $scene',
          (tester) async {
            final d = await Dash.boot(tester, profile, theme: classicTheme);
            set(d);
            await d.settle();
            await tester.pump(const Duration(seconds: 1));
            final loose = _loose(
              _inkedText(d, find.byKey(const ValueKey('theme-cluster'))),
              PackCore.classicProtected,
            );
            expect(loose, isEmpty);
          },
        );
      }
    }
  });

  test(
    'the lock face',
    () => expect(PackCore.lockFace, const LockStyle().faceRect),
  );

  test('the fallback Trunk key uses the reserved left gutter', () {
    expect(PackCore.trunkKeyRect, const Rect.fromLTWH(16, 488, 96, 80));
    expect(
      PackCore.trunkKeyRect.bottom,
      lessThanOrEqualTo(568),
      reason: 'above the navigation arrows',
    );
    expect(
      PackCore.trunkKeyRect.top,
      greaterThanOrEqualTo(488),
      reason: 'below the hero readout',
    );
  });

  test('the alert reach is the banner and the call bar under the top band', () {
    expect(
      PackCore.alertReach(stripAtBottom: false),
      Rect.fromLTRB(
        0,
        StatusBar.height,
        1280,
        StatusBar.height + AlertOverlay.height + ActiveCallBar.height,
      ),
    );
    expect(
      PackCore.alertReach(stripAtBottom: true),
      PackCore.alertReach(stripAtBottom: false),
    );
  });

  test('the tell-tale band holds every lamp at once', () {
    // Each lamp is a cell of its icon and a gap; the speed limit lamp writes its figure beside it.
    expect(
      PackCore.standing(
        stripAtBottom: false,
        telltales: 'belowStatus',
        quickControls: 'topPull',
        nav: 'bar',
        appsEntry: const {},
        scene: PackScene.riding,
      ).firstWhere((l) => l.name == 'tell-tales').rect.height,
      TelltaleStrip.height,
    );
  });

  test(
    'every control has a floor, and no floor is below what a theme is held to',
    () {
      expect(PackCore.controlFloors.keys.toSet(), {
        'modeBadge',
        'modePicker',
        'trip',
        'temps',
        'appsKey',
        'settingsKey',
        'trunkKey',
        'shortcutKey', //
        'mediaTransport',
        'navClose',
        'turnArrow',
        'volumeKey',
        'chargeLimitKey',
      });
      const keys = {
        'modeBadge': 'mode-badge',
        'trip': 'trip-key',
        'temps': 'temps-key',
        'appsKey': 'apps-key',
        'settingsKey': 'settings-key',
        'trunkKey': 'dash-trunk',
        'shortcutKey': 'shortcut-key',
        'navClose': 'nav-close',
        'volumeKey': 'volume-key',
        'chargeLimitKey': 'charge-limit-key',
      };
      for (final MapEntry(key: name, value: key) in keys.entries) {
        final held = [for (final taps in tapsFor.values) ?taps[key]];
        expect(held, isNotEmpty, reason: key);
        final w = held.map((s) => s.$1).reduce((a, b) => a < b ? a : b);
        final h = held.map((s) => s.$2).reduce((a, b) => a < b ? a : b);
        expect(PackCore.controlFloors[name], Size(w, h), reason: name);
      }
      for (final key in const ['np-prev', 'np-play', 'np-next']) {
        for (final taps in tapsFor.values) {
          if (taps[key] case final s?) {
            expect(
              (PackCore.controlFloors['mediaTransport']!.width - 16) / 3,
              lessThanOrEqualTo(s.$1 + 0.01),
            );
          }
        }
      }
    },
  );

  group('the lock regions', () {
    setUpAll(loadDashFonts);
    for (final profile in profiles) {
      for (final (layout, theme) in [
        ('side', classicTheme),
        ('centre', const _Probe(HostChoices(lock: LockStyle(layout: LockLayout.centre)))),
      ]) {
        for (final (scene, set) in <(String, void Function(Dash))>[
          ('waiting', (d) {}),
          (
            'charging, full',
            (d) => d.vehicle
              ..setBattery(100)
              ..setCharging(true),
          ),
          ('low', (d) => d.vehicle.setBattery(4)),
          ('not connected', (d) => d.vehicle.setConnected(false)),
        ]) {
          testWidgets(
            'hold every word the $layout lock draws at ${profile.name}, $scene',
            (tester) async {
              final d = await Dash.boot(tester, profile, theme: theme);
              d.vehicle.setLocked(true);
              await d.settle();
              set(d);
              await d.settle();
              await tester.pump(const Duration(seconds: 1));
              final texts = _inkedText(d, find.byType(LockedScreen));
              expect(texts.map((t) => t.$1), contains('v$appVersion'));
              expect(_loose(texts, PackCore.lockRegionsFor(layout)), isEmpty);
            },
          );
        }
      }
    }

    testWidgets('are where the lock screen draws', (tester) async {
      final d = await Dash.boot(tester, profiles.first);
      d.vehicle.setLocked(true);
      await d.settle();
      Rect region(String id) =>
          PackCore.lockRegions.firstWhere((r) => r.id == id).rect;
      bool inside(Rect outer, Rect r) =>
          outer.inflate(1).contains(r.topLeft) &&
          outer.inflate(1).contains(r.bottomRight);
      void near(Rect a, Rect b) {
        for (final (x, y) in [
          (a.left, b.left),
          (a.top, b.top),
          (a.right, b.right),
          (a.bottom, b.bottom),
        ]) {
          expect(x, closeTo(y, 0.5), reason: '$a against $b');
        }
      }

      near(d.rect('lock-emergency')!, region('emergency'));
      near(d.rect('lock-brightness')!, region('brightness'));
      expect(inside(region('heading'), d.rect('lock-heading')!), isTrue);
      expect(region('way-out').left, region('emergency').right);
      expect(region('way-out').right, const LockStyle().faceRect.right);
    });

    testWidgets(
      'with the keys in the middle, are where that lock screen draws',
      (tester) async {
        const style = LockStyle(layout: LockLayout.centre);
        final d = await Dash.boot(
          tester,
          profiles.first,
          theme: const _Probe(HostChoices(lock: style)),
        );
        d.vehicle
          ..setConnected(false)
          ..setLocked(true);
        await d.settle();
        Rect region(String id) =>
            PackCore.lockRegionsCentre.firstWhere((r) => r.id == id).rect;
        List<Rect> regionsStartingWith(String prefix) => [
          for (final r in PackCore.lockRegionsCentre)
            if (r.id.startsWith(prefix)) r.rect,
        ];
        Rect bounds(List<Rect> rects) => Rect.fromLTRB(
          rects.map((r) => r.left).reduce(math.min),
          rects.map((r) => r.top).reduce(math.min),
          rects.map((r) => r.right).reduce(math.max),
          rects.map((r) => r.bottom).reduce(math.max),
        );
        bool inside(Rect outer, Rect r) =>
            outer.inflate(1).contains(r.topLeft) &&
            outer.inflate(1).contains(r.bottomRight);
        expect(PackCore.lockFaceCentre, style.faceRect);
        expect(PackCore.lockFaceFor('centre'), style.faceRect);
        expect(PackCore.lockRegionsFor('side'), PackCore.lockRegions);
        expect(bounds(regionsStartingWith('keypad-')), style.keypadRect);
        expect(bounds(regionsStartingWith('face-')), style.faceRect);
        final emergency = d.rect('lock-emergency')!;
        expect(
          _near(emergency, region('emergency')),
          isTrue,
          reason: '$emergency',
        );
        expect(emergency.height, DashTouch.critical);
        expect(
          inside(region('brightness'), d.rect('lock-brightness')!),
          isTrue,
        );
        expect(
          inside(
            region('heading'),
            (d.rect('lock-heading') ?? d.rect('lock-not-connected'))!,
          ),
          isTrue,
        );
        expect(region('way-out'), style.wayOutRoom);
        final stock = d.rect('lock-stock')!;
        expect(inside(region('way-out'), stock), isTrue, reason: '$stock');
        expect(stock.height, greaterThanOrEqualTo(DashTouch.min));
        for (final k in ['lock-time', 'lock-soc', 'lock-range']) {
          expect(inside(style.faceRect, d.rect(k)!), isTrue, reason: k);
        }
        expect(d.rect('lock-version')!.overlaps(style.faceRect), isFalse);
        // The face's line flows, and what is over the keys takes turns:
        // those may reach into each other, their plates meeting as one.
        bool shares(String a, String b) =>
            (a.startsWith('face-') && b.startsWith('face-')) ||
            ({a, b}.difference(const {'heading', 'message', 'pin-dots', 'pin-hint'}).isEmpty);
        for (final a in PackCore.lockRegionsCentre) {
          for (final b in PackCore.lockRegionsCentre) {
            if (a.id.compareTo(b.id) < 0 && !shares(a.id, b.id)) {
              expect(
                a.rect.deflate(0.5).overlaps(b.rect.deflate(0.5)),
                isFalse,
                reason: '${a.id} ${b.id}',
              );
            }
          }
        }
      },
    );
  });

  test('the strip\'s slots and band are core\'s', () {
    expect(PackCore.stripSlots, {
      for (final s in StripSlot.values) s.name: StripStyle.rectOf(s),
    });
    expect(PackCore.stripBand, StripStyle.band);
    expect(
      PackCore.stripBand,
      Rect.fromLTWH(0, 768 - StatusBar.height, 1280, StatusBar.height),
    );
    expect(PackCore.slotControls, StripStyle.slotControls);
    expect(PackCore.slotTouch, const Size(DashTouch.min, DashTouch.control));
    for (final r in PackCore.stripSlots.values) {
      expect(
        PackCore.stripBand.contains(r.topLeft) &&
            PackCore.stripBand.inflate(0.1).contains(r.bottomRight),
        isTrue,
      );
      expect(r.height, greaterThanOrEqualTo(PackCore.slotTouch.height));
    }
  });

  group('the strip\'s slots', () {
    setUpAll(loadDashFonts);
    testWidgets(
      'lie where the data says, the lamps after the leading one, the clock right of the centre',
      (tester) async {
        final d = await Dash.boot(
          tester,
          profiles.first,
          theme: const _Slots(_bothSlots),
        );
        await d.settle();
        for (final s in StripSlot.values) {
          final r = d.rect('slot-${s.name}')!;
          expect(
            _near(r, StripStyle.rectOf(s)),
            isTrue,
            reason: '${s.name}: $r',
          );
        }
        final clock = d.rect('status-clock')!;
        expect(clock.left, greaterThanOrEqualTo(StripStyle.centreRect.right));
      },
    );

    testWidgets(
      'the centre gives way while the lamps reach it, and the leading one never covers them',
      (tester) async {
        final d = await Dash.boot(
          tester,
          profiles.first,
          theme: const _Slots(_bothSlots),
        );
        d.vehicle
          ..setDerating(true)
          ..setSideStand(true)
          ..setTrunkOpen(true)
          ..setServiceIndicator(true)
          ..setHighBeam(true);
        await d.settle();
        expect(
          d.rect('slot-centre')?.width ?? 0,
          0,
          reason: 'the lamps reach the centre slot',
        );
        final chip = d.rect('status-derated')!;
        expect(chip.left, greaterThanOrEqualTo(StripStyle.leadingRect.right));
        d.vehicle
          ..setDerating(false)
          ..setSideStand(false)
          ..setTrunkOpen(false)
          ..setServiceIndicator(false);
        await d.settle();
        expect(_near(d.rect('slot-centre'), StripStyle.centreRect), isTrue);
        d.container
            .read(toastProvider.notifier)
            .show('Park on level ground to turn on hill hold');
        await d.settle();
        expect(
          d.rect('slot-centre')?.width ?? 0,
          0,
          reason: 'a message takes the clock\'s room and the centre\'s',
        );
      },
    );

    testWidgets('only along the bottom, and not over a full-screen page', (
      tester,
    ) async {
      final d = await Dash.boot(
        tester,
        profiles.first,
        theme: const _Slots(
          HostChoices(strip: StripStyle(slots: {StripSlot.centre})),
        ),
      );
      await d.settle();
      expect(find.byKey(const ValueKey('slot-centre')), findsNothing);
    });
  });

  group('core\'s standing layers lie inside the data', () {
    setUpAll(loadDashFonts);
    for (final MapEntry(key: name, value: host) in _hosts.entries) {
      testWidgets(name, (tester) async {
        final d = await Dash.boot(tester, profiles.first, theme: _Probe(host));
        final misses = <String>[];
        Future<void> measure(PackScene scene) async {
          await d.settle();
          final layers = _standing(host, scene);
          bool inside(Rect r) => layers.any(
            (l) =>
                l.rect.inflate(1).contains(r.topLeft) &&
                l.rect.inflate(1).contains(r.bottomRight),
          );
          for (final type in [
            StatusBar,
            HostTelltales,
            ControlPanel,
            TurnCorners,
            NavBar,
            EdgeHandle,
          ]) {
            for (final r in d.drawnUnder(find.byType(type))) {
              final shown = r.intersect(Offset.zero & PackCore.canvas);
              if (shown.isEmpty || shown.width <= 0 || shown.height <= 0) {
                continue;
              }
              if (!inside(shown)) misses.add('${scene.name} $type $shown');
            }
          }
          if (d.rect('telltale-strip-position') case final t?
              when t.width > 0) {
            if (!inside(t)) misses.add('${scene.name} tell-tales $t');
          }
        }

        await measure(PackScene.parked);
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setSideStand(false)
          ..setSpeed(40)
          ..setHighBeam(true)
          ..setTurnLeft(true)
          ..setTurnRight(true)
          ..setNotification(true)
          ..setBtConnected(true)
          ..setHillHold(true);
        await measure(PackScene.riding);
        d.vehicle.setMediaPlaying(true);
        await measure(PackScene.mediaPlaying);
        d.vehicle.setCallActive(true);
        await measure(PackScene.callBar);
        d.vehicle.setCallActive(false);
        d.vehicle
          ..setFault(true)
          ..setFaultCode('P0A1F');
        await measure(PackScene.ridingAlert);
        d.vehicle.setFault(false);
        d.vehicle.setNavDirection(
          'Turn right onto Mahatma Gandhi Road',
          distance: '350 m',
        );
        await measure(PackScene.navActive);
        expect(misses, isEmpty);
      });
    }
  });
}
