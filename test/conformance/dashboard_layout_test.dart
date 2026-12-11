import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/hints.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/shortcut_key.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/state/temp_readout.dart';
import 'package:opendash/state/trip_readout.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/screens/locked/keypad.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/engine/core_kit.dart' show modePickerOpenProvider;
import 'package:opendash/themes/pack/pack_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/gauges/battery_ring.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';
import 'package:opendash/widgets/panel/widget_panel.dart' show PageDots;
import 'package:opendash/widgets/status_bar/status_bar.dart';
import 'package:opendash/widgets/status_bar/wild_mood_status_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme_pack/fixture_packs.dart';
import '../themes/host_test_themes.dart';
import 'support.dart';
import 'package:opendash/state/backup_controls.dart';
import '../themes/classic_layout_fixture.dart';

/// What the dashboard puts on the glass, by key, with Classic's cluster and
/// the right edge's panel (the host test themes'). Nothing in this list may
/// share glass with anything else in it, in any scene, on either panel:
/// 2026-11-28, a taller ladder ran its top row into the speed-limit sign and
/// under the alert banner, and a taller nav bar cut the power readout.
const regions = [
  'status-clock',
  'status-apps',
  'status-settings',
  'status-wifi',
  'status-hotspot',
  'status-bt',
  'status-bell',
  'status-beam-auto',
  'status-position-light',
  'status-temp',
  'status-service',
  'status-cell-warning',
  'telltale-strip-position',
  'alert-banner',
  'mode-ladder',
  'dash-trunk',
  'shortcut-key',
  'resume-projection',
  'speed-numeral',
  'speed-unit',
  'power-readout',
  'range-value',
  'range-caption',
  'dot-0',
  'dot-1',
  'dot-2',
  'ctl-handle',
  // Core's edge handles (`EdgeHandle`): the pills that mark the pulls.
  'apps-handle',
  'pull-handle',
  'battery-ring',
  'nav-close',
  'nav-totals',
  'trip-key',
  'trip-reset',
  'trip-hint',
  'battery-aside',
  'trip-this-ride',
  'trip-today-km',
  'trip-top',
  'trip-avg',
  'trip-energy',
  'trip-regen',
  'efficiency',
  'mode-bar-eco',
  'mode-bar-normal',
  'mode-bar-sport',
  'mode-bar-hyper',
  'mode-bar-custom',
  'np-art',
  'np-prev',
  'np-play',
  'np-next',
  ...edgeStopRegions,
  ...whatsNewRegions,
  // On the dash with nothing over it: held apart from all of it.
  'whats-new-return',
  ...hintRegions,
];

/// The edge panel's column at a stop (`HostChoices.shade` with the right
/// edge, Classic). It lies over the right of the dial and the widget pages
/// on purpose: while it is out, what is under the panel is not held apart.
const edgeStopRegions = [
  'shade-wifi',
  'shade-bt',
  'shade-updates',
  'shade-brightness-slider',
  'shade-brightness-caption',
  'shade-brightness-value',
  'shade-auto',
];

/// The What's new card and list: over the dash while parked, so with one up
/// only these are held apart from each other.
const whatsNewRegions = [
  'whats-new-title',
  'whats-new-count-added',
  'whats-new-count-improved',
  'whats-new-count-fixed',
  'whats-new-kind-0',
  'whats-new-kind-1',
  'whats-new-kind-2',
  'whats-new-kind-3',
  'whats-new-kind-4',
  'whats-new-kind-5',
  'whats-new-kind-6',
  'whats-new-dismiss',
  'whats-new-open',
  'whats-new-heading',
  'whats-new-left',
  'whats-new-close',
  'whats-new-line-0',
  'whats-new-line-1',
  'whats-new-line-2',
  'whats-new-line-3',
  'whats-new-line-4',
  'whats-new-line-5',
  'whats-new-line-6',
  'whats-new-show-0',
  'whats-new-show-1',
  'whats-new-show-2',
  'whats-new-show-3',
  'whats-new-show-4',
  'whats-new-show-5',
  'whats-new-show-6',
];

/// A tip at a stop (`HintChip`): at the theme's `noticeAt`, held apart
/// from everything on the dash.
const hintRegions = ['hint-text', 'hint-show-me', 'hint-close'];

const hintTaps = {
  'hint-show-me': (DashTouch.min, DashTouch.control),
  'hint-close': (DashTouch.min, DashTouch.control),
};

const whatsNewTaps = {
  'whats-new-dismiss': (DashTouch.min, DashTouch.control),
  'whats-new-open': (DashTouch.min, DashTouch.control),
  'whats-new-close': (DashTouch.min, DashTouch.control),
  'whats-new-return': (DashTouch.min, DashTouch.control),
  'whats-new-show-0': (DashTouch.min, DashTouch.control),
  'whats-new-show-1': (DashTouch.min, DashTouch.control),
  'whats-new-show-2': (DashTouch.min, DashTouch.control),
  'whats-new-show-3': (DashTouch.min, DashTouch.control),
  'whats-new-show-4': (DashTouch.min, DashTouch.control),
  'whats-new-show-5': (DashTouch.min, DashTouch.control),
  'whats-new-show-6': (DashTouch.min, DashTouch.control),
};

/// Taps, with the smallest each may be: wide, tall.
const taps = {
  'status-apps': (DashTouch.control, DashTouch.control),
  'status-settings': (DashTouch.control, DashTouch.control),
  'status-wifi': (DashTouch.control, DashTouch.control),
  'status-hotspot': (DashTouch.control, DashTouch.control),
  'status-bt': (DashTouch.control, DashTouch.control),
  'status-bell': (DashTouch.control, DashTouch.control),
  'trip-key': (DashTouch.min, DashTouch.control),
  'trip-reset': (DashTouch.min, DashTouch.control),
  'trip-hint': (DashTouch.min, DashTouch.control),
  'nav-close': (DashTouch.min, DashTouch.control),
  'np-art': (DashTouch.min, DashTouch.control),
  'np-prev': (DashTouch.min, DashTouch.control),
  'np-play': (DashTouch.min, DashTouch.control),
  'np-next': (DashTouch.min, DashTouch.control),
  // 60 wide beside the right edge's handle (`PageDots.hitWidthFor`).
  'dot-0': (PageDots.besideHandle, DashTouch.min),
  'dot-1': (PageDots.besideHandle, DashTouch.min),
  'dot-2': (PageDots.besideHandle, DashTouch.min),
  'dash-trunk': (DashTouch.min, DashTouch.min),
  'shortcut-key': (DashTouch.min, DashTouch.min),
  // A fifth row under an alert banner: see ModeLadder.rowHeightFor.
  'mode-row-normal': (DashTouch.min, 54.0),
  // Under an alert banner the panel drops to its compact keys.
  'ctl-hazard': (DashTouch.min, DashTouch.min),
  'ctl-beam': (DashTouch.min, DashTouch.min),
  'ctl-brightness': (DashTouch.min, DashTouch.min),
  'shade-wifi': (DashTouch.min, DashTouch.min),
  'shade-hotspot': (DashTouch.min, DashTouch.min),
  'shade-bt': (DashTouch.min, DashTouch.min),
  'shade-updates': (DashTouch.min, DashTouch.min),
  'shade-brightness-slider': (DashTouch.min, DashTouch.min),
  'shade-auto': (DashTouch.min, DashTouch.min),
  ...whatsNewTaps,
  ...hintTaps,
};

/// Apex's leaf keys (a card that holds a key is left out: a key inside its
/// own card is not two things sharing glass).
const apexRegions = [
  // The time keeps the strip's middle; the tell-tales follow the lamps
  // (`TelltaleAnchor.statusLeft`), every one of them clear of it.
  'status-clock',
  'apps-handle',
  'pull-handle',
  'tt-cruise',
  'tt-hillHold',
  'tt-apb',
  'tt-regen',
  'tt-brakeWorn',
  'tt-takeMeHome',
  'tt-autoTurnOff',
  'tt-speedLimit',
  'tt-standBypass',
  'status-apps',
  'status-settings',
  'status-wifi',
  'status-hotspot',
  'status-bt',
  'status-bell',
  'status-beam-auto',
  'status-position-light',
  'status-temp',
  'status-service',
  'status-cell-warning',
  'alert-banner',
  'apex-power',
  'apex-power-label',
  'apex-power-value',
  'apex-hero',
  'apex-caption',
  'apex-slash',
  'mode-badge',
  'apex-soc',
  'apex-range',
  'apex-panel-dot-0',
  'apex-panel-dot-1',
  'apex-panel-dot-2',
  'apex-perf-power',
  'apex-perf-torque',
  'apex-perf-rpm',
  'apex-perf-bar',
  'apex-temp-motor',
  'apex-temp-controller',
  'apex-temp-bms',
  'apex-temp-pack',
  'apex-today-ride',
  'apex-today-distance',
  'apex-today-top',
  'apex-today-avg',
  'apex-today-used',
  'apex-today-regen',
  'apex-today-efficiency',
  'apex-mode-eco',
  'apex-mode-normal',
  'apex-mode-sport',
  'apex-mode-hyper',
  'apex-mode-custom',
  // The charging face.
  'apex-charge-band',
  'apex-charge-status',
  'apex-charge-rate',
  'apex-charge-badge',
  'apex-charge-80',
  'apex-charge-full',
  'apex-charge-done',
  'apex-charge-added',
  'apex-charge-started',
  'apex-charge-panel-dot-0',
  'apex-charge-panel-dot-1',
  'apex-charge-panel-dot-2',
  'apex-charge-range',
  'apex-charge-pack',
  'apex-charge-charger',
  'charge-limit-key',
  'apex-range-eco',
  'apex-range-normal',
  'apex-range-sport',
  'apex-range-hyper',
  'apex-range-custom',
  'apex-history-0',
  'apex-history-1',
  'apex-history-2',
  'apex-history-3',
  'apex-history-4',
  'trip-key',
  'trip-reset',
  'apex-battery-aside',
  'apex-range-aside',
  'nav-close',
  'apex-nav-totals',
  'np-prev',
  'np-play',
  'np-next',
  'shortcut-key',
  'apps-key',
  'settings-key',
  'dash-trunk',
  ...whatsNewRegions,
  'whats-new-return',
  ...hintRegions,
];

const apexTaps = {
  'status-apps': (DashTouch.control, DashTouch.control),
  'status-settings': (DashTouch.control, DashTouch.control),
  'mode-badge': (DashTouch.min, DashTouch.min),
  'trip-key': (DashTouch.min, DashTouch.control),
  'trip-reset': (DashTouch.min, DashTouch.control),
  'nav-close': (DashTouch.min, DashTouch.min),
  'np-prev': (DashTouch.min, DashTouch.min),
  'np-play': (DashTouch.min, DashTouch.min),
  'np-next': (DashTouch.min, DashTouch.min),
  'shortcut-key': (DashTouch.min, DashTouch.min),
  'apps-key': (DashTouch.min, DashTouch.min),
  'settings-key': (DashTouch.min, DashTouch.min),
  'dash-trunk': (DashTouch.min, DashTouch.min),
  'mode-row-normal': (DashTouch.min, DashTouch.min),
  'ctl-hazard': (DashTouch.min, DashTouch.min),
  'ctl-beam': (DashTouch.min, DashTouch.min),
  'ctl-brightness': (DashTouch.min, DashTouch.min),
  ...whatsNewTaps,
  ...hintTaps,
  'apex-panel-dot-0': (DashTouch.min, DashTouch.min),
  'apex-panel-dot-1': (DashTouch.min, DashTouch.min),
  'apex-panel-dot-2': (DashTouch.min, DashTouch.min),
  'apex-charge-panel-dot-0': (DashTouch.min, DashTouch.min),
  'apex-charge-panel-dot-1': (DashTouch.min, DashTouch.min),
  'apex-charge-panel-dot-2': (DashTouch.min, DashTouch.min),
  'charge-limit-key': (DashTouch.min, DashTouch.min),
};

/// Classic's charging screen (core's own, which every theme without a
/// charging face of its own shows).
const chargingRegions = [
  'charge-label',
  'charge-power',
  'charge-range',
  'charge-temp',
  'charge-energy',
  'charge-to-80',
  'charge-to-full',
  'charge-limit-edit',
  'charge-history-toggle',
  'range-eco',
  'range-normal',
  'range-sport',
  'range-hyper',
  'custom-range',
];

const chargingTaps = {
  'charge-limit-edit': (DashTouch.min, DashTouch.min),
  'charge-range-peek': (DashTouch.min, DashTouch.min),
  'charge-history-toggle': (DashTouch.min, DashTouch.control),
};

/// Classic: its cluster with the shade pulled from the top, and the turn
/// signals in the strip's corners, which nothing of the shade may reach.
final classicRegions = [
  for (final r in regions)
    if (r != 'ctl-handle' && !edgeStopRegions.contains(r)) r,
  'turn-left',
  'turn-right',
  ...shadeRegions,
  ...chargingRegions,
];
final classicTaps = {
  ...taps,
  ...shadeTaps,
  ...chargingTaps,
  // No handle at Classic's edge since its quick controls pull from the top.
  'dot-0': (DashTouch.min, DashTouch.min),
  'dot-1': (DashTouch.min, DashTouch.min),
  'dot-2': (DashTouch.min, DashTouch.min),
};

/// Never under the shade, at a stop or on the move: the tell-tales, the turn
/// signals and the banner.
const alwaysClear = {'alert-banner', 'telltale-strip-position', 'turn-left', 'turn-right'};

/// Never under the strip or the column on the move: those, and the speed.
const neverCovered = {...alwaysClear, 'apex-hero', 'speed-numeral', 'speed-unit'};

/// The host choices no registered theme uses (`test/themes/host_test_themes.dart`):
/// Classic's parts, plus the turn signals, which a bottom strip leaves in the
/// top corners, and the open top-right panel, which must clear the tell-tales,
/// the strip and the banner.
const bottomStripRegions = [...regions, 'turn-left', 'turn-right'];
const topRightPullRegions = [...regions, 'turn-left', 'turn-right', 'ctl-surface'];

/// Core's quick shade (`HostChoices.shade`). While it is open at a stop it
/// lies over the cluster on purpose: then only these, the status strip and
/// the banner are held apart.
const shadeRegions = [
  'ctl-hazard',
  'ctl-beam',
  'ctl-restart',
  'ctl-brightness',
  'shade-clock',
  'shade-date',
  'shade-battery',
  'shade-wifi',
  'shade-hotspot',
  'shade-bt',
  'shade-appearance',
  'shade-updates',
  'shade-brightness-slider',
  'shade-brightness-caption',
  'shade-brightness-value',
  'shade-auto',
];

const shadeTaps = {
  'ctl-hazard': (DashTouch.min, DashTouch.min),
  'ctl-beam': (DashTouch.min, DashTouch.min),
  'ctl-restart': (DashTouch.min, DashTouch.min),
  'ctl-brightness': (DashTouch.min, DashTouch.min),
  'shade-wifi': (DashTouch.min, DashTouch.min),
  'shade-bt': (DashTouch.min, DashTouch.min),
  'shade-updates': (DashTouch.min, DashTouch.min),
  'shade-hotspot': (DashTouch.min, DashTouch.min),
  'shade-appearance': (DashTouch.min, DashTouch.min),
  'shade-brightness-slider': (DashTouch.min, DashTouch.min),
  'shade-auto': (DashTouch.min, DashTouch.min),
  'volume-meter-track': (DashTouch.min, DashTouch.min),
};

const apexWithShadeRegions = [...apexRegions, ...shadeRegions, 'volume-meter', 'volume-key'];
final apexWithShadeTaps = {...apexTaps, ...shadeTaps, 'volume-key': (DashTouch.min, DashTouch.min)};

/// The edge panel with its column at a stop, handle and all; null while
/// the column is not out.
Rect? edgePanelOut(Dash d) {
  if (d.rect('ctl-stop') == null) return null;
  final surface = d.rect('ctl-surface')!, handle = d.rect('ctl-handle')!;
  return Rect.fromLTRB(handle.left, surface.top, surface.right, surface.bottom).deflate(0.5);
}

/// Under the edge panel at a stop: covered on purpose. The panel's own keys,
/// the status strip and the banner are always held apart.
bool underEdgePanel(Dash d, Rect? panel, String r) =>
    panel != null &&
    !edgeStopRegions.contains(r) &&
    !r.startsWith('ctl-') &&
    !r.startsWith('status-') &&
    r != 'alert-banner' &&
    (d.rect(r)?.overlaps(panel) ?? false);

/// The Motion themes (Pulse, Ember, Blades, Ribbon, Terrain): one layout, each with its own art,
/// the quick shade from the top, and core's charging screen.
const motionThemeIds = ['pulse', 'ember', 'blades', 'ribbon', 'terrain'];
final motionRegions = [
  'status-clock',
  'apps-handle',
  'pull-handle',
  'status-apps',
  'status-settings',
  'status-wifi',
  'status-bt',
  'status-bell',
  'status-beam-auto',
  'status-position-light',
  'status-temp',
  'status-service',
  'status-cell-warning',
  'telltale-strip-position',
  'turn-left',
  'turn-right',
  'alert-banner',
  'mode-badge',
  'motion-hero',
  'motion-unit',
  'motion-soc',
  'motion-range',
  'trip-key',
  'trip-reset',
  'temps-key',
  'nav-close',
  'motion-nav-totals',
  'np-prev',
  'np-play',
  'np-next',
  'shortcut-key',
  'apps-key',
  'settings-key',
  'dash-trunk',
  ...shadeRegions,
  ...chargingRegions,
  ...whatsNewRegions,
  'whats-new-return',
  ...hintRegions,
];
final motionTaps = {
  'status-apps': (DashTouch.control, DashTouch.control),
  'status-settings': (DashTouch.control, DashTouch.control),
  'mode-badge': (DashTouch.min, DashTouch.min),
  'trip-key': (DashTouch.min, DashTouch.control),
  'trip-reset': (DashTouch.min, DashTouch.control),
  'temps-key': (DashTouch.min, DashTouch.min),
  'nav-close': (DashTouch.min, DashTouch.min),
  'np-prev': (DashTouch.min, DashTouch.min),
  'np-play': (DashTouch.min, DashTouch.min),
  'np-next': (DashTouch.min, DashTouch.min),
  'shortcut-key': (DashTouch.min, DashTouch.min),
  'apps-key': (DashTouch.min, DashTouch.min),
  'settings-key': (DashTouch.min, DashTouch.min),
  'dash-trunk': (DashTouch.min, DashTouch.min),
  ...shadeTaps,
  ...chargingTaps,
  ...whatsNewTaps,
  ...hintTaps,
};

/// Cockpit's leaf keys: the strip as Apex's (tell-tales after the lamps),
/// its keys, readouts, nav and media, and its charging face.
const cockpitRegions = [
  'status-clock',
  'apps-handle',
  'pull-handle',
  'tt-cruise',
  'tt-hillHold',
  'tt-apb',
  'tt-regen',
  'tt-brakeWorn',
  'tt-takeMeHome',
  'tt-autoTurnOff',
  'tt-speedLimit',
  'tt-standBypass',
  'status-apps',
  'status-settings',
  'status-wifi',
  'status-hotspot',
  'status-bt',
  'status-bell',
  'status-beam-auto',
  'status-position-light',
  'status-temp',
  'status-service',
  'status-cell-warning',
  'alert-banner',
  'cockpit-speed',
  'cockpit-word',
  'cockpit-gear',
  'mode-badge',
  'cockpit-soc',
  'cockpit-battery-bar',
  'cockpit-range',
  'cockpit-range-caption',
  'trip-key',
  'trip-reset',
  'cockpit-odo',
  'temps-key',
  'cockpit-nav-distance',
  'cockpit-nav-totals',
  'cockpit-nav-instruction',
  'nav-close',
  'cockpit-media-title',
  'np-prev',
  'np-play',
  'np-next',
  'apps-key',
  'dash-trunk',
  'shortcut-key',
  // The charging face.
  'cockpit-charge-bolt',
  'charge-limit-key',
  'cockpit-charge-soc',
  'cockpit-charge-range',
  ...shadeRegions,
  ...whatsNewRegions,
  'whats-new-return',
  ...hintRegions,
];

final cockpitTaps = {
  'status-apps': (DashTouch.control, DashTouch.control),
  'status-settings': (DashTouch.control, DashTouch.control),
  'mode-badge': (DashTouch.min, DashTouch.min),
  'trip-key': (DashTouch.min, DashTouch.control),
  'trip-reset': (DashTouch.min, DashTouch.control),
  'temps-key': (DashTouch.min, DashTouch.min),
  'nav-close': (DashTouch.min, DashTouch.min),
  'np-prev': (DashTouch.min, DashTouch.min),
  'np-play': (DashTouch.min, DashTouch.min),
  'np-next': (DashTouch.min, DashTouch.min),
  'apps-key': (DashTouch.min, DashTouch.min),
  'dash-trunk': (DashTouch.min, DashTouch.min),
  'shortcut-key': (DashTouch.min, DashTouch.min),
  'charge-limit-key': (DashTouch.min, DashTouch.min),
  ...shadeTaps,
  ...whatsNewTaps,
  ...hintTaps,
};

/// A layout pack: core's strip, banner and the parts its host choices bring,
/// every element it places that a rider reads, and core's keys for each
/// control it places. Nothing for its author to list.
List<String> packRegions(PackTheme t) {
  final p = t.layout!;
  final faces = [(p.dash as PackElements).elements, ...?(p.charging == null ? null : [p.charging!])];
  return [
    'status-clock',
    'apps-handle',
    'pull-handle',
    'status-apps',
    'status-settings',
    'status-wifi',
    'status-bt',
    'status-bell',
    'status-beam-auto',
    'status-position-light',
    'status-temp',
    'status-service',
    'status-cell-warning',
    'telltale-strip-position',
    'turn-left',
    'turn-right',
    'alert-banner',
    for (final f in faces) ...packRegionKeys(f),
    for (final f in faces)
      for (final c in packControls(f)) ...?controlKeys[c.name],
    ..._packDots(t).keys,
    if (t.host.shade != null) ...shadeRegions,
    if (p.charging == null) ...chargingRegions,
    ...whatsNewRegions,
    'whats-new-return',
    ...hintRegions,
  ];
}

Map<String, (double, double)> _packDots(PackTheme t) => {
      for (final e in (t.layout!.dash as PackElements).elements)
        if (e is PackPages)
          for (var i = 0; i < e.pages.length; i++) 'pack-${e.id}-dot-$i': (DashTouch.min, DashTouch.min),
    };

Map<String, (double, double)> packTaps(PackTheme t) {
  final p = t.layout!;
  final controls = [...packControls((p.dash as PackElements).elements), ...packControls(p.charging ?? const [])];
  // Each held to the floor the pack check holds its control to.
  (double, double) floor(String name, String key) {
    if (key.startsWith('np-')) return (DashTouch.min, DashTouch.min);
    if (key.startsWith('trip-')) return (DashTouch.min, DashTouch.control);
    final s = PackCore.controlFloors[name]!;
    return (s.width, s.height);
  }

  return {
    'status-apps': (DashTouch.control, DashTouch.control),
    'status-settings': (DashTouch.control, DashTouch.control),
    for (final c in controls)
      for (final k in controlKeys[c.name] ?? const <String>[]) k: floor(c.name, k),
    ..._packDots(t),
    if (t.host.shade != null) ...shadeTaps,
    if (p.charging == null) ...chargingTaps,
    ...whatsNewTaps,
    ...hintTaps,
  };
}

/// Every registered theme has its lists here, or this test fails.
final regionsFor = {
  'classic': classicRegions,
  'apex': apexWithShadeRegions,
  'cockpit': cockpitRegions,
  'wild-mood': [
    ...bottomStripRegions,
    'wild-speed', 'wild-speed-unit', 'wild-battery', 'dash-trunk', 'wild-drive-mode',
    'footer-hill-hold', 'footer-high-beam', 'footer-low-beam', 'footer-drl', 'footer-cruise', 'footer-side-stand',
    'wild-charge-soc', 'wild-charge-label', 'wild-charge-eta-80', 'wild-charge-eta-100',
    'wild-charge-power-progress', 'wild-charge-balancing', 'wild-nav',
    for (final label in ['MOTOR', 'BATTERY', 'TORQUE', 'CHARGING POWER', 'BATTERY TEMP', 'CHARGE STARTED'])
      'wild-value-$label',
  ],
  'test-bottom-strip': bottomStripRegions,
  'test-top-right-pull': topRightPullRegions,
  'test-right-edge': regions,
  for (final id in motionThemeIds) id: motionRegions,
  for (final t in packFixtureThemes) t.id: packRegions(t),
};
final tapsFor = {
  'classic': classicTaps,
  'apex': apexWithShadeTaps,
  'cockpit': cockpitTaps,
  'wild-mood': {
    ...taps,
    'wild-battery': (DashTouch.control, DashTouch.control),
    'dash-trunk': (DashTouch.min, DashTouch.min),
  },
  'test-bottom-strip': taps,
  'test-top-right-pull': taps,
  'test-right-edge': taps,
  for (final id in motionThemeIds) id: motionTaps,
  for (final t in packFixtureThemes) t.id: packTaps(t),
};

typedef Scene = Future<void> Function(Dash d);

double wcag(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void _visitTwo(Dash d) {
  final notes = notesFor(whatsNewVersion)!;
  for (final id in ['true-range', 'connectivity']) {
    d.container.read(whatsNewVisitProvider.notifier).add(notes, id);
  }
}

/// The theme's panel on its last page, as a rider may leave it.
Future<void> _offBattery(Dash d) async {
  await d.settle();
  final panel = d.container.read(activeSkinProvider).tour?.panel;
  if (panel == null) return;
  if (panel.id == ClassicParts.widgetPagesId) {
    d.container.read(widgetPageProvider.notifier).set(panel.names.length - 1);
  } else {
    d.container.read(clusterPageRequestProvider.notifier).show(panel.id, panel.names.length - 1);
  }
}

/// The longest trip strip: 100 %, 999 mi, odometer 99,999 mi, this ride
/// 9999.9 mi.
Future<void> _longestStrip(Dash d, {required bool ride}) async {
  d.vehicle.setVehicleState(VehicleState.ready);
  d.container.read(useMilesProvider.notifier).set(true);
  d.vehicle.setBattery(100);
  d.vehicle.state = d.vehicle.state.copyWith(range: 1608, odometer: 160933, tripMeter: 16093.4, rideDistanceKm: 16093.4);
  if (ride) d.container.read(tripShowsRideProvider.notifier).toggle();
  await _offBattery(d);
}

Future<void> _page(Dash d, String dot) async {
  await d.settle();
  await d.tester.tap(find.byKey(ValueKey(dot)));
}

/// Scenes only one theme has: its own pages, its own charging face.
const themeOnly = {
  'Apex performance page, riding hot': 'apex',
  'Apex today page, every row and My Mode': 'apex',
  'charging, range by mode with My Mode': 'apex',
  'charging, history page': 'apex',
  'mode picker open': 'apex',
};

final scenes = <String, Scene>{
  'ready, stopped': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setSpeed(0);
  },

  'the shortcut key on Lock, at a stop': (d) async {
    d.container.read(shortcutChoiceProvider.notifier).choose(shortcutLock);
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setSpeed(0);
  },

  'ready with My Mode': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setCustomRideSetUp(true);
  },
  'stopped with media, nav and every tell-tale': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setCustomRideSetUp(true);
    d.vehicle.setBtConnected(true);
    d.vehicle.setMediaPlaying(true);
    d.vehicle.setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
    d.vehicle.setBatteryTemp(52);
    d.vehicle.setHighBeam(true);
    d.vehicle.setPositionLight(true);
    d.vehicle.setNotification(true);
  },
  'riding with nav and media': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setCustomRideSetUp(true);
    d.vehicle.setMediaPlaying(true);
    d.vehicle.setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
    d.vehicle.setSideStand(false);
    d.vehicle.setSpeed(52);
    d.vehicle.setTurnLeft(true);
  },
  'riding with a fault, low battery and My Mode': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setCustomRideSetUp(true);
    d.vehicle.setSideStand(false);
    d.vehicle.setSpeed(52);
    d.vehicle.setFault(true);
    d.vehicle.setFaultCode('P0A1F');
    d.vehicle.setBattery(8);
  },
  'trip page, every row and My Mode': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setCustomRideSetUp(true);
    d.vehicle.setEfficiency(38);
    d.container.read(widgetPageProvider.notifier).set(2);
  },
  'parked, a trip meter never reset': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setMediaPlaying(false);
    d.vehicle.setOdometer(188234);
    d.vehicle.setTrip(188230.2);
  },
  'parked, this ride showing, a trip meter never reset': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setMediaPlaying(false);
    d.vehicle.setOdometer(188234);
    d.vehicle.setTrip(188230.2);
    d.vehicle.state = d.vehicle.state.copyWith(rideDistanceKm: 999.999);
    d.container.read(tripShowsRideProvider.notifier).toggle();
  },
  'riding, this ride showing, all four temperatures': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(64)
      ..setTrip(99999.9);
    d.vehicle.state = d.vehicle.state.copyWith(rideDistanceKm: 999.999);
    d.container.read(tripShowsRideProvider.notifier).toggle();
    d.container.read(tempsAllProvider.notifier).toggle();
  },
  'parked, the panel off its battery page, the longest trip, odometer and range': (d) => _longestStrip(d, ride: false),
  'parked, the panel off its battery page, the longest ride, odometer and range, media playing': (d) async {
    await _longestStrip(d, ride: true);
    d.vehicle.setMediaPlaying(true);
  },
  // Setting off brings Classic's panel back to the battery: turned on the move.
  'riding, the panel off its battery page, the longest trip, odometer and range, media playing': (d) async {
    await _longestStrip(d, ride: false);
    d.vehicle
      ..setSideStand(false)
      ..setSpeed(64)
      ..setMediaPlaying(true);
    await d.settle();
    await d.tester.pump(const Duration(seconds: 2));
    await _offBattery(d);
  },
  'parked, the panel off its battery page, nothing known yet': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.state = d.vehicle.state.copyWith(socSeen: false, rangeSeen: false);
    await _offBattery(d);
  },
  'parked, a long trip beside all four temperatures': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setTrip(99999.9)
      ..setMotorTemp(170)
      ..setMcuTemp(106)
      ..setPduTemp(101)
      ..setBatteryTemp(63);
    d.container.read(tempsAllProvider.notifier).toggle();
  },
  'mode picker open': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.container.read(modePickerOpenProvider.notifier).toggle();
  },
  'control panel open': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.container.read(controlPanelOpenProvider.notifier).open();
  },
  "what's new card after an update": (d) async {
    SharedPreferences.setMockInitialValues({PrefsKeys.whatsNewSeen: '0'});
    await PrefsService.init();
    addTearDown(PrefsService.resetForTest);
    d.container.invalidate(whatsNewPendingProvider);
    d.vehicle.setVehicleState(VehicleState.parked);
  },
  "what's new list": (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.container.read(whatsNewListProvider.notifier).open(via: 'about');
  },
  "what's new list, two lines seen": (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    _visitTwo(d);
    d.container.read(whatsNewListProvider.notifier).open(via: 'about');
  },
  // The longest tip each theme can get, at its `noticeAt`.
  'a tip at a stop': (d) async {
    d.vehicle.setVehicleState(VehicleState.parked);
    final skin = d.container.read(activeSkinProvider);
    final longest = Hint.values.where((h) => h.applies(skin)).reduce((a, b) => a.text(skin).length >= b.text(skin).length ? a : b);
    d.container.read(hintsProvider.notifier).showForTest(longest);
  },
  'a tip with a Show me, navigating': (d) async {
    d.vehicle.setVehicleState(VehicleState.parked);
    d.vehicle.setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
    d.container.read(hintsProvider.notifier).showForTest(Hint.quickControls);
  },
  // After a Show me, on the dash at a stop.
  "the way back to what's new": (d) async {
    d.vehicle.setVehicleState(VehicleState.parked);
    _visitTwo(d);
  },
  // Classic's key takes the projection chip's slot; Apex has no chip.
  "the way back to what's new, a way back to CarPlay pending": (d) async {
    d.vehicle.setVehicleState(VehicleState.parked);
    d.container.read(projectionResumeProvider.notifier).offer(appCatalog.firstWhere((a) => a.id == 'carplay'));
    _visitTwo(d);
  },
  "the way back to what's new, navigating, a way back to CarPlay pending": (d) async {
    d.vehicle.setVehicleState(VehicleState.parked);
    d.vehicle.setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
    d.container.read(projectionResumeProvider.notifier).offer(appCatalog.firstWhere((a) => a.id == 'carplay'));
    _visitTwo(d);
  },
  'control panel open under an alert, every tell-tale lit, turning': (d) async {
    d.vehicle.setVehicleState(VehicleState.ready);
    d.vehicle.setCruise(CruiseMode.standby);
    d.vehicle.setHillHold(true);
    d.vehicle.setApb(true);
    d.vehicle.setRegenNotification(true);
    d.vehicle.setBrakeWorn(true);
    d.vehicle.setTakeMeHome(true);
    d.vehicle.setAutoTurnOff(true);
    d.vehicle.setTurnRight(true);
    d.vehicle.setFault(true);
    d.vehicle.setFaultCode('P0A1F');
    d.container.read(controlPanelOpenProvider.notifier).open();
  },
  'Apex performance page, riding hot': (d) async {
    await _page(d, 'apex-panel-dot-1');
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(88)
      ..setPower(9.6)
      ..setMcuTemp(112)
      ..setMotorTemp(131)
      ..setPduTemp(96);
  },
  'riding warm, the temperature on the part nearest its limit': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(64)
      ..setMotorTemp(140)
      ..setMcuTemp(80)
      ..setPduTemp(90);
  },
  'riding hot, all four temperatures': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(64)
      ..setMotorTemp(170)
      ..setMcuTemp(106)
      ..setPduTemp(101)
      ..setBatteryTemp(63);
    d.container.read(tempsAllProvider.notifier).toggle();
  },
  'Apex today page, every row and My Mode': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setCustomRideSetUp(true)
      ..setEfficiency(38);
    await _page(d, 'apex-panel-dot-2');
  },
  'charging fast, hyper, limit set': (d) async {
    d.vehicle
      ..setBattery(42)
      ..setCharging(true)
      ..setHyperCharger(true)
      ..setChargeLimit(80);
  },
  'charging at home, 87 %': (d) async {
    d.vehicle
      ..setBattery(87)
      ..setCharging(true);
  },
  'charged': (d) async {
    d.vehicle
      ..setBattery(100)
      ..setCharging(true);
  },
  'charging, range by mode with My Mode': (d) async {
    d.vehicle
      ..setCustomRideSetUp(true)
      ..setCharging(true);
    await _page(d, 'apex-charge-panel-dot-1');
  },
  'charging, history page': (d) async {
    d.vehicle.setCharging(true);
    await _page(d, 'apex-charge-panel-dot-2');
  },
  'quick shade open at a stop': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.parked)
      ..setLowBeam(true)
      ..setBtConnected(true);
    await d.settle();
    d.container.read(controlPanelOpenProvider.notifier).open();
  },
  'quick shade open under an alert': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setHighBeam(true)
      ..setFault(true)
      ..setFaultCode('P0A1F');
    await d.settle();
    d.container.read(controlPanelOpenProvider.notifier).open();
  },
  'quick shade on the move': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setLowBeam(true)
      ..setSideStand(false)
      ..setSpeed(88)
      ..setTurnLeft(true);
    await d.settle();
    d.container.read(controlPanelOpenProvider.notifier).open();
  },
  'quick shade on the move under an alert': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setLowBeam(true)
      ..setSideStand(false)
      ..setSpeed(52)
      ..setFault(true)
      ..setFaultCode('P0A1F');
    await d.settle();
    d.container.read(controlPanelOpenProvider.notifier).open();
  },
  'volume meter at a stop': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setMediaPlaying(true)
      ..setVolume(60);
    await d.settle();
    d.container.read(volumeOverlayProvider.notifier).open();
  },
  'volume meter while charging': (d) async {
    d.vehicle
      ..setBattery(100)
      ..setCharging(true)
      ..setMediaPlaying(true)
      ..setVolume(60);
    await d.settle();
    d.container.read(volumeOverlayProvider.notifier).open();
  },
  'volume meter on the move, at 108': (d) async {
    d.vehicle
      ..setVehicleState(VehicleState.ready)
      ..setSideStand(false)
      ..setSpeed(108)
      ..setVolume(30);
    await d.settle();
    // Past the hold after a state change, as for the handlebar buttons.
    await d.tester.pump(const Duration(seconds: 2));
    d.container.read(volumeOverlayProvider.notifier).flash();
  },
};

/// The shade from the top; the edge panel's column has its own group below.
bool _pulledShade(DashSkin t) => t.host.shade != null && t.host.quickControls == QuickControlsPull.topPull;

/// The charging scenes every registered theme runs: Apex on its own face,
/// Classic on core's screen.
const chargingScenes = {'charging fast, hyper, limit set', 'charging at home, 87 %', 'charged'};

/// Scenes for a host choice: run on the themes that make it.
final choiceOnly = <String, bool Function(DashSkin)>{
  'quick shade open at a stop': _pulledShade,
  'quick shade open under an alert': _pulledShade,
  'quick shade on the move': _pulledShade,
  'quick shade on the move under an alert': _pulledShade,
  'volume meter at a stop': (t) => t.host.volume.style == VolumeStyle.meter,
  'volume meter on the move, at 108': (t) => t.host.volume.style == VolumeStyle.meter,
  'volume meter while charging': (t) => t.host.volume.onCharging,
};

/// The themes conformance runs: every registered one, and a test theme for
/// each host choice none of them uses yet.
List<DashSkin> get conformanceThemes => [
  ...themeRegistry,
  ...hostTestThemes,
  ...packFixtureThemes,
];

void main() {
  // These tests are about the beam key, a backup control that is off by default.
  setUp(() => BackupControls.debugInitial = {BackupControl.highBeam});
  tearDown(() => BackupControls.debugInitial = null);
  setUpAll(loadDashFonts);
  setUp(() => whatsNewVersion = '0.4.0');
  tearDown(() => whatsNewVersion = appVersion);
  noticesAndLock();
  packLockFaces();

  testWidgets('a theme with text under the status strip is caught, with nothing listed for it', (tester) async {
    final d = await Dash.boot(tester, profiles.first, theme: const _UnderTheStrip());
    expect(d.themeTextUnderCore(), [contains('"88:88"')]);
  });

  test('every registered theme has its regions and taps listed', () {
    for (final t in themeRegistry) {
      expect(regionsFor, contains(t.id));
      expect(tapsFor, contains(t.id));
    }
  });

  // Classic's widget pages, beside the dial's "100" and clear of the glass
  // edge. 2026-11-29: their content began 14 px from the "100" and ran to
  // 4 px from the edge handle's strip. The handle has gone with the pull
  // from the top; the pages keep their column, 64 px from the edge as the
  // ladder is 72 from the other.
  group('classic widget pages', () {
    // The mode ladder's widest word ("NORMAL", active) stands 28.5 px from
    // the "20" on the dial's other side: the pages keep the same air on the
    // 120 scale. A scale learned from the scooter can put a numeral right at
    // three o'clock (140 on a 160 dial), 1.2 px nearer.
    const numeralGap = 26.5;
    const edgeGap = 64.0;
    // Measured once the real typeface is loaded.
    // Every scale the dial can be drawn to (`speedDialMax`: 80 up to the
    // 200 km/h glitch ceiling, in twenties).
    double numeralRight() => [
      for (var max = 80; max <= 200; max += 20)
        for (var v = 0; v <= max; v += 20)
          () {
            final tp = TextPainter(text: TextSpan(text: '$v', style: DashText.scale), textDirection: TextDirection.ltr)
              ..layout();
            return ClassicLayout.dialLeft +
                scaleNumeralCenter(v.toDouble(), tp.size, maxKmh: max.toDouble()).dx +
                tp.width / 2;
          }(),
        ].reduce(math.max);

    for (final profile in profiles) {
      for (final riding in [false, true]) {
        testWidgets('${riding ? 'riding' : 'parked'} at ${profile.name}: room for the dial, the edge and the dots',
            (tester) async {
          final d = await Dash.boot(tester, profile, theme: classicTheme);
          d.vehicle.setVehicleState(VehicleState.ready);
          d.vehicle.setCustomRideSetUp(true);
          d.vehicle.setEfficiency(38);
          d.vehicle.setBatteryTemp(52);
          if (riding) {
            d.vehicle.setSideStand(false);
            d.vehicle.setSpeed(52);
          }
          await d.settle();
          final numerals = numeralRight();
          expect(d.rect('ctl-handle'), isNull);
          final dots = d.rect('dot-0')!;
          final bottoms = <double>[];
          for (final page in [0, 1, 2]) {
            d.container.read(widgetPageProvider.notifier).set(page);
            await tester.pump(const Duration(seconds: 1));
            await d.settle();
            final drawn = [
              ...d.drawnUnder(find.byKey(ValueKey('wp-$page')), except: find.byType(BatteryRing)),
              // The ring's box keeps room for its glow; the stroke is what is seen.
              if (page == 0) d.rect('battery-ring')!.deflate(12),
            ];
            expect(drawn, isNotEmpty);
            for (final r in drawn) {
              expect(r.left, greaterThanOrEqualTo(numerals + numeralGap - 0.5), reason: 'page $page $r beside the dial');
              expect(r.right, lessThanOrEqualTo(1280 - edgeGap + 0.5), reason: 'page $page $r clear of the edge');
              expect(r.bottom, lessThanOrEqualTo(dots.top + 0.5), reason: 'page $page $r above the dots');
            }
            bottoms.add(drawn.map((r) => r.bottom).reduce(math.max));
          }
          // The dots stay put, and every page ends the same way above them.
          for (final b in bottoms) {
            expect(b, closeTo(dots.top, 1), reason: 'page ends $bottoms');
          }
        });
      }
    }
  });

  // The edge panel with its column at a stop (Classic's until its quick
  // controls moved to the top; a test theme now), on every Classic palette.
  group('right-edge panel, every palette', () {
    final panelScenes = <String, Scene>{
      'open parked': (d) async {
        d.vehicle
          ..setVehicleState(VehicleState.parked)
          ..setLowBeam(true)
          ..setBtConnected(true);
      },
      'open parked under an alert': (d) async {
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setHighBeam(true)
          ..setFault(true)
          ..setFaultCode('P0A1F');
      },
      'open riding': (d) async {
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setLowBeam(true)
          ..setSideStand(false)
          ..setSpeed(88)
          ..setTurnLeft(true);
      },
      'open riding under an alert': (d) async {
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setLowBeam(true)
          ..setSideStand(false)
          ..setSpeed(52)
          ..setFault(true)
          ..setFaultCode('P0A1F');
      },
    };
    for (final spec in classicTheme.palettes) {
      test('${spec.id}: AUTO reads on its key, off and on', () {
        final p = spec.palette;
        // 24 px semibold: large text, 3:1.
        expect(wcag(p.bone, p.slate), greaterThanOrEqualTo(3), reason: 'AUTO off');
        expect(wcag(p.ink, p.bone), greaterThanOrEqualTo(4.5), reason: 'AUTO on');
      });
      for (final profile in profiles) {
        for (final MapEntry(key: name, value: scene) in panelScenes.entries) {
          testWidgets('right edge: edge panel $name at ${profile.name} on ${spec.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: const RightEdgeTheme());
            d.container.read(themeProvider.notifier).setTheme(spec.palette);
            await scene(d);
            await d.settle();
            await tester.pump(const Duration(seconds: 2));
            d.container.read(controlPanelOpenProvider.notifier).open();
            await d.settle();
            expect(tester.takeException(), isNull);
            final riding = name.contains('riding');
            expect(d.rect('ctl-stop') == null, riding, reason: 'the column only at a stop');
            for (final id in edgeStopRegions.where((r) => !r.contains('caption'))) {
              expect(d.rect(id) == null, riding, reason: id);
            }
            final panel = edgePanelOut(d);
            expect(
              d.overlaps(regions.where((r) => !underEdgePanel(d, panel, r) && !(r.startsWith('dot-') || r.startsWith('range') || r == 'battery-ring'))),
              isEmpty,
            );
            if (panel != null) {
              // Under the strip and the banner, above the trip strip.
              expect(panel.top, greaterThanOrEqualTo((d.rect('alert-banner')?.bottom ?? 72) - 1));
              expect(panel.bottom, lessThanOrEqualTo(768 - 72 + 1));
            }
            expect(d.offCanvas([...regions, ...taps.keys]), isEmpty);
            expect(d.textUnder(DashType.floor), isEmpty);
            for (final e in find.byKey(const ValueKey('ctl-stop')).evaluate()) {
              final small = [
                for (final t in find.descendant(of: find.byElementPredicate((x) => x == e), matching: find.byType(RichText)).evaluate())
                  if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.ridingLabel) (t.widget as RichText).text.toPlainText(),
              ];
              expect(small, isEmpty);
            }
            for (final MapEntry(key: id, value: (w, h)) in taps.entries) {
              final r = d.rect(id);
              if (r == null) continue;
              expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
            }
          });
        }
      }
    }
  });

  // Classic's shade pulled from the top, on every Classic palette and both
  // panels. It hangs under the tell-tale row, which is drawn above it: no
  // tell-tale, turn signal or banner is ever under it, nor the speed on the
  // move.
  group('classic quick shade, every palette', () {
    void lightEverything(Dash d) => d.vehicle
      ..setCruise(CruiseMode.standby)
      ..setHillHold(true)
      ..setApb(true)
      ..setRegenNotification(true)
      ..setTakeMeHome(true)
      ..setAutoTurnOff(true);
    final shadeScenes = <String, Scene>{
      'open parked': (d) async {
        d.vehicle
          ..setVehicleState(VehicleState.parked)
          ..setLowBeam(true)
          ..setBtConnected(true);
      },
      'open parked under an alert, every tell-tale lit': (d) async {
        lightEverything(d);
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setHighBeam(true)
          ..setBrakeWorn(true)
          ..setFault(true)
          ..setFaultCode('P0A1F');
      },
      'open riding, every tell-tale lit, turning': (d) async {
        lightEverything(d);
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setLowBeam(true)
          ..setSideStand(false)
          ..setSpeed(88)
          ..setTurnRight(true);
      },
      'open riding under an alert, every tell-tale lit, turning': (d) async {
        lightEverything(d);
        d.vehicle
          ..setVehicleState(VehicleState.ready)
          ..setLowBeam(true)
          ..setSideStand(false)
          ..setSpeed(52)
          ..setTurnLeft(true)
          ..setBrakeWorn(true)
          ..setFault(true)
          ..setFaultCode('P0A1F');
      },
    };
    const telltaleKeys = ['tt-cruise', 'tt-hillHold', 'tt-apb', 'tt-regen', 'tt-brakeWorn', 'tt-takeMeHome', 'tt-autoTurnOff', 'tt-speedLimit'];
    for (final spec in classicTheme.palettes) {
      for (final profile in profiles) {
        for (final MapEntry(key: name, value: scene) in shadeScenes.entries) {
          testWidgets('classic: shade $name at ${profile.name} on ${spec.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: classicTheme);
            d.container.read(themeProvider.notifier).setTheme(spec.palette);
            await scene(d);
            await d.settle();
            await tester.pump(const Duration(seconds: 2));
            d.container.read(controlPanelOpenProvider.notifier).open();
            await d.settle();
            expect(tester.takeException(), isNull);
            final riding = name.contains('riding');
            expect(d.rect(riding ? 'quick-shade-strip' : 'quick-shade'), isNotNull);
            if (name.contains('alert')) expect(d.rect('alert-banner'), isNotNull);
            if (name.contains('every tell-tale')) {
              final lit = [for (final t in telltaleKeys) if (d.rect(t) != null) t];
              expect(lit.length, greaterThanOrEqualTo(6), reason: '$lit');
              // Drawn above the shade: each still takes its own tap.
              for (final t in lit) {
                expect(find.byKey(ValueKey(t)).hitTestable(), findsOneWidget, reason: t);
              }
              final row = d.rect('telltale-strip-position')!;
              for (final s in shadeRegions) {
                if (d.rect(s) case final r?) expect(r.top, greaterThanOrEqualTo(row.bottom - 0.5), reason: '$s under the tell-tale row');
              }
            }
            final held = {...alwaysClear, if (riding) ...neverCovered};
            expect(d.overlaps(classicRegions.where((r) => shadeRegions.contains(r) || r.startsWith('status-') || held.contains(r))), isEmpty);
            expect(d.offCanvas([...classicRegions, ...classicTaps.keys]), isEmpty);
            expect(d.textUnder(DashType.floor), isEmpty);
            for (final id in ['quick-shade', 'quick-shade-strip']) {
              for (final e in find.byKey(ValueKey(id)).evaluate()) {
                final small = [
                  for (final t in find.descendant(of: find.byElementPredicate((x) => x == e), matching: find.byType(RichText)).evaluate())
                    if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.ridingLabel) (t.widget as RichText).text.toPlainText(),
                ];
                expect(small, isEmpty, reason: id);
              }
            }
            for (final MapEntry(key: id, value: (w, h)) in classicTaps.entries) {
              final r = d.rect(id);
              if (r == null) continue;
              expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
            }
          });
        }
      }
    }
  });

  // 2026-12-06 audit R2: seven equal cards cut their titles ("HOTSP",
  // "BLUET", "SETTIN"). Every word in the shade at a stop and in the edge
  // column is measured against the width it was given, on every theme with
  // a shade, light and dark, both panels, each appearance.
  group('shade words never clipped', () {
    List<String> clipped(Finder within) => [
          for (final e in find.descendant(of: within, matching: find.byType(RichText)).evaluate())
            if (e.renderObject case final RenderParagraph rp)
              if ((TextPainter(text: rp.text, textDirection: TextDirection.ltr, textScaler: rp.textScaler, maxLines: 1)..layout()).width > rp.size.width + 0.5)
                '"${rp.text.toPlainText()}" ${(TextPainter(text: rp.text, textDirection: TextDirection.ltr, textScaler: rp.textScaler, maxLines: 1)..layout()).width.toStringAsFixed(1)} in ${rp.size.width.toStringAsFixed(1)}',
        ];
    for (final theme in conformanceThemes.where((t) => t.host.shade != null)) {
      for (final palette in [theme.defaultNight, theme.defaultDay!]) {
        for (final profile in profiles) {
          testWidgets('${theme.id}: shade at a stop at ${profile.name} on ${palette.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            d.container.read(themeProvider.notifier).setTheme(palette.palette);
            d.vehicle
              ..setVehicleState(VehicleState.parked)
              ..setBtConnected(false);
            await d.settle();
            d.container.read(controlPanelOpenProvider.notifier).open();
            await d.settle();
            final within = find.byKey(ValueKey(theme.host.quickControls == QuickControlsPull.topPull ? 'quick-shade' : 'ctl-stop'));
            expect(within, findsOneWidget);
            expect(find.byKey(const ValueKey('shade-apps')), findsNothing);
            expect(find.byKey(const ValueKey('shade-settings')), findsNothing);
            expect(clipped(within), isEmpty);
            if (find.byKey(const ValueKey('shade-appearance')).evaluate().isNotEmpty) {
              // Each appearance's words, and the hotspot on.
              for (var i = 0; i < 3; i++) {
                await tester.tap(find.byKey(const ValueKey('shade-appearance')));
                await d.settle();
                expect(clipped(within), isEmpty);
              }
              d.vehicle.setHotspot(true);
              await d.settle();
              expect(clipped(within), isEmpty);
            }
          });
        }
      }
    }
  });

  // With Apps and Settings off the shade, each theme keeps a way into both
  // at a stop: its own key or the strip's.
  for (final theme in themeRegistry) {
    testWidgets('${theme.id}: Apps and Settings reachable parked', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme);
      d.vehicle.setVehicleState(VehicleState.parked);
      await d.settle();
      bool tappable(String id) => find.byKey(ValueKey(id)).hitTestable().evaluate().isNotEmpty;
      expect(tappable('apps-key') || tappable('status-apps'), isTrue, reason: 'Apps');
      expect(tappable('settings-key') || tappable('status-settings'), isTrue, reason: 'Settings');
    });
  }

  // What's new wears the mode accent and a colour per kind of line: its
  // card and list on every Classic palette (the main loop runs Classic on
  // its default only), with nothing in them under 20.
  // The guide card: the longest tour (Apex after Classic, six lines, two
  // marked), Classic's, and the moved one, on each theme's night and day.
  group('the theme guide, both themes, light and dark', () {
    final guides = <String, ThemeGuide Function(DashSkin)>{
      'after Keep': (t) => ThemeGuide(theme: t.id, lines: tourFor(t, before: (t.id == classicTheme.id ? themeById('apex') : classicTheme).host)),
      'replayed': (t) => ThemeGuide(theme: t.id, lines: tourFor(t)),
      'moved': (t) => ThemeGuide(theme: t.id, lines: tourFor(t, before: ThemeMoved.classicBefore), moved: true),
    };
    for (final theme in themeRegistry) {
      for (final palette in [theme.defaultNight, theme.defaultDay!]) {
        for (final profile in profiles) {
          for (final MapEntry(key: name, value: guide) in guides.entries) {
            testWidgets('${theme.id}: guide $name at ${profile.name} on ${palette.id}', (tester) async {
              final d = await Dash.boot(tester, profile, theme: theme);
              d.container.read(themeProvider.notifier).setTheme(palette.palette);
              d.vehicle.setVehicleState(VehicleState.parked);
              await d.settle();
              d.container.read(themeGuideProvider.notifier).showForTest(guide(theme));
              await d.settle();
              expect(tester.takeException(), isNull);
              final g = guide(theme);
              final ids = [
                'theme-guide-title',
                'theme-guide-done',
                for (final (i, l) in g.lines.indexed) ...['theme-guide-line-$i', if (l.moved) 'theme-guide-moved-$i'],
              ];
              for (final id in ids) {
                expect(d.rect(id), isNotNull, reason: id);
              }
              expect(d.overlaps(ids), isEmpty);
              expect(d.offCanvas([...ids, 'theme-guide']), isEmpty);
              final small = [
                for (final t in find.descendant(of: find.byKey(const ValueKey('theme-guide')), matching: find.byType(RichText)).evaluate())
                  if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.ridingLabel) (t.widget as RichText).text.toPlainText(),
              ];
              expect(small, isEmpty);
              final done = d.rect('theme-guide-done')!;
              expect(done.width, greaterThanOrEqualTo(DashTouch.min - 1));
              expect(done.height, greaterThanOrEqualTo(DashTouch.control - 1));
              expect(find.byKey(const ValueKey('theme-guide-done')).hitTestable(), findsOneWidget);
              // Its words on its card at the text floor, whichever palette.
              final card = d.container.read(uiThemeProvider);
              expect(wcag(card.bone, card.inkLift), greaterThanOrEqualTo(4.5));
            });
          }
        }
      }
    }
  });

  group("what's new, every Classic palette", () {
    for (final spec in classicTheme.palettes) {
      for (final profile in profiles) {
        for (final name in ["what's new card after an update", "what's new list", "what's new list, two lines seen", "the way back to what's new"]) {
          testWidgets('classic: $name at ${profile.name} on ${spec.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: classicTheme);
            d.container.read(themeProvider.notifier).setTheme(spec.palette);
            await d.settle();
            await scenes[name]!(d);
            await d.settle();
            await tester.pump(const Duration(seconds: 2));
            await d.settle();
            expect(tester.takeException(), isNull);
            final shown = [...whatsNewRegions, 'whats-new-return'].where((r) => d.rect(r) != null);
            expect(shown, isNotEmpty);
            expect(d.overlaps(shown), isEmpty);
            expect(d.offCanvas(shown), isEmpty);
            for (final id in ['whats-new-card', 'whats-new-list', 'whats-new-return']) {
              for (final e in find.byKey(ValueKey(id)).evaluate()) {
                final small = [
                  for (final t in find.descendant(of: find.byElementPredicate((x) => x == e), matching: find.byType(RichText)).evaluate())
                    if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.ridingLabel) (t.widget as RichText).text.toPlainText(),
                ];
                expect(small, isEmpty, reason: id);
              }
            }
            for (final MapEntry(key: id, value: (w, h)) in whatsNewTaps.entries) {
              final r = d.rect(id);
              if (r == null) continue;
              expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
            }
          });
        }
      }
    }
  });

  for (final theme in conformanceThemes) {
    final regions = regionsFor[theme.id] ?? const <String>[];
    final taps = tapsFor[theme.id] ?? const {};
    // Every theme but Classic (whose fresh install is Light) runs on its
    // night and its day palette: the host test themes because the strip and
    // the panel are core's, drawn in whatever palette is up; Apex because a
    // light palette is a different set of colours on the same layout.
    final palettes = theme.id == classicTheme.id ? [null] : [theme.defaultNight, theme.defaultDay!];
    for (final palette in palettes) {
    for (final profile in profiles) {
      for (final MapEntry(key: name, value: scene) in scenes.entries) {
        if (themeOnly[name] case final only? when only != theme.id) continue;
        if (choiceOnly[name] case final only? when !only(theme)) continue;
        // Core's charging screen is Classic's: run on the registered themes
        // and the packs, which may draw their own.
        if (chargingScenes.contains(name) && hostTestThemes.contains(theme)) continue;
        testWidgets('${theme.id}: $name at ${profile.name}${palette == null ? '' : ' on ${palette.id}'}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          if (palette != null) {
            d.container.read(themeProvider.notifier).setTheme(palette.palette);
            await d.settle();
          }
          await scene(d);
          await d.settle();
          await tester.pump(const Duration(seconds: 2));
          await d.settle();
          // The volume goes after three idle seconds: shown again to be looked at.
          if (name.startsWith('volume meter')) {
            await scene(d);
            await d.settle();
          }

          expect(tester.takeException(), isNull);
          // The open control panel lies over the widget panel on purpose, and
          // the open mode picker over the battery panel.
          final open = d.container.read(controlPanelOpenProvider);
          final picker = d.container.read(modePickerOpenProvider);
          if (!open && !picker) expect(d.themeTextUnderCore(), isEmpty);
          final whatsNew = whatsNewRegions.where((r) => d.rect(r) != null);
          // A tip, like the cards at a calm stop, may lie over the cluster:
          // never over the strip, the tell-tales or a banner.
          final tip = hintRegions.where((r) => d.rect(r) != null).toList();
          if (name.startsWith("what's new")) expect(whatsNew, isNotEmpty);
          if (name.startsWith('a tip')) {
            final chip = d.rect('hint-chip');
            expect(chip, isNotNull);
            // Its surface too, not only its words and keys.
            for (final r in [...regions.where((r) => r.startsWith('status-') || alwaysClear.contains(r) || r.startsWith('tt-')), 'nav-bar']) {
              if (d.rect(r) case final o?) expect(o.overlaps(chip!.deflate(0.5)), isFalse, reason: r);
            }
            expect(d.offCanvas(['hint-chip']), isEmpty);
          }
          if (name.startsWith("the way back to what's new")) {
            final back = d.rect('whats-new-return')!;
            // Never two ways back in one slot, nor under the nav bar or the
            // shortcut key.
            if (d.rect('resume-projection') case final chip?) expect(chip.overlaps(back), isFalse, reason: 'resume-projection');
            for (final id in ['nav-bar', 'shortcut-key', 'dash-trunk']) {
              if (d.rect(id) case final r? when id != 'nav-bar' || d.container.read(vehicleProvider).navActive) expect(r.overlaps(back.deflate(0.5)), isFalse, reason: id);
            }
            if (theme.id == classicTheme.id && name.contains('CarPlay') && !name.contains('navigating')) {
              expect(back.left, closeTo(ClassicLayout.leftColumn, 0.5));
              expect(back.top, closeTo(ClassicLayout.resumeTop, 0.5));
              expect(d.rect('resume-projection'), isNull);
            }
          }
          if (name == "what's new list, two lines seen") {
            expect(d.rect('whats-new-left'), isNotNull);
            expect(find.text('Seen'), findsNWidgets(2));
          }
          // The shade at a stop lies over the cluster on purpose.
          final shade = d.rect('quick-shade') != null;
          if (name.startsWith('quick shade')) expect(d.rect(name.contains('move') ? 'quick-shade-strip' : 'quick-shade'), isNotNull);
          if (name.startsWith('volume meter')) expect(d.rect('volume-meter'), isNotNull);
          // So does the strip on the move, but never on the speed, the
          // strip or the banner.
          final strip = d.rect('quick-shade-strip')?.deflate(0.5);
          final panel = edgePanelOut(d);
          bool underStrip(String r) =>
              strip != null &&
              !shadeRegions.contains(r) &&
              !neverCovered.contains(r) &&
              !r.startsWith('status-') &&
              (d.rect(r)?.overlaps(strip) ?? false);
          expect(
            d.overlaps(whatsNew.isNotEmpty ? whatsNew : tip.isNotEmpty ? [...tip, ...regions.where((r) => r.startsWith('status-') || alwaysClear.contains(r))] : shade ? regions.where((r) => shadeRegions.contains(r) || r.startsWith('status-') || alwaysClear.contains(r)) : regions.where((r) =>
                !underStrip(r) &&
                !underEdgePanel(d, panel, r) &&
                !(open && (r.startsWith('dot-') || r.startsWith('range') || r == 'battery-ring' || r.startsWith('apex-power'))) &&
                !(!open && r == 'ctl-surface') &&
                !(picker && (r.startsWith('apex-panel-dot') || ['apex-soc', 'apex-range'].contains(r))))),
            isEmpty,
          );
          expect(d.offCanvas([...regions, ...taps.keys].where((id) => open || !id.startsWith('ctl-') || id == 'ctl-handle')), isEmpty);
          expect(d.textUnder(DashType.floor), isEmpty);
          // Core's shade and meter are read on the dash: nothing in them under 20.
          for (final id in ['quick-shade', 'quick-shade-strip', 'volume-meter', 'ctl-stop']) {
            for (final e in find.byKey(ValueKey(id)).evaluate()) {
              final small = [
                for (final p in find.descendant(of: find.byElementPredicate((x) => x == e), matching: find.byType(RichText)).evaluate())
                  if (((p.widget as RichText).text.style?.fontSize ?? 0) < DashType.ridingLabel) (p.widget as RichText).text.toPlainText(),
              ];
              expect(small, isEmpty, reason: id);
            }
          }
          for (final MapEntry(key: id, value: (w, h)) in taps.entries) {
            final r = d.rect(id);
            if (r == null) continue;
            expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
            expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
          }
        });
      }
    }
    }
  }
}

/// The lock screen, by key: no part of the face shares glass with another,
/// nor with the badge, and the keys keep their floors.
const lockRegions = [
  'lock-time',
  'lock-date',
  'lock-soc',
  'lock-range',
  'lock-range-caption',
  'lock-battery-bar',
  'lock-charge-status',
  'lock-emergency',
  'lock-stock',
  'lock-brightness',
  'lock-version',
  'lock-heading',
  'lock-not-connected',
  'lock-handlebar',
  'lock-handlebar-key',
  'connection-badge',
];

const lockTaps = {
  'lock-emergency': (DashTouch.critical, DashTouch.critical),
  'lock-handlebar-key': (DashTouch.min, DashTouch.min),
  'lock-stock': (DashTouch.min, DashTouch.min),
  'lock-brightness': (DashTouch.min, DashTouch.min),
};

/// Classic's face on the lock screen; a pack's face is its own elements.
const _classicLockFace = {'lock-time', 'lock-date', 'lock-soc', 'lock-range', 'lock-range-caption', 'lock-battery-bar', 'lock-charge-status'};

/// A layout pack's lock face beside core's keys, held as a built-in face is.
void packLockFaces() {
  group('a layout pack\'s lock face', () {
    // A pack with no lock face of its own has core's, held with the code themes.
    for (final theme in packFixtureThemes.where((t) => t.layout!.lock?.elements.isNotEmpty ?? false)) {
      final face = packRegionKeys(theme.layout!.lock?.elements ?? const []);
      final regions = [...lockRegions.where((r) => !_classicLockFace.contains(r)), ...face];
      for (final profile in profiles) {
        for (final (connected, free) in [(true, false), (false, false), (true, true)]) {
          testWidgets('${theme.id}: locked${connected ? '' : ', not connected'}${free ? ', the handlebar free' : ''} at ${profile.name}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            d.vehicle.setCharging(true);
            await d.settle();
            d.vehicle.setLocked(true);
            await tester.pump(const Duration(seconds: 6));
            if (!connected) d.vehicle.setConnected(false);
            if (free) d.vehicle.debugSetHandlebarFree(true);
            await d.settle();
            expect(tester.takeException(), isNull);
            expect(face.where((k) => d.rect(k) != null), isNotEmpty);
            expect(d.overlaps(regions), isEmpty);
            expect(d.offCanvas(regions), isEmpty);
            expect(d.textUnder(DashType.floor), isEmpty);
            for (final MapEntry(key: id, value: (w, h)) in lockTaps.entries) {
              final r = d.rect(id);
              if (r == null) continue;
              expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
            }
          });
        }
      }
    }
  });
}

/// 2026-12-06: on the lock screen a message takes the heading's place over
/// the keypad column, 24 px clear of the dots, every word shown, on nothing
/// the face or core draws; the heading comes back after it.
Future<void> lockMessage(WidgetTester tester, Dash d, String message) async {
  d.container.read(toastProvider.notifier).show(message);
  await d.settle();
  final r = d.rect('toast');
  expect(r, isNotNull);
  expect(d.rect('lock-heading'), isNull, reason: 'the heading gives way');
  final scale = 1280 / (d.profile.pixels.width / (d.profile.dpi / 160));
  final k = tester.getRect(find.byType(Keypad));
  final dots = tester.getRect(find.byType(PinDots));
  final centre = k.center.dx * scale;
  expect(r!.left, greaterThanOrEqualTo(centre - LockedScreen.messageWidth / 2 - 0.5));
  expect(r.right, lessThanOrEqualTo(centre + LockedScreen.messageWidth / 2 + 0.5));
  expect((r.center.dx - centre).abs(), lessThan(1), reason: 'centred over the keypad');
  expect(r.bottom, lessThanOrEqualTo(dots.top * scale - 24 + 0.5));
  expect(tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('toast-text'))).didExceedMaxLines, isFalse, reason: message);
  expect(d.overlaps([...lockRegions, 'toast']), isEmpty);
  expect(d.textUnder(DashType.floor), isEmpty);
  d.container.read(toastProvider.notifier).dismiss();
  await d.settle();
  expect(d.rect('lock-heading'), isNotNull, reason: 'the heading is back');
}

/// 2026-11-30 cross-check: core's "Reconnecting…" badge sat on Apex's MAPS
/// key, a toast on Classic's time to full, and the lock screen and Classic's
/// charging screen were in no touch check.
void noticesAndLock() {
  group('notices clear of what they would cover, and the lock screen', () {
    for (final theme in themeRegistry) {
      for (final profile in profiles) {
        testWidgets('${theme.id}: the connection badge on the dash at ${profile.name}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          d.vehicle
            ..setVehicleState(VehicleState.parked)
            ..setConnected(false);
          await d.settle();
          expect(d.rect('connection-badge'), isNotNull);
          expect(d.overlaps([...regionsFor[theme.id]!, 'connection-badge']), isEmpty);
          expect(d.offCanvas(['connection-badge']), isEmpty);
          // With the nav bar and the media up.
          d.vehicle
            ..setVehicleState(VehicleState.ready)
            ..setMediaPlaying(true)
            ..setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m');
          await d.settle();
          await tester.pump(const Duration(seconds: 4));
          await d.settle();
          expect(d.rect('connection-badge'), isNotNull);
          expect(d.overlaps([...regionsFor[theme.id]!, 'connection-badge']), isEmpty);
        });

        testWidgets('${theme.id}: the connection badge while charging at ${profile.name}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          d.vehicle
            ..setBattery(42)
            ..setCharging(true)
            ..setHyperCharger(true)
            ..setChargeLimit(80);
          await d.settle();
          d.vehicle.setConnected(false);
          await d.settle();
          expect(d.rect('connection-badge'), isNotNull);
          expect(d.overlaps([...regionsFor[theme.id]!, 'connection-badge']), isEmpty);
        });

        // 2026-12-06: locked with the handlebar free, said on the lock
        // screen beside Emergency, with Lock handlebar, on every face.
        testWidgets('${theme.id}: the lock screen with the handlebar free at ${profile.name}', (tester) async {
          final d = await Dash.boot(tester, profile, theme: theme);
          d.vehicle.setCharging(true);
          await d.settle();
          d.vehicle.setLocked(true);
          await tester.pump(const Duration(seconds: 6));
          await d.settle();
          final emergency = d.rect('lock-emergency');
          expect(emergency == null, theme.host.lock.emergencySharesChargingSpace);
          d.vehicle.debugSetHandlebarFree(true);
          await d.settle();
          expect(tester.takeException(), isNull);
          // Lock handlebar holds the side-control position while charging.
          expect(d.rect('lock-emergency'), emergency);
          final key = d.rect('lock-handlebar-key')!;
          if (emergency != null) {
            expect(key.top, closeTo(emergency.top, 0.5));
            expect(key.bottom, closeTo(emergency.bottom, 0.5));
          }
          expect(d.rect('lock-handlebar')!.bottom, lessThanOrEqualTo(key.top + 0.5));
          expect(d.rect('lock-handlebar'), isNotNull);
          expect(tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('lock-handlebar'))).didExceedMaxLines, isFalse);
          expect(d.overlaps(lockRegions), isEmpty);
          expect(d.offCanvas(lockRegions), isEmpty);
          expect(d.textUnder(DashType.floor), isEmpty);
          final scale = 1280 / (profile.pixels.width / (profile.dpi / 160));
          final k = tester.getRect(find.byType(Keypad));
          if (theme.host.lock.footerFace) {
            expect(key.left, greaterThanOrEqualTo(k.right * scale + 24 - 0.5));
          } else {
            expect(key.right, lessThanOrEqualTo(k.left * scale - LockStyle.keypadClearance + 0.5));
          }
          for (final MapEntry(key: id, value: (w, h)) in lockTaps.entries) {
            final r = d.rect(id);
            if (r == null) continue;
            expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
            expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
          }
          await lockMessage(tester, d, 'Stop to lock the handlebar');
          await lockMessage(tester, d, "The scooter didn't unlock. Wake it and try again");
          await tester.tap(find.byKey(const ValueKey('lock-handlebar-key')));
          await d.settle();
          expect(d.rect('lock-handlebar'), isNull, reason: "the mock's handlebar locks");
        });

        for (final connected in [true, false]) {
          testWidgets('${theme.id}: the lock screen${connected ? '' : ', not connected'} at ${profile.name}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            d.vehicle.setCharging(true);
            await d.settle();
            d.vehicle.setLocked(true);
            await tester.pump(const Duration(seconds: 6));
            if (!connected) d.vehicle.setConnected(false);
            await d.settle();
            expect(tester.takeException(), isNull);
            expect(d.rect('lock-time'), isNotNull);
            // Core's words over the dots on every face; the reason in their
            // place while the scooter cannot be reached.
            expect(d.rect('lock-heading') != null, connected);
            if (!connected) {
              expect(d.rect('lock-stock'), isNotNull);
              expect(d.rect('connection-badge'), isNotNull);
            }
            expect(d.overlaps(lockRegions), isEmpty);
            expect(d.offCanvas(lockRegions), isEmpty);
            expect(d.textUnder(DashType.floor), isEmpty);
            // The face keeps 96 px clear of the keys.
            final scale = 1280 / (profile.pixels.width / (profile.dpi / 160));
            final k = tester.getRect(find.byType(Keypad));
            final keypad = Rect.fromLTRB(k.left * scale, k.top * scale, k.right * scale, k.bottom * scale);
            for (final r in lockRegions.where((r) => r.startsWith('lock-') && !const {'lock-version', 'lock-heading', 'lock-not-connected', 'lock-brightness'}.contains(r))) {
              if (d.rect(r) case final rect?) {
                if (!theme.host.lock.footerFace) {
                  expect(rect.right, lessThanOrEqualTo(keypad.left - LockStyle.keypadClearance + 0.5), reason: r);
                } else if (r == 'lock-time' || r == 'lock-date') {
                  expect(rect.top, greaterThanOrEqualTo(keypad.bottom - 0.5), reason: r);
                } else {
                  expect(rect.overlaps(keypad.deflate(0.5)), isFalse, reason: r);
                }
              }
            }
            for (final MapEntry(key: id, value: (w, h)) in lockTaps.entries) {
              final r = d.rect(id);
              if (r == null) continue;
              expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
            }
            if (connected) await lockMessage(tester, d, 'Enter the passcode to unlock');
          });
        }

        // The idle lock's countdown and the stand hint, once a pill at y 692:
        // the strip's message now, parked and riding.
        for (final riding in [false, true]) {
          testWidgets('${theme.id}: the idle-lock countdown in the strip${riding ? ', riding' : ''} at ${profile.name}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            if (riding) {
              d.vehicle
                ..setVehicleState(VehicleState.ready)
                ..setSideStand(false)
                ..setSpeed(30);
            }
            d.container.read(toastProvider.notifier).dismiss();
            await d.settle();
            final box = tester.renderObject<RenderBox>(find.byWidgetPredicate(
              (widget) => widget is StatusBar || widget is WildMoodStatusBar,
            ));
            final scale = 1280 / (profile.pixels.width / (profile.dpi / 160));
            final strip = Rect.fromPoints(box.localToGlobal(Offset.zero) * scale, box.localToGlobal(box.size.bottomRight(Offset.zero)) * scale).inflate(0.5);
            for (final (id, raise) in [
              ('idle-lock-warning', () => d.vehicle.idleLockIn.value = 12),
              ('stand-up-hint', () {
                d.vehicle.idleLockIn.value = null;
                d.vehicle.standUpHint.value = true;
              }),
            ]) {
              raise();
              await d.settle();
              final r = d.rect(id);
              expect(r, isNotNull, reason: id);
              expect(strip.contains(r!.topLeft) && strip.contains(r.bottomRight), isTrue, reason: '$id $r outside the strip $strip');
              expect(tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('toast-text'))).didExceedMaxLines, isFalse, reason: id);
              expect(d.overlaps([...regionsFor[theme.id]!.where((r) => r != 'ctl-surface'), id]).where((o) => o.startsWith(id) || o.contains(' over $id')), isEmpty);
              expect(d.textUnder(DashType.floor), isEmpty);
            }
            d.vehicle.standUpHint.value = false;
            await d.settle();
          });
        }
      }
    }

    // 2026-12-06 audit R1: on the Motion themes a toast on the move lay on
    // The toast uses the center of the strip, where most themes show
    // their clock. Check short and long messages alongside navigation and
    // a banner in both palettes on each display.
    for (final theme in conformanceThemes) {
      for (final palette in theme.id == classicTheme.id ? [null] : [theme.defaultNight, theme.defaultDay!]) {
        for (final profile in profiles) {
          testWidgets('${theme.id}: riding with nav and a toast at ${profile.name}${palette == null ? '' : ' on ${palette.id}'}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            if (palette != null) d.container.read(themeProvider.notifier).setTheme(palette.palette);
            d.vehicle
              ..setVehicleState(VehicleState.ready)
              ..setMediaPlaying(true)
              ..setNavDirection('Turn right onto Mahatma Gandhi Road', distance: '350 m')
              ..setSideStand(false)
              ..setSpeed(52)
              ..setFault(true)
              ..setFaultCode('P0A1F');
            await d.settle();
            await tester.pump(const Duration(seconds: 2));
            final box = tester.renderObject<RenderBox>(find.byWidgetPredicate(
              (widget) => widget is StatusBar || widget is WildMoodStatusBar,
            ));
            final scale = 1280 / (profile.pixels.width / (profile.dpi / 160));
            final strip = Rect.fromPoints(box.localToGlobal(Offset.zero) * scale, box.localToGlobal(box.size.bottomRight(Offset.zero)) * scale);
            for (final message in const ['Hazard lights on', 'Park on level ground to turn on hill hold', "The scooter didn't unlock. Wake it and try again"]) {
              d.container.read(toastProvider.notifier).show(message);
              await d.settle();
              expect(tester.takeException(), isNull);
              final toast = d.rect('toast');
              expect(toast, isNotNull);
              expect(strip.inflate(0.5).contains(toast!.topLeft) && strip.inflate(0.5).contains(toast.bottomRight), isTrue, reason: 'toast $toast outside the strip $strip');
              if (theme.host.hasStatusCenter && theme.host.footerSignals) {
                final clock = d.rect('status-clock');
                expect(clock, isNotNull);
                expect(toast.overlaps(clock!), isFalse);
              } else {
                expect(d.rect('strip-clock'), isNull, reason: 'the toast takes the clock\'s place');
              }
              final cards = [
                for (final id in ['nav-bar', 'motion-nav', 'apex-nav', 'cockpit-nav', 'wild-nav', 'test-nav', if (theme is PackTheme) ...packNavKeys(theme)])
                  if (d.rect(id) case final r?) (id, r),
              ];
              expect(cards, isNotEmpty, reason: 'a nav card on the dash');
              for (final (id, r) in cards) {
                expect(toast.overlaps(r.deflate(0.5)), isFalse, reason: 'toast $toast on $id $r');
              }
              // A closed top-right panel lies clipped under the strip: its box, not what is seen.
              expect(d.overlaps([...regionsFor[theme.id]!.where((r) => r != 'ctl-surface'), 'toast']).where((o) => o.startsWith('toast') || o.contains(' over toast')), isEmpty);
              expect(d.overlaps(['toast', 'alert-banner']), isEmpty);
              expect(d.themeTextUnderCore(), isEmpty);
              // R4: what is read on the move at the riding floor, every word of it.
              final text = find.byKey(const ValueKey('toast-text'));
              expect(tester.widget<Text>(text).style!.fontSize, greaterThanOrEqualTo(DashType.ridingValue));
              expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse, reason: message);
            }
            // The banner's instruction on up to two lines, inside the banner.
            final body = tester.widget<Text>(find.byKey(const ValueKey('alert-body')));
            expect(body.style!.fontSize, greaterThanOrEqualTo(DashType.ridingValue));
            expect(body.maxLines, 2);
            final banner = d.rect('alert-banner')!;
            expect(banner.contains(d.rect('alert-body')!.bottomRight - const Offset(0.5, 0.5)), isTrue);
          });
        }
      }
    }

    for (final profile in profiles) {
      testWidgets('classic: a toast clear of the charge times at ${profile.name}', (tester) async {
        final d = await Dash.boot(tester, profile, theme: classicTheme);
        d.vehicle
          ..setBattery(42)
          ..setCharging(true)
          ..setHyperCharger(true);
        await d.settle();
        d.container.read(toastProvider.notifier).show('Bluetooth connected: a phone with a long name');
        await d.settle();
        expect(d.rect('toast'), isNotNull);
        expect(d.rect('toast')!.bottom, lessThanOrEqualTo(StatusBar.height + 0.5), reason: 'in the strip');
        expect(d.rect('charge-to-full'), isNotNull);
        expect(d.overlaps(['toast', ...chargingRegions]), isEmpty);
      });
    }
  });
}

/// Its clock at the top edge, where core's status strip is.
class _UnderTheStrip extends DashSkin {
  const _UnderTheStrip();
  @override
  String get id => 'test-under-the-strip';
  @override
  String get name => 'Under the strip';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  Widget buildCluster(ClusterKit kit) => const Stack(children: [Positioned(left: 600, top: 8, child: Text('88:88', style: TextStyle(fontSize: 40)))]);
}
