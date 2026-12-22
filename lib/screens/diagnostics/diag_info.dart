import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/riding_lockout.dart';
import '../../theme/colors.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../widgets/overlays/card_actions.dart';
import '../../theme/typography.dart';

/// A one-line explanation of a diagnostics readout, with an optional healthy
/// range (Sola-style), revealed when the tile is tapped.
class DiagInfo {
  const DiagInfo(this.description, {this.range});
  final String description;

  /// The normal/healthy band, shown under the description when present.
  final String? range;
}

/// Descriptions keyed by a stable id passed to the tile (not the visible
/// label, which can change). Only the
/// readouts that aren't self-evident get an entry; the rest stay plain.
const diagInfo = <String, DiagInfo>{
  'capacity': DiagInfo(
    'Usable pack energy, measured over your own charges: the energy that went in, over the charge it added. The figure here that follows the pack as it ages.',
  ),
  'design-capacity': DiagInfo(
    'The charge the battery lets you use, in amp-hours, as the battery states it. The kWh beside it is OpenDash\'s estimate at a typical cell voltage. Both are less than the size the scooter is sold with, because the battery keeps a reserve at the top and bottom to protect the cells. It does not change as the pack ages. A capacity measured over your own charges takes its place after two charges of 20% or more.',
  ),
  'soh': DiagInfo(
    'The battery’s own health figure. It read 100% on every scooter checked, a pack with a weak cell among them, so it says little.',
  ),
  'spread': DiagInfo(
    'The gap between the highest and lowest cell. Small is healthy; a widening gap points to a weak or ageing cell.',
    range: 'Under 20 mV healthy · over 40 mV investigate',
  ),
  'avg': DiagInfo('The pack’s average cell voltage — roughly where every cell sits at this charge level.'),
  'balance': DiagInfo(
    'Whether the cells are even. Cells sitting at the voltage where charging stops are simply full. Flips to a red callout only if a cell climbs well past it.',
  ),
  'confidence': DiagInfo(
    'How much riding the learned True range rests on. It replaces the scooter’s own figure at 30% (20 km and 10% of charge ridden) and is shown unrounded from 70%.',
  ),
  'km-pct': DiagInfo('Distance per 1% of charge in the current mode, as True range has it.'),
  'true-range': DiagInfo('The scooter’s own range for the current mode, corrected by how far your rides went against what it predicted.'),
  'cycles': DiagInfo(
    'Charge cycles as the battery counts them. Shown only when the count fits the distance ridden: on some scooters the battery sends another number here.',
  ),
  'charge-rate': DiagInfo('How fast the pack is taking charge right now.'),
  'pdu-temp': DiagInfo(
    'The BMS power-electronics (PDU) temperature — runs hotter than the cells and has its own limit.',
    range: 'Derates near 85 °C',
  ),
  'mcu-temp': DiagInfo(
    'The motor-controller (inverter) temperature — usually the first thing to overheat and derate.',
    range: 'Derates near 84 °C',
  ),
  'motor-temp': DiagInfo('The motor winding temperature.', range: 'Derates near 147 °C'),
  'battery-temp': DiagInfo('The cell/pack temperature.', range: 'Warns near 55 °C'),
  'balancing-temp': DiagInfo(
    'Temperature of the cell-balancing resistor array, which heats while the BMS bleeds high cells.',
    range: '20–60 °C normal',
  ),
};

DiagInfo? infoFor(String? id) => id == null ? null : diagInfo[id];

/// Maps a temperature tile's label to its info id (the heatmap labels vary:
/// the mock calls the controller "Controller", the decoder "MCU").
String? tempInfoId(String label) => switch (label) {
      'PDU' => 'pdu-temp',
      'MCU' || 'Controller' => 'mcu-temp',
      'Motor' => 'motor-temp',
      'Balancing' => 'balancing-temp',
      _ => null,
    };

/// Shows a readout's one-line explanation (and healthy range, if any) in a
/// small dialog. Used by the tiles that carry an info entry.
void showDiagInfo(BuildContext context, String title, DiagInfo info) {
  // Diagnostics rides, its reading matter does not.
  if (ProviderScope.containerOf(context).read(ridingLockoutProvider)) return;
  // As every card: dimmed behind, closed by its own key only.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: DashModal.scrim(),
    builder: (dialog) => _ClosesWhenRiding(
      child: Material(
        type: MaterialType.transparency,
        child: Center(
        child: Container(
          key: const ValueKey('diag-info'),
          width: 520,
          padding: const EdgeInsets.all(DashSpace.dialogPad),
          decoration: DashModal.card(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: DashText.title(22, color: DashColors.bone)),
              const SizedBox(height: 10),
              Text(info.description, style: DashText.caption(20, color: DashColors.bone)),
              if (info.range != null) ...[
                const SizedBox(height: 10),
                Text(info.range!, style: DashText.caption(20, color: DashColors.eco)),
              ],
              const SizedBox(height: 24),
              CardActions(primary: (id: 'diag-info-close', label: 'Got it', onTap: () => Navigator.of(dialog).pop())),
            ],
          ),
        ),
      ),
      ),
    ),
  );
}

/// The only route OpenDash pushes: no overlay provider owns it, so it pops
/// itself when the lockout engages.
class _ClosesWhenRiding extends ConsumerWidget {
  const _ClosesWhenRiding({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(ridingLockoutProvider, (_, on) {
      // Not while it is already on its way out: that pop would take the
      // dashboard's own route.
      if (on && (ModalRoute.of(context)?.isCurrent ?? false)) Navigator.of(context).pop();
    });
    return child;
  }
}
