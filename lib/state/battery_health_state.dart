import 'rider_state.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/battery_health.dart';
import '../models/battery_diagnostics.dart';
import '../models/vehicle_data.dart';
import '../providers/battery_diagnostics_provider.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/ride_tracker.dart';
import '../services/trusted_clock.dart';
import 'screen_state.dart';

final batteryHealthProvider =
    NotifierProvider<BatteryHealthNotifier, BatteryHealthState>(BatteryHealthNotifier.new);

class BatteryHealthState {
  const BatteryHealthState({
    this.segments = const [],
    this.snapshots = const [],
    this.latestRawSoc = 0,
    this.cellWarning,
    this.rangeBasis = const {},
  });

  final List<RideSegment> segments;
  final List<BatteryHealthSnapshot> snapshots;
  final double latestRawSoc;
  final CellWarning? cellWarning;

  /// The scooter's km per percent last seen while riding, by
  /// [rangeBasisKey]: see [BatteryHealthNotifier.estimateRange].
  final Map<int, double> rangeBasis;

  BatteryHealthState copyWith({
    List<RideSegment>? segments,
    List<BatteryHealthSnapshot>? snapshots,
    double? latestRawSoc,
    CellWarning? Function()? cellWarning,
    Map<int, double>? rangeBasis,
  }) {
    return BatteryHealthState(
      segments: segments ?? this.segments,
      snapshots: snapshots ?? this.snapshots,
      latestRawSoc: latestRawSoc ?? this.latestRawSoc,
      cellWarning: cellWarning != null ? cellWarning() : this.cellWarning,
      rangeBasis: rangeBasis ?? this.rangeBasis,
    );
  }
}

class BatteryHealthNotifier extends Notifier<BatteryHealthState> {
  Timer? _sampleTimer;
  bool _wasRiding = false;
  double _rideStartSoc = 0;
  int _rideStartOdometer = 0;
  int _rideStartOdometerM = 0;
  int _rideModeIndex = 2;
  final Map<int, int> _rideModeTicks = {};
  double _rideTempSum = 0;
  int _rideTempCount = 0;
  double _rideStockSum = 0;
  int _rideStockCount = 0;

  static const maxSegments = 20;
  static const sampleInterval = Duration(seconds: 5);

  /// Stored segments whose ends are closer than this, with odometer and SOC
  /// carrying on from one to the next, are pieces of one ride.
  static const mergeWithin = Duration(minutes: 10);

  /// The shortest ride kept when its distance is measured in metres.
  static const minMeasuredKm = 0.5;

  /// The riding the learned range has to rest on before it replaces the
  /// scooter's: a 1 km / 1 % segment is off by about half either way from
  /// SOC rounding alone, and three of them once decided the figure.
  static const minEvidenceKm = 20.0;
  static const minEvidenceSoc = 10.0;

  /// A segment's achieved / predicted ratio counts within this band. Load,
  /// tyres, weather or an aged pack move a rider tens of percent from the
  /// scooter's estimate; the short segments in a rider's log read 0.58 and
  /// 1.66. So no ride can halve or double the figure, and the learned range
  /// stays within 30 % of the scooter's.
  static const minRangeRatio = 0.7;
  static const maxRangeRatio = 1.3;

  /// How much riding a mode needs before its own ratio outweighs the ratio
  /// over every mode, in the weight [estimateRange] gives a segment (its
  /// km, scaled down with age). A mode ridden for a km or two reads mostly
  /// the overall ratio; one ridden for tens of km mostly its own. A
  /// statistical choice, not a number about any scooter.
  static const modeShrinkKm = 10.0;

  @override
  BatteryHealthState build() {
    ref.onDispose(() => _sampleTimer?.cancel());
    _sampleTimer = Timer.periodic(sampleInterval, (_) => _tick());
    // A segment is a ride as the RideTracker brackets it. Closing one each
    // time speed fell to 0 cut one ride (11.2 km, one
    // junction after another) into 7 + 1 + 3 km and dropped the rest, and
    // three rides counted as five towards the confidence figure.
    ref.listen(rideActiveProvider, (_, riding) => riding ? _onRideStart() : _onRideEnd(), fireImmediately: true);
    ref.listen(vehicleProvider.select(_basisSample), (_, _) => _sampleBasis());
    ref.listen(screenStateProvider, (_, _) => _sampleBasis());
    // What True Range learned is the rider's (`RiderPrefs`): another rider
    // unlocking brings theirs.
    ref.listen(riderEpochProvider, (_, _) {
      final saved = _loadSegments();
      state = state.copyWith(segments: saved.isNotEmpty || useAidlVehicle ? saved : _mockSeedSegments(), rangeBasis: _loadBasis());
    });
    // Do not seed 8 invented rides on Android. Real
    // segments build up as the rider rides and are kept across restarts.
    // Until they cover the evidence floor, estimateRange leaves the
    // scooter's own range in place.
    final saved = _loadSegments();
    if (saved.isNotEmpty) logEvent('range', 'segments_loaded', {'count': saved.length});
    return BatteryHealthState(
      segments: saved.isNotEmpty || useAidlVehicle ? saved : _mockSeedSegments(),
      rangeBasis: _loadBasis(),
    );
  }

  static Map<int, double> _loadBasis() {
    try {
      final json = jsonDecode(PrefsService.getString(PrefsKeys.rangeBasis, '{}'));
      if (json is! Map) return const {};
      return {for (final e in json.entries) int.parse(e.key as String): (e.value as num).toDouble()};
    } catch (_) {
      return const {};
    }
  }

  static (int, double?) _basisSample(VehicleData v) {
    final stock = scooterRangeKm(v);
    final soc = v.rawBatterySoc > 0 ? v.rawBatterySoc : v.batterySoc.toDouble();
    final moving = v.vehicleState == VehicleState.riding && v.rangeKnown && stock > 0 && soc > 0;
    return (rangeBasisKey(v), moving ? stock / soc : null);
  }

  /// Only while the screen says riding (the lockout's view, not one speed
  /// reading) and the scooter says it moves: its figure then is the one
  /// the segments' ratios were learned against.
  void _sampleBasis() {
    final (key, kmPerPercent) = _basisSample(ref.read(vehicleProvider));
    if (kmPerPercent == null || ref.read(screenStateProvider) != ScreenState.riding) return;
    if (state.rangeBasis[key] == kmPerPercent) return;
    state = state.copyWith(rangeBasis: {...state.rangeBasis, key: kmPerPercent});
  }

  static List<RideSegment> _loadSegments() {
    final raw = PrefsService.getString(PrefsKeys.rideSegments, '');
    if (raw.isEmpty) return const [];
    try {
      final json = jsonDecode(raw);
      if (json is! List) return const [];
      final stored = [for (final j in json) RideSegment.fromJson(j as Map<String, dynamic>)];
      final out = mergeSplitSegments(stored);
      if (out.length != stored.length) logEvent('range', 'segments_merged', {'from': stored.length, 'to': out.length});
      return out.length > maxSegments ? out.sublist(out.length - maxSegments) : out;
    } catch (_) {
      // Malformed JSON or a wrong-typed field (fromJson casts): start empty
      // rather than estimate from half a history.
      return const [];
    }
  }

  /// Joins the pieces a ride was stored in by builds that closed a segment
  /// at every stop. The join spans any piece that was too short to store:
  /// its distance and its SOC both fall inside the gap.
  static List<RideSegment> mergeSplitSegments(List<RideSegment> segments) {
    final out = <RideSegment>[];
    for (final s in segments) {
      final p = out.isEmpty ? null : out.last;
      final odoGap = p == null ? -1 : s.startOdometer - p.endOdometer;
      final socGap = p == null ? 0.0 : p.endSoc - s.startSoc;
      if (p == null ||
          odoGap < 0 ||
          odoGap > 1 ||
          socGap < -0.5 ||
          socGap > 2 ||
          s.timestamp < p.timestamp ||
          s.timestamp - p.timestamp > mergeWithin.inSeconds) {
        out.add(s);
        continue;
      }
      final km = p.distanceKm + s.distanceKm;
      out.last = RideSegment(
        startSoc: p.startSoc,
        endSoc: s.endSoc,
        startOdometer: p.startOdometer,
        endOdometer: s.endOdometer,
        driveMode: s.distanceKm > p.distanceKm ? s.driveMode : p.driveMode,
        avgTempC: km > 0 ? (p.avgTempC * p.distanceKm + s.avgTempC * s.distanceKm) / km : p.avgTempC,
        timestamp: s.timestamp,
        distanceM: p.distanceM != null && s.distanceM != null ? p.distanceM! + s.distanceM! : null,
        stockKmPerPercent: p.stockKmPerPercent != null && s.stockKmPerPercent != null && km > 0
            ? (p.stockKmPerPercent! * p.distanceKm + s.stockKmPerPercent! * s.distanceKm) / km
            : null,
      );
    }
    return out;
  }

  static List<RideSegment> _mockSeedSegments() {
    // Distances are kilometres, not metres.
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    const day = 86400;
    return [
      RideSegment(startSoc: 95.0, endSoc: 81.5, startOdometer: 10200, endOdometer: 10200 + 20, driveMode: 6, avgTempC: 29, timestamp: now - day * 8, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.eco]),
      RideSegment(startSoc: 88.0, endSoc: 76.2, startOdometer: 10700, endOdometer: 10700 + 17, driveMode: 6, avgTempC: 31, timestamp: now - day * 7, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.eco]),
      RideSegment(startSoc: 90.0, endSoc: 78.5, startOdometer: 11000, endOdometer: 11000 + 10, driveMode: 2, avgTempC: 32, timestamp: now - day * 6, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.normal]),
      RideSegment(startSoc: 82.0, endSoc: 71.8, startOdometer: 11200, endOdometer: 11200 + 9, driveMode: 2, avgTempC: 33, timestamp: now - day * 5, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.normal]),
      RideSegment(startSoc: 78.0, endSoc: 67.2, startOdometer: 11500, endOdometer: 11500 + 8, driveMode: 3, avgTempC: 34, timestamp: now - day * 4, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.sport]),
      RideSegment(startSoc: 85.0, endSoc: 73.5, startOdometer: 11800, endOdometer: 11800 + 8, driveMode: 3, avgTempC: 32, timestamp: now - day * 3, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.sport]),
      RideSegment(startSoc: 72.0, endSoc: 63.8, startOdometer: 12000, endOdometer: 12000 + 5, driveMode: 7, avgTempC: 35, timestamp: now - day * 2, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.hyper]),
      RideSegment(startSoc: 90.0, endSoc: 82.1, startOdometer: 12100, endOdometer: 12100 + 4, driveMode: 7, avgTempC: 33, timestamp: now - day * 1, stockKmPerPercent: VehicleNotifier.kmPerPercent[DriveMode.hyper]),
    ];
  }

  void seedSegments(List<RideSegment> segments) {
    state = state.copyWith(segments: segments);
  }

  void _tick() {
    final v = ref.read(vehicleProvider);
    final d = ref.read(batteryDiagnosticsProvider);
    final rawSoc = v.rawBatterySoc > 0 ? v.rawBatterySoc : v.batterySoc.toDouble();

    state = state.copyWith(latestRawSoc: rawSoc);

    // Cell frames arrive every ~15 s, so early in a ride min/max/spread would
    // be computed from a few cells; such a snapshot would read as a pack
    // that looks healthier (or worse) than it is.
    final cellsComplete = d.cells.isNotEmpty && d.cells.every((c) => c.state != CellState.missing);
    if (v.speed > 0) {
      _rideTempSum += v.batteryTemp;
      _rideTempCount++;
      _rideModeIndex = driveModeIndex(v.driveMode);
      _rideModeTicks[_rideModeIndex] = (_rideModeTicks[_rideModeIndex] ?? 0) + 1;
      _sampleStock(v, rawSoc);
    }
    if (v.speed > 0 && cellsComplete) {
      final snap = BatteryHealthSnapshot(
        timestamp: TrustedClock.now().millisecondsSinceEpoch ~/ 1000,
        soc: v.batterySoc,
        rawSoc: rawSoc,
        odometer: v.odometer,
        cellMin: d.cellMinV ?? 0,
        cellMax: d.cellMaxV ?? 0,
        cellSpreadMv: d.cellSpreadMv ?? 0,
        packVoltage: d.packVoltage ?? 0,
        currentA: d.batteryCurrent ?? 0,
        tempC: v.batteryTemp.toDouble(),
        driveMode: _rideModeIndex,
        lowestCell: _findWeakCell(d),
      );
      final snaps = [...state.snapshots, snap];
      if (snaps.length > 100) snaps.removeRange(0, snaps.length - 100);
      state = state.copyWith(snapshots: snaps);
    }

    _updateCellWarning(v, d);
  }

  /// The resting gap between the strongest and the weakest cell worth a
  /// line on the battery page. A healthy pack rests within a few tens of
  /// millivolts; the test scooter's, with its known weak cell 3, rests 240 to
  /// 320 mV apart. A resting gap is a fact about the pack, there all day:
  /// it is not what the status bar warns about.
  // TODO(weak-cell): this and the constants below were tuned on one pack (cell 3 of the test scooter's). A per-amp rule
  // would carry to other packs; it needs data from more than one.
  static const driftSpreadMv = 60.0;

  /// What the status bar warns about is the weak cell giving way under
  /// load, while it is happening: the gap opening this much wider than it
  /// is at rest. The test scooter's pack once went from 300 mV at rest to
  /// 442 mV at 113 A, and stayed within 25 mV of rest at half that draw. No
  /// cell voltage is compared with a fixed number anywhere: where a pack
  /// cuts out differs (packs are seen at 2.8 V a cell in normal use), and
  /// that is the battery's to say (`VehicleData.batteryAtLimit`).
  static const strainExtraMv = 100.0;

  /// "At rest": under this much current either way.
  static const restCurrentA = 10.0;

  /// The resting gap is not learned below this charge: near empty the
  /// cells of any pack pull apart.
  static const cellJudgeMinSoc = 20;

  /// A resting gap has to hold for this many samples in a row before it
  /// is believed (one sample every [sampleInterval]).
  static const cellSettleReadings = 2;

  /// The warning stays for this many samples after the last strained one,
  /// so it does not blink with each burst of throttle, and then goes.
  static const strainHoldReadings = 4;

  bool? _restDrift;
  int _restReadings = 0;
  double? _restSpreadMv;
  CellWarning? _rest;
  CellWarning? _strain;
  int _strainLeft = 0;

  void _updateCellWarning(VehicleData v, BatteryDiagnostics d) {
    final cellMin = d.cellMinV;
    final spread = d.cellSpreadMv;
    final current = d.batteryCurrent;
    if (cellMin == null || spread == null || current == null) {
      if (state.cellWarning != null) state = state.copyWith(cellWarning: () => null);
      _strain = null;
      _strainLeft = 0;
      return;
    }
    final before = state.cellWarning?.severity;
    if (current.abs() <= restCurrentA) {
      // At rest: learn the resting gap; a strain that has passed runs out.
      if (v.batterySoc >= cellJudgeMinSoc) {
        final drift = spread >= driftSpreadMv;
        if (drift != _restDrift) {
          _restDrift = drift;
          _restReadings = 0;
        }
        if (++_restReadings >= cellSettleReadings) {
          _restSpreadMv = spread;
          _rest = drift
              ? CellWarning(weakCellIndex: _findWeakCell(d), cellMinV: cellMin, spreadMv: spread, severity: CellWarningSeverity.advisory)
              : null;
        }
      }
      if (_strainLeft > 0) _strainLeft--;
    } else if (v.power > 0) {
      // The motor is drawing: is the weak cell falling away from the rest?
      // (Not while charging or regenerating, when the gap moves for other
      // reasons. By the motor's power, not the current's sign.)
      final rest = _restSpreadMv;
      if (rest != null && spread - rest >= strainExtraMv) {
        _strain = CellWarning(weakCellIndex: _findWeakCell(d), cellMinV: cellMin, spreadMv: spread, severity: CellWarningSeverity.warning);
        _strainLeft = strainHoldReadings;
      } else if (_strainLeft > 0) {
        _strainLeft--;
      }
    }
    final shown = _strainLeft > 0 ? _strain : _rest;
    if (shown?.severity != before || shown?.weakCellIndex != state.cellWarning?.weakCellIndex) {
      if (shown?.severity != before) {
        logEvent('battery', 'cell_warning', {
          'level': shown?.severity.name,
          'cell': shown?.weakCellIndex,
          'spread_mv': spread.round(),
          'rest_mv': _restSpreadMv?.round(),
          'current_a': current.round(),
          'soc': v.batterySoc,
        });
      }
      state = state.copyWith(cellWarning: () => shown);
    }
  }

  int _findWeakCell(BatteryDiagnostics d) {
    if (d.cells.isEmpty) return 0;
    var minV = double.infinity;
    var idx = 1;
    for (final c in d.cells) {
      if (c.voltage > 0 && c.voltage < minV) {
        minV = c.voltage;
        idx = c.index;
      }
    }
    return idx;
  }

  void _onRideStart() {
    final v = ref.read(vehicleProvider);
    _wasRiding = true;
    _rideStartSoc = v.rawBatterySoc > 0 ? v.rawBatterySoc : v.batterySoc.toDouble();
    _rideStartOdometer = v.odometer;
    _rideStartOdometerM = v.odometerM;
    _rideModeIndex = driveModeIndex(v.driveMode);
    _rideModeTicks.clear();
    _rideTempSum = 0;
    _rideTempCount = 0;
    _rideStockSum = 0;
    _rideStockCount = 0;
    _sampleStock(v, _rideStartSoc);
  }

  /// What the scooter predicts per percent right now, in the SOC the segment
  /// is measured in and for whichever mode is in use: a ride that crosses
  /// modes is compared with what the scooter predicted for each.
  void _sampleStock(VehicleData v, double soc) {
    final stock = scooterRangeKm(v);
    if (!v.rangeKnown || stock <= 0 || soc <= 0) return;
    _rideStockSum += stock / soc;
    _rideStockCount++;
  }

  /// The mode most of the ride's moving time was spent in; a whole ride
  /// often crosses modes and the estimate weights by this.
  int _rideMode() {
    var best = _rideModeIndex;
    var most = 0;
    _rideModeTicks.forEach((mode, ticks) {
      if (ticks > most) {
        best = mode;
        most = ticks;
      }
    });
    return best;
  }

  void _onRideEnd() {
    if (!_wasRiding) return;
    _wasRiding = false;
    // One number per mode, written once a ride: nothing that grows.
    if (state.rangeBasis.isNotEmpty) {
      PrefsService.setString(PrefsKeys.rangeBasis, jsonEncode({for (final e in state.rangeBasis.entries) '${e.key}': e.value}));
    }
    final v = ref.read(vehicleProvider);
    final endSoc = v.rawBatterySoc > 0 ? v.rawBatterySoc : v.batterySoc.toDouble();
    final socUsed = _rideStartSoc - endSoc;
    // The CAN odometer in metres when both ends had it; otherwise HHMIS's
    // whole km, where a ride under 1 km cannot be
    // told from none.
    final measured = _rideStartOdometerM > 0 && v.odometerM >= _rideStartOdometerM;
    final distanceM = measured ? v.odometerM - _rideStartOdometerM : null;
    final distanceKm = distanceM != null ? distanceM / 1000 : (v.odometer - _rideStartOdometer).toDouble();
    if (socUsed < 0.5 || distanceKm < (measured ? minMeasuredKm : 1)) return;

    final segment = RideSegment(
      startSoc: _rideStartSoc,
      endSoc: endSoc,
      startOdometer: _rideStartOdometer,
      endOdometer: v.odometer,
      driveMode: _rideMode(),
      avgTempC: _rideTempCount > 0 ? _rideTempSum / _rideTempCount : v.batteryTemp.toDouble(),
      timestamp: TrustedClock.now().millisecondsSinceEpoch ~/ 1000,
      distanceM: distanceM,
      stockKmPerPercent: _rideStockCount > 0 ? _rideStockSum / _rideStockCount : null,
    );

    final segments = [...state.segments, segment];
    if (segments.length > maxSegments) segments.removeRange(0, segments.length - maxSegments);
    state = state.copyWith(segments: segments);
    PrefsService.setString(PrefsKeys.rideSegments, jsonEncode([for (final s in segments) s.toJson()]));
    logEvent('range', 'segment_saved', {
      'km': double.parse(segment.distanceKm.toStringAsFixed(2)),
      'measured': measured,
      'soc_used': double.parse(segment.socUsed.toStringAsFixed(1)),
      'mode': segment.driveMode,
      'stock_km_pct': segment.stockKmPerPercent == null ? null : double.parse(segment.stockKmPerPercent!.toStringAsFixed(2)),
      'ratio': segment.rangeRatio == null ? null : double.parse(segment.rangeRatio!.toStringAsFixed(2)),
      'count': segments.length,
    });
  }

  /// The learned range is the scooter's own figure for the mode in use,
  /// times how the rider's km per percent has compared with what the
  /// scooter predicted in that mode. One km per percent over every ride,
  /// times the charge, gave a Gen 3 rider about 155 km in every mode and
  /// less in Eco than in Hyper while the scooter said 217 and 120; a ratio
  /// on the scooter's per-mode figure keeps its order. One ratio for every
  /// mode was not enough either: on the owner's Gen 1 (2026-12-06 logs)
  /// Hyper rode at 0.87-1.05 of the scooter's figure and Sport at 0.51-0.78,
  /// so the blend of about 0.8 read 54 in Sport where 44 was left. Each
  /// mode's ratio is pulled towards the overall one by [modeShrinkKm], so a
  /// mode barely ridden is not decided by one short segment.
  ///
  /// [basisKmPerPercent] is set while not riding: the scooter's own figure
  /// swings with its riding state at the same charge (the same logs: 80
  /// riding, 113 parked at 82 %), and the ratios were learned against the
  /// riding one, so the learned 60 riding became 85-91 a minute after
  /// parking, when riders plan a trip. The charge times the km per percent
  /// last seen riding in this mode stands in for the parked figure.
  ///
  /// [modeStockKm] is the scooter's figure for each stock mode it has, by
  /// `driveModeIndex`, and [modeBasis] the riding km per % of each (empty
  /// while riding). With them every mode gets its learned figure
  /// ([TrueRange.modeKm]), and none may read more than a mode the scooter
  /// rates as longer-range: per-mode ratios at the band's ends (Hyper at
  /// 1.3, Sport at 0.7) would otherwise show Hyper outlasting Sport. The
  /// order is the scooter's, never a fixed ladder; [custom] (the DIY mode
  /// in use) takes no part in it.
  TrueRange estimateRange({
    required int currentSoc,
    required double rawSoc,
    required int stockRange,
    int? mode,
    double? basisKmPerPercent,
    Map<int, int> modeStockKm = const {},
    Map<int, double> modeBasis = const {},
    bool custom = false,
  }) {
    final segments = state.segments;
    double weightedSum = 0;
    double weightTotal = 0;
    final modeSum = <int, double>{};
    final modeWeight = <int, double>{};
    double km = 0;
    double soc = 0;
    var used = 0;
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final ratio = seg.rangeRatio;
      if (ratio == null) continue;
      // By distance as well as recency: a short segment is mostly SOC
      // rounding and should not count like a 20 km one.
      final weight = (i + 1) / segments.length * seg.distanceKm;
      final r = ratio.clamp(minRangeRatio, maxRangeRatio) * weight;
      weightedSum += r;
      weightTotal += weight;
      final m = seg.driveMode;
      if (m != null) {
        modeSum[m] = (modeSum[m] ?? 0) + r;
        modeWeight[m] = (modeWeight[m] ?? 0) + weight;
      }
      km += seg.distanceKm;
      soc += seg.socUsed;
      used++;
    }
    if (weightTotal == 0) {
      return TrueRange(stockRangeKm: stockRange, trueRangeKm: stockRange, confidencePercent: 0, kmPerPercent: 0, ridesUsed: 0);
    }

    final evidence = km / minEvidenceKm < soc / minEvidenceSoc ? km / minEvidenceKm : soc / minEvidenceSoc;
    final confidence = (evidence * TrueRange.replacesStockAt).floor().clamp(0, 100);
    final learned = confidence >= TrueRange.replacesStockAt;
    final overall = weightedSum / weightTotal;
    double ratioFor(int m) => ((modeSum[m] ?? 0) + modeShrinkKm * overall) / ((modeWeight[m] ?? 0) + modeShrinkKm);
    final ratio = mode == null ? overall : ratioFor(mode);
    final effectiveSoc = rawSoc > 0 ? rawSoc : currentSoc.toDouble();
    final basis = learned && basisKmPerPercent != null && basisKmPerPercent > 0 && effectiveSoc > 0 ? basisKmPerPercent : null;
    var trueRange = !learned
        ? stockRange
        : basis != null
            ? (effectiveSoc * basis * ratio).round()
            : (stockRange * ratio).round();
    final modeKm = <int, int>{};
    if (learned) {
      final raw = <int, int>{};
      for (final MapEntry(key: m, value: vcu) in modeStockKm.entries) {
        if (vcu <= 0) continue;
        final b = modeBasis[m] ?? 0;
        raw[m] = !custom && m == mode ? trueRange : (b > 0 && effectiveSoc > 0 ? effectiveSoc * b : vcu * ratioFor(m)).round();
      }
      // Longest-rated first, so each cap is already capped itself.
      final order = raw.keys.toList()..sort((a, b) => modeStockKm[b]!.compareTo(modeStockKm[a]!));
      for (final m in order) {
        var km = raw[m]!;
        for (final longer in order) {
          if (modeStockKm[longer]! > modeStockKm[m]! && modeKm[longer]! < km) km = modeKm[longer]!;
        }
        modeKm[m] = km;
      }
      if (!custom && mode != null && modeKm[mode] != null) trueRange = modeKm[mode]!;
    }
    return TrueRange(
      stockRangeKm: stockRange,
      trueRangeKm: trueRange,
      confidencePercent: confidence,
      kmPerPercent: learned && effectiveSoc > 0 ? trueRange / effectiveSoc : 0,
      ridesUsed: used,
      ratio: ratio,
      evidenceKm: km,
      evidenceSoc: soc,
      modeRatios: {for (final m in DriveMode.values) driveModeIndex(m): ratioFor(driveModeIndex(m))},
      basisKmPerPercent: basis,
      modeKm: modeKm,
    );
  }
}

/// [BatteryHealthState.rangeBasis]'s key: the stock mode's
/// `driveModeIndex`, or [customRangeBasisKey] in the custom mode, whose
/// figure is its own.
int rangeBasisKey(VehicleData v) => v.customRideActive ? customRangeBasisKey : driveModeIndex(v.driveMode);
const customRangeBasisKey = 0;

/// The scooter's own range for the mode in use. In the custom mode that is
/// its figure for that mode: `driveMode` there is still the last stock one.
int scooterRangeKm(VehicleData v) {
  final custom = v.customRide.rangeKm ?? 0;
  return v.customRideActive && custom > 0 ? custom : v.range;
}

final trueRangeProvider = Provider<TrueRange>((ref) {
  final health = ref.watch(batteryHealthProvider);
  final healthNotifier = ref.read(batteryHealthProvider.notifier);
  final vehicle = ref.watch(vehicleProvider);
  final riding = ref.watch(screenStateProvider) == ScreenState.riding;
  return healthNotifier.estimateRange(
    currentSoc: vehicle.batterySoc,
    rawSoc: health.latestRawSoc,
    stockRange: scooterRangeKm(vehicle),
    // Custom rides are stored under the last stock mode, as `driveMode`.
    mode: driveModeIndex(vehicle.driveMode),
    basisKmPerPercent: riding ? null : health.rangeBasis[rangeBasisKey(vehicle)],
    modeStockKm: {6: vehicle.rangeEco, 2: vehicle.rangeNormal, 3: vehicle.rangeSport, 7: vehicle.rangeHyper},
    modeBasis: riding ? const {} : health.rangeBasis,
    custom: vehicle.customRideActive && (vehicle.customRide.rangeKm ?? 0) > 0,
  );
});

final cellWarningProvider = Provider<CellWarning?>((ref) {
  return ref.watch(batteryHealthProvider.select((s) => s.cellWarning));
});
