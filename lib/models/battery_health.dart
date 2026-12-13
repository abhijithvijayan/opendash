import 'vehicle_data.dart';

class BatteryHealthSnapshot {
  const BatteryHealthSnapshot({
    required this.timestamp,
    required this.soc,
    required this.rawSoc,
    required this.odometer,
    required this.cellMin,
    required this.cellMax,
    required this.cellSpreadMv,
    required this.packVoltage,
    required this.currentA,
    required this.tempC,
    required this.driveMode,
    this.lowestCell,
  });

  final int timestamp;
  final int soc;
  final double rawSoc;
  final int odometer;
  final double cellMin;
  final double cellMax;
  final double cellSpreadMv;
  final double packVoltage;
  final double currentA;
  final double tempC;
  final int driveMode;

  /// The cell that was lowest in this reading, 1-14.
  final int? lowestCell;
}

class RideSegment {
  const RideSegment({
    required this.startSoc,
    required this.endSoc,
    required this.startOdometer,
    required this.endOdometer,
    required this.driveMode,
    required this.avgTempC,
    required this.timestamp,
    this.distanceM,
    this.stockKmPerPercent,
  });

  final double startSoc;
  final double endSoc;
  final int startOdometer;
  final int endOdometer;

  /// Null for a segment stored without one: it counts towards the overall
  /// ratio only.
  final int? driveMode;
  final double avgTempC;
  final int timestamp;

  /// Metres covered by the CAN odometer (0x356), when both ends of the
  /// ride had it. Null for segments stored before it was read, or a ride
  /// without the CAN stream: [distanceKm] then falls back to the whole-km
  /// odometer, which is 0.1 to 1.9 km for a "1 km" ride.
  final int? distanceM;

  /// What the scooter itself predicted while this was ridden: its range
  /// for the mode in use over the SOC, averaged over the moving time. Null
  /// for segments stored before it was recorded: nothing is known about
  /// how those rides compare with the scooter's estimate.
  final double? stockKmPerPercent;

  /// Achieved over predicted; null when either is missing.
  double? get rangeRatio =>
      stockKmPerPercent == null || stockKmPerPercent! <= 0 || kmPerPercent <= 0 ? null : kmPerPercent / stockKmPerPercent!;

  double get socUsed => startSoc - endSoc;

  /// [startOdometer] and [endOdometer] are whole km.
  double get distanceKm => distanceM != null ? distanceM! / 1000 : (endOdometer - startOdometer).toDouble();
  double get kmPerPercent => socUsed > 0 ? distanceKm / socUsed : 0;

  Map<String, dynamic> toJson() => {
        'startSoc': startSoc,
        'endSoc': endSoc,
        'startOdometer': startOdometer,
        'endOdometer': endOdometer,
        if (driveMode != null) 'driveMode': driveMode,
        'avgTempC': avgTempC,
        'timestamp': timestamp,
        if (distanceM != null) 'distanceM': distanceM,
        if (stockKmPerPercent != null) 'stockKmPerPercent': stockKmPerPercent,
      };

  factory RideSegment.fromJson(Map<String, dynamic> j) => RideSegment(
        startSoc: (j['startSoc'] as num).toDouble(),
        endSoc: (j['endSoc'] as num).toDouble(),
        startOdometer: j['startOdometer'] as int,
        endOdometer: j['endOdometer'] as int,
        driveMode: j['driveMode'] as int?,
        avgTempC: (j['avgTempC'] as num).toDouble(),
        timestamp: j['timestamp'] as int,
        distanceM: j['distanceM'] as int?,
        stockKmPerPercent: (j['stockKmPerPercent'] as num?)?.toDouble(),
      );
}

class TrueRange {
  const TrueRange({
    required this.stockRangeKm,
    required this.trueRangeKm,
    required this.confidencePercent,
    required this.kmPerPercent,
    required this.ridesUsed,
    this.ratio = 1,
    this.evidenceKm = 0,
    this.evidenceSoc = 0,
    this.modeRatios = const {},
    this.basisKmPerPercent,
    this.modeKm = const {},
  });

  /// The confidence from which the learned figure replaces the scooter's:
  /// the riding behind it has reached the evidence floor
  /// (`BatteryHealthNotifier.minEvidenceKm`, `minEvidenceSoc`).
  static const replacesStockAt = 30;

  /// The scooter's own figure for the mode in use.
  final int stockRangeKm;

  /// [stockRangeKm] times [ratio], or the charge times
  /// [basisKmPerPercent] times [ratio] when that is set; [stockRangeKm]
  /// itself under [replacesStockAt].
  final int trueRangeKm;
  final int confidencePercent;
  final double kmPerPercent;

  /// Segments that carry the scooter's prediction, the only ones used.
  final int ridesUsed;

  /// Achieved over predicted km per percent: the one used, for the mode in
  /// use (`BatteryHealthNotifier.estimateRange`).
  final double ratio;

  /// The same for each stock mode, by `driveModeIndex`.
  final Map<int, double> modeRatios;

  /// The scooter's km per percent last seen riding in this mode, used in
  /// place of its present figure while not riding. Null while the present
  /// figure is used.
  final double? basisKmPerPercent;

  /// The learned figure of each stock mode the scooter gave a figure for,
  /// by `driveModeIndex`, none above a mode the scooter rates longer-range.
  final Map<int, int> modeKm;

  /// The distance and the charge those segments cover together.
  final double evidenceKm;
  final double evidenceSoc;

  static const fallback = TrueRange(
    stockRangeKm: 0,
    trueRangeKm: 0,
    confidencePercent: 0,
    kmPerPercent: 0,
    ridesUsed: 0,
  );
}

/// How far one cell is from the rest. There is no "critical": whether the
/// battery is about to cut power is the battery's to say
/// (`VehicleData.batteryAtLimit`), not a voltage picked here.
enum CellWarningSeverity { advisory, warning }

/// One cell sits below the others. `advisory`: the gap with the pack at
/// rest, a standing fact shown on the battery page. `warning`: under load
/// that cell is falling away from the rest right now, which is what the
/// status bar says while it happens. Never a voltage against a fixed
/// number (see `BatteryHealthNotifier.strainExtraMv`).
class CellWarning {
  const CellWarning({
    required this.weakCellIndex,
    required this.cellMinV,
    required this.spreadMv,
    required this.severity,
  });

  final int weakCellIndex;
  final double cellMinV;

  /// Strongest cell minus weakest, when this was judged.
  final double spreadMv;
  final CellWarningSeverity severity;

  String get _gap => '${(spreadMv / 1000).toStringAsFixed(2)} V';

  String get message => switch (severity) {
        CellWarningSeverity.warning =>
          'Cell $weakCellIndex is sagging under load ($_gap below the strongest). Ease off: hard acceleration drains it first',
        CellWarningSeverity.advisory => 'Cell $weakCellIndex rests $_gap below the strongest',
      };
}

int driveModeIndex(DriveMode mode) => switch (mode) {
      DriveMode.eco => 6,
      DriveMode.normal => 2,
      DriveMode.sport => 3,
      DriveMode.hyper => 7,
    };

DriveMode driveModeFromIndex(int i) => switch (i) {
      6 => DriveMode.eco,
      3 => DriveMode.sport,
      7 => DriveMode.hyper,
      _ => DriveMode.normal,
    };
