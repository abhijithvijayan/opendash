import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A weather grid cell in tenths of a degree. Only this approximate
/// position leaves the scooter and it is never saved to disk.
typedef WeatherArea = ({int latitude, int longitude});

final weatherAreaProvider = NotifierProvider<WeatherAreaNotifier, WeatherArea?>(
  WeatherAreaNotifier.new,
);

class WeatherAreaNotifier extends Notifier<WeatherArea?> {
  @override
  WeatherArea? build() => null;

  void report(String location) {
    final parts = location.trim().split(RegExp(r'\s+'));
    if (parts.length != 2) return;
    final lat = double.tryParse(parts.first);
    final lon = double.tryParse(parts.last);
    if (lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180 ||
        (lat == 0 && lon == 0)) {
      state = null;
      return;
    }
    state = (latitude: (lat * 10).round(), longitude: (lon * 10).round());
  }
}
