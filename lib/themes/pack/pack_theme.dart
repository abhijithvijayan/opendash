import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'pack_face.dart';
import '../engine/pack_preview.dart';

export 'pack_face.dart' show packElementKey;

/// A theme pack, built by core from a checked pack: either over the bundled
/// Classic system theme ([base]), whose layout, regions and host choices it
/// keeps, or a layout of its own ([layout]), drawn element by element. The
/// palettes, grounds and name are the pack's.
class PackTheme extends DashSkin {
  const PackTheme({
    required this.id,
    required this.name,
    this.base,
    this.layout,
    required this.palettes,
    required this.grounds,
    this.backgroundNames = const {},
    this.backgroundPalettes = const {},
    this.lockGrounds = const {},
    this.lockSetGrounds = const {},
    this.credits,
    this.family,
    this.origin = '',
    this.layoutHost = const HostChoices(),
    this.pictures = const {},
    this.pictureBytes = const {},
    this.scrims = const {},
    this.ownPicture = false,
    this.galleryTheme = false,
    this.systemClassic = false,
    this.keepsUnderBanner = false,
    this.previewOf,
  }) : assert((base == null) != (layout == null));

  @override
  final String id;
  @override
  final String name;
  final DashSkin? base;

  /// The pack itself, when it draws its own layout.
  final Pack? layout;
  @override
  final List<PaletteSpec> palettes;

  /// Background id, then palette name: the ground under the cluster. The
  /// first background is the one shown until the rider picks another.
  final Map<String, Map<String, BackgroundSpec>> grounds;

  /// Each background's name, as the rider picks it.
  final Map<String, String> backgroundNames;

  /// A picture set's palette ids, by background: choosing a background puts
  /// them on, and [grounds] holds each background only under its own. Empty
  /// where the rider picks palettes apart from backgrounds.
  final Map<String, ({String? dark, String? light})> backgroundPalettes;

  bool get pictureSet => backgroundPalettes.isNotEmpty;

  /// The backgrounds that are pictures, under any palette.
  int get pictureCount => grounds.values
      .where((g) => g.values.any((s) => s is ImageBackground))
      .length;

  PaletteSpec? _firstPair({required bool light}) {
    final pair = backgroundPalettes.values.firstOrNull;
    final id = light ? pair?.light : pair?.dark;
    return id == null ? null : palette(id);
  }

  @override
  PaletteSpec get defaultNight => pictureSet
      ? _firstPair(light: false) ?? _firstPair(light: true) ?? super.defaultNight
      : super.defaultNight;

  @override
  PaletteSpec? get defaultDay =>
      pictureSet ? _firstPair(light: true) : super.defaultDay;

  /// Palette name: the ground under the lock screen.
  final Map<String, BackgroundSpec> lockGrounds;

  /// Where the lock follows the picture the rider picked (a picture set
  /// with no lock background of its own): background id, then the name of
  /// each palette the lock is drawn in over it.
  final Map<String, Map<String, BackgroundSpec>> lockSetGrounds;
  @override
  final ThemeCredits? credits;
  @override
  final ThemeFamily? family;

  /// Where it came from, as the grid says it: "Yours", or a source's name.
  final String origin;

  /// A layout pack's host choices, from its `host`.
  final HostChoices layoutHost;

  /// Each picture of a layout pack, as OpenDash stored it.
  final Map<String, String> pictures;

  /// The checker's in-memory images, used by the local author preview.
  final Map<String, Uint8List> pictureBytes;

  /// Element path: the scrim the check found under it.
  final Map<String, double> scrims;

  @override
  final bool ownPicture;

  /// A built-in theme installed from the signed gallery, under its public id.
  final bool galleryTheme;

  /// Classic's bundled system pack, which shares the same pack renderer but
  /// is neither installed nor delivered through the gallery.
  final bool systemClassic;

  /// A bundled pack let off the banner's reach: what lies only partly in it
  /// stays drawn under an alert, as on the theme it ports.
  final bool keepsUnderBanner;

  /// The theme's own card picture, where core has one for it.
  final CustomPainter? Function(DashPalette)? previewOf;

  /// The id core knows [e] by: a gallery theme's public id, or an installed
  /// pack's id behind `pack-`.
  String pagesId(PackPages e) =>
      galleryTheme || systemClassic ? e.id : 'pack-${e.id}';

  PackPages? get _pages => _dashElements.whereType<PackPages>().firstOrNull;

  @override
  HostChoices get host => base?.host ?? layoutHost;
  @override
  ThemeTour? get tour {
    if (base case final b?) return b.tour;
    if (systemClassic) {
      return const ThemeTour(
        panel: PanelPages(
          id: ClassicParts.widgetPagesId,
          names: ['battery', 'motor', 'trip'],
          trip: 2,
        ),
        mode: 'the ladder at the left',
        shortcutKey: true,
        shortcutPlace: 'beside the trunk',
      );
    }
    final pages = _pages;
    final panel = pages == null || pages.names.isEmpty
        ? null
        : PanelPages(id: pagesId(pages), names: pages.names, trip: pages.trip);
    if (!_hasBadge && panel == null) return null;
    final shortcut = _dashElements
        .where((e) => e is PackControl && e.name == 'shortcutKey')
        .firstOrNull;
    return ThemeTour(
      panel: panel,
      mode: layout?.host.tourMode ?? 'the badge',
      shortcutKey: shortcut != null,
      shortcutPlace: shortcut == null ? 'on the dashboard' : _placeOf(shortcut.rect.center),
    );
  }

  /// A point on the 1280x768 canvas as a rider would say it: 'at the top
  /// right', 'at the bottom'.
  static String _placeOf(Offset c) {
    final row = c.dy < 768 / 3 ? 'top' : c.dy > 768 * 2 / 3 ? 'bottom' : null;
    final column = c.dx < 1280 / 3 ? 'left' : c.dx > 1280 * 2 / 3 ? 'right' : null;
    return switch ((row, column)) {
      (final r?, final col?) => 'at the $r $col',
      (final r?, null) => 'at the $r',
      (null, final col?) => 'at the $col',
      (null, null) => 'in the middle',
    };
  }

  bool get _hasBadge =>
      _dashElements.any((e) => e is PackControl && e.name == 'modeBadge');

  List<PackElement> get _dashElements => switch (layout?.dash) {
    PackElements(:final elements) => elements,
    _ => const [],
  };

  /// What a picture under the dash is measured under: each element the
  /// rider reads, where it lies on the canvas, by its path in the pack.
  @override
  List<ProtectedRegion> get protectedRegions =>
      base?.protectedRegions ??
      (systemClassic
          ? [
              for (final r in PackCore.classicProtected)
                ProtectedRegion.of(r),
            ]
          : _regions(_dashElements, Offset.zero));

  static List<ProtectedRegion> _regions(List<PackElement> list, Offset at) => [
    for (final e in list) ...[
      if (e is PackReadout || e is PackLabel || e is PackControl)
        ProtectedRegion(e.path, e.rect.shift(at)),
      if (e is PackGauge)
        ProtectedRegion(e.path, e.rect.shift(at), kind: RegionKind.gauge),
      if (e is PackControl)
        ..._regions([
          ...e.child,
          ...e.childOpen,
          ...e.figure,
          ...e.reset,
        ], at + e.rect.topLeft),
      if (e is PackGroup) ..._regions(e.children, at + e.rect.topLeft),
      if (e is PackPages)
        for (final page in e.pages) ..._regions(page, at + e.rect.topLeft),
    ],
  ];

  /// The ground under [p] for the background [choice], or the first.
  BackgroundSpec groundIn(DashPalette p, String? choice) =>
      grounds[backgroundUnder(p, choice)]?[p.name] ??
      BackgroundSpec.solid(p.ink);

  /// [id] as its picker shows it beside [shown]: in a picture set under its
  /// own palette for [shown]'s side, else under [shown].
  BackgroundSpec? thumbnailOf(String id, DashPalette shown) {
    final byPalette = grounds[id];
    if (byPalette == null) return null;
    if (byPalette[shown.name] case final g?) return g;
    for (final p in palettes) {
      if (p.palette.isLight != shown.isLight) continue;
      if (byPalette[p.palette.name] case final g?) return g;
    }
    return byPalette.values.firstOrNull;
  }

  /// The background drawn under [p] with [choice] picked: in a picture set
  /// only one held under [p] (the chosen, else the first such), none (the
  /// palette's ink) where no background is, as the check judged it.
  String? backgroundUnder(DashPalette p, String? choice) {
    if (!pictureSet) {
      return grounds.containsKey(choice) ? choice : grounds.keys.firstOrNull;
    }
    bool holds(String? id) => grounds[id]?.containsKey(p.name) ?? false;
    return holds(choice) ? choice : grounds.keys.where(holds).firstOrNull;
  }

  /// A colour of the pack's own in [p]: the palette of that name, else the
  /// first on the same side.
  Color? extraIn(DashPalette p, String name) {
    final all = layout?.palettes ?? const <PackPalette>[];
    final own =
        all.where((x) => x.name == p.name).firstOrNull ??
        all.where((x) => x.light == p.isLight).firstOrNull;
    return own?.colors.extras[name];
  }

  @override
  BackgroundSpec background(DashPalette p) => groundIn(p, null);
  @override
  BackgroundSpec? lockBackground(DashPalette p) => lockGroundIn(p, null);

  /// The ground under the lock screen in [p] with [choice] picked: where the
  /// lock follows the picture, the chosen one if it was judged under [p]
  /// there, else the first that was, else none (the ink).
  BackgroundSpec? lockGroundIn(DashPalette p, String? choice) {
    if (lockSetGrounds.isEmpty) return lockGrounds[p.name];
    bool holds(String? id) => lockSetGrounds[id]?.containsKey(p.name) ?? false;
    final id = holds(choice)
        ? choice
        : lockSetGrounds.keys.where(holds).firstOrNull;
    return lockSetGrounds[id]?[p.name];
  }

  @override
  Widget buildCluster(ClusterKit kit) {
    if (base case final b?) return b.buildCluster(kit);
    final face = PackFaceView(
      theme: this,
      elements: _dashElements,
      face: PackFace.dash,
      kit: kit,
    );
    final pack = layout!;
    if (pack.hasDashboardTrunk) return face;
    final rect = PackCore.trunkKeyRect;
    final palette = kit.palette;
    // Gone on the move, as Classic's is: it stands alone in the gutter, in
    // no row a missing key would leave half empty, and a dimmed key with its
    // plate over the picture read as left behind (owner, 2026-12-22). A key
    // the pack placed itself stays, dimmed.
    final key = Positioned.fromRect(
      rect: rect,
      child: WallpaperGlass(
        tint: palette.ink,
        strength: PackCore.trunkKeyGlassStrength,
        radius: 14,
        child: kit.trunkKey(
          size: rect.size,
          style: ControlStyle(
            fill: const Color(0x00000000),
            foreground: palette.bone,
            border: palette.ash.withValues(alpha: 0.38),
            radius: 14,
            labelSize: PackCore.ridingLabel,
          ),
        ),
      ),
    );
    final fallback = kit.moving(
      (context, moving) => moving ? const SizedBox.shrink() : key,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        face,
        if (pack.hasNavIdleDashboardTrunk)
          kit.nav(
            (context, nav) => nav.active ? fallback : const SizedBox.shrink(),
          )
        else
          fallback,
      ],
    );
  }

  @override
  Widget? buildChargingFace(ClusterKit kit) {
    if (base case final b?) return b.buildChargingFace(kit);
    final charging = layout!.charging;
    return charging == null
        ? null
        : PackFaceView(
            theme: this,
            elements: charging,
            face: PackFace.charging,
            kit: kit,
          );
  }

  @override
  Widget? buildStripSlot(
    StripSlot slot,
    ClusterKit kit, {
    bool charging = false,
  }) {
    final elements = layout?.host.slots[slot.name];
    if (elements == null || elements.isEmpty) return null;
    return PackFaceView(
      theme: this,
      elements: elements,
      face: charging ? PackFace.charging : PackFace.dash,
      kit: kit,
      slot: true,
    );
  }

  @override
  Widget? buildLockFace(LockKit kit) {
    if (base case final b?) return b.buildLockFace(kit);
    final elements = layout!.lock?.elements ?? const [];
    return elements.isEmpty
        ? null
        : PackFaceView(
            theme: this,
            elements: elements,
            face: PackFace.lock,
            lock: kit,
          );
  }

  @override
  CustomPainter? preview(DashPalette p) => base != null
      ? base!.preview(p)
      : previewOf?.call(p) ?? PackPreview(p, _dashElements, extraIn);

  /// The card's sketch over its ground: [preview], with the pack's own
  /// pictures in it ([images], decoded by the card) and core's plates as
  /// glass where the ground is a picture.
  CustomPainter? cardSketch(
    DashPalette p, {
    Map<String, ui.Image> images = const {},
    bool overPicture = false,
  }) => switch (base) {
    final PackTheme b => b.cardSketch(p, overPicture: overPicture),
    final b? => b.preview(p),
    null =>
      previewOf?.call(p) ??
          PackPreview(
            p,
            _dashElements,
            extraIn,
            images: images,
            overPicture: overPicture,
          ),
  };

  /// The pictures the card draws, each at the largest size it stands on
  /// the dash (1280 wide).
  Map<String, Size> get cardPictures {
    final out = <String, Size>{};
    void walk(List<PackElement> list) {
      for (final e in list) {
        switch (e) {
          case PackImageElement(:final asset, :final rect):
            final was = out[asset];
            if (was == null || rect.width > was.width) out[asset] = rect.size;
          case PackGroup(:final children):
            walk(children);
          case PackControl(:final child):
            walk(child);
          case PackPages(:final pages) when pages.isNotEmpty:
            walk(pages.first);
          default:
        }
      }
    }

    if (base == null && previewOf == null) walk(_dashElements);
    return out;
  }
}
