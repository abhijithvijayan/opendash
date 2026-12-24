import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/speed_over_read.dart';

/// A steady ride at [dash] km/h on the speedometer and [dash] / [ratio]
/// true, one fix a second from [startMs], with a little GPS noise.
List<(GpsSpeedSample, int)> steady(
  int dash,
  double ratio, {
  int seconds = 120,
  int startMs = 0,
  double accuracy = 4,
  double sacc = 0.5,
  double bearing = 90,
  double turnPerSecond = 0,
  int stepMs = 1000,
}) {
  final noise = math.Random(dash);
  return [
    for (var i = 0; i < seconds; i++)
      (
        GpsSpeedSample(
          kmh: dash / ratio + (noise.nextDouble() - 0.5) * 0.6,
          atMs: startMs + i * stepMs,
          accuracyM: accuracy,
          speedAccuracyKmh: sacc,
          bearing: (bearing + i * turnPerSecond) % 360,
        ),
        dash,
      ),
  ];
}

SpeedOverRead? feed(SpeedOverReadLearner l, List<(GpsSpeedSample, int?)> ride) {
  SpeedOverRead? last;
  for (final (s, d) in ride) {
    last = l.note(s, d) ?? last;
  }
  return last;
}

void main() {
  test('a steady ride teaches the over-read once there are enough samples', () {
    final l = SpeedOverReadLearner();
    expect(feed(l, steady(40, 1.10, seconds: 40)), isNull, reason: 'too few samples');
    expect(l.adopted, 0);
    final found = feed(l, steady(40, 1.10, seconds: 60, startMs: 40000));
    expect(found, isNotNull);
    expect(found!.ratio, closeTo(1.10, 0.02));
    expect(found.samples, greaterThanOrEqualTo(SpeedOverReadLearner.minSamples));
    expect(l.adopted, found.ratio);
  });

  test('slow riding teaches nothing', () {
    final l = SpeedOverReadLearner();
    expect(feed(l, steady(12, 1.10, seconds: 300)), isNull);
    expect(l.samples, 0);
  });

  test('a poor fix teaches nothing', () {
    final l = SpeedOverReadLearner();
    expect(feed(l, steady(40, 1.10, seconds: 300, accuracy: 40)), isNull);
    expect(feed(l, steady(40, 1.10, seconds: 300, accuracy: -1)), isNull, reason: 'no accuracy given');
    expect(feed(l, steady(40, 1.10, seconds: 300, sacc: 5)), isNull);
    expect(l.samples, 0);
  });

  test('an untrusted dash speed teaches nothing', () {
    final l = SpeedOverReadLearner();
    expect(feed(l, [for (final (s, _) in steady(40, 1.10, seconds: 300)) (s, null)]), isNull);
    expect(l.samples, 0);
  });

  test('turning teaches nothing', () {
    final l = SpeedOverReadLearner();
    expect(feed(l, steady(40, 1.10, seconds: 300, turnPerSecond: 8)), isNull);
    expect(l.samples, 0);
  });

  test('speeding up or slowing down teaches nothing', () {
    final l = SpeedOverReadLearner();
    final ride = [
      for (var i = 0; i < 300; i++)
        (GpsSpeedSample(kmh: 20 + (i % 30).toDouble(), atMs: i * 1000, accuracyM: 4), (22 + (i % 30) * 1.1).round()),
    ];
    expect(feed(l, ride), isNull);
    expect(l.samples, 0);
  });

  test('fixes too far apart teach nothing', () {
    final l = SpeedOverReadLearner();
    expect(feed(l, steady(40, 1.10, seconds: 300, stepMs: 2000)), isNull);
    expect(l.samples, 0);
  });

  test('a repeated fix counts once', () {
    final l = SpeedOverReadLearner();
    final one = steady(40, 1.10, seconds: 10);
    feed(l, [...one, ...one]);
    expect(l.samples, lessThanOrEqualTo(10));
  });

  test('noisy pairs do not settle', () {
    final l = SpeedOverReadLearner();
    final noise = math.Random(1);
    final ride = <(GpsSpeedSample, int)>[];
    var t = 0;
    for (var block = 0; block < 60; block++) {
      // Each block steady, but the ratio jumps between blocks.
      final ratio = 0.9 + noise.nextDouble() * 0.5;
      for (var i = 0; i < 6; i++) {
        ride.add((GpsSpeedSample(kmh: 40 / ratio, atMs: t, accuracyM: 4), 40));
        t += 1000;
      }
      t += 5000;
    }
    expect(feed(l, ride), isNull);
    expect(l.adopted, 0);
  });

  test('a ratio outside the sane band is clamped', () {
    final high = SpeedOverReadLearner();
    expect(feed(high, steady(50, 1.40, seconds: 200))!.ratio, SpeedOverReadLearner.maxRatio);
    final low = SpeedOverReadLearner();
    expect(feed(low, steady(40, 0.90, seconds: 200))!.ratio, SpeedOverReadLearner.minRatio);
  });

  test('an adopted ratio moves only for a real change', () {
    final l = SpeedOverReadLearner(adopted: 1.10);
    expect(feed(l, steady(40, 1.11, seconds: 200)), isNull, reason: 'within the noise');
    final l2 = SpeedOverReadLearner(adopted: 1.10);
    final moved = feed(l2, steady(40, 1.18, seconds: 400));
    expect(moved!.ratio, closeTo(1.18, 0.02));
    expect(moved.previous, 1.10);
  });

  test('stored with a schema, and only a sane value comes back', () {
    expect(SpeedOverRead.decode(SpeedOverRead.encode(1.12)), 1.12);
    expect(SpeedOverRead.decode(''), 0);
    expect(SpeedOverRead.decode('0|1.12'), 0);
    expect(SpeedOverRead.decode('1|3.0'), 0);
    expect(SpeedOverRead.decode('1|nope'), 0);
  });

  test('phones get the dash reading until learned, true speed after', () {
    expect(SpeedOverRead.trueKmh(44, 0), 44.0);
    expect(SpeedOverRead.trueKmh(44, 1.10), 40.0);
    expect(SpeedOverRead.trueKmh(0, 1.10), 0.0);
  });

  test('a sample carries no position', () {
    final s = GpsSpeedSample.fromRaw({'kmh': 36.0, 'acc': 3.0, 'sacc': -1.0, 'brg': 12.0, 'ms': 5});
    expect(s!.kmh, 36.0);
    expect(s.speedAccuracyKmh, -1);
    expect(GpsSpeedSample.fromRaw({'kmh': -1, 'ms': 5}), isNull);
    expect(GpsSpeedSample.fromRaw({'acc': 3.0}), isNull);
  });
}
