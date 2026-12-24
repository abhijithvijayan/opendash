import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../screens/dashboard/dashboard_screen.dart'
    show StateWordmark, dialMarkFor, stateWordShown;
import '../../screens/apps/app_icons.dart';
import '../../state/theme_trial.dart' show themeTrialProvider;
import '../../state/active_theme.dart';
import '../../state/apps_state.dart';
import '../../state/control_panel.dart'
    show ShortcutLock, lockingProvider, shortcutLockProvider;
import '../../state/shortcut_key.dart';
import '../../state/last_known.dart';
import '../../state/media_state.dart' show volumeOverlayProvider;
import '../../state/format_settings.dart';
import '../../state/hints.dart';
import '../../state/riding_lockout.dart';
import '../../state/scooter_capabilities.dart';
import '../../state/theme_state.dart';
import '../../state/whats_new.dart'
    show whatsNewReturnProvider, whatsNewTurnProvider;
import '../../state/widget_panel_state.dart'
    show
        ClusterPageShown,
        clusterPageRequestProvider,
        clusterPageShownProvider,
        widgetPageProvider;
import '../../widgets/overlays/whats_new_card.dart'
    show whatsNewReturnAtProvider;
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../widgets/controls/resume_projection_chip.dart';
import '../../widgets/controls/trunk_button.dart';
import 'wallpaper_glass.dart';
import '../../widgets/controls/edge_swipe.dart' show SwipeRead;
import '../../widgets/debug/bookmark_gesture.dart';
import '../../widgets/gauges/power_bar.dart';
import '../../widgets/gauges/speed_dial.dart';
import '../../widgets/indicators/mode_ladder.dart';
import '../../widgets/indicators/trip_strip.dart';
import '../../state/way_back_slot.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../widgets/panel/widget_panel.dart';
import '../../widgets/panel/performance_page.dart'
    show powerFraction, rpmText, torqueMaxFor;
import '../../widgets/panel/trip_stats_page.dart'
    show modeBars, shownEfficiency;
import '../../models/charge_session.dart';
import '../../screens/charging/charging_screen.dart'
    show
        chargeEta,
        chargeHistoryDate,
        chargeLabel,
        chargeMinutesTo80,
        chargeMinutesToFull;
import '../../services/trusted_clock.dart';
import '../../state/charge_energy_state.dart';
import '../../state/energy_used_state.dart';

import 'package:flutter/gestures.dart'
    show DragStartBehavior, PointerDeviceKind;

import '../../widgets/overlays/nav_bar.dart' show TurnIcon, turnKindFor;
import '../../models/app_catalog.dart';
import '../../state/range_readout.dart';
import '../../state/screen_state.dart' show ScreenState, screenStateProvider;
import '../../state/trip_readout.dart';
import '../../state/temp_readout.dart';
import '../../state/battery_health_state.dart'
    show batteryHealthProvider, trueRangeProvider;
import '../../state/settings_state.dart';
import '../../state/toast_state.dart';
import '../../theme/typography.dart';
import '../../util/format.dart';

import 'package:flutter/services.dart';

import '../../widgets/status_bar/status_icons.dart'
    show AppsIcon, GearIcon, TrunkOpenIcon;
import '../../services/analytics_logger.dart';
import '../../state/projection_nav.dart';
import 'art/motion_art.dart';
import 'theme_api.dart';

/// Core's side of [ClusterKit]. Not exported to themes.
class CoreKit implements ClusterKit {
  CoreKit(this.palette, {BackgroundSpec? ground, this.stripSlot = false})
    : ground = ground ?? BackgroundSpec.solid(palette.ink);

  /// For a slot of the status strip: its keys are held to the strip's
  /// height, `DashTouch.control` tall, as the trip is.
  final bool stripSlot;

  @override
  final DashPalette palette;

  @override
  final BackgroundSpec ground;

  /// The core controls this cluster placed, for the reachability checks.
  final placed = <String>{};

  @override
  ClassicParts get classic {
    placed.add('classic');
    return _ClassicParts(
      wallpaper: ground is ImageBackground,
      glass: {
        for (final id in [classicKeysRegion, classicArcRegion, classicTicksRegion, classicNumeralsRegion])
          id: classicGlass(ground, id),
      },
      halo: {
        if (ground case ImageBackground(:final scrims))
          for (final sc in scrims)
            if (sc.halo) ?sc.id?.replaceFirst('classic.', ''),
      },
    );
  }

  Size _floor(Size s) => Size(
    math.max(s.width, DashTouch.min),
    math.max(s.height, stripSlot ? DashTouch.control : DashTouch.min),
  );

  @override
  Widget appsKey({
    Size size = const Size(DashTouch.min, DashTouch.min),
    ControlStyle? style,
  }) {
    placed.add('appsKey');
    return _AppsKey(size: _floor(size), style: style ?? const ControlStyle());
  }

  Widget _read<T>(
    String slot,
    ProviderListenable<T> source,
    Widget Function(BuildContext, T) b,
  ) {
    placed.add(slot);
    return Consumer(
      builder: (context, ref, _) => b(context, ref.watch(source)),
    );
  }

  @override
  Widget hero(Widget Function(BuildContext, HeroView) builder) =>
      _read('hero', heroViewProvider, builder);
  @override
  Widget entrance(Widget Function(BuildContext, double t) builder) {
    placed.add('entrance');
    return _Entrance(builder);
  }

  @override
  Widget art(
    String name, {
    List<Rect>? veil,
    List<Rect>? clear,
    Color? accent,
  }) {
    placed.add('art');
    final ground = this.ground;
    return _Entrance(
      (context, t) => Consumer(
        builder: (context, ref, _) {
          final p = ref.watch(uiThemeProvider),
              live = ref.watch(accentProvider);
          final h = ref.watch(heroViewProvider),
              pw = ref.watch(powerViewProvider);
          return ArtLayer(
            key: ValueKey('art-$name'),
            create: () => createArt(name),
            veil: veil,
            clear: clear,
            input: ArtInput(
              palette: p,
              accent: accent ?? (live == p.normal ? (p.brand ?? live) : live),
              speed: h.dial,
              power: pw.fraction.abs().clamp(0.0, 1.0),
              regen: pw.regen,
              kind: h.kind,
              reverse: h.backward,
              riding: h.dial > 0,
              entrance: t,
              ground: ground,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget moving(Widget Function(BuildContext, bool) builder) => Consumer(
    builder: (context, ref, _) =>
        builder(context, ref.watch(ridingLockoutProvider)),
  );

  @override
  Widget picture(String path, {BoxFit fit = BoxFit.fill, double opacity = 1}) =>
      RepaintBoundary(
        child: Consumer(
          builder: (context, ref, _) => Image.file(
            File(path),
            fit: fit,
            opacity: AlwaysStoppedAnimation(opacity.clamp(0.0, 1.0)),
            // Only over the picture's own pixels, as the check dims it.
            color: ref.watch(ridingLockoutProvider)
                ? const Color(0x4D000000)
                : null,
            colorBlendMode: BlendMode.srcATop,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );

  @override
  Widget pictureBytes(
    Uint8List bytes, {
    BoxFit fit = BoxFit.fill,
    double opacity = 1,
  }) => RepaintBoundary(
    child: Consumer(
      builder: (context, ref, _) => Image.memory(
        bytes,
        fit: fit,
        opacity: AlwaysStoppedAnimation(opacity.clamp(0.0, 1.0)),
        color: ref.watch(ridingLockoutProvider)
            ? const Color(0x4D000000)
            : null,
        colorBlendMode: BlendMode.srcATop,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    ),
  );

  @override
  Widget power(Widget Function(BuildContext, PowerView) builder) =>
      _read('power', powerViewProvider, builder);
  @override
  Widget mode(Widget Function(BuildContext, ModeView) builder) =>
      _read('mode', modeViewProvider, builder);
  @override
  Widget battery(Widget Function(BuildContext, BatteryView) builder) =>
      _read('battery', batteryViewProvider, builder);
  @override
  Widget range(Widget Function(BuildContext, RangeView) builder) => Consumer(
    builder: (context, ref, child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: ref.read(rangePeekProvider.notifier).tap,
      child: child,
    ),
    child: _read('range', rangeViewProvider, builder),
  );
  @override
  Widget batteryAside(
    Widget Function(BuildContext, BatteryAsideView) builder,
  ) => _read('batteryAside', batteryAsideViewProvider, builder);
  @override
  Widget clock(Widget Function(BuildContext, String) builder) => ClockGestures(
    child: _read('clock', vehicleProvider.select((v) => v.time), builder),
  );
  @override
  Widget ride(Widget Function(BuildContext, RideView) builder) =>
      _read('ride', rideViewProvider, builder);
  @override
  Widget nav(Widget Function(BuildContext, NavView) builder) =>
      _read('nav', navViewProvider, builder);
  @override
  Widget media(Widget Function(BuildContext, MediaView) builder) =>
      _read('media', mediaViewProvider, builder);

  @override
  Widget alertShift(Widget Function(BuildContext, double) builder) => Consumer(
    builder: (context, ref, _) => builder(
      context,
      ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider),
    ),
  );

  @override
  Widget look(Widget Function(BuildContext, DashPalette, Color) builder) =>
      Consumer(
        builder: (context, ref, _) => builder(
          context,
          ref.watch(uiThemeProvider),
          ref.watch(accentProvider),
        ),
      );

  @override
  Widget modeBadge(Widget Function(BuildContext, ModeView, bool) draw) {
    placed.add('mode');
    return _ModeBadge(draw: draw);
  }

  @override
  Widget modePicker({
    required Size size,
    RowShape shape = RowShape.rounded,
    ControlStyle? style,
  }) => _ModePicker(
    size: size,
    shape: shape,
    style: style ?? const ControlStyle(),
  );

  @override
  Widget trip(
    Widget Function(
      BuildContext,
      TripView,
      Widget Function(Widget),
      Widget Function(Widget)?,
    )
    place,
  ) {
    placed.add('trip');
    return Consumer(
      builder: (context, ref, _) {
        final t = ref.watch(tripViewProvider);
        final offered = !t.ride && !ref.watch(ridingLockoutProvider);
        return place(
          context,
          t,
          (child) => GestureDetector(
            key: const ValueKey('trip-key'),
            behavior: HitTestBehavior.opaque,
            onTap: ref.read(tripShowsRideProvider.notifier).toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: DashTouch.min,
                minHeight: DashTouch.control,
              ),
              child: child,
            ),
          ),
          offered ? (mark) => _TripReset(mark: mark) : null,
        );
      },
    );
  }

  @override
  Widget shortcutKey(
    Widget Function(BuildContext, Widget?) place, {
    Size size = const Size(DashTouch.min, DashTouch.min),
    ControlStyle? style,
  }) {
    placed.add('shortcut');
    return Consumer(
      builder: (context, ref, _) {
        if (ref.watch(shortcutIsLockProvider)) {
          return place(
            context,
            !ref.watch(lockKeyUsableProvider)
                ? null
                : _LockShortcutKey(
              size: _floor(size),
              style: style ?? const ControlStyle(),
            ),
          );
        }
        final app = ref.watch(shortcutAppProvider);
        return place(
          context,
          app == null
              ? null
              : _ShortcutKey(
                  app: app,
                  size: _floor(size),
                  style: style ?? const ControlStyle(),
                ),
        );
      },
    );
  }

  @override
  Widget settingsKey({
    Size size = const Size(DashTouch.min, DashTouch.min),
    ControlStyle? style,
  }) {
    placed.add('settingsKey');
    return _LabelKey(
      id: 'settings-key',
      label: 'Settings',
      size: _floor(size),
      style: style ?? const ControlStyle(),
      kind: _KeyKind.settings,
    );
  }

  @override
  Widget trunkKey({
    Size size = const Size(DashTouch.min, DashTouch.min),
    ControlStyle? style,
  }) {
    placed.add('trunk');
    return _LabelKey(
      id: 'dash-trunk',
      label: 'Trunk',
      size: _floor(size),
      style: style ?? const ControlStyle(),
      kind: _KeyKind.trunk,
      labelBelow: size.width <= 112,
    );
  }

  @override
  Widget mediaTransport({
    double keySize = DashTouch.min,
    ControlStyle? style,
    ControlStyle? primary,
  }) {
    placed.add('media');
    return _Transport(
      size: math.max(keySize, DashTouch.min),
      style: style ?? const ControlStyle(),
      primary: primary ?? style ?? const ControlStyle(),
    );
  }

  @override
  Widget navClose({
    Size size = const Size(DashTouch.min, DashTouch.min),
    ControlStyle? style,
  }) => _NavClose(size: _floor(size), style: style ?? const ControlStyle());

  @override
  Widget turnArrow(
    String instruction, {
    double size = 32,
    Color? color,
    Color? hole,
  }) => Consumer(
    builder: (context, ref, _) {
      // A projection app's turn is structured: its kind, not a guess
      // from the words.
      final nav = ref.watch(dashNavProvider);
      return TurnIcon(
        kind: nav.kind != null && nav.instruction == instruction ? nav.kind! : turnKindFor(instruction),
        size: size,
        color: color,
        hole: hole,
      );
    },
  );

  @override
  Widget motor(Widget Function(BuildContext, MotorView) builder) =>
      _read('motor', motorViewProvider, builder);
  @override
  Widget temps(
    Widget Function(BuildContext, TempsView, Widget Function(Widget)) place,
  ) {
    placed.add('temps');
    return Consumer(
      builder: (context, ref, _) => place(
        context,
        ref.watch(tempsViewProvider),
        (child) => GestureDetector(
          key: const ValueKey('temps-key'),
          behavior: HitTestBehavior.opaque,
          onTap: ref.read(tempsAllProvider.notifier).toggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: DashTouch.min,
              minHeight: DashTouch.control,
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget tempsAll(Widget Function(BuildContext, bool) builder) => Consumer(
    builder: (context, ref, _) =>
        builder(context, ref.watch(tempsViewProvider.select((t) => t.all))),
  );
  @override
  Widget today(Widget Function(BuildContext, TodayView) builder) =>
      _read('today', todayViewProvider, builder);
  @override
  Widget charging(Widget Function(BuildContext, ChargingView) builder) =>
      _read('charging', chargingViewProvider, builder);
  @override
  Widget chargeHistory(
    Widget Function(BuildContext, List<ChargeRow>) builder,
  ) => _read('chargeHistory', chargeRowsProvider, builder);

  @override
  Widget pages({
    required String id,
    required Size size,
    required List<Widget> children,
    required Widget Function(BuildContext, bool) dot,
  }) {
    placed.add('pages');
    return _Pages(id: id, size: size, pages: children, dot: dot);
  }

  @override
  Widget glyph(String name, {required double size, required Color color}) =>
      coreGlyph(name, size: size, color: color);

  @override
  Widget block(String name, {required Size size, required BlockStyle style}) {
    placed.add('block');
    return SizedBox.fromSize(
      size: size,
      child: Consumer(
        builder: (context, ref, _) {
          final p = ref.watch(uiThemeProvider);
          return switch (name) {
            'todayModes' => _TodayModes(ref.watch(todayViewProvider), p, style),
            'chargeRanges' => _ChargeRanges(
              ref.watch(chargingViewProvider),
              p,
              style,
            ),
            'chargeHistory' => _ChargeHistory(
              ref.watch(chargeRowsProvider),
              p,
              style,
            ),
            _ => const SizedBox.shrink(),
          };
        },
      ),
    );
  }

  @override
  Widget chargeLimitKey(Widget child) => _ChargeLimitKey(child: child);

  @override
  Widget volumeKey(Widget child) => _VolumeKey(child: child);
}

// ---------------------------------------------------------------- readouts

final heroViewProvider = Provider<HeroView>((ref) {
  final useMiles = ref.watch(useMilesProvider);
  final v = ref.watch(
    vehicleProvider.select(
      (v) => (
        speed: v.speed,
        reverse: v.reverse,
        state: v.vehicleState,
        hold: v.hillHoldActive,
        stale: v.hhmisStale,
        assist: v.parkAssist,
        cruise: v.cruiseMode == CruiseMode.active ? v.cruiseSetSpeed : null,
        peak: v.peaks.speedKmh,
      ),
    ),
  );
  return heroViewFor(
    VehicleData(
      speed: v.speed,
      reverse: v.reverse,
      vehicleState: v.state,
      hillHoldActive: v.hold,
      hhmisStale: v.stale,
      parkAssist: v.assist,
      cruiseMode: v.cruise == null ? CruiseMode.off : CruiseMode.active,
      cruiseSetSpeed: v.cruise ?? 0,
    ),
    useMiles: useMiles,
    peakKmh: v.peak,
  );
});

HeroView heroViewFor(VehicleData v, {required bool useMiles, int? peakKmh}) {
  final unit = speedUnit(useMiles).toUpperCase();
  final dialMax = speedDialMax(peakKmh ?? v.peaks.speedKmh, useMiles);
  final stale = v.hhmisStale;
  final shown = toDisplayDistance(v.speed, useMiles);
  final dial = stale
      ? 0.0
      : (toDisplayDistanceD(v.speed.toDouble(), useMiles) / dialMax).clamp(
          0.0,
          1.0,
        );
  final cruise = v.cruiseMode == CruiseMode.active ? v.cruiseSetSpeed : null;
  HeroView hero({
    required HeroKind kind,
    required String text,
    bool stale = false,
    StateWord? word,
    String? wordText,
  }) => HeroView(
    kind: kind,
    text: text,
    unit: unit,
    stale: stale,
    word: word,
    wordText: wordText,
    dial: dial,
    dialMax: dialMax,
    speed: stale ? null : shown,
  );
  // A number or letter that stopped arriving must not look live, as
  // Classic's dial: a P or H from stale data is no more true than a speed.
  if (stale) {
    return hero(
      kind: HeroKind.speed,
      text: '—',
      stale: true,
      word: StateWord.noData,
      wordText: 'NO DATA',
    );
  }
  // Going backward is a safety state and wins over everything else. The
  // speed stays in its place, as stock keeps it in reverse and in smart park
  // whichever way it creeps; the word and the warning colour say which way.
  if (v.reverse) {
    return hero(
      kind: HeroKind.speed,
      text: '$shown',
      word: StateWord.reverse,
      wordText: 'REVERSE',
    );
  }
  if (v.speed == 0 && v.vehicleState == VehicleState.parked) {
    return hero(
      kind: HeroKind.park,
      text: 'P',
      word: StateWord.parked,
      wordText: 'PARKED',
    );
  }
  if (v.speed == 0 && v.hillHoldActive) {
    return hero(
      kind: HeroKind.hold,
      text: 'H',
      word: StateWord.hillHold,
      wordText: 'HILL HOLD',
    );
  }
  final (StateWord? word, String? text) = switch (cruise) {
    _ when v.parkAssist => (StateWord.parkAssist, parkAssistWord),
    final int set => (
      StateWord.cruise,
      'CRUISE ${toDisplayDistance(set, useMiles)}',
    ),
    _ when v.speed == 0 && v.vehicleState == VehicleState.ready => (
      StateWord.ready,
      'READY',
    ),
    _ => (null, null),
  };
  return hero(kind: HeroKind.speed, text: '$shown', word: word, wordText: text);
}

/// The top of a theme's speed dial, in the rider's unit: the fastest this
/// scooter has gone (`ScooterPeaks.speedKmh`), never under 80 km/h so a
/// first ride does not fill the dial, rounded up to 20 for the ticks.
int speedDialMax(int peakKmh, bool useMiles) {
  final top = toDisplayDistanceD(math.max(peakKmh, 80).toDouble(), useMiles);
  return ((top / 20).ceil() * 20);
}

final powerViewProvider = Provider<PowerView>((ref) {
  final (power, maxPower, maxRegen, regenActive, limited) = ref.watch(
    vehicleProvider.select(
      (v) => (
        v.power,
        powerBarMaxFor(v),
        regenBarMaxFor(v),
        v.regenActive,
        v.batteryAtLimit,
      ),
    ),
  );
  final f = powerFraction(power, maxPower: maxPower, maxRegen: maxRegen);
  return PowerView(
    kw: power,
    fraction: f,
    regen: f < 0 || regenActive,
    limited: limited && f >= 0 && !regenActive,
  );
});

final modeViewProvider = Provider<ModeView>((ref) {
  final riding = ref.watch(ridingLockoutProvider);
  final v = ref.watch(
    vehicleProvider.select(
      (v) => (
        mode: v.driveMode,
        charging: v.isCharging,
        reverse: v.reverse,
        assist: v.parkAssist,
        motorOn: v.vehicleState.motorOn,
        custom: v.customRideActive,
        label: v.customRide.label,
      ),
    ),
  );
  final changeable = v.motorOn && !v.reverse && !v.charging && !riding;
  if (v.charging) {
    return const ModeView(
      kind: ModeKind.charging,
      label: chargingModeLabel,
      changeable: false,
    );
  }
  // Smart park is none of the drive modes: the scooter says "EASY PARK"
  // whichever way it creeps, and the state word says when that is back.
  if (v.assist) {
    return const ModeView(
      kind: ModeKind.parked,
      label: parkAssistModeLabel,
      changeable: false,
    );
  }
  if (v.reverse) {
    return const ModeView(
      kind: ModeKind.reverse,
      label: 'REVERSE',
      changeable: false,
    );
  }
  if (!v.motorOn) {
    return const ModeView(
      kind: ModeKind.parked,
      label: 'PARK',
      changeable: false,
    );
  }
  if (v.custom) {
    return ModeView(
      kind: ModeKind.custom,
      label: v.label.toUpperCase(),
      changeable: changeable,
    );
  }
  return ModeView(
    kind: ModeKind.drive,
    label: v.mode.label,
    mode: v.mode,
    changeable: changeable,
  );
});

// The last values seen fill in, marked, while the live ones have not come
// (`lib/state/last_known.dart`): presentation only, nothing decides on them.
final batteryViewProvider = Provider<BatteryView>((ref) {
  final live = ref.watch(shownSocProvider);
  final charging = ref.watch(vehicleProvider.select((v) => v.isCharging));
  final soc = live ?? ref.watch(staleSocProvider);
  // Stock's BATTERY_LOW is SOC <= 20, as `DashColors.batteryFill`.
  final level = soc == null || soc > 20
      ? Level.normal
      : (soc < 10 ? Level.critical : Level.warning);
  return BatteryView(
    soc: soc,
    tenth: live == null ? null : ref.watch(shownSocTenthProvider),
    level: level,
    charging: charging,
    seen: live == null && soc != null,
  );
});

final rangeViewProvider = Provider<RangeView>((ref) {
  final r = ref.watch(rangeReadoutProvider);
  final useMiles = ref.watch(useMilesProvider);
  if (ref.watch(rangePeekProvider) && r.kind == RangeKind.trueRange) {
    return RangeView(
      value: toDisplayDistance(
        ref.watch(trueRangeProvider.select((t) => t.stockRangeKm)),
        useMiles,
      ),
      unit: distanceUnit(useMiles).toUpperCase(),
      approx: false,
      limp: false,
      peek: true,
    );
  }
  return _learnedRange(ref);
});

RangeView _learnedRange(Ref ref) {
  final r = ref.watch(rangeReadoutProvider);
  final useMiles = ref.watch(useMilesProvider);
  final km = r.shownKm ?? ref.watch(staleRangeProvider);
  return RangeView(
    value: km == null ? null : toDisplayDistance(km, useMiles),
    unit: distanceUnit(useMiles).toUpperCase(),
    approx: r.approx,
    limp: r.kind == RangeKind.limp,
    seen: r.shownKm == null && km != null,
  );
}

/// Shown while the active theme's panel ([ThemeTour.panel]) is off the page
/// it names 'battery': Classic's widget pages by [widgetPageProvider], a
/// theme's own [ClusterKit.pages] by [clusterPageShownProvider].
final batteryAsideViewProvider = Provider<BatteryAsideView>((ref) {
  final panel = ref.watch(activeSkinProvider.select((s) => s.tour?.panel));
  final battery = panel?.names.indexOf('battery') ?? -1;
  final page = switch (panel?.id) {
    null => battery,
    ClassicParts.widgetPagesId => ref.watch(widgetPageProvider),
    final id => ref.watch(
      clusterPageShownProvider.select((m) => m[id]?.$2 ?? 0),
    ),
  };
  return BatteryAsideView(
    shown: battery >= 0 && page != battery,
    battery: ref.watch(batteryViewProvider),
    range: _learnedRange(ref),
  );
});

Level _tempLevel(int t, {required int warn, required int danger}) =>
    t > danger ? Level.critical : (t > warn ? Level.warning : Level.normal);

final rideViewProvider = Provider<RideView>((ref) {
  final useMiles = ref.watch(useMilesProvider);
  final staleOdo = ref.watch(staleOdometerProvider);
  final v = ref.watch(
    vehicleProvider.select(
      (v) => (odo: !v.hhmisBacked || v.odometer > 0 ? v.odometer : null),
    ),
  );
  return RideView(
    odo: switch (v.odo ?? staleOdo) {
      null => null,
      final km => groupThousands(toDisplayDistance(km, useMiles)),
    },
    odoSeen: v.odo == null && staleOdo != null,
    distanceUnit: distanceUnit(useMiles).toUpperCase(),
  );
});

final navViewProvider = Provider<NavView>((ref) {
  // Ola Maps' own guidance, or a projection app's.
  final n = ref.watch(dashNavProvider);
  return NavView(
    active: n.active,
    instruction: n.instruction,
    distance: n.distance,
    time: n.time,
    total: n.total,
  );
});

final mediaViewProvider = Provider<MediaView>(
  (ref) => mediaViewFor(
    VehicleData(
      mediaPlaying: ref.watch(vehicleProvider.select((v) => v.mediaPlaying)),
      songTitle: ref.watch(vehicleProvider.select((v) => v.songTitle)),
      songArtist: ref.watch(vehicleProvider.select((v) => v.songArtist)),
      btConnected: ref.watch(vehicleProvider.select((v) => v.btConnected)),
      mediaPosition: ref.watch(vehicleProvider.select((v) => v.mediaPosition)),
      mediaDuration: ref.watch(vehicleProvider.select((v) => v.mediaDuration)),
    ),
  ),
);

MediaView mediaViewFor(VehicleData v) {
  final hasProgress = v.mediaDuration > 0;
  return MediaView(
    hasTrack: v.songTitle.isNotEmpty,
    title: v.songTitle.isNotEmpty
        ? v.songTitle
        : (v.mediaPlaying ? 'Playing' : 'No media'),
    subtitle: v.songArtist.isNotEmpty
        ? v.songArtist
        : (v.btConnected ? 'Phone media' : 'No phone connected'),
    playing: v.mediaPlaying,
    progress: hasProgress
        ? (v.mediaPosition / v.mediaDuration).clamp(0.0, 1.0).toDouble()
        : 0,
    connected: v.btConnected,
    hasProgress: hasProgress,
  );
}

MotorView motorViewFor(VehicleData v, {required bool useF}) {
  final r = tempReadings(v);
  return MotorView(
    torque: '${v.torque.round()}',
    torqueFraction: (v.torque / torqueMaxFor(v.peaks.torque))
        .clamp(0.0, 1.0)
        .toDouble(),
    rpm: rpmText(v.rpm * VehicleData.rpmUnit),
    motor: _reading(r.motor, useF),
    controller: _reading(r.controller, useF),
    bms: _reading(r.bms, useF),
    pack: _reading(r.pack, useF),
    tempUnit: useF ? '°F' : '°C',
  );
}

TempView _reading(TempReading r, bool useF) => r.c == null
    ? const TempView(null, Level.normal)
    : TempView(
        '${toDisplayTemp(r.c!, useF)}',
        _tempLevel(
          r.c!,
          warn: r.warn - VehicleData.thermalAdvance,
          danger: r.error,
        ),
      );

final tempsViewProvider = Provider<TempsView>((ref) {
  final useF = ref.watch(useFahrenheitProvider);
  final r = ref.watch(vehicleProvider.select(tempReadings));
  final focus = ref.watch(heatFocusProvider);
  return TempsView(
    part: focus ?? TempPart.motor,
    heat: focus != null,
    all: ref.watch(tempsAllProvider),
    motor: _reading(r.motor, useF),
    controller: _reading(r.controller, useF),
    bms: _reading(r.bms, useF),
    pack: _reading(r.pack, useF),
    unit: useF ? '°F' : '°C',
  );
});

final motorViewProvider = Provider<MotorView>((ref) {
  final useF = ref.watch(useFahrenheitProvider);
  return ref.watch(vehicleProvider.select((v) => motorViewFor(v, useF: useF)));
});

/// As the trip page: one decimal under 10.
String _modeDistance(double d) =>
    d < 9.95 ? d.toStringAsFixed(1) : groupThousands(d.round());

TodayView todayViewFor(
  VehicleData v, {
  required double usedKwh,
  required bool useMiles,
}) {
  final day = toDisplayDistanceD(v.dailyDistance, useMiles);
  final eff = shownEfficiency(
    scooter: v.rideEfficiency,
    kwhToday: usedKwh,
    todayKm: v.dailyDistance,
  );
  final unit = distanceUnit(useMiles).toUpperCase();
  return TodayView(
    rideDistance: toDisplayDistanceD(
      v.rideDistanceKm,
      useMiles,
    ).toStringAsFixed(1),
    distance: day.toStringAsFixed(day < 99.95 ? 1 : 0),
    top: '${toDisplayDistance(v.dailyTopSpeed, useMiles)}',
    average: '${toDisplayDistance(v.dailyAvgSpeed, useMiles)}',
    used: usedKwh.toStringAsFixed(2),
    regen: toDisplayDistanceD(v.regenRangeKm, useMiles).toStringAsFixed(1),
    efficiency: eff > 0
        ? '${(useMiles ? eff * kmPerMile : eff).round()}'
        : null,
    modes: [
      for (final b in modeBars(v))
        ModeShare(
          label: b.label.toUpperCase(),
          mode: DriveMode.values.where((m) => m.name == b.key).firstOrNull,
          distance: _modeDistance(toDisplayDistanceD(b.km, useMiles)),
          fraction: b.fraction,
        ),
    ],
    distanceUnit: unit,
    speedUnit: speedUnit(useMiles).toUpperCase(),
    efficiencyUnit: 'WH/$unit',
  );
}

final todayViewProvider = Provider<TodayView>((ref) {
  final useMiles = ref.watch(useMilesProvider);
  final used = ref.watch(energyUsedProvider);
  return ref.watch(
    vehicleProvider.select(
      (v) => todayViewFor(v, usedKwh: used, useMiles: useMiles),
    ),
  );
});

/// 82.4 % as (82, ".4"): the scooter's precise level (FLOAT_BATTERY_OVERALL_SOC,
/// 0.01 % steps), cut to a tenth. Null at 100 % (stock shows it as it is),
/// while it is not known, or if it is more than a percent from the whole
/// number the scooter shows (never seen; a sign it is stale).
/// Whether a Lock shortcut key is shown: only where a tap could lock, in
/// Park or on charge. In Ready (a stop, hill hold) it could only refuse.
final lockKeyUsableProvider = Provider<bool>(
  (ref) => ref.watch(vehicleProvider.select((v) => lockStateAllowed(v) && !v.locked)),
);

/// The battery's whole percent wherever it is shown: with tenths on, the
/// whole of the figure the tenths are read from, so a "84.7%" ring never
/// sits beside an "85%" elsewhere; else the scooter's.
final shownSocProvider = Provider<int?>((ref) {
  final tenths = ref.watch(chargingPercentDecimalProvider);
  return ref.watch(
    vehicleProvider.select((v) {
      if (!v.socKnown) return null;
      if (tenths) return socPrecise(v)?.$1 ?? v.batterySoc;
      return v.batterySoc;
    }),
  );
});

/// The tenth to follow [shownSocProvider]'s whole, ".7", while the rider
/// asked for tenths and the scooter's figure has one; else null. Every
/// battery figure core draws reads it, so "84.7%" shows everywhere or
/// nowhere (rider report, 2026-12-12).
final shownSocTenthProvider = Provider<String?>((ref) {
  if (!ref.watch(chargingPercentDecimalProvider)) return null;
  return ref.watch(vehicleProvider.select((v) => socPrecise(v)?.$2));
});

/// "84.7" or "84": the whole and its tenth, as [shownSocTenthProvider].
String socFigure(int soc, String? tenth) => '$soc${tenth ?? ''}';

(int, String)? socPrecise(VehicleData v) {
  final raw = v.rawBatterySoc;
  if (!v.socKnown ||
      raw <= 0 ||
      raw >= 100 ||
      v.batterySoc >= 100 ||
      (raw - v.batterySoc).abs() >= 1.5) {
    return null;
  }
  final tenths = (raw * 10).floor();
  return (tenths ~/ 10, '.${tenths % 10}');
}

/// The same decisions as core's charging screen (`ChargingScreen`).
ChargingView chargingViewFor(
  VehicleData v,
  ChargeEnergyState e, {
  required bool useMiles,
  required bool useF,
  required bool use24,
  required DateTime now,
  ModeRangeScale? scale,
  bool showPercentDecimal = false,
}) {
  final cs = v.chargingState;
  final stalled =
      cs == ChargingState.initializing ||
      cs == ChargingState.notCharging ||
      v.fcChargeIdle;
  final complete = v.chargingComplete;
  final charging = !complete && !stalled;
  String? at(int minutes) {
    final t = chargeEta(minutes, now, use24Hour: use24);
    return t == '—' ? null : t;
  }

  ModeRange range(String label, DriveMode? mode, int km) => ModeRange(
    label: label,
    mode: mode,
    value:
        '${scale?.shown(mode, km, useMiles) ?? toDisplayDistance(km, useMiles)}',
    approx: scale?.approx ?? false,
  );
  return ChargingView(
    soc: v.socKnown ? v.batterySoc : null,
    whole: showPercentDecimal ? socPrecise(v)?.$1 : null,
    tenth: showPercentDecimal ? socPrecise(v)?.$2 : null,
    status: chargeLabel(v),
    charging: charging,
    complete: complete,
    notCharging: cs == ChargingState.notCharging,
    balancing: e.balancingActive && !stalled,
    charger: v.isHyperCharger
        ? ChargerKind.hyper
        : (v.isBoostCharger ? ChargerKind.boost : ChargerKind.standard),
    // Past 80 % HHMIS sends 0 minutes.
    to80At: charging && v.batterySoc < 80 ? at(chargeMinutesTo80(v)) : null,
    fullAt: charging ? at(chargeMinutesToFull(v)) : null,
    rateKw: charging && e.chargingPowerKw > 0
        ? e.chargingPowerKw.toStringAsFixed(2)
        : null,
    addedKwh: e.currentKwh.toStringAsFixed(2),
    started: v.chargeStartTime.isEmpty ? null : v.chargeStartTime,
    pack: _reading(tempReadings(v).pack, useF),
    tempUnit: useF ? '°F' : '°C',
    // Stock arms the limit on a hyper or boost charger only.
    limit: v.hyperCharging ? v.chargeLimit : null,
    ranges: [
      for (final (mode, km) in [
        (DriveMode.eco, v.rangeEco),
        (DriveMode.normal, v.rangeNormal),
        (DriveMode.sport, v.rangeSport),
        (DriveMode.hyper, v.rangeHyper),
      ])
        // A mode this scooter does not have comes with no range.
        if (km > 0 || mode == DriveMode.eco)
          range(mode.label.toUpperCase(), mode, km),
      if ((v.customRide.enabled == true || v.customRideActive) &&
          (v.customRide.rangeKm ?? 0) > 0)
        range(v.customRide.label.toUpperCase(), null, v.customRide.rangeKm!),
    ],
    distanceUnit: distanceUnit(useMiles).toUpperCase(),
    stale: v.hhmisStale,
  );
}

final chargingViewProvider = Provider<ChargingView>((ref) {
  final e = ref.watch(chargeEnergyProvider);
  final useMiles = ref.watch(useMilesProvider);
  final useF = ref.watch(useFahrenheitProvider);
  final use24 = ref.watch(use24HourProvider);
  final showPercentDecimal = ref.watch(chargingPercentDecimalProvider);
  final trueRange = ref.watch(trueRangeProvider);
  final riding = ref.watch(screenStateProvider) == ScreenState.riding;
  final health = ref.watch(
    batteryHealthProvider.select((h) => (h.rangeBasis, h.latestRawSoc)),
  );
  final scale = modeRangeScale(
    ref.watch(rangeReadoutProvider),
    trueRange: trueRange,
    peeking: ref.watch(rangePeekProvider),
    mode: ref.watch(vehicleProvider.select((v) => v.driveMode)),
    basis: riding ? const {} : health.$1,
    soc: health.$2 > 0
        ? health.$2
        : ref.watch(vehicleProvider.select((v) => v.batterySoc)).toDouble(),
  );
  // The vehicle clock ticks every minute, so the times move on.
  return ref.watch(
    vehicleProvider.select(
      (v) => chargingViewFor(
        v,
        e,
        useMiles: useMiles,
        useF: useF,
        use24: use24,
        now: TrustedClock.wall(),
        scale: scale,
        showPercentDecimal: showPercentDecimal,
      ),
    ),
  );
});

/// As core's charging screen lists them: the last five.
List<ChargeRow> chargeRowsFor(List<ChargeSessionSummary> history) => [
  for (final s in history.take(5))
    ChargeRow(
      date: chargeHistoryDate(s.timestamp),
      from: s.startSoc,
      to: s.endSoc,
      kwh: s.energyKwh.toStringAsFixed(2),
      minutes: s.durationMinutes,
    ),
];

final chargeRowsProvider = Provider<List<ChargeRow>>(
  (ref) =>
      chargeRowsFor(ref.watch(chargeEnergyProvider.select((e) => e.history))),
);

// ---------------------------------------------------------------- controls

/// Pages a theme draws, swiped as Classic's widget pages are; local to the
/// screen that shows them, so each showing starts on the first.
class _Pages extends ConsumerStatefulWidget {
  const _Pages({
    required this.id,
    required this.size,
    required this.pages,
    required this.dot,
  });
  final String id;
  final Size size;
  final List<Widget> pages;
  final Widget Function(BuildContext, bool) dot;

  @override
  ConsumerState<_Pages> createState() => _PagesState();
}

class _PagesState extends ConsumerState<_Pages> {
  late final PageController _controller;
  late final ClusterPageShown _shown;

  /// The pages repeat both ways, as Classic's panel: a swipe past the last
  /// page lands on the first and one back from the first on the last.
  late final int _cycle = widget.pages.length * 1000;
  int _page = 0;

  // The finger on the pages, in their own pixels and by the events' clock,
  // and the page it went down on.
  int? _pointer;
  Offset _down = Offset.zero;
  Duration _downTime = Duration.zero;
  int _fromIndex = 0;

  int get _n => widget.pages.length;
  int get _index => _controller.hasClients
      ? (_controller.page ?? (_cycle + _page).toDouble()).round()
      : _cycle + _page;

  @override
  void initState() {
    super.initState();
    if (ref.read(clusterPageRequestProvider) case (final id, final page)
        when id == widget.id) {
      _page = page.clamp(0, _n - 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(clusterPageRequestProvider.notifier).taken();
      });
    }
    _controller = PageController(initialPage: _cycle + _page);
    _shown = ref.read(clusterPageShownProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shown.show(widget.id, this, _page);
    });
  }

  @override
  void dispose() {
    // Not while the tree is locked for unmounting.
    final id = widget.id;
    scheduleMicrotask(() => _shown.gone(id, this));
    _controller.dispose();
    super.dispose();
  }

  /// The nearest copy of [page] from where the view is now.
  void _goTo(int page) {
    if (!_controller.hasClients) return;
    final current = _index;
    final ahead = (page - current % _n) % _n;
    final target = ahead <= _n ~/ 2 ? current + ahead : current + ahead - _n;
    _controller.animateToPage(
      target,
      duration: DashMotion.normal,
      curve: Curves.easeOut,
    );
  }

  void _onDown(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _down = e.localPosition;
    _downTime = e.timeStamp;
    _fromIndex = _index;
  }

  /// As Classic's panel (`WidgetPanel.turnFraction`): a fifth of the width,
  /// or a flick, turns the page; PageView alone wants half or a fling that
  /// the head unit rarely registers. Every sideways stroke is logged.
  void _onUp(PointerEvent e, {required bool cancelled}) {
    // A finger lifted after the theme was swapped under it is delivered here
    // all the same (2026-12-22, Go back on a trial).
    if (!mounted || e.pointer != _pointer) return;
    _pointer = null;
    final d = e.localPosition - _down;
    final read = SwipeRead(
      d.dx,
      d.dy,
      (e.timeStamp - _downTime).inMicroseconds / 1000,
    );
    if (!read.isStroke) return;
    final width = widget.size.width;
    logEvent('ui', 'swipe_attempt', {
      'target': widget.id,
      'from': _page,
      'dx_fraction': (read.along / width * 100).round() / 100,
      'ms': read.ms.round(),
      'px_per_s': read.speed.round(),
      'cancelled': cancelled,
      'riding': ref.read(ridingLockoutProvider),
    });
    if (cancelled) return;
    final forward = read.along < 0;
    if (!read.reaches(
      width * WidgetPanel.turnFraction,
      direction: forward ? -1 : 1,
    )) {
      return;
    }
    final target = _fromIndex + (forward ? 1 : -1);
    // After the page view's own end of the drag, which would settle back.
    scheduleMicrotask(() {
      if (!mounted || !_controller.hasClients) return;
      _controller.animateToPage(
        target,
        duration: DashMotion.normal,
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(clusterPageRequestProvider, (_, r) {
      if (r == null || r.$1 != widget.id) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(clusterPageRequestProvider.notifier).taken();
      });
      _goTo(r.$2.clamp(0, _n - 1));
    });
    final n = _n;
    return SizedBox.fromSize(
      size: widget.size,
      child: Column(
        children: [
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.stylus,
                },
                scrollbars: false,
              ),
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _onDown,
                onPointerUp: (e) => _onUp(e, cancelled: false),
                onPointerCancel: (e) => _onUp(e, cancelled: true),
                child: PageView.builder(
                  key: ValueKey(widget.id),
                  controller: _controller,
                  // As the widget pages: the drag is anchored where the finger
                  // went down, so a short swipe turns the page.
                  dragStartBehavior: DragStartBehavior.down,
                  onPageChanged: (i) {
                    final p = i % n;
                    if (p == _page) return;
                    uiSwipe(widget.id, {'from': _page, 'to': p});
                    hintUsed(ref, Hint.widgetPages);
                    setState(() => _page = p);
                    _shown.show(widget.id, this, p);
                  },
                  itemBuilder: (context, i) =>
                      RepaintBoundary(child: widget.pages[i % n]),
                ),
              ),
            ),
          ),
          SizedBox(
            height: DashTouch.min,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < n; i++)
                  GestureDetector(
                    key: ValueKey('${widget.id}-dot-$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      uiTap('${widget.id}-dot', {'to': i, 'from': _page});
                      _goTo(i);
                    },
                    child: SizedBox.square(
                      dimension: DashTouch.min,
                      child: Center(child: widget.dot(context, i == _page)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens core's charge-limit popup on a charger that stops at the limit.
class _ChargeLimitKey extends ConsumerWidget {
  const _ChargeLimitKey({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final armed = ref.watch(vehicleProvider.select((v) => v.hyperCharging));
    return GestureDetector(
      key: const ValueKey('charge-limit-key'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        uiTap('charge-limit-key', {'allowed': armed});
        if (armed) ref.read(chargeLimitPopupProvider.notifier).open();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: DashTouch.min,
          minHeight: DashTouch.min,
        ),
        child: child,
      ),
    );
  }
}

/// Opens core's volume overlay, which refuses on the move and while locked.
class _VolumeKey extends ConsumerWidget {
  const _VolumeKey({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    key: const ValueKey('volume-key'),
    behavior: HitTestBehavior.opaque,
    onTap: () {
      uiTap('volume-key', {'allowed': !ref.read(ridingLockoutProvider)});
      ref.read(volumeOverlayProvider.notifier).open();
    },
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: DashTouch.min,
        minHeight: DashTouch.min,
      ),
      child: child,
    ),
  );
}

/// Core's mode picker is open. Never outlives the stop it was opened at.
final modePickerOpenProvider = NotifierProvider<ModePickerOpen, bool>(
  ModePickerOpen.new,
);

class ModePickerOpen extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(modeViewProvider.select((m) => m.changeable), (_, can) {
      if (!can) state = false;
    });
    return false;
  }

  void toggle() => state = !state;
  void close() => state = false;
}

class _ModeBadge extends ConsumerWidget {
  const _ModeBadge({required this.draw});
  final Widget Function(BuildContext, ModeView, bool) draw;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(modeViewProvider);
    final open = ref.watch(modePickerOpenProvider);
    final riding = ref.watch(ridingLockoutProvider);
    return GestureDetector(
      key: const ValueKey('mode-badge'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (riding) {
          uiTap('mode-badge', {'allowed': false, 'reason': 'riding'});
          return;
        }
        // On a scooter the mode is on the handlebar: no picker whose every
        // row could only say so, one toast as Classic's ladder gives.
        if (!ref.read(vehicleProvider.notifier).selectsDriveMode) {
          uiTap('mode-badge', {'allowed': false, 'reason': 'handlebar'});
          if (m.kind != ModeKind.charging) {
            ref
                .read(toastProvider.notifier)
                .show('Mode is on the handlebar switch');
          }
          return;
        }
        if (!m.changeable) {
          uiTap('mode-badge', {'allowed': false, 'reason': m.kind.name});
          if (m.kind != ModeKind.charging) {
            ref
                .read(toastProvider.notifier)
                .show(
                  m.kind == ModeKind.reverse
                      ? 'Leave reverse to change mode'
                      : 'Modes change once the scooter is ready',
                );
          }
          return;
        }
        uiTap('mode-badge', {'allowed': true, 'open': !open});
        ref.read(modePickerOpenProvider.notifier).toggle();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: DashTouch.min,
          minHeight: DashTouch.min,
        ),
        child: draw(context, m, open),
      ),
    );
  }
}

class _ModePicker extends ConsumerWidget {
  const _ModePicker({
    required this.size,
    required this.shape,
    required this.style,
  });
  final Size size;
  final RowShape shape;
  final ControlStyle style;

  static const gap = 8.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(modePickerOpenProvider)) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final v = ref.watch(
      vehicleProvider.select(
        (v) => (
          mode: v.driveMode,
          available: v.modesAvailable,
          custom: v.customRideActive,
        ),
      ),
    );
    final rows = ModeLadder.rowsFor(
      hyper: ref.watch(scooterCapabilitiesProvider.select((c) => c.hyper)),
      active: v.mode,
    );
    final rowHeight = math.max(
      DashTouch.min,
      (size.height - gap * (rows.length - 1)) / rows.length,
    );
    return SizedBox(
      key: const ValueKey('mode-picker'),
      width: size.width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, m) in rows.indexed) ...[
            if (i > 0) const SizedBox(height: gap),
            GestureDetector(
              key: ValueKey('mode-row-${m.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                final available = m == v.mode || m.availableIn(v.available);
                if (!available) {
                  uiTap('mode-picker', {
                    'mode': m.name,
                    'allowed': false,
                    'reason': 'unavailable',
                  });
                  ref
                      .read(toastProvider.notifier)
                      .show(
                        '${m.label} is not available right now',
                        type: ToastType.warning,
                      );
                  return;
                }
                uiTap('mode-picker', {'mode': m.name, 'allowed': true});
                ref.read(vehicleProvider.notifier).selectDriveMode(m);
                ref.read(modePickerOpenProvider.notifier).close();
              },
              child: Opacity(
                opacity: m == v.mode || m.availableIn(v.available) ? 1 : 0.35,
                child: SizedBox(
                  width: size.width,
                  height: rowHeight,
                  child: CustomPaint(
                    painter: _RowPainter(
                      shape: shape,
                      fill: m == v.mode && !v.custom
                          ? p.accentFor(m)
                          : p.inkLift,
                      outline: m == v.mode && !v.custom ? null : p.accentFor(m),
                      radius: style.radius,
                    ),
                    child: Center(
                      child: Text(
                        m.label,
                        style: TextStyle(
                          fontFamily: style.fontFamily ?? DashText.family,
                          fontSize: math.min(rowHeight * 0.5, 44),
                          fontWeight: FontWeight.w600,
                          letterSpacing: 3,
                          color: m == v.mode && !v.custom
                              ? p.ink
                              : p.accentFor(m),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RowPainter extends CustomPainter {
  _RowPainter({
    required this.shape,
    required this.fill,
    required this.outline,
    required this.radius,
  });
  final RowShape shape;
  final Color fill;
  final Color? outline;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final lean = shape == RowShape.slanted
        ? (size.height * 0.29).clamp(0.0, size.width * 0.45)
        : 0.0;
    final path = shape == RowShape.slanted
        ? (Path()
            ..moveTo(lean, 0)
            ..lineTo(size.width, 0)
            ..lineTo(size.width - lean, size.height)
            ..lineTo(0, size.height)
            ..close())
        : (Path()..addRRect(
            RRect.fromRectAndRadius(
              Offset.zero & size,
              Radius.circular(radius),
            ),
          ));
    canvas.drawPath(path, Paint()..color = fill);
    if (outline != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = outline!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_RowPainter o) =>
      o.fill != fill ||
      o.outline != outline ||
      o.shape != shape ||
      o.radius != radius;
}

/// Resets the trip only at a stop, through core's confirmation.
class _TripReset extends ConsumerWidget {
  const _TripReset({required this.mark});
  final Widget mark;

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    key: const ValueKey('trip-reset'),
    behavior: HitTestBehavior.opaque,
    onTap: () {
      final riding = ref.read(ridingLockoutProvider);
      uiTap('trip-reset', {'allowed': !riding});
      if (riding) return;
      ref.read(tripResetProvider.notifier).open();
    },
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: DashTouch.min,
        minHeight: DashTouch.control,
      ),
      child: Center(child: mark),
    ),
  );
}

enum _KeyKind { settings, trunk }

class _LabelKey extends ConsumerWidget {
  const _LabelKey({
    required this.id,
    required this.label,
    required this.size,
    required this.style,
    required this.kind,
    this.labelBelow = false,
  });
  final String id;
  final String label;
  final Size size;
  final ControlStyle style;
  final _KeyKind kind;
  final bool labelBelow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    // On the move the key stays where it is, dimmed and inert, and a tap
    // says when it works. Hidden on the move (beta.6) left Apex's row half
    // empty the moment the rider set off, which read as broken (owner,
    // 2026-12-07).
    final riding = ref.watch(ridingLockoutProvider);
    final (locked, trunkOpen) = ref.watch(
      vehicleProvider.select(
        (v) => (v.locked, v.trunkOpen && v.trunkStateKnown),
      ),
    );
    final (enabled, refusal) = switch (kind) {
      _KeyKind.settings => (
        !riding && !locked,
        riding ? 'Settings open when the scooter is stopped' : null,
      ),
      _KeyKind.trunk => (
        !riding,
        riding ? 'The trunk opens when the scooter is stopped' : null,
      ),
    };
    final open = kind == _KeyKind.trunk && trunkOpen;
    return GestureDetector(
      key: ValueKey(id),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        uiTap(id, {'allowed': enabled});
        if (!enabled) {
          if (refusal != null) ref.read(toastProvider.notifier).show(refusal);
          return;
        }
        switch (kind) {
          case _KeyKind.settings:
            ref.read(settingsScreenOpenProvider.notifier).open();
          case _KeyKind.trunk:
            ref.read(vehicleProvider.notifier).toggleTrunk();
        }
      },
      child: _KeyFace(
        enabled: enabled,
        size: size,
        style: style,
        labelBelow: labelBelow,
        fill: open ? p.warning.withValues(alpha: 0.2) : null,
        foreground: open ? p.warning : null,
        // The strip's and the shade's gear: one Settings glyph everywhere.
        glyph: kind == _KeyKind.settings
            ? (color) => GearIcon(color: color, size: 28)
            : (color) => Transform.scale(
                scale: 1.15,
                child: TrunkOpenIcon(color: color),
              ),
        label: open ? 'Open' : label,
      ),
    );
  }
}

/// A labelled key in the theme's [ControlStyle]: a glyph, then the label on
/// one line.
class _KeyFace extends ConsumerWidget {
  const _KeyFace({
    required this.enabled,
    required this.size,
    required this.style,
    required this.glyph,
    required this.label,
    this.labelBelow = false,
    this.fill,
    this.foreground,
  });
  final bool enabled;
  final Size size;
  final ControlStyle style;
  final Widget Function(Color)? glyph;
  final String label;
  final bool labelBelow;
  final Color? fill;
  final Color? foreground;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    return _Dimmed(
      enabled: enabled,
      ground: _groundUnder(ref, style, p),
      builder: (dim) {
        final fg = dim(foreground ?? style.foreground ?? p.bone);
        return Container(
          width: size.width,
          height: size.height,
          decoration: BoxDecoration(
            color: dim(fill ?? style.fill ?? p.inkLift),
            borderRadius: BorderRadius.circular(style.radius),
            border: style.border == null
                ? null
                : Border.all(color: dim(style.border!), width: 2),
          ),
          alignment: Alignment.center,
          child: labelBelow
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if ((style.customGlyph ?? glyph) case final g?) ...[
                      SizedBox(height: 30, child: Center(child: g(fg))),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      style.upperCase ? label.toUpperCase() : label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: style.fontFamily ?? DashText.family,
                        fontSize: style.labelSize,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 2,
                        color: fg,
                      ),
                    ),
                  ],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((style.customGlyph ?? glyph) case final g?) ...[
                      g(fg),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        style.upperCase ? label.toUpperCase() : label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: style.fontFamily ?? DashText.family,
                          fontSize: style.labelSize,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 2,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// The solid colour right under a key that stands on core's background.
Color? _groundUnder(WidgetRef ref, ControlStyle style, DashPalette p) {
  if (!style.onGround) return null;
  return switch (ref.watch(activeSkinProvider).background(p)) {
    SolidBackground(:final color) => color,
    _ => null,
  };
}

/// A key at full strength, or standing back at 35 %. On a solid [ground]
/// each colour is blended toward it: an opaque colour is mixed with the
/// ground, a translucent one (only ever the bottom fill) has its alpha
/// scaled, which composites to the same pixels as an Opacity over the key.
/// Without a ground the key fades through an Opacity layer.
class _Dimmed extends StatelessWidget {
  const _Dimmed({
    required this.enabled,
    required this.ground,
    required this.builder,
  });
  final bool enabled;
  final Color? ground;
  final Widget Function(Color Function(Color) dim) builder;

  static const _dimmed = 0.35;

  @override
  Widget build(BuildContext context) {
    final ground = this.ground;
    if (ground == null) {
      return AnimatedOpacity(
        opacity: enabled ? 1 : _dimmed,
        duration: DashMotion.fast,
        child: builder((c) => c),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: enabled ? 1 : _dimmed),
      duration: DashMotion.fast,
      builder: (context, t, _) {
        if (t >= 1) return builder((c) => c);
        // The alpha an Opacity would composite with, so the dimmed key
        // matches it to the bit.
        final a = Color.getAlphaFromOpacity(t) / 255;
        return builder(
          (c) => c.a >= 1
              ? Color.lerp(ground, c, a)!
              : c.withValues(alpha: c.a * a),
        );
      },
    );
  }
}

/// Whether the shortcut key may act now, and what the rider is told when it
/// may not. An app for the ride (`usableWhileRiding`: phone projection,
/// Maps) opens on the move, as from Apps; anything else waits for a stop.
/// Not installed, the key is the way to get it, which waits for a stop as
/// installs do. Nothing while locked.
({bool enabled, String? refusal}) shortcutGate(
  CatalogApp app, {
  required bool installed,
  required bool riding,
  required bool locked,
}) {
  if (locked) return (enabled: false, refusal: null);
  if (!installed) {
    return riding
        ? (
            enabled: false,
            refusal:
                "${app.name} isn't installed. Get it from Apps when stopped",
          )
        : (enabled: true, refusal: null);
  }
  if (riding && !app.usableWhileRiding) {
    return (
      enabled: false,
      refusal: '${app.name} opens when the scooter is stopped',
    );
  }
  return (enabled: true, refusal: null);
}

/// Classic's shortcut key, the trunk's twin.
const classicShortcutSize = Size(TrunkButton.width, TrunkButton.height);

/// The rider's shortcut: the gate, the log and the tap, around a theme's
/// labelled key or Classic's.
class _ShortcutKey extends ConsumerWidget {
  const _ShortcutKey({
    required this.app,
    required this.size,
    this.style,
    this.classic = false,
    this.wallpaper = false,
    this.glass = 0,
  });
  final CatalogApp app;
  final Size size;
  final ControlStyle? style;
  final bool classic;
  final bool wallpaper;
  final double glass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final riding = ref.watch(ridingLockoutProvider);
    final locked = ref.watch(vehicleProvider.select((v) => v.locked));
    // Known before the tap: not installed, the key is the way to get it.
    final installed = ref.watch(
      appManagerProvider.select((m) => m[app.id]?.present ?? false),
    );
    // Its download failed this session: the sheet's tile says why.
    final get =
        !installed &&
            ref.watch(appFailuresProvider.select((f) => f.containsKey(app.id)))
        ? 'Retry'
        : 'Get';
    final (:enabled, :refusal) = shortcutGate(
      app,
      installed: installed,
      riding: riding,
      locked: locked,
    );
    return GestureDetector(
      key: const ValueKey('shortcut-key'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        uiTap('shortcut-key', {
          'id': app.id,
          'allowed': enabled,
          'installed': installed,
        });
        if (!enabled) {
          if (installed) {
            logEvent('apps', 'launch_refused', {
              'id': app.id,
              'reason': locked ? 'locked' : 'riding',
              'from': 'shortcut_key',
            });
          }
          if (refusal != null) ref.read(toastProvider.notifier).show(refusal);
          return;
        }
        final apps = ref.read(appManagerProvider.notifier);
        if (installed && ref.read(wayBackOnShortcutProvider)) {
          apps.resumeProjection();
        } else {
          installed
              ? apps.launch(app)
              : apps.offerInstall(app, from: 'shortcut_key');
        }
      },
      child: classic
          ? _ClassicShortcutFace(
              enabled: enabled,
              size: size,
              glyph: (color) => installed
                  ? AppIcon(app: app, color: color, size: 32)
                  : Icon(Icons.download_rounded, size: 26, color: color),
              over: installed ? null : get,
              name: app.chipName,
              wallpaper: wallpaper,
              glass: glass,
            )
          : _KeyFace(
              enabled: enabled,
              size: size,
              style: style!,
              glyph: (color) => installed
                  ? AppIcon(app: app, color: color, size: 28)
                  : Icon(Icons.download_rounded, size: 28, color: color),
              label: installed ? app.chipName : '$get ${app.chipName}',
            ),
    );
  }
}

/// Classic's shortcut, the trunk's twin beside it: the app's mark over its
/// name in the trunk's type, "Get" over the name while it is not installed,
/// or the lock.
class _ClassicShortcutFace extends ConsumerWidget {
  const _ClassicShortcutFace({
    required this.enabled,
    required this.size,
    required this.glyph,
    this.over,
    required this.name,
    this.wallpaper = false,
    this.glass = 0,
  });
  final bool enabled;
  final Size size;
  final Widget Function(Color) glyph;
  final String? over;
  final String name;
  final bool wallpaper;

  /// What the picture under the keys needs, when it needs more than the
  /// key's own.
  final double glass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final shadow = wallpaper
        ? [Shadow(color: theme.ink.withValues(alpha: 0.9), blurRadius: 4)]
        : null;
    final face = Container(
      width: size.width,
      height: size.height,
      decoration: BoxDecoration(
        color: wallpaper
            ? Colors.transparent
            : theme.slate.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(DashRadius.button),
        border: Border.all(
          color: theme.slate.withValues(alpha: wallpaper ? 0.5 : 1),
          width: 1.5,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          glyph(theme.bone),
          SizedBox(height: over == null ? 10 : 2),
          if (over case final o?)
            Text(
              o,
              maxLines: 1,
              style: DashText.value(
                DashType.ridingLabel,
                color: theme.ash,
              ).copyWith(shadows: shadow),
            ),
          Text(
            name,
            maxLines: 1,
            style: DashText.value(
              DashType.ridingLabel,
              color: theme.bone,
            ).copyWith(shadows: shadow),
          ),
        ],
      ),
    );
    return AnimatedOpacity(
      opacity: enabled ? 1 : 0.35,
      duration: DashMotion.fast,
      child: wallpaper
          ? WallpaperGlass(
              tint: theme.ink,
              strength: math.max(0.55, glass),
              radius: DashRadius.button,
              child: face,
            )
          : face,
    );
  }
}

/// The shortcut key on Lock. A tap arms it ([ShortcutLock]): an accent
/// outline, "Tap again", and an edge that runs down the window; a second tap
/// locks. Out of sight on the move, as the shade's LOCK is; standing back
/// while a lock is under way.
class _LockShortcutKey extends ConsumerWidget {
  const _LockShortcutKey({
    required this.size,
    this.style,
    this.classic = false,
    this.wallpaper = false,
    this.glass = 0,
  });
  final Size size;
  final ControlStyle? style;
  final bool classic;
  final bool wallpaper;
  final double glass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(ridingLockoutProvider)) return SizedBox.fromSize(size: size);
    final armed = ref.watch(shortcutLockProvider);
    final locking = ref.watch(lockingProvider);
    final locked = ref.watch(vehicleProvider.select((v) => v.locked));
    final enabled = !locking && !locked;
    final label = locking
        ? 'Locking'
        : armed
        ? 'Tap again'
        : 'Lock';
    Widget glyph(Color color) => Icon(
      locking
          ? Icons.sync_rounded
          : armed
          ? Icons.lock_rounded
          : Icons.lock_outline_rounded,
      size: classic ? 32 : 28,
      color: color,
    );
    final radius = classic ? DashRadius.button : style!.radius;
    return GestureDetector(
      key: const ValueKey('shortcut-key'),
      behavior: HitTestBehavior.opaque,
      onTap: ref.read(shortcutLockProvider.notifier).tap,
      child: Stack(
        children: [
          classic
              ? _ClassicShortcutFace(
                  enabled: enabled,
                  size: size,
                  glyph: glyph,
                  name: label,
                  wallpaper: wallpaper,
                  glass: glass,
                )
              : _KeyFace(
                  enabled: enabled,
                  size: size,
                  style: style!,
                  glyph: glyph,
                  label: label,
                ),
          if (armed)
            Positioned.fill(
              child: IgnorePointer(
                child: _ArmedEdge(
                  radius: radius,
                  color: ref.watch(accentProvider),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The armed outline, and along the foot the time left to confirm.
class _ArmedEdge extends StatelessWidget {
  const _ArmedEdge({required this.radius, required this.color});
  final double radius;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const ValueKey('shortcut-lock-armed'),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: color, width: 3),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: 0),
        duration: ShortcutLock.window,
        builder: (context, t, _) => Align(
          alignment: Alignment.bottomLeft,
          child: FractionallySizedBox(
            widthFactor: t,
            child: Container(height: 6, color: color),
          ),
        ),
      ),
    ),
  );
}

class _Transport extends ConsumerWidget {
  const _Transport({
    required this.size,
    required this.style,
    required this.primary,
  });
  final double size;
  final ControlStyle style;
  final ControlStyle primary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final playing = ref.watch(vehicleProvider.select((v) => v.mediaPlaying));
    final n = ref.read(vehicleProvider.notifier);
    Widget key(String id, IconData icon, VoidCallback onTap, ControlStyle s) =>
        GestureDetector(
          key: ValueKey('np-$id'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            uiTap('np-$id');
            onTap();
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: s.fill ?? p.slate,
              borderRadius: BorderRadius.circular(s.radius),
            ),
            child: Icon(icon, size: size * 0.45, color: s.foreground ?? p.bone),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        key('prev', Icons.skip_previous_rounded, n.mediaPrev, style),
        const SizedBox(width: 8),
        key(
          'play',
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          playing ? n.mediaPause : n.mediaPlay,
          primary,
        ),
        const SizedBox(width: 8),
        key('next', Icons.skip_next_rounded, n.mediaNext, style),
      ],
    );
  }
}

class _NavClose extends ConsumerWidget {
  const _NavClose({required this.size, required this.style});
  final Size size;
  final ControlStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    return GestureDetector(
      key: const ValueKey('nav-close'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        uiTap('nav-close');
        dismissDashNav(ref);
      },
      child: SizedBox.fromSize(
        size: size,
        child: Icon(
          Icons.close_rounded,
          size: 28,
          color: style.foreground ?? p.ash,
        ),
      ),
    );
  }
}

/// Opens Apps, as the status strip's key does, or goes back to a projection
/// app as Classic's chip does (only an app for the ride on the move).
class _AppsKey extends ConsumerWidget {
  const _AppsKey({required this.size, required this.style});
  final Size size;
  final ControlStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final resume = ref.watch(projectionResumeProvider);
    final riding = ref.watch(ridingLockoutProvider);
    final back =
        resume != null &&
        !ref.watch(wayBackOnShortcutProvider) &&
        (resume.usableWhileRiding || !riding);
    // Apps waits for a stop, as the launcher itself does: on the move the key
    // stays, dimmed, and says so; the way back to an app for the ride works.
    final locked = ref.watch(vehicleProvider.select((v) => v.locked));
    final enabled = back || (!riding && !locked);
    return GestureDetector(
      key: const ValueKey('apps-key'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        uiTap('apps-key', {'resume': back, 'allowed': enabled});
        if (back) {
          ref.read(appManagerProvider.notifier).resumeProjection();
        } else if (enabled) {
          ref.read(appLauncherOpenProvider.notifier).open();
        } else if (riding) {
          ref
              .read(toastProvider.notifier)
              .show('Apps open when the scooter is stopped');
        }
      },
      child: _Dimmed(
        enabled: enabled,
        ground: _groundUnder(ref, style, p),
        builder: (dim) {
          final fg = dim(style.foreground ?? p.bone);
          return Container(
            width: size.width,
            height: size.height,
            decoration: BoxDecoration(
              color: dim(style.fill ?? p.inkLift),
              borderRadius: BorderRadius.circular(style.radius),
              border: style.border == null
                  ? null
                  : Border.all(color: dim(style.border!), width: 2),
            ),
            alignment: Alignment.center,
            child: back
                ? _WayBackFace(
                    name: resume.chipName,
                    width: size.width - (style.border == null ? 0 : 4),
                    style: style,
                    color: fg,
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      style.customGlyph != null
                          ? style.customGlyph!(fg)
                          : AppsIcon(size: 28, color: fg),
                      if (size.width >= 140) ...[
                        const SizedBox(width: 8),
                        Text(
                          'APPS',
                          style: TextStyle(
                            fontFamily: style.fontFamily ?? DashText.family,
                            fontSize: style.labelSize,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 2,
                            color: fg,
                          ),
                        ),
                      ],
                    ],
                  ),
          );
        },
      ),
    );
  }
}

/// The way back on the Apps key: the arrow and the app's name, as Classic's
/// "← Settings", so it never reads as the key beside it of the same name
/// (2026-12-07, Apex: SETTINGS twice). The name steps down to the type floor
/// to stay whole in a narrow key.
class _WayBackFace extends StatelessWidget {
  const _WayBackFace({
    required this.name,
    required this.width,
    required this.style,
    required this.color,
  });
  final String name;
  final double width;
  final ControlStyle style;
  final Color color;

  static const _pad = 8.0, _gap = 4.0;

  @override
  Widget build(BuildContext context) {
    final label = style.upperCase ? name.toUpperCase() : name;
    TextStyle at(double size) => TextStyle(
      fontFamily: style.fontFamily ?? DashText.family,
      fontSize: size,
      fontWeight: FontWeight.w600,
      color: color,
    );
    var size = math.max(style.labelSize, DashType.floor);
    while (size > DashType.floor) {
      final tp = TextPainter(
        text: TextSpan(text: label, style: at(size)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final fits = tp.width + size + _gap + 2 * _pad <= width;
      tp.dispose();
      if (fits) break;
      size = math.max(DashType.floor, size - 1);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _pad),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.arrow_back_rounded, size: size, color: color),
          const SizedBox(width: _gap),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: at(size),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClassicParts implements ClassicParts {
  const _ClassicParts({
    this.wallpaper = false,
    this.glass = const {},
    this.halo = const {},
  });

  /// The regions a halo alone holds over this picture.
  final Set<String> halo;
  final bool wallpaper;

  /// By region, the glass the parts that draw their own need.
  final Map<String, double> glass;

  // Each gauge sits in its own layer, so a speed tick repaints the dial
  // and nothing else on the head unit's GPU.
  @override
  Widget speedDial() => RepaintBoundary(
    child: Consumer(
      builder: (context, ref, _) => SpeedDial(
        speed: ref.watch(vehicleProvider.select((v) => v.speed)),
        accent: ref.watch(accentProvider),
        theme: ref.watch(uiThemeProvider),
        wallpaper: wallpaper,
        useMiles: ref.watch(useMilesProvider),
        stale: ref.watch(vehicleProvider.select((v) => v.hhmisStale)),
        mark: ref.watch(vehicleProvider.select(dialMarkFor)),
        backward: ref.watch(vehicleProvider.select((v) => v.reverse)),
        cruiseSet: ref.watch(
          vehicleProvider.select(
            (v) => v.cruiseMode == CruiseMode.active ? v.cruiseSetSpeed : null,
          ),
        ),
        scaleMax: ref.watch(heroViewProvider.select((h) => h.dialMax)),
        arcGlass: glass[classicArcRegion] ?? 0,
        tickGlass: glass[classicTicksRegion] ?? 0,
        numeralGlass: glass[classicNumeralsRegion] ?? 0,
        arcHalo: halo.contains(classicArcRegion),
        tickHalo: halo.contains(classicTicksRegion),
        numeralHalo: halo.contains(classicNumeralsRegion),
      ),
    ),
  );

  /// Over a picture, a halo on every word of [child] that has no shadow
  /// of its own.
  Widget _halo(Widget child) => !wallpaper
      ? child
      : Consumer(
          builder: (context, ref, child) => DefaultTextStyle.merge(
            style: TextStyle(shadows: haloShadows(ref.watch(uiThemeProvider).ink)),
            child: child!,
          ),
          child: child,
        );

  @override
  Widget powerBar() => RepaintBoundary(
    child: _halo(Center(
      child: Consumer(
        builder: (context, ref, _) => PowerBar(
          power: ref.watch(vehicleProvider.select((v) => v.power)),
          limited: ref.watch(powerViewProvider.select((p) => p.limited)),
          quiet: ref.watch(vehicleProvider.select(stateWordShown)),
          maxPower: ref.watch(vehicleProvider.select(powerBarMaxFor)),
          maxRegen: ref.watch(vehicleProvider.select(regenBarMaxFor)),
          accent: ref.watch(accentProvider),
          theme: ref.watch(uiThemeProvider),
        ),
      ),
    )),
  );

  @override
  Widget stateWordmark() => RepaintBoundary(child: _halo(const StateWordmark()));

  // The ladder only matters once the motor is live; a parked scooter
  // shows the trunk button and nothing else in the left column.
  @override
  Widget modeLadder() => Consumer(
    builder: (context, ref, _) {
      final hasCustomMode = ref.watch(
        vehicleProvider.select(
          (v) => v.customRide.enabled == true || v.customRideActive,
        ),
      );
      final rows = ModeLadder.rowsFor(
        hyper: ref.watch(scooterCapabilitiesProvider.select((c) => c.hyper)),
        active: ref.watch(vehicleProvider.select((v) => v.driveMode)),
      );
      final rowHeight = ModeLadder.rowHeightFor(
        rows.length + (hasCustomMode ? 1 : 0),
        ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider),
      );
      // Not in reverse or smart park: the scooter is in none of these modes
      // then, and stock's single mode label reads REVERSE or EASY PARK.
      final motorOn = ref.watch(
        vehicleProvider.select((v) => v.vehicleState.motorOn && !v.reverse && !v.parkAssist),
      );
      return AnimatedSwitcher(
        duration: DashMotion.normal,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(-0.15, 0),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: motorOn
            ? RepaintBoundary(
                key: const ValueKey('mode-ladder'),
                child: ModeLadder(rowHeight: rowHeight, wallpaper: wallpaper),
              )
            : const SizedBox.shrink(key: ValueKey('mode-ladder-off')),
      );
    },
  );

  @override
  Widget trunk() =>
      RepaintBoundary(
        child: DashboardTrunkButton(
          wallpaper: wallpaper,
          glass: glass[classicKeysRegion] ?? 0,
        ),
      );

  @override
  Widget resumeProjection({Offset? at}) => Consumer(
    builder: (context, ref, _) {
      final resume = ref.watch(projectionResumeProvider);
      // Only an app for the ride (phone projection, Maps) may open
      // on the move: the way back to anything else waits, out of
      // sight, for the next stop.
      // What's new's way back takes this slot while it is up (Classic's
      // `noticeAt`); the app stays in Apps. A theme on trial has its bar
      // here, with its own way back (2026-12-13).
      final hidden =
          resume == null ||
          ref.watch(themeTrialProvider) != null ||
          ref.watch(wayBackOnShortcutProvider) ||
          (!resume.usableWhileRiding && ref.watch(ridingLockoutProvider)) ||
          (ref.watch(whatsNewReturnProvider) != null &&
              ref.watch(whatsNewTurnProvider) &&
              ref.watch(whatsNewReturnAtProvider) != null);
      return _WayBackSlotOf(
        at: hidden ? null : at,
        child: hidden
            ? const SizedBox.shrink()
            : RepaintBoundary(child: ResumeProjectionChip(name: resume.chipName)),
      );
    },
  );

  @override
  Widget leftKeys({double gap = 12}) => Consumer(
    builder: (context, ref, _) {
      final shortcut =
          ref.watch(shortcutAppProvider) != null ||
          (ref.watch(shortcutIsLockProvider) && ref.watch(lockKeyUsableProvider));
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (shortcut) ...[shortcutKey(), SizedBox(width: gap)],
          trunk(),
        ],
      );
    },
  );

  @override
  Widget shortcutKey() => Consumer(
    builder: (context, ref, _) {
      if (ref.watch(shortcutIsLockProvider)) {
        return !ref.watch(lockKeyUsableProvider)
            ? const SizedBox.shrink()
            : RepaintBoundary(
          child: _LockShortcutKey(
            size: classicShortcutSize,
            classic: true,
            wallpaper: wallpaper,
            glass: glass[classicKeysRegion] ?? 0,
          ),
        );
      }
      final app = ref.watch(shortcutAppProvider);
      return app == null
          ? const SizedBox.shrink()
          : RepaintBoundary(
              child: _ShortcutKey(
                app: app,
                size: classicShortcutSize,
                classic: true,
                wallpaper: wallpaper,
                glass: glass[classicKeysRegion] ?? 0,
              ),
            );
    },
  );

  @override
  Widget widgetPages() => const RepaintBoundary(child: WidgetPanel());

  @override
  Widget tripStrip() => const RepaintBoundary(child: TripStrip());
}

/// Classic's region under its shortcut and Trunk keys, whose glass they
/// draw themselves.
const classicKeysRegion = 'left-keys';

/// Classic's regions under the dial's arc and ticks, and its numerals, whose
/// glass the dial draws itself, hugging what it draws.
const classicArcRegion = 'dial-arc',
    classicTicksRegion = 'dial-ticks',
    classicNumeralsRegion = 'dial-numerals';

/// The lock's region under Emergency, which draws its own glass.
const lockEmergencyRegion = 'emergency';

/// The lock's region under the brightness key, a round like the pin keys:
/// its glass is the round's, never a square plate behind it.
const lockBrightnessRegion = 'brightness';

/// The lock's region under the version: a faint line on a plain ground, and
/// over a picture the words with their halo, no plate.
const lockVersionRegion = 'version';

/// The glass the check found [ground] needs under the region [id] (Classic's
/// or the lock's); 0 over a ground that is no picture.
double classicGlass(BackgroundSpec? ground, String id) {
  if (ground is! ImageBackground) return 0;
  var most = 0.0;
  for (final s in ground.scrims) {
    if (s.id?.replaceFirst('classic.', '') == id) most = math.max(most, s.opacity);
  }
  return most;
}

/// Whether what core draws in the fault red in the lock's region [id] gets
/// a solid pill over [ground] ([PackCore.solid]).
bool solidLockItem(BackgroundSpec? ground, String id) =>
    ground is ImageBackground &&
    ground.scrims.any((s) => s.solid && s.id == id);

/// Core's background layer, from the theme's description. Wallpaper stays on
/// screen while moving; only its local frosted reading surfaces are painted
/// above it.
class BackgroundLayer extends StatelessWidget {
  const BackgroundLayer(this.spec, {super.key});
  final BackgroundSpec spec;

  @override
  Widget build(BuildContext context) => switch (spec) {
    SolidBackground(:final color) => ColoredBox(color: color),
    GradientBackground(:final colors, :final stops, :final begin, :final end) =>
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: colors,
            stops: stops,
            begin: begin,
            end: end,
          ),
        ),
      ),
    ImageBackground image => RepaintBoundary(child: _PictureGround(image)),
  };
}

class _PictureGround extends StatefulWidget {
  const _PictureGround(this.image);
  final ImageBackground image;

  @override
  State<_PictureGround> createState() => _PictureGroundState();
}

class _PictureGroundState extends State<_PictureGround> {
  ui.Image? _blurred;
  GlassSink? _sink;
  int _made = 0;

  /// Each region's plate fitted to the text it backs (null: no text there,
  /// no plate); a region not measured yet keeps its whole rect.
  Map<int, List<Rect>?> _fitted = const {};

  /// For a scrim with the id [autoScrim]: one plate per group of text in it.
  List<Rect> _auto = const [];

  /// Solid pills in the ink under what is drawn in the fault red in a
  /// region the check marked [ScrimRegion.solid].
  List<Rect> _solid = const [];
  static const _platePad = 10.0, _pillPad = 6.0;

  /// Regions that are a card in the design: one panel, never pills.
  static const _cards = {StripStyle.regionId};

  /// Readings change width as they change ([PlateFit]).
  late final _plateFit = PlateFit(() => mounted, _fit);

  void _fit() {
    final root = _sink?.box;
    if (root == null || !root.attached || !root.hasSize) return;
    final scrims = widget.image.scrims;
    final next = <int, List<Rect>?>{};
    var auto = <Rect>[];
    final solid = <Rect>[];
    for (final s in scrims) {
      if (!s.solid || _ownGlass(s)) continue;
      final region = s.rect.inflate(8);
      solid.addAll(groupPlates(
        [
          for (final t in drawnText(root, root, within: region, inColor: DashColors.critical))
            if (region.contains(t.center)) t,
        ],
        pad: _pillPad,
      ));
    }
    for (final (i, s) in scrims.indexed) {
      if (_ownGlass(s) || s.halo) continue;
      if (s.id == autoScrim) {
        auto = groupPlates(
          drawnText(root, root, within: s.rect, skipGlass: true).map((t) => t.intersect(s.rect)),
          pad: _platePad,
        );
        continue;
      }
      // A reading belongs to the region its middle is in: the trip strip
      // flows, so the trip's figure can start inside the odometer's region,
      // and cutting it at a region's edge gave one plate over two readings
      // and another that began inside its own text.
      final region = s.rect.inflate(8);
      final texts = [
        for (final t in drawnText(root, root, within: region))
          if (region.contains(t.center)) t,
      ];
      final id = s.id?.replaceFirst('classic.', '');
      next[i] = texts.isEmpty
          ? (s.marks ? [s.rect] : null)
          : !_cards.contains(id)
          // A figure and its unit or caption on one line are one reading.
          ? groupPlates(texts, pad: _pillPad)
          : [snapPlate(unionOf(texts)!.inflate(_platePad))];
    }
    _apart(next);
    bool same(List<Rect>? a, List<Rect>? b) =>
        a == null || b == null
        ? a == b
        : a.length == b.length &&
              [for (var j = 0; j < a.length; j++) a[j] == b[j]].every((x) => x);
    final changed =
        next.length != _fitted.length ||
        next.entries.any(
          (e) => !_fitted.containsKey(e.key) || !same(e.value, _fitted[e.key]),
        );
    final autoChanged =
        auto.length != _auto.length ||
        [for (var i = 0; i < auto.length; i++) auto[i] != _auto[i]].any((x) => x);
    final solidChanged =
        solid.length != _solid.length ||
        [for (var i = 0; i < solid.length; i++) solid[i] != _solid[i]].any((x) => x);
    if (changed || autoChanged || solidChanged) {
      setState(() {
        _fitted = next;
        _auto = auto;
        _solid = solid;
      });
    }
  }

  /// The least clear glass between two regions' plates, one above the other.
  static const _plateGap = 8.0;

  /// Plates of different regions stacked one on the other (the lock's time
  /// over its date) each give up half of what keeps them [_plateGap] apart:
  /// two plates that met read as one, cut across.
  static void _apart(Map<int, List<Rect>?> plates) {
    final keys = plates.keys.toList();
    for (final i in keys) {
      for (final j in keys) {
        if (i == j) continue;
        final above = plates[i], below = plates[j];
        if (above == null || below == null) continue;
        for (var a = 0; a < above.length; a++) {
          for (var b = 0; b < below.length; b++) {
            final up = above[a], down = below[b];
            if (up.center.dy >= down.center.dy) continue;
            if (up.right <= down.left || down.right <= up.left) continue;
            final short = _plateGap - (down.top - up.bottom);
            // Only plates that touch or lap by their padding: never text.
            if (short <= 0 || short > _plateGap + 2 * _pillPad) continue;
            above[a] = Rect.fromLTRB(up.left, up.top, up.right, up.bottom - short / 2);
            below[b] = Rect.fromLTRB(down.left, down.top + short / 2, down.right, down.bottom);
          }
        }
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sink = GlassScope.sinkOf(context);
    if (sink == _sink) return;
    _sink = sink;
    if (sink == null) return;
    if (_blurred case final b?) {
      sink.publish(b, this);
    } else if (_made == 0) {
      _make();
    }
  }

  @override
  void didUpdateWidget(_PictureGround old) {
    super.didUpdateWidget(old);
    final o = old.image, n = widget.image;
    if (_sink != null &&
        (o.path != n.path || !identical(o.bytes, n.bytes) || o.ink != n.ink)) {
      _make();
    }
    if (!identical(o.scrims, n.scrims)) {
      _fitted = const {};
      _solid = const [];
    }
  }

  /// The ground as it is drawn, blurred once at a quarter of its size, for
  /// the glass over it ([GlassScope]).
  Future<void> _make() async {
    final ticket = ++_made;
    final image = widget.image;
    ui.Image? source;
    try {
      final bytes = image.bytes ?? await File(image.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      source = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted || ticket != _made) return;
      const canvas = Size(1280, 768);
      final out = canvas * GlassScope.copyScale;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      final blur = GlassScope.copyBlur;
      c.drawRect(Offset.zero & out, Paint()..color = image.ink);
      c.saveLayer(
        Offset.zero & out,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: blur,
            sigmaY: blur,
            tileMode: TileMode.clamp,
          ),
      );
      final src = Size(source.width.toDouble(), source.height.toDouble());
      final fit = applyBoxFit(BoxFit.cover, src, out);
      c.drawImageRect(
        source,
        Alignment.center.inscribe(fit.source, Offset.zero & src),
        Alignment.center.inscribe(fit.destination, Offset.zero & out),
        Paint()..filterQuality = FilterQuality.medium,
      );
      c.restore();
      final made = await rec.endRecording().toImage(
        out.width.round(),
        out.height.round(),
      );
      if (!mounted || ticket != _made) {
        made.dispose();
        return;
      }
      final was = _blurred;
      _blurred = made;
      _sink?.publish(made, this);
      was?.dispose();
    } catch (_) {
      // The glass keeps its plain tint.
    } finally {
      source?.dispose();
    }
  }

  @override
  void dispose() {
    _plateFit.dispose();
    _made++;
    final was = _blurred;
    if (was != null) {
      _sink?.publish(null, this);
      // Plates still on screen this frame may paint it once more.
      WidgetsBinding.instance.addPostFrameCallback((_) => was.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    if (_sink != null) _plateFit.queue();
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(key: const ValueKey('ground-ink'), color: image.ink),
        if (image.bytes case final bytes?)
          Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        else
          Image.file(
            File(image.path),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        for (final s in image.scrims)
          if (s.id == autoScrim)
            for (final (j, plate) in _auto.indexed)
              Positioned.fromRect(
                key: ValueKey('auto-scrim-$j'),
                rect: plate,
                child: WallpaperGlass(
                  tint: image.ink,
                  strength: s.opacity,
                  radius: DashRadius.dialog,
                  child: const SizedBox.expand(),
                ),
              ),
        for (final g in _glass(image))
          Positioned.fromRect(
            key: ValueKey('scrim-${g.first}'),
            rect: g.bounds,
            child: WallpaperGlass(
              key: ValueKey('wallpaper-glass-${g.first}'),
              tint: image.ink,
              strength: g.strength,
              radius: g.card ? DashRadius.dialog : pillRadius,
              child: const SizedBox.expand(),
            ),
          ),
        for (final (j, plate) in _solid.indexed)
          Positioned.fromRect(
            key: ValueKey('solid-pill-$j'),
            rect: plate,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: image.ink.withValues(alpha: 1),
                borderRadius: BorderRadius.circular(pillRadius),
              ),
            ),
          ),
      ],
    );
  }

  /// A region drawn with glass of its own by the part that lies there.
  static bool _ownGlass(ScrimRegion s) {
    final id = s.id?.replaceFirst('classic.', '');
    return id != null && (id.startsWith('keypad-') || _ownGlassIds.contains(id));
  }

  static const _ownGlassIds = {
    classicKeysRegion,
    classicArcRegion,
    classicTicksRegion,
    classicNumeralsRegion,
    lockEmergencyRegion,
    lockBrightnessRegion,
    lockVersionRegion,
    'pin-dots',
  };

  /// The glass under the regions a halo does not hold: a pill under each
  /// reading, one plate under a card; never one shape over several.
  List<({int first, Rect bounds, double strength, bool card})> _glass(
    ImageBackground image,
  ) => [
    for (final (i, s) in image.scrims.indexed)
      if (s.id != autoScrim && !_ownGlass(s) && !s.halo && !(_fitted.containsKey(i) && _fitted[i] == null))
        for (final (j, plate) in (_fitted[i] ?? [s.rect.inflate(8)]).indexed)
          (first: i * 100 + j, bounds: plate, strength: s.opacity, card: _cards.contains(s.id)),
  ];
}

// ---------------------------------------------------------------- entrance

/// When the cluster makes its entrance: once the dashboard first shows
/// unlocked and standing still, and at every unlock standing still. Never
/// on a way back from Settings or Apps, never on the move. The state counts
/// entrances due; [claim] marks one played, so a cluster built again plays
/// nothing.
class ClusterEntrance extends Notifier<int> {
  int _played = 0;

  @override
  int build() {
    ref.listen(vehicleProvider.select((v) => v.locked), (was, locked) {
      if (was == true && !locked && ref.read(vehicleProvider).provenStopped) {
        state++;
      }
    });
    final v = ref.read(vehicleProvider);
    return !v.locked && v.provenStopped ? 1 : 0;
  }

  bool claim() {
    if (state <= _played) return false;
    _played = state;
    return true;
  }
}

final clusterEntranceProvider = NotifierProvider<ClusterEntrance, int>(
  ClusterEntrance.new,
);

/// How long an entrance runs: a glance, over before a rider is ready to go.
const clusterEntranceLength = Duration(milliseconds: 1200);

/// Runs the entrance the cluster under it reads through [ClusterKit.entrance]:
/// 0 to 1 over [clusterEntranceLength], 1 the rest of the time. Cut to the
/// end the moment the scooter is not proven stopped.
class EntranceHost extends ConsumerStatefulWidget {
  const EntranceHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<EntranceHost> createState() => _EntranceHostState();
}

class _EntranceHostState extends ConsumerState<EntranceHost>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: clusterEntranceLength,
    value: 1,
  );

  void _maybePlay() {
    if (!mounted) return;
    final n = ref.read(clusterEntranceProvider.notifier);
    if (!n.claim()) return;
    if (!ref.read(vehicleProvider).provenStopped) return;
    _c.forward(from: 0);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePlay());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(clusterEntranceProvider, (_, _) => _maybePlay());
    ref.listen(vehicleProvider.select((v) => v.provenStopped), (_, stopped) {
      if (!stopped && _c.isAnimating) _c.value = 1;
    });
    return _EntranceScope(animation: _c, child: widget.child);
  }
}

class _EntranceScope extends InheritedWidget {
  const _EntranceScope({required this.animation, required super.child});
  final Animation<double> animation;

  @override
  bool updateShouldNotify(_EntranceScope old) => old.animation != animation;
}

class _Entrance extends StatelessWidget {
  const _Entrance(this.builder);
  final Widget Function(BuildContext, double) builder;

  @override
  Widget build(BuildContext context) {
    final a = context
        .dependOnInheritedWidgetOfExactType<_EntranceScope>()
        ?.animation;
    if (a == null) return builder(context, 1);
    return AnimatedBuilder(
      animation: a,
      builder: (context, _) => builder(context, a.value),
    );
  }
}

/// Core's glyphs a theme or a pack may place, by name.
Widget coreGlyph(String name, {required double size, required Color color}) =>
    Icon(
      switch (name) {
        'lock' => Icons.lock_rounded,
        'bolt' => Icons.bolt_rounded,
        _ => Icons.refresh_rounded,
      },
      size: size,
      color: color,
    );

// ------------------------------------------------------------------ lists
// Core's lists (`ClusterKit.block`), first drawn for Apex's pages.

TextStyle _blockType(
  BlockStyle s,
  double size,
  Color color, {
  double spacing = 0,
}) => TextStyle(
  fontFamily: s.fontFamily ?? 'Archivo',
  fontSize: size,
  height: 1.0,
  letterSpacing: spacing,
  color: color,
  fontWeight: FontWeight.w600,
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// Today's distance in each mode: a bar, the mode, its distance.
class _TodayModes extends StatelessWidget {
  const _TodayModes(this.t, this.p, this.style);
  final TodayView t;
  final DashPalette p;
  final BlockStyle style;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomLeft,
    child: Row(
      children: [
        for (final m in t.modes)
          Expanded(
            child: Padding(
              key: ValueKey(
                '${style.keys ?? 'block-mode'}-${m.mode?.name ?? 'custom'}',
              ),
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, c) => Stack(
                      children: [
                        Container(height: 6, color: p.slate),
                        Container(
                          height: 6,
                          width: c.maxWidth * m.fraction,
                          color: m.colorIn(p),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    m.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _blockType(style, 20, m.colorIn(p), spacing: 1),
                  ),
                  Text(m.distance, style: _blockType(style, 28, p.bone)),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

Widget _blockTitle(String text, DashPalette p, BlockStyle s) =>
    Text(text, style: _blockType(s, 20, s.accent ?? p.ash, spacing: 3));

/// What a full battery is worth in each mode the scooter has.
class _ChargeRanges extends StatelessWidget {
  const _ChargeRanges(this.c, this.p, this.style);
  final ChargingView c;
  final DashPalette p;
  final BlockStyle style;

  @override
  Widget build(BuildContext context) {
    final row = c.ranges.length > 4 ? 36.0 : 44.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _blockTitle('RANGE BY MODE', p, style),
        const SizedBox(height: 8),
        for (final r in c.ranges)
          Padding(
            key: ValueKey(
              '${style.keys ?? 'block-range'}-${r.mode?.name ?? 'custom'}',
            ),
            padding: const EdgeInsets.only(bottom: 4),
            child: SizedBox(
              height: row,
              child: Row(
                children: [
                  SizedBox(
                    width: 160,
                    height: row - 4,
                    child: CustomPaint(
                      painter: SlantPainter(
                        r.colorIn(p),
                        lean: style.slanted ? 0.29 : 0,
                      ),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            r.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _blockType(style, 22, p.ink, spacing: 2),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    r.value,
                    style: _blockType(
                      style,
                      row - 6,
                      r.approx ? p.ash : p.bone,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 44,
                    child: Text(
                      c.distanceUnit,
                      style: _blockType(style, 20, p.ash, spacing: 1),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The last five sessions.
class _ChargeHistory extends StatelessWidget {
  const _ChargeHistory(this.rows, this.p, this.style);
  final List<ChargeRow> rows;
  final DashPalette p;
  final BlockStyle style;

  static const _cols = [86.0, 114.0, 104.0, 72.0];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _blockTitle('CHARGE HISTORY', p, style),
      const SizedBox(height: 8),
      if (rows.isEmpty)
        Expanded(
          child: Center(
            child: Text(
              'NO SESSIONS YET',
              style: _blockType(style, 24, p.ash, spacing: 2),
            ),
          ),
        )
      else ...[
        Row(
          children: [
            for (final (i, h) in const [
              'DATE',
              'BATTERY',
              'ENERGY',
              'TIME',
            ].indexed)
              SizedBox(
                width: _cols[i],
                child: Text(h, style: _blockType(style, 20, p.ash, spacing: 1)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (final (i, r) in rows.indexed)
          SizedBox(
            key: ValueKey('${style.keys ?? 'block-history'}-$i'),
            height: 33,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: _cols[0],
                  child: Text(
                    r.date.toUpperCase(),
                    style: _blockType(style, 28, p.ash),
                  ),
                ),
                SizedBox(
                  width: _cols[1],
                  child: Text(
                    '${r.from}–${r.to}%',
                    style: _blockType(style, 28, p.bone),
                  ),
                ),
                SizedBox(
                  width: _cols[2],
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(r.kwh, style: _blockType(style, 28, p.charging)),
                      Text(' KWH', style: _blockType(style, 20, p.ash)),
                    ],
                  ),
                ),
                SizedBox(
                  width: _cols[3],
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '${r.minutes}',
                        style: _blockType(style, 28, p.bone),
                      ),
                      Text(' MIN', style: _blockType(style, 20, p.ash)),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ],
  );
}

/// Tells the navigation strip where the way back stands while it is shown
/// ([wayBackSlotProvider]), after the frame: a provider is not written
/// while the tree builds.
class _WayBackSlotOf extends ConsumerStatefulWidget {
  const _WayBackSlotOf({required this.at, required this.child});
  final Offset? at;
  final Widget child;

  @override
  ConsumerState<_WayBackSlotOf> createState() => _WayBackSlotOfState();
}

class _WayBackSlotOfState extends ConsumerState<_WayBackSlotOf> {
  late final WayBackSlot _slot;
  Offset? _told;

  @override
  void initState() {
    super.initState();
    _slot = ref.read(wayBackSlotProvider.notifier);
  }

  void _tell(Offset? at) {
    if (at == _told) return;
    _told = at;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _told == at) _slot.set(at == null ? null : at & ResumeProjectionChip.size);
    });
  }

  @override
  void dispose() {
    final slot = _slot;
    if (_told != null) WidgetsBinding.instance.addPostFrameCallback((_) => slot.set(null));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _tell(widget.at);
    return widget.child;
  }
}
