/// Everything a theme may use from core. A file under `lib/themes/<id>/`
/// imports this, Flutter and its own folder, nothing else
/// (`test/themes/theme_boundary_test.dart`): a theme cannot name a provider
/// or a notifier, so it cannot read past its model or send a command.
library;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';

import '../../theme/dash_theme.dart';

export '../../models/vehicle_data.dart' show DriveMode;
export '../../theme/dash_theme.dart' show DashTheme, DashPalette;
export 'readouts.dart';

import 'readouts.dart';

/// A whole look, compiled into the app and listed in `themeRegistry`.
abstract class DashSkin {
  const DashSkin();

  /// Stable: it is stored, and sent in the weekly usage ping.
  String get id;
  String get name;
  ThemeCredits? get credits => null;

  /// Wait for a catalogue entry before offering the skin automatically.
  bool get requiresCatalogOffer => false;

  /// The first dark one is the default night palette, the first light one
  /// the default day palette. A theme with no light palette does not switch
  /// by time of day.
  List<PaletteSpec> get palettes;

  HostChoices get host => const HostChoices();

  /// What the guide says about this theme where its host choices cannot:
  /// its swiped pages and where it shows the mode. Null: the guide tells
  /// only what core places.
  ThemeTour? get tour => null;

  BackgroundSpec background(DashPalette p) => BackgroundSpec.solid(p.ink);

  bool get applyPaletteOnSelection => false;

  /// Where the cluster's text, digits and gauges sit, in design pixels: what
  /// a background has to stay readable under.
  List<ProtectedRegion> get protectedRegions;

  /// The riding and parked dashboard. Drawn over core's background and under
  /// core's host layer (status strip, tell-tales, nav bar, entry zones) and
  /// every safety layer. Must not paint an opaque ground over the canvas.
  Widget buildCluster(ClusterKit kit);

  /// The charging screen, drawn the same way as the cluster, from
  /// [ClusterKit.charging] and the kit's parts. Null keeps core's own
  /// charging screen. Core keeps the charge logic, the charge-limit popup,
  /// the quick controls and every layer above.
  Widget? buildChargingFace(ClusterKit kit) => null;

  /// A readout in the left slot of the dashboard's bottom status strip.
  Widget? buildStatusLeading(ClusterKit kit) => null;

  /// A control in the middle of the dashboard's bottom status strip.
  Widget? buildStatusCenter(ClusterKit kit) => null;

  /// The lock screen's clock, date, battery, range and charging line, drawn
  /// from [LockKit.view] in [LockStyle.faceRect]. Null keeps core's own
  /// (Classic's). Never a name: the view carries none.
  Widget? buildLockFace(LockKit kit) => null;

  /// The scooter's passcode screen can adapt to the selected palette.
  LockStyle lockStyleFor(DashPalette palette) => host.lock;

  /// A small true picture of this theme in [p], for its card in Settings →
  /// Display and the offer card: drawn at any size in the proportions of a
  /// 190x114 card (scale the canvas by `size.width / 190`), on the
  /// palette's ink, which the card already paints. Null draws core's
  /// generic dial.
  CustomPainter? preview(DashPalette p) => null;

  /// Themes that share one layout and differ in their art or colours: the
  /// picker shows them together under the family's name, so a rider sees
  /// they are kin before trying each. Null: a theme of its own.
  ThemeFamily? get family => null;

  PaletteSpec? palette(String id) {
    for (final p in palettes) {
      if (p.id == id) return p;
    }
    return null;
  }

  PaletteSpec get defaultNight => palettes.firstWhere((p) => !p.palette.isLight, orElse: () => palettes.first);
  PaletteSpec? get defaultDay {
    for (final p in palettes) {
      if (p.palette.isLight) return p;
    }
    return null;
  }

  bool get hasDay => defaultDay != null;
}

class ThemeFamily {
  const ThemeFamily(this.id, this.name, this.blurb);
  final String id;
  final String name;

  /// What its themes have in common, one short line.
  final String blurb;
}

class PaletteSpec {
  const PaletteSpec(this.id, this.palette);

  /// Stable within its theme; stored.
  final String id;
  final DashPalette palette;
}

class ThemeCredits {
  const ThemeCredits({required this.author, required this.license, this.note});
  final String author;
  final String license;
  final String? note;
}

/// A rect a theme keeps legible, and what is drawn there.
class ProtectedRegion {
  const ProtectedRegion(this.id, this.rect, {this.kind = RegionKind.text});
  final String id;
  final Rect rect;
  final RegionKind kind;
}

enum RegionKind {
  /// Read as words or digits: 7:1 against the ground.
  text,

  /// Arcs, segments, icons: 3:1.
  gauge,

  /// Words in a mode's accent, 24 px and larger (a mode ladder): 3:1, the
  /// floor every accent is held to on the ground.
  accentText,
}

/// What core paints under the cluster.
sealed class BackgroundSpec {
  const BackgroundSpec();
  const factory BackgroundSpec.solid(Color color) = SolidBackground;
  const factory BackgroundSpec.gradient(List<Color> colors, {List<double>? stops, Alignment begin, Alignment end}) =
      GradientBackground;
}

class SolidBackground extends BackgroundSpec {
  const SolidBackground(this.color);
  final Color color;
}

class GradientBackground extends BackgroundSpec {
  const GradientBackground(this.colors, {this.stops, this.begin = Alignment.topCenter, this.end = Alignment.bottomCenter});
  final List<Color> colors;
  final List<double>? stops;
  final Alignment begin;
  final Alignment end;
}

/// Bundled artwork that fills the canvas without cropping.
class AssetBackground extends BackgroundSpec {
  const AssetBackground(this.asset, {this.wash});
  final String asset;
  final Color? wash;
}

/// A rider's picture. Declared so the layer, the stored overrides and the
/// pixel contrast test already have a place for it; not built
/// (`research/design/theme-engine.md`, "The image background, later").
class ImageBackground extends BackgroundSpec {
  const ImageBackground(this.path);
  final String path;
}

/// The guide's words for a theme ("Where things are on" it), beside
/// what core says from the host choices.
class ThemeTour {
  const ThemeTour({this.panel, required this.mode, this.shortcutKey = false});

  final PanelPages? panel;

  /// Where the mode is shown, as the guide says it: 'the badge'.
  final String mode;

  /// The cluster places the rider's shortcut key.
  final bool shortcutKey;
}

/// The cluster's swiped pages ([ClusterKit.pages], or Classic's widget
/// pages, [ClassicParts.widgetPagesId]), named in order as the guide reads
/// them.
class PanelPages {
  const PanelPages({required this.id, required this.names, this.place = 'the right panel', this.trip});
  final String id;
  final List<String> names;

  /// Where they are: 'the right panel'.
  final String place;

  /// The page with this ride and today's figures, which What's new opens.
  final int? trip;
}

/// Where core puts the parts every theme shares. Data, never code: core
/// validates a set ([validate]) and refuses one that conflicts. Every option
/// here is built; an option no theme needs yet is not declared.
class HostChoices {
  const HostChoices({
    this.statusStrip = StripEdge.top,
    this.statusOnCharging = false,
    this.statusClockOnRight = false,
    this.statusRightShift = 0,
    this.hasStatusCenter = false,
    this.chargingTrunkInStatus = false,
    this.transparentStatusFooter = false,
    this.footerSignals = false,
    this.footerLampAssets,
    this.showTrunkOpenIndicator = true,
    this.showCruiseStandbyIndicator = true,
    this.showRegenIndicators = true,
    this.floatingAlertHandlebarAsset,
    this.quickControls = QuickControlsPull.rightEdge,
    this.appsEntry = const {AppsEntry.swipeUp},
    this.telltales = TelltaleAnchor.belowStatus,
    this.nav = NavPlacement.bar,
    this.lock = const LockStyle(),
    this.settings = const SettingsStyle(),
    this.chrome = const ChromeStyle(),
    this.shade,
    this.volume = const VolumeLook(),
    this.badge,
    this.noticeAt,
    this.settingsKey = false,
  });

  final StripEdge statusStrip;
  /// Keep the dashboard's strip edge on the charging face as well.
  final bool statusOnCharging;
  /// Replace the GPS and update icons with the clock after Bluetooth.
  final bool statusClockOnRight;
  /// Horizontal offset of the connectivity and clock group toward the edge.
  final double statusRightShift;
  final bool hasStatusCenter;

  /// The charging footer supplies the trunk key.
  final bool chargingTrunkInStatus;
  /// Let the dashboard background show through the bottom strip.
  final bool transparentStatusFooter;

  /// Draw the turn arrows, hill hold and lamps inside the bottom strip.
  final bool footerSignals;
  final StatusLampAssets? footerLampAssets;
  final bool showTrunkOpenIndicator;
  final bool showCruiseStandbyIndicator;
  final bool showRegenIndicators;

  /// Use floating alert bubbles with this mask for the steering unlock notice.
  final String? floatingAlertHandlebarAsset;
  final QuickControlsPull quickControls;
  final Set<AppsEntry> appsEntry;
  final TelltaleAnchor telltales;
  final NavPlacement nav;
  final LockStyle lock;
  final SettingsStyle settings;
  final ChromeStyle chrome;

  /// Null: core's quick keys alone (one band from the top, or the edge
  /// panel). A [ShadeStyle]: the cards and brightness with them, as core's
  /// quick shade from the top, or a column beside the edge panel's keys.
  final ShadeStyle? shade;
  final VolumeLook volume;

  /// Where core's connection badge ("Reconnecting…") sits on the dashboard;
  /// null keeps it at the bottom edge, as on every other screen.
  final BadgePlace? badge;

  /// The top-left of a key about the app itself at a calm stop (What's
  /// new's way back); null centres it at y 124. Only at a stop, so it may
  /// lie where the speed's wider readings would on the move.
  final Offset? noticeAt;

  /// The theme places core's Settings key on the dash; the status strip
  /// then leaves its own gear out, as it leaves Apps out for
  /// [AppsEntry.clusterKey]: one way in, not a small copy beside a big one.
  final bool settingsKey;

  /// Every reason this set cannot be used; empty when it can.
  List<String> validate() => [
        ...lock.validate(),
        if (appsEntry.isEmpty) 'no way into Apps',
        if ((footerSignals || statusOnCharging || statusClockOnRight || transparentStatusFooter || hasStatusCenter || statusRightShift != 0) &&
            statusStrip != StripEdge.bottom)
          'the footer needs the status strip at the bottom',
        if (statusRightShift < 0 || statusRightShift > 50)
          'the status group must leave room for the right turn signal',
        if (hasStatusCenter && !statusClockOnRight)
          'the center control needs the clock on the right',
        if (chargingTrunkInStatus && !(hasStatusCenter && statusOnCharging))
          'the charging trunk key needs a charging status center',
        if (footerLampAssets != null && !footerSignals)
          'footer lamp artwork needs the footer signals',
        // A top pull with the tell-tales under the strip is not refused: core
        // hangs the band or shade under their row and draws them above it,
        // so they are never covered (`ControlPanel.telltaleBand`).
        // Nothing to pull from at the top, and the top corners are the turn
        // signals'; a pull up from the bottom strip would fight the swipe
        // into Apps that starts there.
        if (statusStrip == StripEdge.bottom && quickControls != QuickControlsPull.rightEdge)
          'quick controls pulled from the top need the status strip at the top',
        if (statusStrip == StripEdge.bottom && telltales != TelltaleAnchor.belowStatus)
          'tell-tales in a bottom strip would sit at the edge furthest from the road',
        // The top-right panel hangs under the strip, clear of the corner,
        // with no room beside its keys.
        if (shade != null && quickControls == QuickControlsPull.topRightPull) 'a quick shade has no room in the panel pulled from the top-right',
        ...volume._validate(),
        ...?badge?._validate(),
      ];

  /// What a rider who knew [before] has to find again: the entries that moved.
  List<HostChange> changesFrom(HostChoices before) => [
        if (statusStrip != before.statusStrip) HostChange.statusStrip,
        if (quickControls != before.quickControls || (shade == null) != (before.shade == null)) HostChange.quickControls,
        if (!setEquals(appsEntry, before.appsEntry)) HostChange.appsEntry,
        if (nav != before.nav) HostChange.nav,
      ];
}

/// Theme artwork for the footer. Core handles state, colour and labels.
class StatusLampAssets {
  const StatusLampAssets({required this.highBeam, required this.lowBeam, required this.drl, this.drlScale = 1, this.sideStand});
  final String highBeam;
  final String lowBeam;
  final String drl;
  final double drlScale;
  final String? sideStand;
}

enum HostChange { statusStrip, quickControls, appsEntry, nav }

/// Which edge of the dashboard core's 72 px status strip lies along (clock
/// or tell-tales, connectivity, Apps and Settings on its right, vehicle
/// warnings on its left). The dashboard only: charging, the lock screen and
/// every full-screen page keep core's own layout, strip at the top.
enum StripEdge {
  top,

  /// Along the bottom edge. The top 72 px stay core's: the turn signals in
  /// the corners and the tell-tales from the left, where the rider looks.
  /// The cluster lives between the two; the nav bar and the toast lane sit
  /// right above the strip, the alert banner and call bar under the top
  /// band as before. A swipe up into Apps starts on the strip itself.
  bottom,
}

/// Where the quick controls (hazard, beam, brightness, settings, restart)
/// are pulled from.
enum QuickControlsPull {
  /// A handle on the right edge, the panel slides in from the right.
  rightEdge,

  /// A pull down from the status strip; the panel drops as a band over the
  /// top of the screen, clear of the middle. With the tell-tales under the
  /// strip it hangs under their row, and they stay drawn above it.
  topPull,

  /// A pull down on the right half of the status strip; the right edge's
  /// panel drops right under the strip, clear of the right turn-signal
  /// corner, and leaves the tell-tales on the left in view.
  topRightPull,
}

enum AppsEntry {
  /// A swipe up from the bottom edge.
  swipeUp,

  /// A key the cluster places (`ClusterKit.appsKey`).
  clusterKey,
}

enum TelltaleAnchor {
  /// Under the status strip, from the left, as Classic.
  belowStatus,

  /// In the middle of the status strip, in the clock's place; a toast,
  /// which elsewhere takes the clock's place, then shows under the strip.
  inStatus,

  /// In the status strip after the lamps, from the left, beside the other
  /// lamps the scooter lights; the clock keeps the middle.
  statusLeft,
}

enum NavPlacement {
  /// Core's bar above the bottom strip, as Classic.
  bar,

  /// The cluster draws the turn from the nav readout and places core's
  /// close key.
  cluster,
}

/// Core's quick shade. With a pull from the top (`QuickControlsPull.topPull`)
/// at a stop: the clock and date, core's quick keys (hazard, beam, restart),
/// cards into Wi-Fi, Bluetooth, Updates, Apps and Settings, and brightness
/// with Auto; on the move a strip of only what the ride allows (hazard,
/// beam, a brightness step), clear of the middle of the screen. With the
/// right edge (`QuickControlsPull.rightEdge`) the edge panel keeps its round
/// keys where they are and, at a stop only, grows a column to their left:
/// Wi-Fi, Bluetooth and Updates, and brightness with Auto (Apps and Settings
/// stay the swipe and the SET key). Keys, cards, gates and logging are
/// core's; the theme sets the corners, the type and which of the palette's
/// roles is the accent.
class ShadeStyle {
  const ShadeStyle({this.radius = 16, this.fontFamily, this.accent});
  final double radius;

  /// A bundled family for labels and the clock; null keeps Archivo.
  final String? fontFamily;

  /// The shade's edge, a connected card's mark, the brightness track; null
  /// keeps the live accent (the drive mode's).
  final PaletteRole? accent;
}

enum VolumeStyle {
  /// Core's slider over the now-playing bar.
  popup,

  /// An upright meter of ten segments at [VolumeLook.at] on the dashboard,
  /// the level above it. A tap or drag on it sets the level.
  meter,
}

/// How core's volume overlay looks on the dashboard. Everywhere else (a
/// full-screen page, the charging screen) it is core's popup. Its rules
/// are core's: shown only to look at on the move, gone at a lock.
class VolumeLook {
  const VolumeLook({this.style = VolumeStyle.popup, this.at, this.fontFamily, this.accent, this.onCharging = false});
  final VolumeStyle style;

  /// The meter on the theme's own charging face as well, at the same place.
  /// Only for a theme whose charging face keeps its dash's layout there.
  final bool onCharging;

  /// The meter's top-left in design pixels.
  final Offset? at;

  /// A bundled family for the level; null keeps Archivo.
  final String? fontFamily;

  /// The meter's edge and lit segments; null keeps the live accent.
  final PaletteRole? accent;

  static const meterSize = Size(120, 196);

  List<String> _validate() {
    if (style != VolumeStyle.meter) return const [];
    final at = this.at;
    if (at == null) return const ['a volume meter needs its place on the dashboard'];
    final r = at & meterSize;
    return [
      if (r.left < 0 || r.right > 1280 || r.top < 72 || r.bottom > 768) 'the volume meter must lie on the dashboard, under the status strip',
    ];
  }
}

/// A message pill, up to 600 x 52, centred on [centerX] with its top at
/// [top].
/// Core's connection badge, a line of about 150 x 18, centred across the
/// dashboard with its top at [top].
class BadgePlace {
  const BadgePlace({required this.top, this.onCharging = false});
  final double top;

  /// The same place on the theme's own charging face; core's charging
  /// screen keeps the badge at the bottom edge.
  final bool onCharging;

  List<String> _validate() => [if (top < 72 || top > 768 - 40) 'the connection badge must lie on the dashboard, under the status strip'];
}

enum KeyShape { round, square }

/// A colour of the palette by name, so a const style can say which to use
/// and still follow the palette on screen (light or dark, custom accents).
enum PaletteRole {
  ink,
  inkLift,
  bone,
  ash,
  slate,
  eco,
  normal,
  sport,
  hyper,
  charging,
  parked,
  critical,
  warning,

  /// The theme's own colour (`DashPalette.brand`), never a mode accent:
  /// a rider's SPORT accent does not recolour it. Where the palette has
  /// none, the live accent ([live]) or, without one, bone.
  brand;

  Color of(DashPalette p, {Color? live}) => switch (this) {
        ink => p.ink,
        inkLift => p.inkLift,
        bone => p.bone,
        ash => p.ash,
        slate => p.slate,
        eco => p.eco,
        normal => p.normal,
        sport => p.sport,
        hyper => p.hyper,
        charging => p.charging,
        parked => p.parked,
        critical => p.critical,
        warning => p.warning,
        brand => p.brand ?? live ?? p.bone,
      };
}

/// The lock screen's look. Core keeps the passcode, its timing and limits,
/// the keypad's rules, the standby view, Emergency (a 112 px target),
/// the way out to the stock dashboard, the brightness key and what
/// may open over the lock. A theme's face ([DashSkin.buildLockFace]) is
/// drawn in [faceRect], which stays [keypadClearance] clear of the keys.
class LockStyle {
  const LockStyle({
    this.keyShape = KeyShape.round,
    this.slantedSlots = false,
    this.fontFamily,
    this.keypadCentreX = 960,
    this.faceLeft = 96,
    this.accent,
    this.buttonRadius,
    this.filledButtons = false,
    this.upperCase = false,
    this.emergencyHeight = 56,
    this.emergencySharesChargingSpace = false,
    this.footerFace = false,
    this.keyPalette,
    this.showBrightness = true,
    this.showVersion = true,
  });
  final KeyShape keyShape;
  final bool slantedSlots;

  /// A bundled family for the key digits, Emergency and the way out; null
  /// keeps Archivo.
  final String? fontFamily;

  /// Where the keys stand across the canvas; the PIN slots and their notes
  /// sit over them. Always the right-hand side: the face is to their left.
  final double keypadCentreX;

  /// The face's left edge, and Emergency's.
  final double faceLeft;

  /// The PIN slots while typing and a pressed key's edge; null keeps core's.
  final PaletteRole? accent;

  /// Emergency and the way out; null keeps core's pill.
  final double? buttonRadius;

  /// Emergency on a lifted ground with its sign, rather than an outline.
  final bool filledButtons;
  final bool upperCase;

  /// What Emergency draws; its target is `DashTouch.critical` (112) tall
  /// whatever this is.
  final double emergencyHeight;

  /// Center Emergency below the keypad when there is no charging status.
  final bool emergencySharesChargingSpace;

  /// Use the band below the keypad for the date and time.
  final bool footerFace;

  /// Optional lock-only colours for the background, keys and PIN dots.
  final DashPalette? keyPalette;
  final bool showBrightness;
  final bool showVersion;

  static const keypadSize = Size(376, 496);
  static const keypadTop = 160.0;

  /// Between the face and the keys: a wide time once ended 24 px from them.
  static const keypadClearance = 96.0;

  /// The alert banner drops over the top 88 px; Emergency's target starts at 592.
  static const faceTop = 88.0;
  static const faceBottom = 592.0;

  Rect get keypadRect => Rect.fromLTWH(keypadCentreX - keypadSize.width / 2, keypadTop, keypadSize.width, keypadSize.height);

  Rect get faceRect => footerFace
      ? Rect.fromLTRB(faceLeft, 704, 1280 - faceLeft, 752)
      : Rect.fromLTRB(faceLeft, faceTop, keypadRect.left - keypadClearance, faceBottom);

  /// Every reason core cannot use this; empty when it can.
  List<String> validate() => [
        if (keypadRect.left < 24 || keypadRect.right > 1280 - 24) 'the keypad must stay 24 px inside the canvas',
        if (faceLeft < 24) 'the face must stay 24 px inside the canvas',
        if (faceRect.width < 400) 'the face needs 400 px left of the keypad',
        if (footerFace && keypadRect.left - faceLeft < 368) 'the footer lock needs room for Emergency and recovery beside the keypad',
        if (emergencyHeight < 56 || emergencyHeight > 112) 'Emergency is drawn 56 to 112 px tall',
      ];
}

/// How core draws its Settings, Apps and Diagnostics chrome: the section
/// rail, headers, switches, sliders, chips, cards, buttons and tabs. The
/// pages, what is on them, their gates and their order are core's; so is
/// every size floor. Body text keeps Archivo.
class SettingsStyle {
  const SettingsStyle({
    this.fontFamily,
    this.upperCase = false,
    this.accent = PaletteRole.bone,
    this.header = PaletteRole.ash,
    this.radius,
    this.slanted = false,
    this.filled = false,
  });

  /// A bundled family for the rail, headers, chips, buttons and tabs; null
  /// keeps Archivo.
  final String? fontFamily;

  /// The rail, chips, buttons and tabs in capitals.
  final bool upperCase;

  /// The open section, a switch that is on, a slider's track, the chosen
  /// chip and card, a button's edge.
  final PaletteRole accent;

  /// Section headers.
  final PaletteRole header;

  /// One corner radius for every control; null keeps core's (pill switch
  /// and buttons, 6 px chips, 12 px cards).
  final double? radius;

  /// The rail's mark and the headers' mark lean.
  final bool slanted;

  /// The chosen chip filled with [accent] (its label in ink), buttons
  /// edged with it.
  final bool filled;

  bool get isCore => fontFamily == null && !upperCase && accent == PaletteRole.bone && header == PaletteRole.ash && radius == null && !slanted && !filled;
}

/// How core's chrome over every screen reads: the alert banner, toasts and
/// the overlay toolbar's title. The words, sizes, colours and places stay
/// core's, and so do the riding floors.
class ChromeStyle {
  const ChromeStyle({this.fontFamily, this.upperCase = false});

  /// A bundled family; null keeps Archivo.
  final String? fontFamily;

  /// Titles and labels in capitals. A message (the banner's instruction, a
  /// toast) keeps its case: it is a sentence read on the move.
  final bool upperCase;

  String cased(String s) => upperCase ? s.toUpperCase() : s;

  /// [core] in the theme's family at [core]'s size; [core] itself where the
  /// theme keeps Archivo.
  TextStyle text(TextStyle core, {bool bold = true}) => fontFamily == null
      ? core
      : core.copyWith(
          fontFamily: fontFamily,
          fontVariations: const [],
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          letterSpacing: upperCase && bold ? 1 : 0,
        );
}

/// What a cluster gets from core: ready-made parts it places. Each part
/// reads its own data, applies its own gates and logs its own taps.
abstract class ClusterKit {
  /// The live palette, eased between switches.
  DashPalette get palette;

  /// The ground core painted under the cluster: the theme's background, or
  /// another a test or a rider's picture put there. Art that dims itself to
  /// the ground (a veil behind a readout) matches this, not its own idea.
  BackgroundSpec get ground;

  /// Classic's own gauges and panels, as they have always been.
  ClassicParts get classic;

  // Readouts. Each rebuilds on its own fields only: a 30 Hz speed change
  // rebuilds the hero and nothing else.
  Widget hero(Widget Function(BuildContext, HeroView) builder);
  Widget power(Widget Function(BuildContext, PowerView) builder);
  Widget mode(Widget Function(BuildContext, ModeView) builder);
  Widget battery(Widget Function(BuildContext, BatteryView) builder);
  Widget range(Widget Function(BuildContext, RangeView) builder);
  /// The time, `--:--` until the clock is trusted. Carries the clock's
  /// gestures, as the status strip's does: a triple tap bookmarks the log,
  /// a long press says the version.
  Widget clock(Widget Function(BuildContext, String) builder);
  Widget ride(Widget Function(BuildContext, RideView) builder);

  /// Distance since the current display session began, in the rider's unit.
  Widget screenTrip(Widget Function(BuildContext, String? distance) builder);
  Widget nav(Widget Function(BuildContext, NavView) builder);
  Widget media(Widget Function(BuildContext, MediaView) builder);

  /// The current session's cover image, or [fallback] when unavailable.
  Widget mediaArtwork({required Widget fallback});
  Widget motor(Widget Function(BuildContext, MotorView) builder);

  /// The temperatures ([TempsView]). [place] lays them out and wraps what
  /// takes the tap in [tap]: a tap there turns one figure into all four and
  /// back, parked or riding, kept across restarts. Core owns the tap and
  /// holds the area to at least `DashTouch.min` wide and `DashTouch.control`
  /// tall; wrap only what is drawn, so nothing invisible takes a tap.
  Widget temps(Widget Function(BuildContext context, TempsView t, Widget Function(Widget child) tap) place);
  Widget today(Widget Function(BuildContext, TodayView) builder);
  Widget charging(Widget Function(BuildContext, ChargingView) builder);

  /// The last sessions, newest first.
  Widget chargeHistory(Widget Function(BuildContext, List<ChargeRow>) builder);

  /// How far core's alert banner and call bar reach below the top 72 px
  /// (the status strip, or the turn-signal band over a bottom strip; 0 when
  /// neither is up). They are drawn above the cluster; a theme
  /// moves or hides what would sit under them.
  Widget alertShift(Widget Function(BuildContext, double) builder);

  /// The live palette and the accent the dash wears now (mode, charging,
  /// parked, reverse).
  Widget look(Widget Function(BuildContext, DashPalette palette, Color accent) builder);

  /// The cluster's entrance, 0 to 1 over 1.2 s, then 1: at start and at
  /// each unlock, standing still only, never on a way back from a page.
  /// Core decides when; the theme decides how its art, arcs and needles
  /// arrive. Readouts are never staged: a speed, battery or range shows
  /// what the scooter says from the first frame, never a count-up or a
  /// sweep through numbers it did not send.
  Widget entrance(Widget Function(BuildContext, double t) builder);

  // Controls. Core's gesture, gate, log and size floor around what the
  // theme draws or styles. None takes a callback from the theme.

  /// The theme draws the badge; a tap opens core's mode picker where a mode
  /// may change, and refuses with a reason where it may not.
  Widget modeBadge(Widget Function(BuildContext, ModeView, bool pickerOpen) draw);

  /// Core's mode picker, shown while the badge has it open. Rows are at
  /// least `DashTouch.min` tall; [size] is the room the theme gives it.
  Widget modePicker({required Size size, RowShape shape, ControlStyle? style});

  /// The trip ([TripView]): the trip meter, or this ride. [place] lays it
  /// out, wraps the figure in [tap] (a tap switches between the two, parked
  /// or riding, kept across restarts) and the theme's reset mark in [reset],
  /// which opens core's reset confirmation. [reset] is null whenever no
  /// reset is offered (on the move, and while this ride shows: it starts
  /// again every ride), so the theme draws its mark only when given one, as
  /// Classic's strip does. Core holds each to at least `DashTouch.min` wide
  /// and `DashTouch.control` tall: lay them side by side, never one inside
  /// the other.
  Widget trip(
    Widget Function(BuildContext context, TripView t, Widget Function(Widget child) tap, Widget Function(Widget mark)? reset) place, {
    int decimalPlaces = 1,
  });

  /// Battery and range for the trip's row ([BatteryAsideView]). Core
  /// decides when: [BatteryAsideView.shown] only while the panel the theme
  /// names in [ThemeTour.panel] is off its 'battery' page, so the two never
  /// show at once and a theme without one never shows it. The theme draws
  /// it only while shown and closes up the room otherwise. A readout: no tap.
  Widget batteryAside(Widget Function(BuildContext, BatteryAsideView) builder);

  /// The way into Apps, for a theme with `AppsEntry.clusterKey`; it is also
  /// the way back to a projection app when one can be resumed. Apps, Settings
  /// and the trunk are not drawn on the move (the way back to an app for the
  /// ride is): their slot stays empty, at the size asked for.
  Widget appsKey({Size size, ControlStyle? style});

  /// The app the rider chose in Settings → Display, opened with one tap
  /// ("GET MAPS" while it is not installed: Apps on its tile at a stop).
  /// [place] lays the key out, and is given null when the rider chose none,
  /// so the theme closes up the room.
  Widget shortcutKey(Widget Function(BuildContext context, Widget? key) place, {Size size, ControlStyle? style});
  Widget settingsKey({Size size, ControlStyle? style});
  Widget trunkKey({Size size, ControlStyle? style});

  /// Previous, play / pause, next.
  Widget mediaTransport({double keySize, ControlStyle? style, ControlStyle? primary});

  /// Ends navigation, for a theme with `NavPlacement.cluster`.
  Widget navClose({Size size, ControlStyle? style});

  /// The turn's arrow, drawn by core from the instruction.
  Widget turnArrow(String instruction, {double size, Color? color, Color? hole});

  /// Swipeable pages in [size], turned by a swipe (on the move as well) or
  /// a tap on a dot. The dots sit in a row of `DashTouch.min` square cells
  /// at the foot, keyed `<id>-dot-<n>`; the theme draws each dot. The pages
  /// start on the first unless [pageIds] gives each page a stable id to
  /// remember the rider's selection across sessions. Use kit controls for taps.
  Widget pages({
    required String id,
    required Size size,
    required List<Widget> children,
    List<String>? pageIds,
    Widget Function(BuildContext, bool active)? dot,
  });

  /// [child] opens core's charge-limit popup, only on a charger that stops
  /// at the limit ([ChargingView.limit] not null).
  Widget chargeLimitKey(Widget child);

  /// [child] opens core's volume overlay at a stop (refused on the move and
  /// while locked, as everywhere).
  Widget volumeKey(Widget child);
}

/// What a lock face gets from core.
abstract class LockKit {
  /// The live palette.
  DashPalette get palette;

  /// The room the face has ([LockStyle.faceRect]).
  Size get size;

  /// Rebuilds on the lock screen's own fields only.
  Widget view(Widget Function(BuildContext, LockView) builder);
}

enum RowShape { rounded, slanted }

/// How a core control is drawn. Colours only from the theme's palette; the
/// control keeps its own size floor, gating and logging.
class ControlStyle {
  const ControlStyle({
    this.fill,
    this.foreground,
    this.radius = 16,
    this.border,
    this.fontFamily,
    this.labelSize = 24,
    this.upperCase = true,
    this.onGround = false,
    this.customGlyph,
    this.faceInsets = EdgeInsets.zero,
    this.glyphSize,
  });
  final Color? fill;
  final Color? foreground;
  final double radius;
  final Color? border;

  /// The key stands right on core's background, nothing between. On a
  /// solid one, a key that stands back on the move blends its colours
  /// toward it instead of fading: the same pixels, without the offscreen
  /// layer per key on every frame that a fade costs on the head unit.
  final bool onGround;

  /// A bundled family for the key's label; null keeps Archivo.
  final String? fontFamily;
  final double labelSize;

  /// The label in capitals ("SETTINGS", "GET MAPS").
  final bool upperCase;

  /// The theme's own glyph in the key's foreground colour, in place of
  /// core's, always beside the key's word: a key is never a glyph alone.
  final Widget Function(Color color)? customGlyph;

  /// Space around the painted face inside the control's tap target.
  final EdgeInsets faceInsets;
  final double? glyphSize;
}


/// Classic's parts. Core widgets: Classic places them, nothing more.
abstract class ClassicParts {
  /// [widgetPages]' id, for [PanelPages].
  static const widgetPagesId = 'classic-widget-pages';

  Widget speedDial();
  Widget powerBar();
  Widget stateWordmark();
  Widget modeLadder();
  Widget trunk();
  Widget resumeProjection();

  /// The rider's shortcut key in Classic's look, beside the trunk; nothing
  /// when they chose none.
  Widget shortcutKey();

  /// The shortcut key, then the trunk, [gap] apart, left aligned: with no
  /// shortcut chosen the trunk takes the first place, so no hole is left.
  Widget leftKeys({double gap = 12});
  Widget widgetPages();
  Widget tripStrip();
}
