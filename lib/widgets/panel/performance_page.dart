import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehicle_data.dart';
import '../../providers/mock_provider.dart';
import '../../state/format_settings.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../gauges/power_bar.dart';
import 'rpm_gauge.dart';
import 'widget_panel.dart';

/// The S1 Pro's peak torque: the bar's end until this scooter reports more.
const torqueMax = 58.0;

/// The next ten above the highest torque seen, never under [torqueMax].
double torqueMaxFor(int peakNm) => peakNm <= torqueMax ? torqueMax : (peakNm / 10).ceil() * 10.0;

/// "3,600": real rpm with a thousands separator. HHMIS reports hundreds, so
/// the figure moves in steps of 100 and is not tweened through digits the
/// motor controller never sent.
String rpmText(int rpm) {
  final s = '$rpm';
  return s.length > 3 ? '${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}' : s;
}

/// Signed fraction for the centre-zero power bar: +1 at full power, -1 at
/// full regen.
double powerFraction(double kw, {double maxPower = PowerBar.defaultMaxPower, double maxRegen = defaultMaxRegen}) => kw >= 0
    ? (kw / maxPower).clamp(0.0, 1.0).toDouble()
    : -(kw.abs() / maxRegen).clamp(0.0, 1.0).toDouble();

class PerformancePage extends ConsumerWidget {
  const PerformancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentProvider);
    final rpm = ref.watch(vehicleProvider.select((v) => v.rpm)) * VehicleData.rpmUnit;
    final power = ref.watch(vehicleProvider.select((v) => v.power));
    final torque = ref.watch(vehicleProvider.select((v) => v.torque));
    final maxPower = ref.watch(vehicleProvider.select(powerBarMaxFor));
    final maxRegen = ref.watch(vehicleProvider.select(regenBarMaxFor));
    final peaks = ref.watch(vehicleProvider.select((v) => v.peaks));
    // The scooter's own derate thresholds (live from its config frames). The
    // readout goes amber at our advance point (derate minus thermalAdvance,
    // matching the banner) and red at the Park error.
    final limits = ref.watch(vehicleProvider.select((v) => v.thermalLimits));
    const adv = VehicleData.thermalAdvance;
    final motorTemp = ref.watch(vehicleProvider.select((v) => v.motorTemp));
    final tempKnown = ref.watch(vehicleProvider.select((v) => v.motorTempKnown));
    final batteryTemp = ref.watch(vehicleProvider.select((v) => v.batteryTemp));
    final batteryTempKnown = ref.watch(vehicleProvider.select((v) => v.batteryTempKnown));
    final batteryTint = batteryTempKnown
        ? tempColor(batteryTemp, warn: limits.cellWarn - adv, danger: limits.cellError)
        : DashColors.ash;
    final pduTemp = ref.watch(vehicleProvider.select((v) => v.pduTemp));
    final pduTempKnown = ref.watch(vehicleProvider.select((v) => v.pduTempKnown));
    final pduTint =
        pduTempKnown ? tempColor(pduTemp, warn: limits.pduWarn - adv, danger: limits.pduError) : DashColors.ash;
    final mcuTemp = ref.watch(vehicleProvider.select((v) => v.mcuTemp));
    final mcuTempKnown = ref.watch(vehicleProvider.select((v) => v.mcuTempKnown));
    final mcuTint =
        mcuTempKnown ? tempColor(mcuTemp, warn: limits.mcuWarn - adv, danger: limits.mcuError) : DashColors.ash;
    final useF = ref.watch(useFahrenheitProvider);
    final tempTint =
        tempKnown ? tempColor(motorTemp, warn: limits.motorWarn - adv, danger: limits.motorError) : DashColors.ash;

    return Padding(
      padding: WidgetPanel.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Motor', style: DashText.caption(DashType.floor)),
              const SizedBox(height: 6),
              Center(
                child: Column(
                  children: [
                    RpmGauge(rpm: rpm, accent: accent, max: rpmMaxFor(peaks.rpm * VehicleData.rpmUnit)),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(rpmText(rpm), key: const ValueKey('rpm-value'), style: DashText.value(32)),
                          const SizedBox(width: 6),
                          Text('rpm', style: DashText.caption(DashType.floor)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DataCard(
            label: power < 0 ? 'Regen' : 'Power',
            value: power.abs(),
            unit: 'kW',
            decimals: 1,
            valueSize: 28,
            valueColor: power < 0 ? DashColors.bone : accent,
            child: DataBar(
              fraction: powerFraction(power, maxPower: maxPower, maxRegen: maxRegen),
              color: accent,
              width: WidgetPanel.contentWidth,
              centerZero: true,
            ),
          ),
          const SizedBox(height: 12),
          DataCard(
            label: 'Torque',
            value: torque,
            unit: 'Nm',
            valueSize: 28,
            child: DataBar(fraction: torque / torqueMaxFor(peaks.torque), color: accent, width: WidgetPanel.contentWidth),
          ),
          const SizedBox(height: 12),
          // Four temperatures, one to a row: side by side in the 200 px
          // column, "Battery temp" did not fit its half at 18 px. The MCU
          // (controller) leads: it heats fastest and is the usual derate
          // trigger. A label turns to "… hot" and its colour over the limit.
          for (final (i, (key, name, value, known, tint)) in [
            ('mcu-temp', 'MCU', mcuTemp, mcuTempKnown, mcuTint),
            ('motor-temp', 'Motor', motorTemp, tempKnown, tempTint),
            // The BMS power electronics (PDU, CAN 0x1A8).
            ('bms-temp', 'BMS', pduTemp, pduTempKnown, pduTint),
            ('battery-temp', 'Battery', batteryTemp, batteryTempKnown, batteryTint),
          ].indexed) ...[
            if (i > 0) const SizedBox(height: 6),
            DataCard(
              key: ValueKey(key),
              horizontal: true,
              label: tint == DashColors.ash ? '$name temp' : '$name hot',
              labelColor: tint == DashColors.ash ? null : tint,
              value: toDisplayTemp(value, useF).toDouble(),
              known: known,
              unit: tempUnit(useF),
              valueSize: 20,
              valueColor: tint == DashColors.ash ? null : tint,
            ),
          ],
        ],
      ),
    );
  }
}
