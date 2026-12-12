import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/format_settings.dart';
import '../../state/strip_edge.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/controls/apps_swipe_zone.dart';
import '../../widgets/indicators/telltale_strip.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../widgets/overlays/nav_bar.dart';
import '../../theme/tokens.dart';
import '../../widgets/gauges/speed_dial.dart' show DialMark;
import '../../state/active_theme.dart';
import '../../state/ground.dart';
import '../../themes/registry.dart' show classicTheme;
import '../../themes/engine/core_kit.dart';
import '../../themes/engine/wallpaper_glass.dart' show GlassScope, glassOption, haloShadows;
import '../../themes/engine/theme_api.dart';
import '../../themes/pack/pack_theme.dart';
import '../../widgets/status_bar/status_bar.dart';

/// The host frame of the riding and parked dashboard: core's background,
/// the active theme's cluster, then the parts every theme shares (the Apps
/// entry, the nav bar), which core places from the theme's host choices.
/// The tell-tales are core's too, but drawn above the quick controls
/// ([HostTelltales], `main.dart`). Every safety layer is above this.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  /// A theme that throws here hands over to Classic (`ThemeFailure`); one
  /// that throws deeper, while building or painting, is caught by the error
  /// handler the same way.
  Widget _cluster(BuildContext context, WidgetRef ref, DashSkin skin, DashPalette palette, BackgroundSpec ground) {
    try {
      return skin.buildCluster(CoreKit(palette, ground: ground));
    } catch (e) {
      if (skin.id == 'classic') rethrow;
      Future.microtask(() {
        if (context.mounted) ref.read(themeFailureProvider.notifier).fail(skin, e);
      });
      return const SizedBox.shrink();
    }
  }

  /// Classic's boot-button row; the charging screen puts its own there.
  static double get trunkTop {
    final classic = classicTheme as PackTheme;
    final elements = (classic.layout!.dash as PackElements).elements;
    return elements.whereType<PackClassic>().firstWhere((e) => e.name == 'leftKeys').rect.top;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = ref.watch(activeSkinProvider);
    final palette = ref.watch(uiThemeProvider);
    final ground = ref.watch(groundProvider);
    // With the strip at the bottom the swipe into Apps is on the strip
    // (`main.dart`), and the top band keeps the turn signals and tell-tales.
    final bottom = ref.watch(stripAtBottomProvider);
    return GlassScope(
      child: Stack(
      children: [
        // The canvas is already painted in the palette's ink.
        if (!(ground is SolidBackground && ground.color == palette.ink)) Positioned.fill(child: BackgroundLayer(ground)),
        // Keyed so conformance can tell the theme's text from core's; inside,
        // by theme, so a theme sharing another's widgets (the Motion family)
        // starts with state of its own, not the last theme's art.
        Positioned.fill(
            child: KeyedSubtree(
                key: const ValueKey('theme-cluster'),
                child: _haloOver(ground, skin, palette, EntranceHost(child: KeyedSubtree(key: ValueKey('cluster-${skin.id}'), child: _cluster(context, ref, skin, palette, ground)))))),
        if (skin.host.appsEntry.contains(AppsEntry.swipeUp) && !bottom) const Positioned(left: 0, right: 0, bottom: 0, child: AppsSwipeZone()),
        if (skin.host.nav == NavPlacement.bar) const NavBar(),
        if (bottom) const Positioned(left: 0, right: 0, top: 0, height: StatusBar.height, child: RepaintBoundary(child: TurnCorners())),
      ],
      ),
    );
  }
}

/// Over a picture under Classic's layout, a halo on every word that has no
/// shadow of its own ([glassOption]).
Widget _haloOver(BackgroundSpec ground, DashSkin skin, DashPalette palette, Widget child) =>
    ground is ImageBackground && glassOption != 'ring' && skin.protectedRegions.any((r) => r.id == 'dial-arc')
    ? DefaultTextStyle.merge(style: TextStyle(shadows: haloShadows(palette.ink)), child: child)
    : child;

/// The tell-tales of a theme that keeps them out of the status strip
/// (`TelltaleAnchor.belowStatus`): under the strip and any banner, or in
/// the top band when the strip is at the bottom. A layer of its own over
/// the quick controls and their scrim, so an open band or shade, which
/// hangs under this row, never covers or dims one.
class HostTelltales extends ConsumerWidget {
  const HostTelltales({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeSkinProvider.select((t) => t.host.telltales)) != TelltaleAnchor.belowStatus) {
      return const SizedBox.shrink();
    }
    final bottom = ref.watch(stripAtBottomProvider);
    final shift = ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    return AnimatedPositioned(
      key: const ValueKey('telltale-strip-position'),
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      // Beside the left turn signal, above the banner's band.
      left: bottom ? 128 : 72,
      top: bottom ? (StatusBar.height - TelltaleStrip.height) / 2 : StatusBar.height + shift,
      child: const RepaintBoundary(child: TelltaleStrip()),
    );
  }
}

/// The letter the dial shows in place of the speed: R whenever in reverse,
/// and standing still P when parked (whatever the side stand is doing: it
/// is the scooter's own state) or H when hill hold has it. Ready and not
/// held keeps its 0, so a live throttle never looks like a dead one.
DialMark? dialMarkFor(VehicleData v) {
  if (v.reverse) return DialMark.reverse;
  if (v.speed > 0) return null;
  if (v.vehicleState == VehicleState.parked) return DialMark.park;
  if (v.hillHoldActive) return DialMark.hillHold;
  return null;
}

/// NO DATA in warning while the data is stale, then REVERSE in warning
/// above everything, HILL HOLD or READY in the mode
/// accent while the throttle is live, PARKED in ash otherwise, nothing once
/// moving.
/// Colour-blind riders get the word.
/// Whether [StateWordmark] writes a word: the power bar's caption, in the
/// same place, gives way to it (REGEN was drawn over READY at a stop).
bool stateWordShown(VehicleData v) =>
    v.hhmisStale ||
    v.reverse ||
    v.parkAssist ||
    v.cruiseMode == CruiseMode.active ||
    (v.speed <= 0 && (v.vehicleState == VehicleState.ready || v.vehicleState == VehicleState.parked));

class StateWordmark extends ConsumerWidget {
  const StateWordmark({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(
      vehicleProvider.select((v) => v.speed > 0 ? null : v.vehicleState),
    );
    final cruiseAt = ref.watch(
      vehicleProvider.select(
        (v) => v.cruiseMode == CruiseMode.active ? v.cruiseSetSpeed : null,
      ),
    );
    final stale = ref.watch(vehicleProvider.select((v) => v.hhmisStale));
    final reverse = ref.watch(vehicleProvider.select((v) => v.reverse));
    final parkAssist = ref.watch(vehicleProvider.select((v) => v.parkAssist));
    final held = ref.watch(
      vehicleProvider.select((v) => v.hillHoldActive && v.speed == 0),
    );
    final useMiles = ref.watch(useMilesProvider);
    final accent = ref.watch(accentProvider);
    final theme = ref.watch(uiThemeProvider);
    // Reverse is a safety state and wins; park assist (MoveOS 5 creep) shows
    // even while moving, so it is not gated on the stopped `state`; cruise
    // only runs while moving, so it never competes with READY/PARKED.
    // Stale data says nothing live: the dial shows a dash, and the word says
    // why rather than a PARKED or READY that may no longer be true.
    final (label, color, size) = switch ((
      cruiseAt,
      reverse,
      parkAssist,
      state,
    )) {
      _ when stale => ('NO DATA', theme.warning, 20.0),
      (_, true, _, _) => ('REVERSE', theme.warning, 24.0),
      (_, _, true, _) => ('PARK ASSIST', theme.normal, 20.0),
      (final int set, _, _, _) => (
        'CRUISE ${toDisplayDistance(set, useMiles)}',
        theme.eco,
        22.0,
      ),
      (_, _, _, VehicleState.ready) => (
        held ? 'HILL HOLD' : 'READY',
        accent,
        20.0,
      ),
      (_, _, _, VehicleState.parked) => ('PARKED', theme.ash, 20.0),
      _ => (null, theme.ash, 20.0),
    };
    return IgnorePointer(
      child: SizedBox(
        height: 24,
        child: AnimatedSwitcher(
          duration: DashMotion.fast,
          switchInCurve: DashMotion.valueCurve,
          switchOutCurve: DashMotion.valueCurve,
          child: label == null
              ? const SizedBox.shrink()
              : Text(
                  label,
                  key: ValueKey(
                    'wordmark-${stale
                        ? 'NO_DATA'
                        : reverse
                        ? 'REVERSE'
                        : parkAssist
                        ? 'PARK_ASSIST'
                        : cruiseAt != null
                        ? 'CRUISE'
                        : label}',
                  ),
                  style: DashText.mode(color, size: size),
                  textAlign: TextAlign.center,
                ),
        ),
      ),
    );
  }
}
