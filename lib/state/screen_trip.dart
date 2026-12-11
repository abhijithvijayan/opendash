import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/prefs_service.dart';
import 'screen_state.dart';

typedef _Meters = ({int? odometer, double? ride, int? wholeKm});

_Meters _meters(VehicleData v) => (
  odometer: v.odometerM > 0 ? v.odometerM : null,
  ride: v.rideDistanceKnown ? v.rideDistanceKm * 1000 : null,
  wholeKm: v.hhmisKnown && (!v.hhmisBacked || v.odometer > 0)
      ? v.odometer
      : null,
);

/// Distance in metres during the current display session. The last trip
/// remains saved while the display is off. Turning it on starts a new trip.
final screenTripProvider = NotifierProvider<ScreenTrip, double?>(
  ScreenTrip.new,
);

class ScreenTrip extends Notifier<double?> {
  _Meters? _previous;

  @override
  double? build() {
    final active = ref.read(dashboardDisplayOnProvider);
    final meters = ref.read(vehicleProvider.select(_meters));
    _previous = active ? meters : null;

    ref.listen(headUnitDisplayProvider, (_, isOn) {
      if (!isOn) _finish();
    });
    ref.listen(dashboardDisplayOnProvider, (_, isOn) {
      if (isOn) {
        final meters = ref.read(vehicleProvider.select(_meters));
        _previous = meters;
        state = _hasReading(meters) ? 0 : null;
      } else {
        _finish();
      }
    });

    ref.listen(vehicleProvider.select(_meters), (_, next) => _observe(next));

    if (active) return _hasReading(meters) ? 0 : null;
    return PrefsService.has(PrefsKeys.lastScreenTripMeters)
        ? PrefsService.getDouble(PrefsKeys.lastScreenTripMeters, 0)
        : null;
  }

  void _finish() {
    if (_previous == null) return;
    _observe(ref.read(vehicleProvider.select(_meters)));
    _previous = null;
    if (state case final travelled? when travelled > 0) {
      PrefsService.setDouble(PrefsKeys.lastScreenTripMeters, travelled);
    }
  }

  void _observe(_Meters next) {
    final previous = _previous;
    if (previous == null) return;
    _previous = next;
    if (!_hasReading(next)) return;
    // CAN is the precise odometer. Before it is known, use the scooter's
    // ride counter or its whole-kilometre odometer. A reset is a new
    // baseline, never negative distance or distance from before wake.
    final delta =
        _delta(previous.odometer, next.odometer) ??
        _delta(previous.ride, next.ride) ??
        (_delta(previous.wholeKm, next.wholeKm) ?? 0) * 1000;
    state = (state ?? 0) + delta;
  }

  static bool _hasReading(_Meters meters) =>
      meters.odometer != null || meters.ride != null || meters.wholeKm != null;

  static double? _delta(num? before, num? after) =>
      before != null && after != null && after >= before
      ? (after - before).toDouble()
      : null;
}
