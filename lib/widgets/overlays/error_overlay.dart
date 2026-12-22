import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants.dart';
import '../../state/apps_state.dart';
import '../../state/error_state.dart';
import '../../state/qr_card.dart';
import '../../providers/mock_provider.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../screens/settings/widgets.dart';

/// Replaces the red error screen with escape hatches that get the rider
/// home: Retry first, then report, safe mode, the stock dashboard or the
/// trunk as links.
class ErrorOverlay extends ConsumerWidget {
  const ErrorOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = ref.watch(appErrorProvider);
    final minimized = ref.watch(errorMinimizedProvider);
    if (error == null || minimized) return const SizedBox.shrink();
    final n = ref.read(appErrorProvider.notifier);
    // Don't offer the boot button while locked.
    final locked = ref.watch(vehicleProvider.select((v) => v.locked));
    final stockMissing = ref.watch(stockMissingProvider);

    return Positioned.fill(
      key: const ValueKey('error-overlay'),
      child: ColoredBox(
        color: DashColors.ink,
        child: Stack(
          children: [
            Center(
              child: SizedBox(
                width: 720,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline_rounded, size: 48, color: DashColors.warning),
                    const SizedBox(height: 16),
                    Text('Something went wrong', style: DashText.title(24, color: DashColors.warning)),
                    const SizedBox(height: 10),
                    Text(
                      error,
                      key: const ValueKey('error-summary'),
                      style: DashText.caption(DashType.floor),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 36),
                    PrimaryButton('Retry', key: const ValueKey('error-retry'), onTap: n.retry),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        TextButtonLink('Report an issue',
                            key: const ValueKey('error-report'), onTap: () => ref.read(qrCardProvider.notifier).reportIssue(from: 'error')),
                        TextButtonLink('Safe mode', key: const ValueKey('error-safe-mode'), onTap: n.safeMode),
                        if (stockMissing == null)
                          TextButtonLink('Open stock dashboard', key: const ValueKey('error-stock'), onTap: n.launchStock),
                        if (!locked)
                          TextButtonLink('Open trunk', key: const ValueKey('error-trunk'), onTap: ref.read(vehicleProvider.notifier).openTrunk),
                      ],
                    ),
                    if (stockMissing != null) ...[
                      const SizedBox(height: 16),
                      Text(StockMissing.text(stockMissing), key: const ValueKey('error-stock-missing'), style: DashText.caption(DashType.floor)),
                    ],
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Text('$appName v$appVersion', key: const ValueKey('error-version'), style: DashText.caption(DashType.floor), textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
  }
}
