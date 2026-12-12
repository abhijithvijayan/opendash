import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'package:opendash/theme/pack_colors.dart';
import 'package:opendash/theme_pack/color_maths.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/theme_pack/ground_check.dart';

import 'package:opendash/themes/pack/pack_theme.dart';

import 'support.dart';

/// The registered gallery themes, measured against their held regions.
final _measured = [
  for (final t in themeRegistry)
    _regionsOf(t.id) != null && t is PackTheme
        ? _Ported(t, _regionsOf(t.id)!)
        : t,
];

/// The regions the deleted code themes declared, as they had them.
const _apexRegions = [
  ProtectedRegion(
    'power',
    Rect.fromLTWH(40, 84, 1194, 76),
    kind: RegionKind.gauge,
  ),
  ProtectedRegion('hero', Rect.fromLTWH(20, 188, 620, 300)),
  ProtectedRegion('mode', Rect.fromLTWH(820, 188, 420, 96)),
  ProtectedRegion('panel', Rect.fromLTWH(820, 296, 420, 264)),
  ProtectedRegion('card', Rect.fromLTWH(40, 528, 720, 100)),
];
const _motionRegions = [
  ProtectedRegion(
    'mode',
    Rect.fromLTWH(540, 196, 200, 80),
    kind: RegionKind.accentText,
  ),
  ProtectedRegion('hero', Rect.fromLTWH(440, 284, 400, 168)),
  ProtectedRegion('battery', Rect.fromLTWH(96, 300, 280, 112)),
  ProtectedRegion('range', Rect.fromLTWH(904, 300, 280, 112)),
  ProtectedRegion('figures', Rect.fromLTWH(40, 568, 1200, 80)),
];

const _cockpitRegions = [
  ProtectedRegion(
    'left-chevron',
    Rect.fromLTWH(240, 100, 260, 560),
    kind: RegionKind.gauge,
  ),
  ProtectedRegion(
    'right-chevron',
    Rect.fromLTWH(780, 100, 260, 560),
    kind: RegionKind.gauge,
  ),
  ProtectedRegion('speed', Rect.fromLTWH(445, 184, 390, 276)),
  ProtectedRegion('battery', Rect.fromLTWH(32, 680, 340, 80)),
  ProtectedRegion('range', Rect.fromLTWH(1280 - 32 - 340, 680, 340, 80)),
];

List<ProtectedRegion>? _regionsOf(String id) => switch (id) {
  'apex' => _apexRegions,
  'cockpit' => _cockpitRegions,
  'pulse' || 'ember' || 'blades' || 'ribbon' || 'terrain' => _motionRegions,
  _ => null,
};

class _Ported extends DashSkin {
  const _Ported(this.pack, this.regions);
  final DashSkin pack;
  final List<ProtectedRegion> regions;

  @override
  String get id => pack.id;
  @override
  String get name => pack.name;
  @override
  List<PaletteSpec> get palettes => pack.palettes;
  @override
  ThemeTour? get tour => pack.tour;
  @override
  HostChoices get host => pack.host;
  @override
  List<ProtectedRegion> get protectedRegions => regions;
  @override
  BackgroundSpec background(DashPalette p) => pack.background(p);
  @override
  Widget buildCluster(ClusterKit kit) => pack.buildCluster(kit);
  @override
  Widget? buildChargingFace(ClusterKit kit) => pack.buildChargingFace(kit);
}

/// A theme drawn over a ground it does not paint itself, which a rider's
/// picture will one day be. Contrast is measured on the frame as drawn: for
/// each protected region, every pixel the cluster changed against the ground
/// pixel under it. The region's strongest content (the 95th percentile) has
/// to clear the caption floor for text (4.5) or the gauge floor (3).
class _Over extends DashSkin {
  const _Over(this.base, this.ground, {this.paintsGround = false});
  final bool paintsGround;
  final DashSkin base;
  final BackgroundSpec Function(DashPalette) ground;

  @override
  String get id => base.id;
  @override
  String get name => base.name;
  @override
  List<PaletteSpec> get palettes => base.palettes;
  @override
  ThemeTour? get tour => base.tour;
  @override
  List<ProtectedRegion> get protectedRegions => base.protectedRegions;
  @override
  BackgroundSpec background(DashPalette p) => ground(p);
  @override
  Widget buildCluster(ClusterKit kit) => paintsGround
      ? ColoredBox(color: kit.palette.ink, child: base.buildCluster(kit))
      : base.buildCluster(kit);
  @override
  Widget? buildChargingFace(ClusterKit kit) => base.buildChargingFace(kit);
}

/// Cruising at 52 draws power: a band of unlit segments is not what a rider
/// reads.
void riding(VehicleNotifier v) => v
  ..setVehicleState(VehicleState.ready)
  ..setSideStand(false)
  ..setSpeed(52)
  ..setPower(4.5)
  ..setCustomRideSetUp(true);

void charging(VehicleNotifier v) => v
  ..setBattery(42)
  ..setCharging(true);

Future<Uint8List> _frame(WidgetTester tester, GlobalKey key) async {
  late Uint8List out;
  await tester.runAsync(() async {
    final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage();
    out = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer
        .asUint8List();
  });
  return out;
}

/// Under this, a pixel the cluster changed is a tint of the ground, not a
/// mark: left out, as an unchanged pixel is.
const tintOnly = 1.1;

/// Each region's 95th-percentile contrast, cluster frame against ground
/// frame. Pixels exactly [surface] (the palette's card colour) are a card,
/// not a mark: Apex's charging panel is 93 % card, and with the card counted
/// the 95th percentile sat on the edge of its text, 6.6:1 on macOS and 4.3:1
/// on CI's Linux for the same face.
Map<String, double> regionContrast(
  Uint8List frame,
  Uint8List ground,
  List<ProtectedRegion> regions, {
  Color? surface,
}) => {
  for (final r in regions)
    r.id: () {
      final sr = surface == null ? -1 : (surface.r * 255).round();
      final sg = surface == null ? -1 : (surface.g * 255).round();
      final sb = surface == null ? -1 : (surface.b * 255).round();
      final c = <double>[];
      for (
        var y = r.rect.top.floor();
        y < r.rect.bottom.ceil().clamp(0, 768);
        y++
      ) {
        for (
          var x = r.rect.left.floor();
          x < r.rect.right.ceil().clamp(0, 1280);
          x++
        ) {
          final o = (y * 1280 + x) * 4;
          if (frame[o] == ground[o] &&
              frame[o + 1] == ground[o + 1] &&
              frame[o + 2] == ground[o + 2]) {
            continue;
          }
          if (surface != null &&
              frame[o] == sr &&
              frame[o + 1] == sg &&
              frame[o + 2] == sb) {
            continue;
          }
          final a = luminance8(frame[o], frame[o + 1], frame[o + 2]),
              b = luminance8(ground[o], ground[o + 1], ground[o + 2]);
          final got = (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
          // A tint no one reads as a mark (Classic's dial glow lifts every
          // pixel around its unit and power row by ~1.05:1) is the ground.
          if (got < tintOnly) continue;
          c.add(got);
        }
      }
      if (c.isEmpty) return 0.0;
      c.sort();
      return c[(c.length * 0.95).floor().clamp(0, c.length - 1)];
    }(),
};

/// The riding frame of [theme] over [ground], and the ground alone.
Future<(Uint8List, Uint8List, Color)> frames(
  WidgetTester tester,
  DashSkin theme,
  BackgroundSpec Function(DashPalette) ground, {
  bool paintsGround = false,
  void Function(VehicleNotifier) scene = riding,
  DashPalette? palette,
}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  final skin = _Over(theme, ground, paintsGround: paintsGround);
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: ProviderScope(
        overrides: [
          chosenSkinProvider.overrideWithValue(skin),
          if (theme.id == 'classic')
            scooterCapabilitiesProvider.overrideWithValue(
              ScooterCapabilities(vehicleType: 3),
            ),
          // Pinned, so a day palette is measured on the charger too, where core
          // would put the night palette up.
          if (palette != null) shownThemeProvider.overrideWithValue(palette),
        ],
        child: const OpenDashApp(),
      ),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  scene(c.read(vehicleProvider.notifier));
  await tester.pump(const Duration(seconds: 2));
  // Keep the battery aside visible so its declared protection region is
  // measured against actual text instead of the empty slot on page zero.
  c.read(widgetPageProvider.notifier).set(1);
  await tester.pump(const Duration(seconds: 1));
  final frame = await _frame(tester, key);
  final up = c.read(uiThemeProvider);
  final shown = c.read(chosenSkinProvider);
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: SizedBox.fromSize(
        size: const Size(1280, 768),
        child: BackgroundLayer(shown.background(up)),
      ),
    ),
  );
  final bare = await _frame(tester, key);
  return (frame, bare, up.inkLift);
}

Future<Map<String, double>> measure(
  WidgetTester tester,
  DashSkin theme,
  BackgroundSpec Function(DashPalette) ground, {
  void Function(VehicleNotifier) scene = riding,
  DashPalette? palette,
}) async {
  final (frame, bare, surface) = await frames(
    tester,
    theme,
    ground,
    scene: scene,
    palette: palette,
  );
  return regionContrast(frame, bare, theme.protectedRegions, surface: surface);
}

/// The regions the pack check refuses over a [from] to [to] gradient,
/// top left to bottom right, as it models one: each ink the region is read
/// in against the gradient's colours at the region's corners.
Set<String> refusedOver(
  List<ProtectedRegion> regions,
  DashPalette p,
  Color from,
  Color to,
) {
  const room = Size(1280, 768);
  double t(Offset o) =>
      ((o.dx * room.width + o.dy * room.height) /
              (room.width * room.width + room.height * room.height))
          .clamp(0.0, 1.0);
  final colors = packColorsOf(p);
  return {
    for (final r in regions)
      for (final (_, ink, need) in regionInks(
        CoreRegion(r.id, r.rect, r.kind.name, inks: r.inks, ring: r.ring),
        colors,
      ))
        for (final at in [r.rect.topLeft, r.rect.topRight, r.rect.bottomLeft, r.rect.bottomRight])
          if (contrast(ink, Color.lerp(from, to, t(at))!) + 1e-9 < need) r.id,
  };
}

/// How far toward slate the test's gradient is lifted under [theme] in
/// [p]: 80 %, or less where the pack check would refuse that ground. Core
/// is never drawn over a ground the check refuses, so the frame is held to
/// every floor over the steepest one it accepts.
///
/// Classic (2026-12-13): at 80 % the check refuses most of its regions (its
/// captions are ash at 4.5:1 and its kW figure is the mode's accent, Normal's
/// blue reading 2.98:1 there). Measured over that ground, the power row's
/// 95th percentile sat where its few bone pixels begin and tipped either way
/// by rasteriser (macOS under 3:1, CI's Linux over it).
double gradientLift(DashSkin theme, DashPalette p) {
  final regions = [
    for (final r in theme.protectedRegions)
      if (!(theme.id == 'classic' && parkedOnly.contains(r.id))) r,
  ];
  var lift = 0.8;
  while (lift > 0 &&
      refusedOver(regions, p, p.ink, Color.lerp(p.ink, p.slate, lift)!).isNotEmpty) {
    lift = double.parse((lift - 0.02).toStringAsFixed(2));
  }
  return lift;
}

/// Classic's regions only drawn at a stop, measured there and not riding.
const parkedOnly = {'left-keys'};

/// The share of the cluster's area (between the status bar and the bottom
/// strip) where a magenta ground still shows.
Future<double> groundShowing(
  WidgetTester tester,
  DashSkin theme, {
  bool paintsGround = false,
}) async {
  const magenta = Color(0xFFFF00FF);
  final (frame, _, _) = await frames(
    tester,
    theme,
    (_) => const BackgroundSpec.solid(magenta),
    paintsGround: paintsGround,
  );
  var seen = 0, total = 0;
  for (var y = 80; y < 640; y += 16) {
    for (var x = 0; x < 1280; x += 16) {
      final o = (y * 1280 + x) * 4;
      total++;
      if (frame[o] == 0xFF && frame[o + 1] == 0 && frame[o + 2] == 0xFF) seen++;
    }
  }
  return seen / total;
}

void main() {
  setUpAll(loadDashFonts);

  // Classic as a fresh install shows it; every other theme in its night
  // and its day palette.
  for (final theme in _measured) {
    for (final palette
        in theme.id == 'classic'
            ? const <PaletteSpec?>[null]
            : [theme.defaultNight, ?theme.defaultDay]) {
      final on = palette == null ? '' : ' on ${palette.id}';
      testWidgets(
        '${theme.id} stays readable over a gradient ground, measured on the frame$on',
        (tester) async {
          final lifts = <double>{};
          final contrast = await measure(
            tester,
            theme,
            (p) {
              final lift = gradientLift(theme, p);
              lifts.add(lift);
              return BackgroundSpec.gradient(
                [p.ink, Color.lerp(p.ink, p.slate, lift)!],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              );
            },
            palette: palette?.palette,
          );
          // A ground lifted far enough to matter, whatever the check allows.
          expect(lifts.every((l) => l >= (theme.id == 'classic' ? 0.2 : 0.8)), isTrue, reason: '$lifts');
          final low = {
            for (final r in theme.protectedRegions)
              if (!(theme.id == 'classic' && parkedOnly.contains(r.id)))
                if (contrast[r.id]! < (r.kind == RegionKind.text ? 4.5 : 3.0))
                  r.id,
          };
          expect(low, isEmpty, reason: '$contrast');
        },
      );
    }
  }

  testWidgets(
    'classic\'s keys stay readable at a stop over a gradient ground, measured on the frame',
    (tester) async {
      final theme = _measured.firstWhere((t) => t.id == 'classic');
      final contrast = await measure(
        tester,
        theme,
        (p) => BackgroundSpec.gradient(
          [p.ink, Color.lerp(p.ink, p.slate, 0.8)!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        scene: (v) => v.setVehicleState(VehicleState.ready),
      );
      for (final r in theme.protectedRegions.where((r) => parkedOnly.contains(r.id))) {
        expect(
          contrast[r.id],
          greaterThanOrEqualTo(r.kind == RegionKind.text ? 4.5 : 3.0),
          reason: '${r.id}: $contrast',
        );
      }
    },
  );

  // The mode's colour fills Apex's badge: each mode, not only the one a ride
  // starts in, on each palette.
  for (final theme in _measured.where((t) => t.id != 'classic')) {
    for (final palette in [theme.defaultNight, ?theme.defaultDay]) {
      for (final mode in DriveMode.values) {
        testWidgets(
          '${theme.id} stays readable in ${mode.name} on ${palette.id}, measured on the frame',
          (tester) async {
            final contrast = await measure(
              tester,
              theme,
              (p) => BackgroundSpec.gradient(
                [p.ink, Color.lerp(p.ink, p.slate, 0.8)!],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              palette: palette.palette,
              scene: (v) {
                riding(v);
                v.setDriveMode(mode);
              },
            );
            final low = [
              for (final r in theme.protectedRegions)
                if (contrast[r.id]! < (r.kind == RegionKind.text ? 4.5 : 3.0))
                  r.id,
            ];
            expect(low, isEmpty, reason: '$contrast');
          },
        );
      }
      // The rider's own mode (MoveOS 5) wears the palette's DIY accent.
      testWidgets(
        '${theme.id} stays readable in DIY on ${palette.id}, measured on the frame',
        (tester) async {
          final contrast = await measure(
            tester,
            theme,
            (p) => BackgroundSpec.gradient(
              [p.ink, Color.lerp(p.ink, p.slate, 0.8)!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            palette: palette.palette,
            scene: (v) {
              riding(v);
              v
                ..setCustomRideSetUp(true)
                ..setCustomRideActive(true);
            },
          );
          final low = [
            for (final r in theme.protectedRegions)
              if (contrast[r.id]! < (r.kind == RegionKind.text ? 4.5 : 3.0))
                r.id,
          ];
          expect(low, isEmpty, reason: '$contrast');
        },
      );
    }
  }

  // A theme's charging face keeps the cluster's places, so the same regions
  // hold its readouts. Core puts the night palette up on the charger, but a
  // face is held to its day palette too.
  for (final theme in _measured.where(
    (t) => t.buildChargingFace(CoreKit(t.defaultNight.palette)) != null,
  )) {
    for (final palette in [theme.defaultNight, ?theme.defaultDay]) {
      testWidgets(
        '${theme.id} charging face stays readable over a gradient ground, measured on the frame on ${palette.id}',
        (tester) async {
          final contrast = await measure(
            tester,
            theme,
            (p) => BackgroundSpec.gradient(
              [p.ink, Color.lerp(p.ink, p.slate, 0.8)!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            scene: charging,
            palette: palette.palette,
          );
          final low = [
            for (final r in theme.protectedRegions)
              if (contrast[r.id]! < (r.kind == RegionKind.text ? 4.5 : 3.0))
                r.id,
          ];
          expect(low, isEmpty, reason: '$contrast');
        },
      );
    }
  }

  for (final theme in _measured) {
    // The ground is core's to draw, so a rider's background can show
    // through: a cluster that paints its own opaque ground would hide it.
    testWidgets('${theme.id} leaves the ground showing', (tester) async {
      expect(await groundShowing(tester, theme), greaterThan(0.25));
    });
  }

  testWidgets('a cluster that paints its own ground is caught', (tester) async {
    expect(
      await groundShowing(tester, themeRegistry.first, paintsGround: true),
      lessThan(0.05),
    );
  });

  testWidgets(
    'a ground as light as the text fails: the measurement can see it',
    (tester) async {
      final theme = themeRegistry.first;
      // Near the text's own colour: the same colour exactly would hide the
      // text from the measurement (only changed pixels count).
      final contrast = await measure(
        tester,
        theme,
        (p) => BackgroundSpec.gradient([
          Color.lerp(p.bone, p.ink, 0.15)!,
          Color.lerp(p.bone, p.ink, 0.15)!,
        ]),
      );
      expect(
        theme.protectedRegions.where(
          (r) => contrast[r.id]! < (r.kind == RegionKind.text ? 4.5 : 3.0),
        ),
        isNotEmpty,
        reason: '$contrast',
      );
    },
  );
}
