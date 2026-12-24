import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/speed_over_read.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';

/// How far this scooter's speedometer reads over true speed, learned from
/// the head unit's GPS (`SpeedOverReadLearner`); 0 until learned. Only what
/// phones are told follows it: the dashboard keeps the speedometer reading.
final speedOverReadProvider = NotifierProvider<SpeedOverReadNotifier, double>(SpeedOverReadNotifier.new);

class SpeedOverReadNotifier extends Notifier<double> {
  late SpeedOverReadLearner _learner;
  String? _source;
  bool _firstFix = false;

  @override
  double build() {
    _learner = SpeedOverReadLearner(adopted: SpeedOverRead.decode(PrefsService.getString(PrefsKeys.speedOverRead, '')));
    return _learner.adopted;
  }

  /// `_gpsSource` from `GpsSpeed.kt`: whether there is a GPS to learn from.
  void source(Object? raw) {
    if (raw is! String || raw == _source) return;
    logEvent('vehicle', 'gps_speed_source', {'state': raw, 'from': ?_source, 'ratio': _round(state, 4)});
    _source = raw;
  }

  /// One GPS fix, with the dash speed when it arrived (null while the dash
  /// speed is not trusted). Never logs where the fix was.
  void note(Object? raw, int? dashKmh) {
    final s = GpsSpeedSample.fromRaw(raw);
    if (s == null) return;
    if (!_firstFix) {
      _firstFix = true;
      logEvent('vehicle', 'gps_speed_first', {
        'accuracy_m': _round(s.accuracyM, 1),
        'speed_accuracy': s.speedAccuracyKmh >= 0,
        'bearing': s.bearing >= 0,
      });
    }
    final adopted = _learner.note(s, dashKmh);
    if (adopted == null) return;
    PrefsService.setString(PrefsKeys.speedOverRead, SpeedOverRead.encode(adopted.ratio));
    logEvent('vehicle', 'speed_over_read', {
      'ratio': _round(adopted.ratio, 4),
      'previous': _round(adopted.previous, 4),
      'samples': adopted.samples,
      'spread': _round(adopted.spread, 3),
    });
    state = adopted.ratio;
  }

  static double _round(double v, int places) => double.parse(v.toStringAsFixed(places));
}
