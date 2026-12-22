import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/battery_health.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import 'battery_health_state.dart';
import 'format_settings.dart';
import 'riding_settings.dart';
import '../services/analytics_logger.dart';

enum RangeKind { stock, trueRange, limp }

/// The range figure every screen shows, so the lock screen and the home
/// page cannot disagree.
class RangeReadout {
  const RangeReadout({required this.km, required this.kind, this.approx = false, this.stockKm});

  /// Null while the range is not known (no HHMIS value yet, or stale):
  /// render '—'.
  final int? km;
  final RangeKind kind;

  /// Low confidence in the learned figure: shown rounded and dimmed. A
  /// '~' in front of it was a symbol nobody could read.
  final bool approx;

  /// What the screens print: [km], to the nearest 5 while it is [approx].
  int? get shownKm => km == null || !approx ? km : (km! / 5).round() * 5;

  /// The VCU's figure, set only when [km] is the learned one and the two
  /// disagree by more than 10 %. Not on the home screen any more: a tap on
  /// the range shows the VCU's figure whenever the learned one is in use.
  final int? stockKm;

  @override
  bool operator ==(Object other) =>
      other is RangeReadout && other.km == km && other.kind == kind && other.approx == approx && other.stockKm == stockKm;

  @override
  int get hashCode => Object.hash(km, kind, approx, stockKm);
}

/// The learned range replaces the VCU's once [trueRangeOn] and the riding
/// behind it reaches the evidence floor ([TrueRange.replacesStockAt]),
/// approximate below 70 %. In limp mode the VCU's own figure stands: the
/// learned ratio comes from full-power rides, and the VCU has no separate
/// limp estimate (CAN 0x6F4 word 0, once shown here, is the Eco range).
RangeReadout rangeReadout({
  required bool known,
  required bool limp,
  required bool trueRangeOn,
  required TrueRange trueRange,
}) {
  final stock = trueRange.stockRangeKm;
  if (limp) return RangeReadout(km: known ? stock : null, kind: RangeKind.limp);
  final conf = trueRange.confidencePercent;
  if (!trueRangeOn || conf < TrueRange.replacesStockAt) return RangeReadout(km: known ? stock : null, kind: RangeKind.stock);
  if (!known) return const RangeReadout(km: null, kind: RangeKind.trueRange);
  final trueKm = trueRange.trueRangeKm;
  final differs = stock > 0 && (stock - trueKm).abs() / stock * 100 > 10;
  return RangeReadout(
    km: trueKm,
    kind: RangeKind.trueRange,
    approx: conf < 70,
    stockKm: differs ? stock : null,
  );
}

/// The scooter's per-mode figures put on the scale of the range shown above
/// them: [TrueRange.modeKm] for each stock mode, worked out with the range
/// above them and kept in the scooter's order, and for the custom mode its
/// figure times the ratio of the mode in use (or, while not riding, the
/// charge times its riding km per percent).
class ModeRangeScale {
  const ModeRangeScale(this.ratios, {this.fixedKm = const {}, this.approx = false});

  /// By mode; null is the custom mode.
  final Map<DriveMode?, double> ratios;

  /// Modes with a riding basis while not riding: their figure, in km.
  final Map<DriveMode?, int> fixedKm;

  /// As [RangeReadout.approx]: shown to the nearest 5 and dimmed.
  final bool approx;

  /// [vcuKm], the scooter's figure for [mode], as the rider reads it, in km
  /// or miles; to the nearest 5 of that unit while [approx].
  int shown(DriveMode? mode, int vcuKm, bool useMiles) {
    final km = fixedKm[mode] ?? (vcuKm * (ratios[mode] ?? 1)).round();
    final d = toDisplayDistance(km, useMiles);
    return approx ? (d / 5).round() * 5 : d;
  }

  @override
  bool operator ==(Object other) =>
      other is ModeRangeScale && mapEquals(other.ratios, ratios) && mapEquals(other.fixedKm, fixedKm) && other.approx == approx;
  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(ratios.entries.map((e) => (e.key, e.value))),
      Object.hashAllUnordered(fixedKm.entries.map((e) => (e.key, e.value))), approx);
}

/// Null while the VCU's figures stand as they are: True Range off, too
/// young, limp, unknown, no VCU figure to scale from, or the rider peeking
/// at the scooter's own figures. [basis] is
/// [BatteryHealthState.rangeBasis], empty while riding, and [soc] the
/// charge the estimate used, both for the custom mode; [mode] the stock
/// mode in use, whose ratio the custom mode takes (custom rides are stored
/// under it).
ModeRangeScale? modeRangeScale(
  RangeReadout readout, {
  required TrueRange trueRange,
  required bool peeking,
  required DriveMode mode,
  Map<int, double> basis = const {},
  double soc = 0,
}) {
  if (peeking || readout.kind != RangeKind.trueRange || readout.km == null || trueRange.stockRangeKm <= 0) return null;
  double ratioOf(DriveMode m) => trueRange.modeRatios[driveModeIndex(m)] ?? trueRange.ratio;
  final ratios = <DriveMode?, double>{for (final m in DriveMode.values) m: ratioOf(m), null: ratioOf(mode)};
  // The stock modes as the main figure has them, in the scooter's order.
  final fixedKm = <DriveMode?, int>{
    for (final m in DriveMode.values)
      if (trueRange.modeKm[driveModeIndex(m)] != null) m: trueRange.modeKm[driveModeIndex(m)]!,
  };
  final b = basis[customRangeBasisKey] ?? 0;
  if (soc > 0 && b > 0) fixedKm[null] = (soc * b * ratios[null]!).round();
  return ModeRangeScale(ratios, fixedKm: fixedKm, approx: readout.approx);
}

final rangeReadoutProvider = Provider<RangeReadout>((ref) {
  final (known, limp) = ref.watch(vehicleProvider.select((v) => (v.rangeKnown, v.limpMode)));
  return rangeReadout(
    known: known,
    limp: limp,
    trueRangeOn: ref.watch(ridingSettingsProvider.select((s) => s.isOn(RidingFeature.predictedRange))),
    trueRange: ref.watch(trueRangeProvider),
  );
});

final rangePeekProvider = NotifierProvider<RangePeek, bool>(RangePeek.new);

/// A tap on the range, on any theme: while the learned range is shown, the
/// scooter's own estimate takes its place, at its size, for [showFor].
class RangePeek extends Notifier<bool> {
  static const showFor = Duration(seconds: 4);
  Timer? _timer;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    // A peek ends when the learned figure is no longer the one shown.
    ref.listen(rangeReadoutProvider.select((r) => r.kind), (_, kind) {
      if (kind != RangeKind.trueRange) _end();
    });
    return false;
  }

  void tap() {
    if (ref.read(rangeReadoutProvider).kind != RangeKind.trueRange) return;
    uiTap('range-peek');
    _timer?.cancel();
    _timer = Timer(showFor, _end);
    state = true;
  }

  void _end() {
    _timer?.cancel();
    _timer = null;
    if (ref.mounted) state = false;
  }
}
