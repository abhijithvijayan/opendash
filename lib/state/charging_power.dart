import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/battery_diagnostics_provider.dart';
import '../providers/mock_provider.dart';
import '../providers/vehicle_provider.dart';
import '../themes/engine/readouts.dart';

/// Charger output ratings in watts. Use the documented Ola portable
/// charger's 750 W rating by default. Fast charger ratings vary and have
/// no verified default. Builds can supply the installed charger's rating.
/// https://cdn.olaelectric.com/brochure/s1progen2.pdf#page=9
const _portableRatingW = int.fromEnvironment(
  'OPENDASH_PORTABLE_CHARGER_W',
  defaultValue: 750,
);
const _hyperRatingW = int.fromEnvironment('OPENDASH_HYPER_CHARGER_W');
const _boostRatingW = int.fromEnvironment('OPENDASH_BOOST_CHARGER_W');

final liveChargingPowerProvider =
    Provider.family<ChargingPowerView, ChargerKind>((ref, charger) {
      final vehicle = ref.watch(vehicleProvider.notifier);
      final hardware = vehicle is AidlVehicleNotifier;
      final canLive = !hardware || ref.watch(batteryCanLiveProvider);
      final (canVolts, canAmps, chargeLimitW, balancing) = ref.watch(
        batteryDiagnosticsProvider.select(
          (d) => (
            d.packVoltage ?? d.busVoltage,
            d.batteryCurrent,
            d.chargeLimitW,
            d.balancingStatus,
          ),
        ),
      );
      final (volts, amps) = ref.watch(
        vehicleProvider.select((v) {
          if (vehicle is! AidlVehicleNotifier) {
            return (
              v.packVoltage > 0 ? v.packVoltage : v.busVoltage,
              v.packCurrent,
            );
          }
          final (hhmisVolts, hhmisAmps) = v.hhmisKnown && !v.hhmisSilent
              ? vehicle.hhmisPackReadings
              : (null, null);
          return (
            canLive && canVolts != null && canVolts > 0 ? canVolts : hhmisVolts,
            canLive ? canAmps ?? hhmisAmps : hhmisAmps,
          );
        }),
      );
      final watts =
          volts == null ||
              amps == null ||
              !volts.isFinite ||
              volts <= 0 ||
              !amps.isFinite
          ? null
          : volts * math.max(0.0, amps);
      final kw = watts != null && watts.isFinite ? watts / 1000 : null;
      final ratedW = switch (charger) {
        ChargerKind.standard => _portableRatingW.toDouble(),
        ChargerKind.hyper => _hyperRatingW.toDouble(),
        ChargerKind.boost => _boostRatingW.toDouble(),
      };
      final maxW = switch (canLive ? chargeLimitW : null) {
        final limit? when limit.isFinite && limit > 0 =>
          ratedW > 0 ? math.min(ratedW, limit) : limit,
        _ => ratedW,
      };

      return (kw: kw, ratingW: maxW, balancing: canLive ? balancing : null);
    });
