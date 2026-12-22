import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../services/trusted_clock.dart';
import '../../state/settings_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../screens/settings/widgets.dart';
import '../../theme/tokens.dart';
import '../../theme/modal.dart';

/// What the scooter says is less than a verdict: its service remembers the
/// pack's health figure and raises this flag when the figure is not the one
/// it last kept (`VPServerConnection.onPackSoH`, 4.6.14), never by how
/// much. Stock shows it only with a text Ola pushes from the cloud. So a
/// raised flag is "the reading changed", which every pack does as it ages:
/// called "Degraded" in yellow, it read as a failing battery (a rider,
/// 2026-12-11). Null: it has never said.
String healthLabel(bool? good) => good == null ? 'Not reported by the scooter' : (good ? 'Good' : 'Reading changed');

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "26 Nov", with the year when it is not this one; empty for no date.
String healthReportedOn(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final day = '${d.day} ${_months[d.month - 1]}';
  return TrustedClock.trusted && TrustedClock.now().year != d.year ? '$day ${d.year}' : day;
}

/// The Settings row: "Degraded · reported 26 Nov".
String healthSummary(bool? good, int reportedMs) {
  final on = good == null ? '' : healthReportedOn(reportedMs);
  return on.isEmpty ? healthLabel(good) : '${healthLabel(good)} · reported $on';
}

/// What is known about the report, for the popup. Never a percentage: the
/// scooter sends none.
String healthDetail(bool? good, int reportedMs) {
  if (good == null) return 'The scooter sends this only when it changes. Nothing has arrived yet.';
  final on = healthReportedOn(reportedMs);
  if (good) return on.isEmpty ? 'The scooter reported the battery as healthy.' : 'The scooter reported the battery as healthy on $on.';
  const what = "The battery's health reading changed";
  const note = 'It does not say by how much. Small steps are normal with age.';
  return on.isEmpty ? '$what. $note' : '$what on $on. $note';
}

Color healthColor(bool? good) =>
    good == null ? DashColors.ash : (good ? DashColors.eco : DashColors.bone);

const sohTips = [
  'Keep battery between 20-80% for daily use',
  'Charge to 100% once a month for calibration',
  'Avoid charging in extreme temperatures',
  'Store at 50-60% if not riding for weeks',
];

/// Battery health card over a dimmed backdrop.
class SohDialog extends ConsumerWidget {
  const SohDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(sohPopupOpenProvider)) return const SizedBox.shrink();
    final close = ref.read(sohPopupOpenProvider.notifier).close;
    final (good, reportedMs) = ref.watch(vehicleProvider.select(
        (v) => (v.batteryHealthKnown ? v.batteryHealthGood : null, v.batteryHealthReportedMs)));
    return Positioned.fill(
      key: const ValueKey('soh-popup'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: close,
        child: ColoredBox(
          color: DashModal.scrim(),
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Container(
                width: 460,
                padding: const EdgeInsets.all(DashSpace.dialogPad),
                decoration: DashModal.card(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Battery Health', style: DashText.title(22)),
                    const SizedBox(height: 12),
                    Center(child: Text(healthLabel(good), key: const ValueKey('soh-value'), style: DashText.value(good == null ? 24 : 40, color: healthColor(good)))),
                    const SizedBox(height: 10),
                    Text(
                      healthDetail(good, reportedMs),
                      key: const ValueKey('soh-description'),
                      style: DashText.caption(DashType.floor, color: DashColors.ash),
                    ),
                    const SizedBox(height: 20),
                    Text('Best practices', style: DashText.caption(DashType.floor)),
                    const SizedBox(height: 8),
                    for (final tip in sohTips)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('•  ', style: DashText.caption(DashType.floor)),
                            Expanded(child: Text(tip, style: DashText.caption(DashType.floor))),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),
                    Align(
                      alignment: Alignment.centerRight,
                      child: PrimaryButton('Got it', key: const ValueKey('soh-done'), onTap: close),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
