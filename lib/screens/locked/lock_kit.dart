import 'dart:io' show File;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../services/trusted_clock.dart';
import '../../state/format_settings.dart';
import '../../state/last_known.dart';
import '../../state/range_readout.dart';
import '../../themes/engine/core_kit.dart' show coreGlyph, socPrecise;
import '../../themes/engine/theme_api.dart';
import '../charging/charging_screen.dart' show chargeLabel;

/// The lock screen's facts, decided as Classic's face decides them: the
/// last values seen dimmed until live ones come, no date while the clock is
/// not trusted, the charging line while plugged in.
final lockViewProvider = Provider<LockView>((ref) {
  final time = ref.watch(vehicleProvider.select((v) => v.time));
  final soc = ref.watch(vehicleProvider.select((v) => v.socKnown ? v.batterySoc : null));
  final staleSoc = ref.watch(staleSocProvider);
  final staleRange = ref.watch(staleRangeProvider);
  final range = ref.watch(rangeReadoutProvider);
  final useMiles = ref.watch(useMilesProvider);
  final dateOrder = ref.watch(dateOrderProvider);
  final showPercentDecimal = ref.watch(chargingPercentDecimalProvider);
  final charge = ref.watch(vehicleProvider.select(
      (v) => v.isCharging || v.chargerCharging ? (chargeLabel(v), v.chargingState == ChargingState.notCharging) : null));
  final precise = ref.watch(vehicleProvider.select(
      (v) => showPercentDecimal && (v.isCharging || v.chargerCharging) ? socPrecise(v) : null));
  final shownSoc = precise?.$1 ?? soc ?? staleSoc;
  final km = range.shownKm ?? staleRange;
  return LockView(
    time: time,
    date: TrustedClock.trusted ? formatDate(TrustedClock.wall(), order: dateOrder) : null,
    soc: shownSoc,
    tenth: precise?.$2,
    socSeen: soc == null && staleSoc != null,
    level: shownSoc == null || shownSoc > 20 ? Level.normal : (shownSoc < 10 ? Level.critical : Level.warning),
    range: km == null ? null : toDisplayDistance(km, useMiles),
    rangeDim: range.approx || range.km == null,
    limp: range.kind == RangeKind.limp,
    unit: distanceUnit(useMiles),
    charge: charge?.$1,
    notCharging: charge?.$2 ?? false,
  );
});

class CoreLockKit implements LockKit {
  const CoreLockKit(this.palette, this.size);

  @override
  final DashTheme palette;

  @override
  final Size size;

  @override
  Widget view(Widget Function(BuildContext, LockView) builder) =>
      Consumer(builder: (context, ref, _) => builder(context, ref.watch(lockViewProvider)));

  @override
  Widget picture(String path, {BoxFit fit = BoxFit.fill, double opacity = 1}) => Image.file(
        File(path),
        fit: fit,
        opacity: AlwaysStoppedAnimation(opacity.clamp(0.0, 1.0)),
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );

  @override
  Widget pictureBytes(Uint8List bytes, {BoxFit fit = BoxFit.fill, double opacity = 1}) => Image.memory(
        bytes,
        fit: fit,
        opacity: AlwaysStoppedAnimation(opacity.clamp(0.0, 1.0)),
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );

  @override
  Widget glyph(String name, {required double size, required Color color}) => coreGlyph(name, size: size, color: color);
}
