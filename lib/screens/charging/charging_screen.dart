import '../../widgets/controls/apps_swipe_zone.dart';
import '../../widgets/controls/trunk_button.dart';
import '../dashboard/dashboard_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../widgets/status_bar/status_bar.dart';
import '../../state/strip_edge.dart';

import '../../models/charge_session.dart';
import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/charge_energy_state.dart';
import '../../state/format_settings.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/gauges/battery_ring.dart';
import '../settings/widgets.dart';
import '../../theme/tokens.dart';
import '../../services/trusted_clock.dart';
import '../../state/range_readout.dart';
import '../../state/active_theme.dart';
import '../../state/ground.dart';
import '../../themes/engine/core_kit.dart';
import '../../themes/engine/wallpaper_glass.dart' show GlassScope, autoScrim;
import '../../themes/engine/theme_api.dart';

/// Core's charging screen. A theme with its own face
/// (`DashSkin.buildChargingFace`) draws it, and core keeps the charge-limit
/// popup over it; otherwise this is Classic's screen. A face that throws
/// hands over to Classic, as a cluster does. A face that places no trunk
/// key gets core's, where Classic has it: the charger cable lives in the
/// trunk, and stock keeps its trunk button while charging.
class ChargingScreen extends ConsumerStatefulWidget {
  const ChargingScreen({super.key});

  @override
  ConsumerState<ChargingScreen> createState() => _ChargingFaceState();
}

class _ChargingFaceState extends ConsumerState<ChargingScreen> {
  /// Learnt from the kit once the face is drawn: a face builds its keys
  /// lazily, so the kit knows only after a frame. Assumed placed until then,
  /// so a face with its own never shows two.
  bool _faceTrunk = true;

  /// The swipe up into Apps works here as on the dashboard: with the strip
  /// at the top it is the screen's bottom edge (at the bottom, the strip
  /// itself, `main.dart`). It only listens, so what lies under it keeps its
  /// taps. Without it the gesture a rider had learnt did nothing while
  /// charging, on every theme but those with the strip at the bottom.
  @override
  Widget build(BuildContext context) {
    final swipe = ref.watch(activeSkinProvider.select((t) => t.host.appsEntry.contains(AppsEntry.swipeUp))) &&
        !ref.watch(stripAtBottomProvider);
    final screen = _screen(context);
    if (!swipe) return screen;
    return Stack(
      fit: StackFit.expand,
      children: [
        screen,
        const Positioned(left: 0, right: 0, bottom: 0, child: AppsSwipeZone()),
      ],
    );
  }

  Widget _screen(BuildContext context) {
    final skin = ref.watch(activeSkinProvider);
    final palette = ref.watch(uiThemeProvider);
    // The ground the dash shows: the rider's own picture or the chosen one.
    final ground = ref.watch(groundProvider);
    final kit = CoreKit(palette, ground: ground);
    Widget? face;
    try {
      face = skin.buildChargingFace(kit);
    } catch (e) {
      if (skin.id == 'classic') rethrow;
      Future.microtask(() {
        if (mounted) ref.read(themeFailureProvider.notifier).fail(skin, e);
      });
    }
    if (face == null) {
      // Classic's screen has no Apps or Settings key of its own.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(chargingFaceKeysProvider.notifier).set(const {});
      });
      // The rider's picture under Classic's charging face too, each group of
      // its text on glass.
      if (ground is ImageBackground) {
        return GlassScope(
          child: Stack(
            children: [
              Positioned.fill(
                child: BackgroundLayer(
                  ImageBackground(
                    ground.path,
                    bytes: ground.bytes,
                    ink: ground.ink,
                    scrims: [
                      // The strongest glass there is: no check measured
                      // this face over the picture, and its captions are
                      // dimmer than the dash's readings. At 0.7 they were
                      // lost over a bright photo.
                      ScrimRegion(
                        const Rect.fromLTRB(0, StatusBar.height, 1280, 768),
                        PackCore.scrimMax,
                        id: autoScrim,
                      ),
                    ],
                  ),
                ),
              ),
              const Positioned.fill(child: _ClassicCharging()),
            ],
          ),
        );
      }
      return const _ClassicCharging();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(chargingFaceKeysProvider.notifier).set(kit.placed);
      final placed = kit.placed.contains('trunk') || ref.read(stripSlotKeysProvider).contains('trunk');
      if (placed != _faceTrunk) setState(() => _faceTrunk = placed);
    });
    final limitOpen = ref.watch(vehicleProvider.select((v) => v.hyperCharging)) && ref.watch(chargeLimitPopupProvider);
    return GlassScope(
      child: Stack(
      children: [
        if (!(ground is SolidBackground && ground.color == palette.ink)) Positioned.fill(child: BackgroundLayer(ground)),
        Positioned.fill(child: face),
        // With the strip along the bottom the turn signals keep the top
        // corners, as on the dash.
        if (ref.watch(stripAtBottomProvider))
          const Positioned(left: 0, right: 0, top: 0, height: StatusBar.height, child: RepaintBoundary(child: TurnCorners())),
        if (!_faceTrunk)
          Positioned(
            left: 72,
            top: DashboardScreen.trunkTop,
            child: RepaintBoundary(child: DashboardTrunkButton(wallpaper: ground is ImageBackground)),
          ),
        if (limitOpen) ...[
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('charge-limit-backdrop'),
              behavior: HitTestBehavior.opaque,
              onTap: ref.read(chargeLimitPopupProvider.notifier).close,
            ),
          ),
          Positioned(
            right: 80,
            top: 440,
            child: _ChargeLimitPopup(limit: ref.watch(vehicleProvider.select((v) => v.chargeLimit))),
          ),
        ],
      ],
      ),
    );
  }
}

class _ClassicCharging extends ConsumerStatefulWidget {
  const _ClassicCharging();

  @override
  ConsumerState<_ClassicCharging> createState() => _ChargingScreenState();
}

class _ChargingScreenState extends ConsumerState<_ClassicCharging> with SingleTickerProviderStateMixin {
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat(reverse: true);

  bool _historyOpen = false;

  /// Slower breathing while the charger handshakes; none while it's stalled.
  void _syncBreathing(ChargingState cs) {
    final period = cs == ChargingState.initializing ? 3500 : 2400;
    if (_breathe.duration?.inMilliseconds != period) {
      _breathe.duration = Duration(milliseconds: period);
      if (cs != ChargingState.notCharging) _breathe.repeat(reverse: true);
    }
    if (cs == ChargingState.notCharging && _breathe.isAnimating) _breathe.stop();
    if (cs != ChargingState.notCharging && !_breathe.isAnimating) _breathe.repeat(reverse: true);
  }

  @override
  void dispose() {
    _breathe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // What is shown is decided by core's charging rules, the same a theme's
    // charging face reads (`chargingViewFor`).
    final c = ref.watch(chargingViewProvider);
    final range = ref.watch(rangeViewProvider);
    final cs = ref.watch(vehicleProvider.select((v) => v.chargingState));
    final p = ref.watch(uiThemeProvider);
    final unit = distanceUnit(ref.watch(useMilesProvider));
    final done = c.complete;
    final accent = DashColors.charging;
    _syncBreathing(cs);
    final chargeDetails = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          c.status,
          key: const ValueKey('charge-label'),
          style: DashText.mode(c.notCharging ? DashColors.warning : accent, size: 24),
          textAlign: TextAlign.center,
        ),
        if (c.notCharging) ...[
          const SizedBox(height: 6),
          Text('Check charger connection', style: DashText.caption(DashType.floor), textAlign: TextAlign.center),
        ],
        if (c.balancing) ...[
          const SizedBox(height: 6),
          Text(
            'Cell balancing in progress',
            key: const ValueKey('charge-balancing'),
            style: DashText.caption(DashType.floor, color: DashColors.ash),
            textAlign: TextAlign.center,
          ),
        ],
        // The one thing the rider plugged in to find out sits with the
        // status, under the ring: only while energy goes in and the clock
        // can be right.
        if (c.to80At != null || c.fullAt != null) ...[
          const SizedBox(height: 14),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (c.to80At != null) ...[
                _Stat(
                  key: const ValueKey('charge-to-80'),
                  value: c.to80At!,
                  caption: switch (c.charger) {
                    ChargerKind.hyper => '80% at (hyper)',
                    ChargerKind.boost => '80% at (boost)',
                    ChargerKind.standard => '80% at',
                  },
                  size: 32,
                  centered: true,
                ),
                if (c.fullAt != null) const SizedBox(width: 56),
              ],
              if (c.fullAt != null)
                _Stat(key: const ValueKey('charge-to-full'), value: c.fullAt!, caption: 'Full at', size: 32, centered: true),
            ],
          ),
        ],
      ],
    );

    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: StatusBar.height,
          child: ChargeStatusBar(fraction: (c.soc ?? 0) / 100, complete: done),
        ),
        Positioned.fill(
          child: Padding(
            // Classic's dial center is y=370. Center the ring and its status
            // together there, reserving room below for the toast lane.
            padding: const EdgeInsets.only(bottom: 24),
            child: Center(
              child: Column(
                key: const ValueKey('classic-charge-center-group'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  BatteryRing(
                    soc: c.shownSoc,
                    tenth: c.tenth,
                    accent: accent,
                    diameter: ringSize,
                    stroke: 14,
                    theme: p,
                    glowAnimation: _breathe,
                    glowOf: () => done || cs == ChargingState.notCharging ? 1.0 : 0.7 + 0.9 * Curves.easeInOut.transform(_breathe.value),
                    valueStyle: DashText.speed.copyWith(fontSize: 136, letterSpacing: -4),
                    unitStyle: DashText.socUnit.copyWith(fontSize: 36),
                  ),
                  const SizedBox(height: 10),
                  chargeDetails,
                ],
              ),
            ),
          ),
        ),
        // Under an alert banner's reach (72 + 88) and above the trunk.
        Positioned(
          left: 0,
          right: 0,
          top: 160,
          bottom: 768 - DashboardScreen.trunkTop,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 80),
              child: Column(
                key: const ValueKey('classic-charge-left-column'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Only while something goes in: "0.00 kW" read as a fault.
                  if (c.rateKw != null) ...[
                    _Stat(valueKey: const ValueKey('charge-power'), value: '${c.rateKw} kW', caption: 'charging power'),
                    const SizedBox(height: 20),
                  ],
                  _RangeStat(range: range, palette: p),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Stat(
                        valueKey: const ValueKey('charge-temp'),
                        value: c.pack.text == null ? '—' : '${c.pack.text}°',
                        caption: 'battery temp',
                        size: 26,
                        color: c.pack.text == null ? p.ash : levelColor(c.pack.level, p, p.bone),
                      ),
                      const SizedBox(width: 40),
                      _Stat(valueKey: const ValueKey('charge-energy'), value: '${c.addedKwh} kWh', caption: 'energy added', size: 26),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _Stat(value: c.started ?? '—', caption: 'charge started', size: 26),
                ],
              ),
            ),
          ),
        ),
        // Stock keeps its Park screen, trunk button included, while
        // charging; the same button in the same place as on the dashboard,
        // on its own glass over a picture as there (not a slate key with a
        // second plate round its label).
        Positioned(
          left: 72,
          top: DashboardScreen.trunkTop,
          child: RepaintBoundary(
            child: DashboardTrunkButton(
              wallpaper: ref.watch(groundProvider) is ImageBackground,
            ),
          ),
        ),
        Positioned(
          right: 80,
          top: 0,
          bottom: 0,
          child: Column(
            key: const ValueKey('classic-charge-range-column'),
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final r in c.ranges) ...[
                _ModeRange(
                  key: r.mode == null ? const ValueKey('custom-range') : ValueKey('range-${r.mode!.name}'),
                  label: r.mode?.label ?? r.label,
                  color: r.colorIn(p),
                  km: r.value,
                  unit: unit,
                  valueColor: r.approx ? p.ash : p.bone,
                ),
                const SizedBox(height: 22),
              ],
              _ChargeHistory(
                history: ref.watch(chargeEnergyProvider.select((e) => e.history)),
                open: _historyOpen,
                onToggle: () => setState(() => _historyOpen = !_historyOpen),
              ),
              const SizedBox(height: 8),
              // Stock arms the limit on a hyper or boost charger only; on a
              // home charger it would promise a stop nothing enforces.
              if (c.limit != null) _LimitKey(limit: c.limit!, onTap: ref.read(chargeLimitPopupProvider.notifier).open),
            ],
          ),
        ),
        if (c.limit != null && ref.watch(chargeLimitPopupProvider)) ...[
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('charge-limit-backdrop'),
              behavior: HitTestBehavior.opaque,
              onTap: ref.read(chargeLimitPopupProvider.notifier).close,
            ),
          ),
          Positioned(
            right: 80,
            top: 440,
            child: _ChargeLimitPopup(limit: c.limit!),
          ),
        ],
      ],
    );
  }

  static const ringSize = 396.0;
}

/// The range now, as the dashboard shows it: the last one seen or a rough
/// one dimmed, limp range in the critical colour. A tap shows the
/// scooter's own figure for a while, as on the dashboard.
class _RangeStat extends ConsumerWidget {
  const _RangeStat({required this.range, required this.palette});
  final RangeView range;
  final DashPalette palette;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = palette;
    return GestureDetector(
      key: const ValueKey('charge-range-peek'),
      behavior: HitTestBehavior.opaque,
      onTap: ref.read(rangePeekProvider.notifier).tap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: DashTouch.min, minHeight: DashTouch.min),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  range.value == null ? '—' : '${range.value}',
                  key: const ValueKey('charge-range'),
                  style: DashText.value(36, color: levelColor(range.level, p, range.approx || range.seen ? p.ash : p.bone)),
                ),
                const SizedBox(width: 6),
                Text(range.unit.toLowerCase(), style: DashText.caption(20)),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              range.limp
                  ? 'limp range'
                  : range.peek
                  ? 'by scooter'
                  : 'range',
              key: ValueKey(range.peek ? 'charge-range-by-scooter' : 'charge-range-caption'),
              style: DashText.caption(DashType.floor, color: levelColor(range.level, p, p.ash)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The charge limit and the way to change it: one key, as wide and as tall
/// as a tap needs.
class _LimitKey extends StatelessWidget {
  const _LimitKey({required this.limit, required this.onTap});
  final int limit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: const ValueKey('charge-limit-edit'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: DashTouch.min, minHeight: DashTouch.min),
          child: Center(
            widthFactor: 1,
            child: Container(
              height: DashTouch.control,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                border: Border.all(color: DashColors.slate, width: 1.5),
                borderRadius: BorderRadius.circular(DashRadius.button),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('Charge limit ', style: DashText.caption(20)),
                  Text(limit >= 100 ? 'none' : '$limit%', key: const ValueKey('charge-limit'), style: DashText.value(24)),
                  const SizedBox(width: 14),
                  Text('Edit', style: DashText.caption(20, color: DashColors.bone)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// 4px strip under the status bar: slate track, charging fill, mint pulse
/// once full.
class ChargeStatusBar extends StatefulWidget {
  const ChargeStatusBar({super.key, required this.fraction, required this.complete});
  final double fraction;
  final bool complete;

  @override
  State<ChargeStatusBar> createState() => _ChargeStatusBarState();
}

class _ChargeStatusBarState extends State<ChargeStatusBar> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void initState() {
    super.initState();
    if (widget.complete) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(ChargeStatusBar old) {
    super.didUpdateWidget(old);
    if (widget.complete && !old.complete) _pulse.repeat(reverse: true);
    if (!widget.complete && old.complete) _pulse.stop();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.complete ? 1 : widget.fraction.clamp(0, 1)),
      duration: DashMotion.value,
      curve: Curves.easeOut,
      builder: (context, f, _) => AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => SizedBox(
          height: 4,
          child: Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: DashColors.slate)),
              FractionallySizedBox(
                widthFactor: f,
                child: ColoredBox(
                  color: widget.complete
                      ? DashColors.eco.withValues(alpha: 0.7 + 0.3 * _pulse.value)
                      : DashColors.charging,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChargeLimitPopup extends ConsumerWidget {
  const _ChargeLimitPopup({required this.limit});
  final int limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      key: const ValueKey('charge-limit-popup'),
      width: 300,
      padding: const EdgeInsets.all(DashSpace.cardPad),
      decoration: BoxDecoration(
        color: DashColors.inkLift,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: DashColors.slate, width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$limit%', style: DashText.value(28)),
          SliderRow(
            label: 'Charge limit',
            value: limit.toDouble(),
            min: 50,
            max: 100,
            divisions: 10,
            step: 5,
            display: '',
            onChanged: (x) => ref.read(vehicleProvider.notifier).setChargeLimit(x.round()),
          ),
          TextButtonLink('Stop charging', key: const ValueKey('charge-stop'), color: DashColors.warning, onTap: () {
            ref.read(chargeLimitPopupProvider.notifier).close();
            ref.read(vehicleProvider.notifier).stopCharging();
          }),
          Align(
            alignment: Alignment.centerRight,
            child: TextButtonLink('Done', key: const ValueKey('charge-limit-done'), color: DashColors.bone,
                onTap: ref.read(chargeLimitPopupProvider.notifier).close),
          ),
        ],
      ),
    );
  }
}

/// One status line, shared by this screen and the lock screen. Mirrors
/// stock HHMIC `setStatusBarStatus`: the status-bar substate first (slow,
/// not charging, complete), then the charger kind; `sna` is plain charging.
String chargeLabel(VehicleData v) => switch (v.chargingState) {
      ChargingState.initializing => 'Initializing charger…',
      ChargingState.notCharging => 'Not charging',
      ChargingState.complete => v.safeToUnplug ? 'Charged. Safe to unplug' : 'Charged',
      // "Charged" is the vehicle's call (charge status 2 or status-bar
      // substate 1), never SOC against a limit of ours: outside
      // hypercharging nothing is known to stop at the limit.
      _ when v.fcChargeIdle => 'Initializing charger…',
      _ when v.chargeSubstate == ChargeSubstate.chargingSlowly => 'Charging slowly',
      _ => v.isHyperCharger || v.chargeMode == 4 ? 'Hypercharging' : v.isBoostCharger ? 'Boost charging' : 'Charging',
    };

/// Hyper and boost chargers report their own, faster, times.
int chargeMinutesTo80(VehicleData v) {
  if (v.isHyperCharger && v.hyperMinutesTo80 > 0) return v.hyperMinutesTo80;
  if (v.isBoostCharger && v.boostMinutesTo80 > 0) return v.boostMinutesTo80;
  return v.minutesTo80;
}

int chargeMinutesToFull(VehicleData v) =>
    v.isHyperCharger && v.hyperMinutesToFull > 0 ? v.hyperMinutesToFull : v.minutesToFull;

/// HHMIS sends minutes remaining; like stock HHMIC's
/// `convertTimeToFullCharge` the rider sees the clock time it lands on.
/// Printing the minutes as HH:MM read as a time near midnight ("00:45").
/// 0 is HHMIS's idle value, shown as stock's "--:--" equivalent.
String chargeEta(int minutes, DateTime now, {required bool use24Hour}) {
  // A finish time needs a clock that can be right.
  if (minutes <= 0 || !TrustedClock.trusted) return '—';
  final t = now.add(Duration(minutes: minutes));
  return formatClock(t.hour, t.minute, use24Hour: use24Hour);
}

class _Stat extends StatelessWidget {
  const _Stat({super.key, required this.value, required this.caption, this.size = 48, this.centered = false, this.valueKey, this.color});
  final String value;
  final String caption;
  final double size;
  final bool centered;
  final Key? valueKey;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(value, key: valueKey, style: DashText.value(size, color: color)),
        const SizedBox(height: 2),
        Text(caption, style: DashText.caption(DashType.floor)),
      ],
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Nov 08", the way the stock history list dates sessions.
String chargeHistoryDate(int timestamp) {
  final d = DateTime.fromMillisecondsSinceEpoch(timestamp);
  return '${_months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}';
}

/// Tap to fold out the last five sessions: date, SOC range, energy, time.
class _ChargeHistory extends StatelessWidget {
  const _ChargeHistory({required this.history, required this.open, required this.onToggle});
  final List<ChargeSessionSummary> history;
  final bool open;
  final VoidCallback onToggle;

  static const shown = 5;

  @override
  Widget build(BuildContext context) {
    final rows = history.take(shown).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        GestureDetector(
          key: const ValueKey('charge-history-toggle'),
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: SizedBox(
            height: DashTouch.control,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Charge history', style: DashText.caption(20)),
                const SizedBox(width: 6),
                Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: DashColors.ash),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: DashMotion.fast,
          curve: DashMotion.valueCurve,
          alignment: Alignment.topRight,
          child: !open
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (rows.isEmpty) Text('No sessions yet', style: DashText.caption(20, color: DashColors.ash)),
                    for (var i = 0; i < rows.length; i++)
                      Padding(
                        key: ValueKey('charge-history-row-$i'),
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Sized for the 20 px floor: at 18 the columns wrapped "82→82 %" and "48 min".
                            SizedBox(width: 72, child: Text(chargeHistoryDate(rows[i].timestamp), maxLines: 1, softWrap: false, style: DashText.caption(20, color: DashColors.ash))),
                            SizedBox(width: 98, child: Text('${rows[i].startSoc}→${rows[i].endSoc}%', maxLines: 1, softWrap: false, style: DashText.caption(20, color: DashColors.bone))),
                            SizedBox(width: 92, child: Text('${rows[i].energyKwh.toStringAsFixed(2)} kWh', maxLines: 1, softWrap: false, style: DashText.caption(20, color: DashColors.bone))),
                            SizedBox(width: 72, child: Text('${rows[i].durationMinutes} min', maxLines: 1, softWrap: false, style: DashText.caption(20, color: DashColors.bone), textAlign: TextAlign.right)),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _ModeRange extends StatelessWidget {
  const _ModeRange({super.key, required this.label, required this.color, required this.km, required this.unit, required this.valueColor});
  final String label;
  final Color color;
  final String km;
  final String unit;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: DashText.mode(color, size: 18)),
        const SizedBox(width: 18),
        SizedBox(
          width: 72,
          child: Text(km, style: DashText.value(36, color: valueColor), textAlign: TextAlign.right),
        ),
        const SizedBox(width: 6),
        Text(unit, style: DashText.caption(DashType.floor)),
      ],
    );
  }
}
