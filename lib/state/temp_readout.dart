import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../themes/engine/readouts.dart' show TempPart;

/// One part's temperature in °C, null while unknown, with the scooter's own
/// limits for it: [warn] where it starts to cut power, [error] where it
/// is overheating.
typedef TempReading = ({int? c, int warn, int error});

/// A record, not a list, so a select on it rebuilds only when one changes.
typedef TempReadings = ({TempReading motor, TempReading controller, TempReading bms, TempReading pack});

TempReadings tempReadings(VehicleData v) {
  final l = v.thermalLimits;
  return (
    motor: (c: v.motorTempKnown ? v.motorTemp : null, warn: l.motorWarn, error: l.motorError),
    controller: (c: v.mcuTempKnown ? v.mcuTemp : null, warn: l.mcuWarn, error: l.mcuError),
    bms: (c: v.pduTempKnown ? v.pduTemp : null, warn: l.pduWarn, error: l.pduError),
    pack: (c: v.batteryTempKnown ? v.batteryTemp : null, warn: l.cellWarn, error: l.cellError),
  );
}

TempReading readingOf(TempReadings r, TempPart p) => switch (p) {
      TempPart.motor => r.motor,
      TempPart.controller => r.controller,
      TempPart.bms => r.bms,
      TempPart.pack => r.pack,
    };

/// Degrees a part shown for its heat must cool below where it came in
/// before the figure lets it go, and degrees another warm part must lead it
/// by to take its place: a reading that wavers by one at a boundary would
/// otherwise swap the figure's name back and forth.
const focusRelease = 3;
const focusLead = 2;

/// The part a single temperature figure follows, or null while every part
/// is cool (the figure shows the motor). Warm and hot are the heat banner's
/// own thresholds ([VehicleData.thermalWarm], [VehicleData.thermalHot]): a
/// hot part comes before a warm one, then the one furthest past (or closest
/// to) the point where the scooter cuts power. [current] is the part shown
/// now, held by [focusRelease] and [focusLead].
TempPart? heatFocus(TempReadings r, TempPart? current) {
  TempPart? best;
  var bestRank = 0, bestMargin = 0;
  for (final part in TempPart.values) {
    final x = readingOf(r, part);
    final c = x.c;
    if (c == null) continue;
    final held = part == current;
    final slack = held ? focusRelease : 0;
    final rank = c > x.error - slack ? 2 : (c > x.warn - VehicleData.thermalAdvance - slack ? 1 : 0);
    if (rank == 0) continue;
    final margin = c - x.warn + (held ? focusLead : 0);
    if (best == null || rank > bestRank || (rank == bestRank && (margin > bestMargin || (margin == bestMargin && held)))) {
      best = part;
      bestRank = rank;
      bestMargin = margin;
    }
  }
  return best;
}

final heatFocusProvider = NotifierProvider<HeatFocus, TempPart?>(HeatFocus.new);

class HeatFocus extends Notifier<TempPart?> {
  @override
  TempPart? build() {
    ref.listen(vehicleProvider.select(tempReadings), (_, r) {
      final next = heatFocus(r, state);
      if (next == state) return;
      logEvent('dash', 'temp_focus', {'part': next?.name, 'was': state?.name});
      state = next;
    });
    return heatFocus(tempReadings(ref.read(vehicleProvider)), null);
  }
}

final tempsAllProvider = NotifierProvider<TempsAll, bool>(TempsAll.new);

/// A tap on the temperature, on any theme: all four parts, or the one.
/// The rider's choice, kept, never timed out.
class TempsAll extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.tempsAll, false);

  void toggle() {
    uiTap(state ? 'temps-one' : 'temps-all');
    state = !state;
    PrefsService.setBool(PrefsKeys.tempsAll, state);
  }
}
