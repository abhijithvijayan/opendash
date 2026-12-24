import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/riding_lockout.dart';
import '../../state/battery_health_state.dart';
import '../../state/format_settings.dart';
import '../../state/last_known.dart';
import '../../state/range_readout.dart';
import '../../state/theme_state.dart';
import '../../state/hints.dart';
import '../../state/widget_panel_state.dart';
import '../../state/active_theme.dart';
import '../../themes/engine/theme_api.dart' show QuickControlsPull;
import '../../theme/colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/typography.dart';
import '../gauges/battery_ring.dart';
import '../../theme/tokens.dart';
import 'performance_page.dart';
import 'trip_stats_page.dart';
import '../../services/analytics_logger.dart';
import '../../state/projection_nav.dart';
import '../controls/edge_swipe.dart';
import '../../themes/engine/core_kit.dart' show shownSocProvider, socPrecise;

/// Swipeable pages where the battery ring used to be. Page 0 is the ring.
class WidgetPanel extends ConsumerStatefulWidget {
  const WidgetPanel({super.key});

  // 960, not 940: 20px of the panel's margin to the screen edge is given to
  // the centred speed dial, so its right-hand numerals ("100", "120") clear
  // the panel content with the same gap as the rest. The dial
  // itself stays centred.
  static const left = 960.0;
  static const top = 100.0;
  static const width = 300.0;
  static const height = 560.0;

  /// Band at the bottom kept for the page dots, as tall as their touch
  /// cells, so no page reaches under one. Every page ends on its top edge:
  /// the dots stay put and sit the same distance under each page.
  static const dotsReserve = PageDots.hitHeight;

  /// Every page's content starts this far in from the panel's left edge:
  /// 29.6 px clear of the dial's "100" (the mode ladder keeps 28.5 from the
  /// "20" on the other side). At 40 it was 14.
  static const contentInset = 56.0;

  /// Every page's content is this wide, so it ends at 1216, 64 px from the
  /// glass edge as the mode ladder starts 72 from the other. Where the edge
  /// handle stood (1224) is left as air: wider pages would sit off the
  /// dial's balance.
  static const contentWidth = 200.0;

  /// Padding that puts a page's content in its column, ending at the dots.
  static const pagePadding = EdgeInsets.fromLTRB(contentInset, 0, width - contentInset - contentWidth, dotsReserve);

  /// The battery ring, centred on the content column. Its box keeps 12 px
  /// of room for the glow on each side, so the stroke spans the column
  /// less 4 px a side; at 220 the box ran past the column.
  static const ringSize = 216.0;

  /// A fifth of the panel turns the page, however slowly, as a flick does.
  /// PageView alone wants half the panel or a fling, and on the head unit
  /// a release almost never counts as a fling: of 13 sideways drags while
  /// riding on 2026-11-30, the 3 that turned were the 3 past half the
  /// panel, and 0.47 of it at 850 px/s did not (logged as 0.32 at 574: the
  /// log measured the finger in logical pixels, a 1.475th of design ones).
  static const turnFraction = 0.2;

  @override
  ConsumerState<WidgetPanel> createState() => _WidgetPanelState();
}

class _ContentClip extends CustomClipper<Rect> {
  const _ContentClip();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(WidgetPanel.contentInset - 8, 0, size.width, size.height);

  @override
  bool shouldReclip(_ContentClip oldClipper) => false;
}

class _WidgetPanelState extends ConsumerState<WidgetPanel> {
  static const _pageCycle = WidgetPage.count * 1000;
  late final PageController _controller;

  // Where and when a finger went down on the panel, in the panel's own
  // (design) pixels and by the events' clock, and the page it was on.
  int? _pointer;
  Offset _down = Offset.zero;
  Duration _downTime = Duration.zero;
  int _fromPage = _pageCycle;

  /// A page change the panel was told to make (a dot, the lock reset), not
  /// one a finger made: no `ui.swipe`, and no page set on the way through.
  bool _driven = false;

  @override
  void initState() {
    super.initState();
    final page = ref.read(widgetPageProvider);
    _controller = PageController(initialPage: _pageCycle + page);
    _fromPage = _pageCycle + page;
  }

  void _onDown(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _down = e.localPosition;
    _downTime = e.timeStamp;
    _fromPage = _controller.hasClients ? (_controller.page ?? _pageCycle.toDouble()).round() : _pageCycle;
  }

  /// Every sideways drag on the panel is logged as `ui.swipe_attempt`,
  /// whether or not it turned the page: `ui.swipe` only records the ones
  /// that did. The pair shows how many tries a page turn takes, parked
  /// against riding.
  void _onUp(PointerEvent e, {required bool cancelled}) {
    if (!mounted || e.pointer != _pointer) return;
    _pointer = null;
    final d = e.localPosition - _down;
    final read = SwipeRead(d.dx, d.dy, (e.timeStamp - _downTime).inMicroseconds / 1000);
    if (!read.isStroke) return;
    const width = WidgetPanel.width;
    logEvent('ui', 'swipe_attempt', {
      'target': 'widget-panel',
      'from': ref.read(widgetPageProvider),
      'dx_fraction': (read.along / width * 100).round() / 100,
      'ms': read.ms.round(),
      'px_per_s': read.speed.round(),
      'cancelled': cancelled,
      'riding': ref.read(ridingLockoutProvider),
    });
    if (cancelled) return;
    final forward = read.along < 0;
    if (!read.reaches(width * WidgetPanel.turnFraction, direction: forward ? -1 : 1)) return;
    final target = _fromPage + (forward ? 1 : -1);
    // After the page view's own end of the drag, which would settle back.
    scheduleMicrotask(() {
      if (!mounted || !_controller.hasClients) return;
      _controller.animateToPage(target, duration: DashMotion.normal, curve: Curves.easeOut);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(widgetPageProvider, (_, page) {
      // The lock transition fades the dashboard out. Keep its outgoing
      // widget page still during that fade; the next dashboard mounts at 0.
      if (ref.read(vehicleProvider.select((v) => v.locked))) return;
      if (!_controller.hasClients) return;
      final current = (_controller.page ?? _pageCycle.toDouble()).round();
      final target =
          current + ((page - current % WidgetPage.count) % WidgetPage.count);
      if (target != current) {
        _driven = true;
        _controller
            .animateToPage(
              target,
              duration: DashMotion.normal,
              curve: Curves.easeOut,
            )
            .whenComplete(() => _driven = false);
      }
    });
    final page = ref.watch(widgetPageProvider);
    final dotWidth = PageDots.hitWidthFor(ref.watch(activeSkinProvider.select((t) => t.host.quickControls)));
    final navActive = ref.watch(dashNavProvider.select((n) => n.active));
    final locked = ref.watch(vehicleProvider.select((v) => v.locked));
    final dotsPage = locked && _controller.hasClients
        ? (_controller.page ?? page.toDouble()).round() % WidgetPage.count
        : page;

    return ClipRect(
      child: SizedBox(
        width: WidgetPanel.width,
        height: WidgetPanel.height,
        child: Stack(
          children: [
            // Mouse drags are accepted too, so the panel swipes in Chrome
            // during development; the head unit itself is touch only.
            ScrollConfiguration(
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
                // A page sliding in crossed the 40 px to the left of the
                // content, which is where the dial's "100" and "120" are:
                // it was drawn over them for the length of the swipe.
                child: ClipRect(
                  clipper: const _ContentClip(),
                  child: PageView.builder(
                  controller: _controller,
                  itemBuilder: (context, index) =>
                      switch (index % WidgetPage.count) {
                        0 => const BatteryPage(key: ValueKey('wp-0')),
                        1 => const PerformancePage(key: ValueKey('wp-1')),
                        _ => const TripStatsPage(key: ValueKey('wp-2')),
                      },
                  // The panel is 300 design px wide, ~205 physical px on
                  // the head unit after the DesignCanvas scale. A default
                  // PageScrollPhysics flings need more runway than that,
                  // so switching to dragStartBehavior.down means the
                  // pointer-down position (not the first drag delta past
                  // kTouchSlop) anchors the drag; the panel reacts after
                  // 1-2 px of horizontal movement instead of ~18.
                  dragStartBehavior: DragStartBehavior.down,
                  onPageChanged: (page) {
                    if (_driven) return;
                    final visiblePage = page % WidgetPage.count;
                    if (visiblePage == ref.read(widgetPageProvider)) return;
                    uiSwipe('widget-panel', {
                      'from': ref.read(widgetPageProvider),
                      'to': visiblePage,
                    });
                    hintUsed(ref, Hint.widgetPages);
                    ref.read(widgetPageProvider.notifier).set(visiblePage);
                  },
                ),
                ),
              ),
            ),
            // Centred under the pages' content column: centred on the panel
            // itself the dots were 20 px left of the ring above them.
            // Centred on the content column, which is narrower than three
            // full cells.
            Positioned(
              left: WidgetPanel.contentInset + WidgetPanel.contentWidth / 2 - WidgetPage.count * dotWidth / 2,
              width: WidgetPage.count * dotWidth,
              bottom: 0,
              child: AnimatedOpacity(
                opacity: navActive ? 0 : 1,
                duration: DashMotion.fast,
                child: PageDots(count: WidgetPage.count, active: dotsPage),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Temperature thresholds now live on VehicleData.thermalLimits, read from the
// scooter's own config frames. The readouts subtract
// VehicleData.thermalAdvance from the warn point so the amber matches the
// pre-derate banner.

/// eco while the ride is frugal, bone in the normal band, warning when the
/// scooter is drinking. Bands are approximate for the S1 Pro.
Color efficiencyColor(double whPerKm, [DashTheme t = DashTheme.dark]) =>
    whPerKm <= 35
    ? t.eco
    : whPerKm <= 55
    ? t.bone
    : t.warning;

/// ash below the caution threshold, warning above it, critical past danger.
Color tempColor(int value, {required int warn, required int danger}) {
  if (value > danger) return DashColors.critical;
  if (value > warn) return DashColors.warning;
  return DashColors.ash;
}

class PageDots extends ConsumerStatefulWidget {
  const PageDots({super.key, required this.count, required this.active});
  final int count;
  final int active;

  /// The 36 px cells these replaced were 4 mm of glass, and riders called
  /// turning the page hard. The full floor, as Apex's; 60 wide beside the
  /// right edge's handle (a theme with `QuickControlsPull.rightEdge`), which
  /// three wider cells would reach.
  static const hitWidth = DashTouch.min;
  static const besideHandle = 60.0;

  static double hitWidthFor(QuickControlsPull pull) => pull == QuickControlsPull.rightEdge ? besideHandle : hitWidth;
  static const hitHeight = DashTouch.min;

  /// How far apart the dots are drawn; each sits toward the middle of its
  /// cell so the three still read as one indicator. Drawn halfway down the
  /// cell, so a tap aimed at a dot has as much cell below it as above.
  static const spacing = 48.0;

  @override
  ConsumerState<PageDots> createState() => _PageDotsState();
}

class _PageDotsState extends ConsumerState<PageDots> {
  // Kept here, not in build: a rebuild mid-drag (the panel rebuilds as the
  // vehicle data ticks) would start the distance again from zero.
  var _dragDistance = 0.0;

  @override
  Widget build(BuildContext context) {
    final count = widget.count, active = widget.active;
    final hitWidth = PageDots.hitWidthFor(ref.watch(activeSkinProvider.select((t) => t.host.quickControls)));
    // The cells lie over the page view and take the pointer from it, so a
    // sideways drag that starts on them is handled here.
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          GestureDetector(
            key: ValueKey('dot-$i'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              uiTap('widget-dot', {'to': i, 'from': active});
              ref.read(widgetPageProvider.notifier).set(i);
            },
            onHorizontalDragStart: (_) => _dragDistance = 0,
            onHorizontalDragUpdate: (details) =>
                _dragDistance += details.delta.dx,
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              final delta = velocity.abs() >= 200 ? velocity : _dragDistance;
              if (delta.abs() < hitWidth * 0.35) return;
              final target = (active + (delta < 0 ? 1 : count - 1)) % count;
              uiSwipe('widget-panel', {
                'from': active,
                'to': target,
                'via': 'dots',
              });
              hintUsed(ref, Hint.widgetPages);
              ref.read(widgetPageProvider.notifier).set(target);
            },
            child: SizedBox(
              width: hitWidth,
              height: PageDots.hitHeight,
              child: Align(
                alignment: Alignment(
                  ((count - 1) / 2 - i) *
                      (hitWidth - PageDots.spacing) /
                      ((hitWidth - 10) / 2),
                  0,
                ),
                child: AnimatedContainer(
                  duration: DashMotion.fast,
                  curve: Curves.easeOut,
                  width: i == active ? 10 : 8,
                  height: i == active ? 10 : 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == active
                        ? DashColors.bone
                        : DashColors.ash.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The original battery ring and range, at their original coordinates.
class BatteryPage extends ConsumerWidget {
  const BatteryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentProvider);
    final theme = ref.watch(uiThemeProvider);
    final soc = ref.watch(shownSocProvider);
    final tenth = ref.watch(chargingPercentDecimalProvider)
        ? ref.watch(vehicleProvider.select((v) => v.socKnown ? socPrecise(v)?.$2 : null))
        : null;
    final staleSoc = ref.watch(staleSocProvider);
    final staleRange = ref.watch(staleRangeProvider);
    final range = ref.watch(rangeReadoutProvider);
    final tempKnown = ref.watch(
      vehicleProvider.select((v) => v.batteryTempKnown),
    );
    final batteryTemp = ref.watch(vehicleProvider.select((v) => v.batteryTemp));
    final limits = ref.watch(vehicleProvider.select((v) => v.thermalLimits));
    final useMiles = ref.watch(useMilesProvider);
    final useF = ref.watch(useFahrenheitProvider);
    final tempTint = tempKnown
        ? tempColor(
            batteryTemp,
            warn: limits.cellWarn - VehicleData.thermalAdvance,
            danger: limits.cellError,
          )
        : DashColors.ash;
    // Ring and stats move as one group, ending at the dots like every page,
    // centred on the content column.
    return Padding(
      padding: const EdgeInsets.only(
        left: WidgetPanel.contentInset - (WidgetPanel.ringSize - WidgetPanel.contentWidth) / 2,
        bottom: WidgetPanel.dotsReserve,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BatteryRing(
            key: const ValueKey('battery-ring'),
            soc: soc ?? staleSoc,
            tenth: soc == null ? null : tenth,
            stale: soc == null && staleSoc != null,
            accent: accent,
            theme: theme,
            diameter: WidgetPanel.ringSize,
            // Over a picture the cluster's words carry a halo: the ring too.
            halo: DefaultTextStyle.of(context).style.shadows?.firstOrNull?.color.withValues(alpha: 1),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: WidgetPanel.ringSize,
            child: Column(
              children: [
                _RangeDisplay(range: range, staleKm: staleRange, useMiles: useMiles, theme: theme),
                // Only when it needs saying. The figure itself is on the
                // motor page, beside the motor's.
                if (tempTint != DashColors.ash) ...[
                  const SizedBox(height: 16),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      key: const ValueKey('battery-hot'),
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          'Battery hot',
                          style: DashText.value(20, color: tempTint),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${toDisplayTemp(batteryTemp, useF)}°',
                          style: DashText.caption(DashType.floor, color: tempTint),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Numeral that eases to its new value in 600ms, like the range display.
class AnimatedValue extends StatelessWidget {
  const AnimatedValue({
    super.key,
    required this.value,
    required this.style,
    this.decimals = 0,
  });
  final double value;
  final TextStyle style;
  final int decimals;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value),
      duration: DashMotion.value,
      curve: Curves.easeOutCubic,
      builder: (context, v, _) =>
          Text(v.toStringAsFixed(decimals), style: style),
    );
  }
}

/// Label above a value with its unit, the shared card shape for every page.
class DataCard extends StatelessWidget {
  const DataCard({
    super.key,
    required this.label,
    required this.value,
    required this.unit,
    this.decimals = 0,
    this.valueSize = 32,
    this.valueColor,
    this.leading,
    this.child,
    this.badge,
    this.badgeColor,
    this.labelColor,
    this.known = true,
    this.horizontal = false,
  });

  final String label;
  final double value;

  /// False while the vehicle has not reported [value]: shows '—'.
  final bool known;
  final String unit;
  final int decimals;
  final double valueSize;
  final Color? valueColor;
  final Widget? leading;
  final Widget? child;

  /// Short word after the unit, such as HOT, so a tinted value is not the
  /// only cue.
  final String? badge;
  final Color? badgeColor;

  /// Tints the label, for a card too narrow for a [badge] beside its value.
  final Color? labelColor;

  /// Label on the left, value on the right, on one line: for the temperature
  /// readouts, which stack as rows rather than being squeezed side by side.
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final labelWidget = Text(
      label,
      style: DashText.caption(DashType.floor, color: labelColor),
    );
    final valueRow = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 8)],
        if (known)
          AnimatedValue(
            value: value,
            decimals: decimals,
            style: DashText.value(
              valueSize,
              color: valueColor ?? DashColors.bone,
            ),
          )
        else
          Text('—', style: DashText.value(valueSize, color: DashColors.bone)),
        const SizedBox(width: 6),
        Text(unit, style: DashText.caption(DashType.floor)),
        if (badge != null) ...[
          const SizedBox(width: 8),
          Text(
            badge!,
            style: DashText.value(18, color: badgeColor ?? DashColors.warning),
          ),
        ],
      ],
    );
    if (horizontal) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: labelWidget),
          ),
          const SizedBox(width: 12),
          valueRow,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Scale to fit so a wide label or a 3-digit value does not overflow a
        // narrow card; a no-op at full width.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: labelWidget,
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: valueRow,
        ),
        if (child != null) ...[const SizedBox(height: 8), child!],
      ],
    );
  }
}

/// 12px bar on a slate track. [fraction] 0-1; [centerZero] fills from the
/// middle, right for positive and left for negative.
class DataBar extends StatelessWidget {
  const DataBar({
    super.key,
    required this.fraction,
    required this.color,
    this.width = 200,
    this.height = 12,
    this.centerZero = false,
    this.negativeColor,
  });

  final double fraction;
  final Color color;
  final double width;
  final double height;
  final bool centerZero;
  final Color? negativeColor;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: fraction.clamp(-1.0, 1.0)),
      duration: DashMotion.value,
      curve: Curves.easeOut,
      builder: (context, f, _) => CustomPaint(
        size: Size(width, height),
        painter: _BarPainter(
          f,
          color,
          centerZero,
          negativeColor ?? DashColors.regen,
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.f, this.color, this.centerZero, this.negativeColor);
  final double f;
  final Color color;
  final bool centerZero;
  final Color negativeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, r),
      Paint()..color = DashColors.slate,
    );
    if (f.abs() < 0.005) {
      if (centerZero) {
        canvas.drawRect(
          Rect.fromLTWH(size.width / 2 - 1, 0, 2, size.height),
          Paint()..color = DashColors.ash,
        );
      }
      return;
    }
    final Rect rect;
    if (centerZero) {
      final mid = size.width / 2;
      final len = f.abs() * mid;
      rect = f > 0
          ? Rect.fromLTWH(mid, 0, len, size.height)
          : Rect.fromLTWH(mid - len, 0, len, size.height);
    } else {
      rect = Rect.fromLTWH(0, 0, f.clamp(0, 1) * size.width, size.height);
    }
    final c = f < 0 ? negativeColor : color;
    canvas.drawRect(
      rect.inflate(3),
      Paint()..color = c.withValues(alpha: 0.14),
    );
    canvas.drawRRect(RRect.fromRectAndRadius(rect, r), Paint()..color = c);
    if (centerZero) {
      canvas.drawRect(
        Rect.fromLTWH(size.width / 2 - 1, 0, 2, size.height),
        Paint()..color = DashColors.ash,
      );
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.f != f ||
      old.color != color ||
      old.centerZero != centerZero ||
      old.negativeColor != negativeColor;
}

/// One range figure and one caption. Which figure it is (the scooter's own
/// or the one learned from past rides) is not the rider's problem at a
/// glance; a tap shows the scooter's estimate in its place, at its size
/// (`RangePeek`, as on every theme).
class _RangeDisplay extends ConsumerWidget {
  const _RangeDisplay({
    required this.range,
    this.staleKm,
    required this.useMiles,
    required this.theme,
  });
  final RangeReadout range;

  /// The last range seen, shown dimmed while [range] has none.
  final int? staleKm;
  final bool useMiles;
  final DashTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The scooter's figure in the learned one's place, at its size: drawn
    // smaller in the same box it was unreadable, and under the caption it
    // ran into the page dots (owner, 2026-12-01).
    final peeking = ref.watch(rangePeekProvider) && range.kind == RangeKind.trueRange;
    final stockKm = ref.watch(trueRangeProvider.select((t) => t.stockRangeKm));
    final stale = range.km == null ? staleKm : null;
    final km = peeking ? stockKm : range.shownKm;
    final limp = range.kind == RangeKind.limp;
    final valueStyle = DashText.value(
      52,
      // Critical, as the limp mode alert and the lock screen.
      color: limp
          ? theme.critical
          : !peeking && (range.approx || stale != null)
          ? theme.ash
          : theme.bone,
    );

    return GestureDetector(
      key: const ValueKey('range'),
      behavior: HitTestBehavior.opaque,
      onTap: ref.read(rangePeekProvider.notifier).tap,
      child: Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              if (km == null && stale != null)
                Text(
                  '${toDisplayDistance(stale, useMiles)}',
                  key: const ValueKey('range-stale'),
                  style: valueStyle,
                )
              else if (km == null)
                Text(
                  '—',
                  key: const ValueKey('range-unknown'),
                  style: valueStyle,
                )
              else
                AnimatedValue(
                  key: ValueKey(limp ? 'range-limp' : 'range-value'),
                  value: toDisplayDistance(km, useMiles).toDouble(),
                  style: valueStyle,
                ),
              const SizedBox(width: 8),
              Text(
                distanceUnit(useMiles),
                style: DashText.caption(24, color: theme.ash),
              ),
            ],
          ),
          Text(
            limp
                ? 'limp range'
                : peeking
                ? 'by scooter'
                : 'range',
            key: ValueKey(peeking ? 'range-peek' : 'range-caption'),
            style: DashText.caption(
              18,
              color: limp ? theme.critical : theme.ash,
            ),
          ),
        ],
      ),
    );
  }
}
