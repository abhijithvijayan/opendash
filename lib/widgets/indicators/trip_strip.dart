import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../state/format_settings.dart';
import '../../state/last_known.dart';
import '../../state/riding_lockout.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../state/trip_readout.dart';
import '../../themes/engine/core_kit.dart' show batteryAsideViewProvider;
import '../../themes/engine/readouts.dart' show BatteryAsideView;
import '../../theme/colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/typography.dart';
import '../../util/format.dart';
import '../media/now_playing_bar.dart';
import '../../theme/tokens.dart';

class TripStrip extends ConsumerWidget {
  const TripStrip({super.key});

  static const height = 72.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final odo = ref.watch(vehicleProvider.select((v) => v.odometer));
    final staleOdo = ref.watch(staleOdometerProvider);
    final trip = ref.watch(vehicleProvider.select((v) => v.tripMeter));
    final shown = ref.watch(tripViewProvider);
    final media = ref.watch(vehicleProvider.select((v) => v.mediaVisible));
    final riding = ref.watch(ridingLockoutProvider);
    // Not beside the media bar: it needs the room.
    final hint = !riding && !shown.ride && !media && ref.watch(tripHintProvider) && TripHint.neverReset(trip, odo);
    final theme = ref.watch(uiThemeProvider);
    final aside = ref.watch(batteryAsideViewProvider);
    final useMiles = ref.watch(useMilesProvider);
    final unit = distanceUnit(useMiles);

    final rest = hint
        ? Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              key: const ValueKey('trip-hint'),
              behavior: HitTestBehavior.opaque,
              onTap: ref.read(tripHintProvider.notifier).tap,
              child: SizedBox(
                height: height,
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    'Trip has never been reset',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashText.caption(20, color: theme.ash),
                  ),
                ),
              ),
            ),
          )
        : Align(
            alignment: Alignment.centerRight,
            child: AnimatedSwitcher(
              duration: DashMotion.normal,
              child: media ? const NowPlayingBar(key: ValueKey('media')) : const SizedBox.shrink(),
            ),
          );

    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(width: 72),
          _Reading(
            key: const ValueKey('odometer'),
            value: '${groupThousands(toDisplayDistance(staleOdo ?? odo, useMiles))} $unit',
            caption: 'odometer',
            theme: theme,
            stale: staleOdo != null,
          ),
          const SizedBox(width: 56),
          // A tap switches between the trip and this ride; only the mark resets.
          GestureDetector(
            key: const ValueKey('trip-key'),
            behavior: HitTestBehavior.opaque,
            onTap: ref.read(tripShowsRideProvider.notifier).toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: DashTouch.min, minHeight: height),
              child: Center(
                widthFactor: 1,
                child: _Reading(
                  value: '${shown.text} $unit',
                  caption: shown.ride ? 'this ride' : 'trip',
                  theme: theme,
                  stale: shown.value == null,
                ),
              ),
            ),
          ),
          if (!riding && !shown.ride)
            GestureDetector(
              key: const ValueKey('trip-reset'),
              behavior: HitTestBehavior.opaque,
              onTap: ref.read(tripResetProvider.notifier).open,
              child: SizedBox(
                width: DashTouch.min,
                height: height,
                child: Icon(Icons.refresh_rounded, size: 22, color: DashColors.ash),
              ),
            ),
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final gap = !riding && !shown.ride ? 16.0 : 48.0;
              // Whole in the dash's typeface at the longest figures (about 270
              // px, conformance); a wider face gives way rather than overflow.
              final room = math.min(_Aside.maxWidth, box.maxWidth - gap - 24);
              // At the right end, under the panel it stands in for.
              return Row(
                children: [
                  const SizedBox(width: 24),
                  Expanded(child: rest),
                  if (aside.shown && room >= DashTouch.min) ...[
                    SizedBox(width: gap),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: room),
                      child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _Aside(aside: aside, theme: theme, captioned: !media)),
                    ),
                  ],
                ],
              );
            }),
          ),
          const SizedBox(width: 72),
        ],
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({super.key, required this.value, required this.caption, required this.theme, this.stale = false});
  final String value;
  final String caption;
  final DashTheme theme;

  /// The last value seen, not a live one: dimmed.
  final bool stale;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(value, style: DashText.value(30, color: stale ? theme.ash : theme.bone)),
        const SizedBox(width: 10),
        Text(caption, style: DashText.caption(20, color: theme.ash)),
      ],
    );
  }
}

/// Battery and range while the panel is off its battery page.
class _Aside extends StatelessWidget {
  const _Aside({required this.aside, required this.theme, this.captioned = true});
  static const maxWidth = 300.0;
  final BatteryAsideView aside;
  final DashTheme theme;

  /// "range" after the figure; left out beside the media bar, which needs the room.
  final bool captioned;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('battery-aside'),
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(aside.socText, style: DashText.value(30, color: aside.socColorIn(theme))),
        Text(' · ', style: DashText.value(30, color: theme.ash)),
        Text('${aside.rangeText} ${aside.range.unit.toLowerCase()}', style: DashText.value(30, color: aside.rangeColorIn(theme))),
        if (captioned) ...[
          const SizedBox(width: 10),
          Text('range', style: DashText.caption(20, color: theme.ash)),
        ],
      ],
    );
  }
}
