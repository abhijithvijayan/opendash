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

/// The scooter only says whether the pack is healthy, so that is all we
/// show. Null: it has never said (it says it only when it changes).
String healthLabel(bool? good) => good == null ? 'Not reported by the scooter' : (good ? 'Good' : 'Degraded');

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
  final what = good ? 'The scooter reported the battery as healthy' : 'The scooter reported the battery as degraded';
  return on.isEmpty ? '$what.' : '$what on $on.';
}

Color healthColor(bool? good) =>
    good == null ? DashColors.ash : (good ? DashColors.eco : DashColors.warning);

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
                      style: DashText.caption(DashType.floor, color: good == false ? DashColors.warning : DashColors.ash),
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
