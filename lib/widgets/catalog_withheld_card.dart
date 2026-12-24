import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/official_build.dart';
import '../state/qr_card.dart';
import '../state/theme_state.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';

/// Where an unofficial build would list OpenDash's apps or gallery themes
/// (`catalogWithheldProvider`): what it is, and the companion's QR to get
/// the official OpenDash.
class CatalogWithheldCard extends ConsumerWidget {
  const CatalogWithheldCard({super.key, required this.from});

  /// For the log: `apps` or `themes`.
  final String from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    return Container(
      key: const ValueKey('catalog-withheld'),
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.inkLift,
        borderRadius: BorderRadius.circular(DashRadius.card),
        border: Border.all(color: theme.warning, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kCatalogWithheldText, key: const ValueKey('catalog-withheld-text'), style: DashText.caption(22, color: theme.bone)),
          const SizedBox(height: 16),
          GestureDetector(
            key: const ValueKey('catalog-withheld-companion'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.lightImpact();
              ref.read(qrCardProvider.notifier).companionApp(from: 'catalog_withheld_$from');
            },
            child: Container(
              height: DashTouch.control,
              constraints: const BoxConstraints(minWidth: DashTouch.min),
              padding: const EdgeInsets.symmetric(horizontal: 22),
              decoration: BoxDecoration(color: theme.bone, borderRadius: BorderRadius.circular(DashRadius.button)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.qr_code_2_rounded, size: 26, color: theme.ink),
                  const SizedBox(width: 8),
                  Text('Get the Companion', style: DashText.value(22, color: theme.ink)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
