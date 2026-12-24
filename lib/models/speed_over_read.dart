import 'dart:math' as math;

/// One fix of the head unit's GPS as `GpsSpeed.kt` sends it (`_gpsSpeed`):
/// the speed and how good it is, never where. -1 is "not given".
class GpsSpeedSample {
  const GpsSpeedSample({required this.kmh, required this.atMs, this.accuracyM = -1, this.speedAccuracyKmh = -1, this.bearing = -1});

  final double kmh;

  /// When the fix was taken, on the device's monotonic clock.
  final int atMs;
  final double accuracyM;
  final double speedAccuracyKmh;
  final double bearing;

  static GpsSpeedSample? fromRaw(Object? raw) {
    if (raw is! Map) return null;
    double d(String k) => (raw[k] is num) ? (raw[k] as num).toDouble() : -1;
    final kmh = raw['kmh'];
    final ms = raw['ms'];
    if (kmh is! num || ms is! num || !kmh.isFinite || kmh < 0) return null;
    return GpsSpeedSample(kmh: kmh.toDouble(), atMs: ms.toInt(), accuracyM: d('acc'), speedAccuracyKmh: d('sacc'), bearing: d('brg'));
  }
}

/// Learns how far this scooter's speedometer reads over its true speed,
/// from its own GPS: dash speed / GPS speed. A two-wheeler's speedometer
/// may not read under, so it reads over by an amount that belongs to the
/// scooter (its wheel, its profile), never a constant.
///
/// Only steady riding teaches: a good fix, both speeds above [minKmh], the
/// GPS speed and the dash speed each within [steadyKmh] over the last
/// [steadyFor], fixes no more than [maxGap] apart, and the heading within
/// [maxTurnDeg] where the fix has one. A ratio is adopted from [minSamples]
/// samples as their median, only when their interquartile range is within
/// [maxSpread] of it, and kept within [minRatio]..[maxRatio].
class SpeedOverReadLearner {
  SpeedOverReadLearner({this.adopted = 0});

  /// The ratio in use; 0 while none has been learned.
  double adopted;

  static const minKmh = 15.0;
  static const maxAccuracyM = 15.0;
  static const maxSpeedAccuracyKmh = 2.0;
  static const steadyFor = Duration(seconds: 3);
  static const steadyKmh = 2.0;
  static const maxGap = Duration(milliseconds: 1500);
  static const maxTurnDeg = 10.0;

  /// A single pair this far apart is a glitch (a tunnel, a stale fix), not
  /// a speedometer.
  static const rawMin = 0.8;
  static const rawMax = 1.5;

  static const minRatio = 0.95;
  static const maxRatio = 1.25;
  static const minSamples = 60;
  static const keep = 300;
  static const maxSpread = 0.08;
  static const assessEvery = 10;

  /// A new estimate replaces an adopted one only this far from it.
  static const readoptBeyond = 0.02;

  final _window = <(GpsSpeedSample, int)>[];
  final _ratios = <double>[];
  int _sinceAssess = 0;
  int? _lastAt;

  int get samples => _ratios.length;

  /// Folds one fix in, with the dash speed at the moment it arrived
  /// ([dashKmh], null when the dash speed is not trusted). Returns the new
  /// ratio when one is adopted, else null.
  SpeedOverRead? note(GpsSpeedSample s, int? dashKmh) {
    if (s.atMs == _lastAt) return null;
    _lastAt = s.atMs;
    final good = dashKmh != null &&
        s.accuracyM >= 0 &&
        s.accuracyM <= maxAccuracyM &&
        (s.speedAccuracyKmh < 0 || s.speedAccuracyKmh <= maxSpeedAccuracyKmh);
    if (!good) {
      _window.clear();
      return null;
    }
    if (_window.isNotEmpty && s.atMs - _window.last.$1.atMs > maxGap.inMilliseconds) _window.clear();
    _window.add((s, dashKmh));
    while (_window.length > 1 && s.atMs - _window[1].$1.atMs >= steadyFor.inMilliseconds) {
      _window.removeAt(0);
    }
    if (s.atMs - _window.first.$1.atMs < steadyFor.inMilliseconds) return null;
    if (!_steady()) return null;
    if (s.kmh < minKmh || dashKmh < minKmh) return null;
    final raw = dashKmh / s.kmh;
    if (raw < rawMin || raw > rawMax) return null;
    _ratios.add(raw);
    if (_ratios.length > keep) _ratios.removeAt(0);
    if (++_sinceAssess < assessEvery) return null;
    _sinceAssess = 0;
    final found = assess();
    if (found == null) return null;
    if (adopted > 0 && (found.ratio - adopted).abs() <= readoptBeyond) return null;
    final previous = adopted;
    adopted = found.ratio;
    return found.withPrevious(previous);
  }

  bool _steady() {
    final gps = [for (final (s, _) in _window) s.kmh];
    final dash = [for (final (_, d) in _window) d];
    if (gps.reduce(math.max) - gps.reduce(math.min) > steadyKmh) return false;
    if (dash.reduce(math.max) - dash.reduce(math.min) > steadyKmh) return false;
    final bearings = [for (final (s, _) in _window) s.bearing];
    if (bearings.every((b) => b >= 0)) {
      for (final b in bearings) {
        final diff = ((b - bearings.first + 540) % 360 - 180).abs();
        if (diff > maxTurnDeg) return false;
      }
    }
    return true;
  }

  /// The estimate the samples so far support, or null.
  SpeedOverRead? assess() {
    if (_ratios.length < minSamples) return null;
    final sorted = [..._ratios]..sort();
    final median = _at(sorted, 0.5);
    final spread = (_at(sorted, 0.75) - _at(sorted, 0.25)) / median;
    if (spread > maxSpread) return null;
    return SpeedOverRead(median.clamp(minRatio, maxRatio).toDouble(), sorted.length, spread);
  }

  static double _at(List<double> sorted, double q) => sorted[((sorted.length - 1) * q).round()];
}

class SpeedOverRead {
  const SpeedOverRead(this.ratio, this.samples, this.spread, [this.previous = 0]);
  final double ratio;
  final int samples;
  final double spread;
  final double previous;

  SpeedOverRead withPrevious(double p) => SpeedOverRead(ratio, samples, spread, p);

  /// What a phone is told for [dashKmh]: true speed once a ratio is
  /// learned, the dash reading until then.
  static double trueKmh(int dashKmh, double ratio) =>
      ratio > 0 ? (dashKmh / ratio * 10).round() / 10 : dashKmh.toDouble();

  static const _schema = 1;
  static String encode(double ratio) => '$_schema|$ratio';
  static double decode(String raw) {
    final p = raw.split('|');
    if (p.length != 2 || p[0] != '$_schema') return 0;
    final r = double.tryParse(p[1]) ?? 0;
    return r.isFinite && r >= SpeedOverReadLearner.minRatio && r <= SpeedOverReadLearner.maxRatio ? r : 0;
  }
}
