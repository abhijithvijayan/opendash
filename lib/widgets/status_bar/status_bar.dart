import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/battery_health.dart';
import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/battery_health_state.dart';
import '../../state/riding_settings.dart';
import '../../state/control_panel.dart';
import '../../state/hints.dart';
import '../../state/crash_recovery.dart';
import '../../state/error_state.dart';
import '../../state/media_state.dart';
import '../../state/firmware_state.dart';
import '../../state/ota_state.dart';
import '../../state/riding_lockout.dart';
import '../../state/apps_state.dart';
import '../../state/hotspot_state.dart';
import '../../state/screen_state.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../state/active_theme.dart';
import '../../themes/engine/theme_api.dart' show AppsEntry, QuickControlsPull, StripSlot, StripStyle, TelltaleAnchor;
import '../../themes/engine/core_kit.dart';
import '../../state/ground.dart';
import '../indicators/telltale_icons.dart';
import '../indicators/telltale_strip.dart';
import '../../screens/diagnostics/diagnostics_screen.dart';
import '../../state/toast_state.dart';
import '../overlays/toast_overlay.dart';
import '../overlays/alert_overlay.dart';
import '../../state/strip_edge.dart';
import '../../theme/colors.dart';
import '../../theme/signal_colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/typography.dart';
import '../indicators/beam_icon.dart';
import '../indicators/turn_arrow.dart';
import '../../theme/tokens.dart';
import 'status_icons.dart';
import '../debug/bookmark_gesture.dart';
import '../../services/analytics_logger.dart';

/// 72px strip across the top of every screen. Tell-tales on the left, clock
/// in the centre (a toast in its place while one shows), connectivity on
/// the right.
class StatusBar extends ConsumerWidget {
  const StatusBar({super.key, this.arrows = true});

  static const height = 72.0;

  /// A message's capsule in the clock's place, 12 px clear of the strip's
  /// edges.
  static const capsuleHeight = 48.0;

  /// False when the strip lies along the bottom: the turn signals stay in
  /// the top corners ([TurnCorners]).
  final bool arrows;

  // Apps and Settings sit with the connectivity icons, clear of the clock:
  // the left of the strip is the scooter's own tell-tales, which come and go.
  // Every icon of the right group has a cell this wide, tapped or not, so
  // they are evenly spaced (2026-12-05: mixed 72, 64 and bare icons read as
  // uneven).
  static const _systemCell = DashTouch.control;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final anchor = ref.watch(activeSkinProvider.select((t) => t.host.telltales));
    // The strip leaves Apps and Settings to a theme's own keys, but only
    // where they are on screen: while charging, the face up (the theme's
    // own, or Classic's) may have neither.
    final charging = ref.watch(screenStateProvider) == ScreenState.charging;
    final faceKeys = charging ? ref.watch(chargingFaceKeysProvider) : null;
    final hostApps = ref.watch(activeSkinProvider.select<bool>((t) => t.host.appsEntry.contains(AppsEntry.clusterKey)));
    final hostSettings = ref.watch(activeSkinProvider.select<bool>((t) => t.host.settingsKey));
    final atBottom = ref.watch(stripAtBottomProvider);
    final slotKeys = atBottom ? ref.watch(stripSlotKeysProvider) : const <String>{};
    final appsOnDash = (faceKeys == null ? hostApps : faceKeys.contains(ChargingFaceKeys.apps)) || slotKeys.contains(ChargingFaceKeys.apps);
    final settingsOnDash =
        (faceKeys == null ? hostSettings : faceKeys.contains(ChargingFaceKeys.settings)) || slotKeys.contains(ChargingFaceKeys.settings);
    final slots = atBottom ? _slots(context, ref, charging) : const <StripSlot, Widget>{};
    final shadeHasHotspot = ref.watch(activeSkinProvider.select((t) => t.host.shade != null && t.host.quickControls == QuickControlsPull.topPull));
    final telltalesHere = anchor == TelltaleAnchor.inStatus;
    final highBeam = ref.watch(vehicleProvider.select((v) => v.highBeam));
    final lowBeam = ref.watch(vehicleProvider.select((v) => v.lowBeam));
    final positionLight = ref.watch(vehicleProvider.select((v) => v.positionLightShown));
    final beamShown = highBeam || lowBeam;
    final beamAuto = ref.watch(
      vehicleProvider.select((v) => v.smartHeadlight == SmartHeadlight.auto && (v.highBeam || v.lowBeam)),
    );
    final sideStand = ref.watch(vehicleProvider.select((v) => v.sideStand));
    final derated = ref.watch(vehicleProvider.select((v) => v.deratingActive));
    final trunkOpen = ref.watch(
      vehicleProvider.select((v) => v.trunkOpen && v.trunkStateKnown),
    );
    final time = ref.watch(vehicleProvider.select((v) => v.time));
    final bars = ref.watch(vehicleProvider.select((v) => v.shownSignalBars));
    final wifi = ref.watch(vehicleProvider.select((v) => v.wifiConnected));
    final (wifiLevel, wifiValidated) = ref.watch(vehicleProvider.select((v) => (v.wifiName.level, v.wifiValidated)));
    final hotspot = ref.watch(vehicleProvider.select((v) => v.hotspotOn));
    final bt = ref.watch(vehicleProvider.select((v) => v.btConnected));
    // A dot whenever a phone is connected, as Android marks it; coloured for
    // a call or music.
    final btDot = ref.watch(vehicleProvider.select((v) => !v.btConnected
        ? null
        : v.callActive
            ? DashColors.normal
            : v.mediaPlaying
                ? DashColors.eco
                : DashColors.bone));
    final riding = ref.watch(ridingLockoutProvider);
    final locked = ref.watch(vehicleProvider.select((v) => v.locked));
    // Settings, apps, Bluetooth and the OTA bell need the scooter unlocked
    // and stopped; the rest of the strip is read-only.
    final interactive = !riding && !locked;
    final errorMinimized = ref.watch(errorMinimizedProvider);
    final badge = ref.watch(bellProvider);
    final theme = ref.watch(uiThemeProvider);
    // Words in a lamp's or a warning's colour keep the text floor only on
    // the ink: where the strip is glass they carry their own.
    final backing = ref.watch(stripOnGlassProvider) ? theme.ink : const Color(0x00000000);
    // The pack's own limits, as the pages read them: past the pre-derate
    // point in warning, past the scooter's error point in critical.
    final packHeat = ref.watch(vehicleProvider.select((v) => v.batteryTemp > v.thermalLimits.cellError
        ? theme.critical
        : v.batteryTemp > v.thermalLimits.cellWarn - VehicleData.thermalAdvance
            ? theme.warning
            : null));
    final serviceDue = ref.watch(vehicleProvider.select((v) => v.serviceIndicator && VehicleData.serviceIndicatorVerified));
    final cellWarning = ref.watch(cellWarningProvider);
    final trueRangeOn = ref.watch(
      ridingSettingsProvider.select((s) => s.isOn(RidingFeature.predictedRange)),
    );
    final leftSwitchFailed = ref.watch(leftSwitchFailureProvider);
    // A toast takes the clock's place while it shows, in all the room
    // between the two groups (`messageSpotProvider`).
    final bannerUp = ref.watch(alertBannerShiftProvider) > 0;
    final message = !telltalesHere && ref.watch(messageSpotProvider) == MessageSpot.strip ? ref.watch(shownMessageProvider) : null;

    return SizedBox(
      height: height,
      child: Stack(
        // A message that needs two lines grows past the strip.
        clipBehavior: Clip.none,
        children: [
          if (arrows) const Positioned.fill(child: TurnCorners()),
          Positioned.fill(
            child: CustomMultiChildLayout(
              delegate: _StripLayout(clockGivesWay: !telltalesHere, messageUp: message != null),
              children: [
          for (final MapEntry(key: slot, value: child) in slots.entries)
            LayoutId(id: slot == StripSlot.leading ? _Slot.leading : _Slot.centre, child: ClipRect(child: child)),
          LayoutId(
            id: _Slot.left,
            child: SizedBox(
              height: height,
              child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // One beam glyph switches between low and high, and appears
                // whenever either is lit. AUTO marks a beam held by smart
                // headlights. The position lamp (ring light) follows its own
                // status, as stock draws it (2026-12-07).
                if (beamShown) BeamIcon(high: highBeam, on: true),
                if (beamAuto) ...[
                  const SizedBox(width: 8),
                  ColoredBox(
                    color: backing,
                    child: Text(
                      'AUTO',
                      key: const ValueKey('status-beam-auto'),
                      style: DashText.caption(DashType.floor, color: highBeam ? SignalColors.highBeam : SignalColors.lowBeam)
                          .copyWith(letterSpacing: 0.8),
                    ),
                  ),
                ],
                if (positionLight) ...[
                  if (beamShown) const SizedBox(width: 18),
                  TelltaleIcon(
                    key: const ValueKey('status-position-light'),
                    glyph: TelltaleGlyph.positionLight,
                    color: SignalColors.lowBeam,
                    background: theme.ink,
                    size: TelltaleStrip.iconSize,
                  ),
                ],
                // The size of the tell-tales: at 16 they were the smallest
                // things on the strip.
                if (packHeat != null) ...[
                  if (beamShown || positionLight) const SizedBox(width: 18),
                  SizedBox(
                    key: const ValueKey('status-temp'),
                    width: TelltaleStrip.iconSize,
                    child: Center(child: ThermometerIcon(color: packHeat, size: TelltaleStrip.iconSize)),
                  ),
                ],
                if (serviceDue) ...[
                  const SizedBox(width: 18),
                  SizedBox(
                    key: const ValueKey('status-service'),
                    width: TelltaleStrip.iconSize,
                    child: Center(child: WrenchIcon(color: theme.warning, size: TelltaleStrip.iconSize)),
                  ),
                ],
                if (trueRangeOn && cellWarning != null && cellWarning.severity != CellWarningSeverity.advisory) ...[
                  const SizedBox(width: 18),
                  _CellWarningButton(warning: cellWarning, theme: theme),
                ],
                // The scooter has cut power (`deratingActive`, until a
                // rerate or LOCK): a standing word here, not a banner that
                // came back on every ride below 20 % (2026-12-01). What the
                // scooter said when it cut is its own notice.
                if (derated) ...[
                  const SizedBox(width: 22),
                  KeyedSubtree(key: const ValueKey('status-derated'), child: _Chip('reduced power', icon: Icons.speed_rounded, backing: backing)),
                ],
                if (sideStand) ...[
                  const SizedBox(width: 26),
                  _Chip('side stand', backing: backing),
                ],
                if (trunkOpen) ...[
                  const SizedBox(width: 22),
                  Padding(padding: EdgeInsets.only(top: 3), child: TrunkOpenIcon()),
                ],
                if (leftSwitchFailed) ...[
                  const SizedBox(width: 22),
                  _Chip('left switch', icon: Icons.bolt_rounded, backing: backing),
                ],
                if (anchor == TelltaleAnchor.statusLeft) ...[
                  const SizedBox(width: 22),
                  const RepaintBoundary(child: TelltaleStrip(cellHeight: height)),
                ],
                if (errorMinimized) ...[
                  const SizedBox(width: 22),
                  GestureDetector(
                    key: const ValueKey('status-error'),
                    behavior: HitTestBehavior.opaque,
                    onTap: ref.read(errorMinimizedProvider.notifier).expand,
                    child: _Chip('Error — tap to view', icon: Icons.error_outline_rounded, backing: backing),
                  ),
                ],
              ],
              ),
            ),
          ),
          LayoutId(
            id: _Slot.middle,
            // A theme may put the tell-tales here instead (`TelltaleAnchor`).
            child: telltalesHere
                ? const SizedBox(height: height, child: Center(widthFactor: 1, child: RepaintBoundary(child: TelltaleStrip(cellHeight: height))))
                : Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      MessageAway(away: message != null, child: _StripClock(key: const ValueKey('strip-clock'), time: time, color: theme.bone)),
                      MessageCapsule(
                        message: message,
                        size: DashType.ridingValue,
                        floor: DashType.ridingValue,
                        height: capsuleHeight,
                        // It opens from the clock's own width and closes to
                        // it, so no digit shows past its edge.
                        from: (TextPainter(text: TextSpan(text: time, style: DashText.clock), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling)..layout()).width +
                            2 * _StripClock.padding,
                        // Two lines only as a last resort, and never onto a banner.
                        growth: bannerUp ? null : atBottom ? CapsuleGrowth.up : CapsuleGrowth.down,
                      ),
                    ],
                  ),
          ),
          LayoutId(
            id: _Slot.right,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: height),
                if (interactive && !appsOnDash)
                  _Cell(
                    id: 'status-apps',
                    width: _systemCell,
                    onTap: () {
                      uiTap('status-apps');
                      ref.read(appLauncherOpenProvider.notifier).open();
                    },
                    child: AppsIcon(size: 24),
                  ),
                if (interactive && !settingsOnDash)
                  _Cell(
                    id: 'status-settings',
                    width: _systemCell,
                    onTap: () {
                      uiTap('status-settings');
                      ref.read(settingsScreenOpenProvider.notifier).open();
                    },
                    child: GearIcon(color: DashColors.ash, size: 24),
                  ),
                SizedBox(width: _systemCell, height: height, child: Center(child: SignalIcon(bars: bars, none: bars == 0))),
                // Tap: Android's Wi-Fi panel, to pick a network as on stock.
                // Long-press: Settings → Connectivity.
                GestureDetector(
                  key: const ValueKey('status-wifi'),
                  behavior: HitTestBehavior.opaque,
                  onTap: interactive
                      ? () {
                          uiTap('status-wifi');
                          ref.read(appManagerProvider.notifier).openWifiPanel('status_bar');
                        }
                      : null,
                  onLongPress: interactive
                      ? () {
                          uiLongPress('status-wifi');
                          hintUsed(ref, Hint.shadeHold);
                          ref.read(settingsScreenOpenProvider.notifier).open();
                          if (ref.read(settingsScreenOpenProvider)) {
                            ref.read(settingsSectionProvider.notifier).set(SettingsSection.connectivity);
                          }
                        }
                      : null,
                  child: SizedBox(width: DashTouch.control, height: height, child: Center(child: WifiIcon(on: wifi, level: wifi ? wifiLevel : null, noInternet: wifi && !wifiValidated))),
                ),
                // Only while the hotspot is on, as on a phone: it is switched
                // on from the quick shade's card. A tap opens that card (a
                // tap here once switched it off at once, with no way back),
                // or Android's hotspot page where the theme has no shade.
                // Long-press: Android's hotspot page (name, password),
                // behind the passcode.
                if (hotspot) GestureDetector(
                  key: const ValueKey('status-hotspot'),
                  behavior: HitTestBehavior.opaque,
                  onTap: interactive
                      ? () {
                          uiTap('status-hotspot', {'to': shadeHasHotspot ? 'shade' : 'page'});
                          if (shadeHasHotspot) {
                            ref.read(controlPanelOpenProvider.notifier).open();
                          } else {
                            ref.read(hotspotProvider.notifier).openPage();
                          }
                        }
                      : null,
                  onLongPress: interactive
                      ? () {
                          uiLongPress('status-hotspot');
                          hintUsed(ref, Hint.shadeHold);
                          ref.read(hotspotProvider.notifier).openPage();
                        }
                      : null,
                  child: SizedBox(width: DashTouch.control, height: height, child: const Center(child: HotspotIcon(on: true))),
                ),
                GestureDetector(
                  key: const ValueKey('status-bt'),
                  behavior: HitTestBehavior.opaque,
                  onTap: interactive ? ref.read(btScreenOpenProvider.notifier).open : null,
                  onLongPress: interactive ? ref.read(btScreenOpenProvider.notifier).open : null,
                  child: SizedBox(
                    width: DashTouch.control,
                    height: height,
                    child: Center(child: BluetoothIcon(on: bt, dot: btDot)),
                  ),
                ),
                // On the scooter only while MoveOS 5's location updates
                // arrive (4.6.14 sends none): no icon rather than a
                // constant "no fix".
                // Only with something to open: without a badge it led nowhere.
                if (badge) GestureDetector(
                  key: const ValueKey('status-bell'),
                  behavior: HitTestBehavior.opaque,
                  onTap: interactive ? ref.read(otaScreenOpenProvider.notifier).open : null,
                  child: SizedBox(
                    width: DashTouch.control,
                    height: height,
                    child: Center(child: BellIcon(badge: badge)),
                  ),
                ),
              ],
            ),
          ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// What the theme put in the slots it asked for, built from a kit of
  /// its own; the keys it placed are learnt after the frame, so the strip
  /// leaves out its own Apps or Settings when a slot holds one.
  Map<StripSlot, Widget> _slots(BuildContext context, WidgetRef ref, bool charging) {
    final skin = ref.watch(activeSkinProvider);
    final strip = skin.host.strip;
    if (strip.slots.isEmpty || (charging && !strip.onCharging)) return const {};
    final palette = ref.watch(uiThemeProvider);
    final kit = CoreKit(palette, ground: ref.watch(groundProvider), stripSlot: true);
    final out = <StripSlot, Widget>{};
    try {
      for (final slot in StripSlot.values) {
        if (!strip.slots.contains(slot)) continue;
        if (skin.buildStripSlot(slot, kit, charging: charging) case final w?) out[slot] = KeyedSubtree(key: ValueKey('strip-slot-${slot.name}'), child: w);
      }
    } catch (e) {
      if (skin.id == 'classic') rethrow;
      Future.microtask(() {
        if (context.mounted) ref.read(themeFailureProvider.notifier).fail(skin, e);
      });
      return const {};
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) ref.read(stripSlotKeysProvider.notifier).set(kit.placed);
    });
    return out;
  }
}

enum _Slot { leading, left, middle, right, centre }

/// The strip's three groups: the lamps from the left (after the left turn
/// signal), connectivity to the right (before the right one), the clock or
/// the tell-tales in the middle. The clock keeps the middle while it can; a
/// row of lamps and tell-tales that reaches it moves it towards the right,
/// then makes it smaller (to the text floor), and past that it steps out
/// until they go: the tell-tales are what a rider must see (2026-12-01,
/// Apex's tell-tales moved beside the lamps).
class _StripLayout extends MultiChildLayoutDelegate {
  _StripLayout({required this.clockGivesWay, this.messageUp = false});
  final bool clockGivesWay;

  /// A message is in the clock's place: the centre slot steps aside for it.
  final bool messageUp;

  static const leftAt = 128.0;
  // The right group ends where the right turn arrow's box begins
  // (TurnCorners: 40 from the edge, 56 wide).
  static const rightInset = 96.0;
  static const gap = 16.0;

  /// Between the clock and the right group. Smaller than [gap]: Apps sits
  /// 20 px inside its cell and the clock's text 8 px inside its own, so they
  /// are still 32 px apart, and with the hotspot on that is what keeps the
  /// clock in the middle (test/conformance/strip_clock_test.dart).
  static const rightGap = 4.0;

  /// The right group's inset in a strip along the bottom with a centre slot.
  static const bottomInset = 24.0;

  @override
  void performLayout(Size size) {
    var leftFrom = leftAt;
    if (hasChild(_Slot.leading)) {
      const r = StripStyle.leadingRect;
      layoutChild(_Slot.leading, BoxConstraints.tight(r.size));
      positionChild(_Slot.leading, Offset(r.left, 0));
      leftFrom = r.right + gap;
    }
    final left = layoutChild(_Slot.left, BoxConstraints.loose(size));
    positionChild(_Slot.left, Offset(leftFrom, 0));
    // With a centre slot the clock needs the room right of it: there is no
    // turn arrow in a strip along the bottom to keep clear of.
    final centred = hasChild(_Slot.centre);
    final right = layoutChild(_Slot.right, BoxConstraints.loose(size));
    final rightStart = size.width - (centred ? bottomInset : rightInset) - right.width;
    positionChild(_Slot.right, Offset(rightStart, (size.height - right.height) / 2));
    var from = leftFrom + left.width + gap;
    if (centred) {
      const r = StripStyle.centreRect;
      // The lamps, connectivity and a message are what a rider must see:
      // the centre steps aside while one reaches it.
      final fits = !messageUp && from <= r.left && rightStart - rightGap >= r.right;
      layoutChild(_Slot.centre, BoxConstraints.tight(fits ? r.size : Size.zero));
      positionChild(_Slot.centre, Offset(r.left, 0));
      if (fits) from = r.right + gap;
    }
    if (!clockGivesWay) {
      final m = layoutChild(_Slot.middle, BoxConstraints.loose(size));
      positionChild(_Slot.middle, Offset((size.width - m.width) / 2, (size.height - m.height) / 2));
      return;
    }
    final to = rightStart - rightGap;
    final room = to - from;
    final m = layoutChild(_Slot.middle, BoxConstraints(maxWidth: room < 0 ? 0 : room, maxHeight: size.height));
    var x = centred ? from + (room - m.width) / 2 : (size.width - m.width) / 2;
    if (x < from) x = from;
    if (x + m.width > to) x = to - m.width;
    positionChild(_Slot.middle, Offset(x, (size.height - m.height) / 2));
  }

  @override
  bool shouldRelayout(_StripLayout old) => old.clockGivesWay != clockGivesWay || old.messageUp != messageUp;
}

/// The time in the strip, made smaller when the room [_StripLayout] gives
/// it is short, and left out when even the text floor would not fit.
class _StripClock extends StatelessWidget {
  const _StripClock({super.key, required this.time, required this.color});
  final String time;
  final Color color;

  static const padding = 8.0;

  @override
  Widget build(BuildContext context) {
    final style = DashText.clock.copyWith(color: color);
    return LayoutBuilder(builder: (context, c) {
      final natural = (TextPainter(text: TextSpan(text: time, style: style), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling)..layout()).width + 2 * padding;
      if (c.maxWidth < natural * DashType.floor / style.fontSize!) return const SizedBox.shrink();
      return SizedBox(
        height: StatusBar.height,
        width: natural < c.maxWidth ? natural : c.maxWidth,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ClockGestures(
            key: const ValueKey('status-clock'),
            child: SizedBox(
              height: StatusBar.height,
              child: Center(
                widthFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: padding),
                  child: Text(time, style: style),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// The turn signals, in the top corners of a 72 px band: in the status
/// strip, or on their own at the top of the dashboard when the strip lies
/// along the bottom.
class TurnCorners extends ConsumerWidget {
  const TurnCorners({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final turnLeft = ref.watch(vehicleProvider.select((v) => v.turnLeft));
    final turnRight = ref.watch(vehicleProvider.select((v) => v.turnRight));
    final hazard = ref.watch(vehicleProvider.select((v) => v.hazard));
    return Stack(
      children: [
        Positioned(
          left: 40,
          top: 16,
          child: TurnArrow(key: const ValueKey('turn-left'), on: turnLeft || hazard, left: true, hazard: hazard),
        ),
        Positioned(
          right: 40,
          top: 16,
          child: TurnArrow(key: const ValueKey('turn-right'), on: turnRight || hazard, left: false, hazard: hazard),
        ),
      ],
    );
  }
}

/// "Weak cell", spelled out: as a 16 px battery glyph with a mark in it,
/// beside the bell, a rider could not tell what it was. It is
/// there while a cell is giving way under load and for a few seconds
/// after, not for a pack that merely rests uneven. A tap says which cell
/// and by how much, with the way to the battery page.
class _CellWarningButton extends ConsumerWidget {
  const _CellWarningButton({required this.warning, required this.theme});
  final CellWarning warning;
  final DashTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = theme.warning;
    return GestureDetector(
      key: const ValueKey('status-cell-warning'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        uiTap('status-cell-warning', {'cell': warning.weakCellIndex});
        ref.read(toastProvider.notifier).show(warning.message, type: ToastType.warning, duration: const Duration(seconds: 6));
        // Parked, the battery page shows every cell; on the move the
        // message is all there is room and attention for.
        if (!ref.read(ridingLockoutProvider) && !ref.read(vehicleProvider).locked) {
          ref.read(diagTabProvider.notifier).set(DiagTab.battery);
          ref.read(diagnosticsOpenProvider.notifier).open();
        }
      },
      child: SizedBox(
        height: StatusBar.height,
        child: Center(
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                color.withValues(alpha: 0.14),
                ref.watch(stripOnGlassProvider) ? theme.ink : const Color(0x00000000),
              ),
              borderRadius: BorderRadius.circular(DashRadius.chip),
              border: Border.all(color: color, width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CellWarningIcon(color: color),
                const SizedBox(width: 6),
                Text('Weak cell', style: DashText.caption(DashType.floor, color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.icon, required this.backing});
  final String label;
  final IconData? icon;
  final Color backing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: backing,
        border: Border.all(color: DashColors.warning, width: 1.5),
        borderRadius: BorderRadius.circular(DashRadius.chip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: DashColors.warning),
            const SizedBox(width: 4),
          ],
          Text(label, style: DashText.caption(DashType.floor, color: DashColors.warning)),
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.id, required this.width, required this.onTap, required this.child});
  final String id;
  final double width;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: ValueKey(id),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(width: width, height: StatusBar.height, child: Center(child: child)),
      );
}

/// The kit's keys the strip's slots placed, as the strip learns them after
/// a frame: the strip then leaves its own Apps or Settings out.
final stripSlotKeysProvider = NotifierProvider<StripSlotKeys, Set<String>>(StripSlotKeys.new);

class StripSlotKeys extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void set(Set<String> placed) {
    final keys = {for (final k in const ['appsKey', 'settingsKey', 'trunk', 'shortcut']) if (placed.contains(k)) k};
    if (keys.length != state.length || !keys.containsAll(state)) state = keys;
  }
}

/// The Apps and Settings keys the charging face up has placed, as the
/// charging screen learns them from its kit after a frame. Assumed placed
/// until then, so a face with its own never shows the strip's as well.
final chargingFaceKeysProvider = NotifierProvider<ChargingFaceKeys, Set<String>>(ChargingFaceKeys.new);

class ChargingFaceKeys extends Notifier<Set<String>> {
  static const apps = 'appsKey';
  static const settings = 'settingsKey';

  @override
  Set<String> build() => const {apps, settings};

  void set(Set<String> placed) {
    final keys = {for (final k in const [apps, settings]) if (placed.contains(k)) k};
    if (keys.length != state.length || !keys.containsAll(state)) state = keys;
  }
}
