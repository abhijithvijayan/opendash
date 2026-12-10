import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../themes/engine/readouts.dart' show TripView;
import 'format_settings.dart';

final tripShowsRideProvider = NotifierProvider<TripShowsRide, bool>(TripShowsRide.new);

/// A tap on the trip, on any theme: this ride, or the trip meter. A readout,
/// not a command, so it works on the move; the rider's choice, kept.
class TripShowsRide extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.tripShowsRide, false);

  void toggle() {
    state = !state;
    uiTap('trip-key', {'shows': state ? 'ride' : 'trip'});
    PrefsService.setBool(PrefsKeys.tripShowsRide, state);
  }
}

final tripViewProvider = tripViewPrecisionProvider(1);

final tripViewPrecisionProvider = Provider.family<TripView, int>((ref, decimalPlaces) {
  final useMiles = ref.watch(useMilesProvider);
  final ride = ref.watch(tripShowsRideProvider);
  final km = ref.watch(vehicleProvider.select((v) => ride ? (v.rideDistanceKnown ? v.rideDistanceKm : null) : v.tripMeter));
  return TripView(
    ride: ride,
    value: km == null ? null : toDisplayDistanceD(km, useMiles).toStringAsFixed(decimalPlaces),
    distanceUnit: distanceUnit(useMiles).toUpperCase(),
  );
});
