import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/replaced_apps.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// What a replaced app's tile opens before the app: what replaced it, why,
/// and that nothing goes unless the rider says. One main button, the
/// replacement's Get, or Remove once both are installed; the other two as
/// lesser buttons beside each other.
class ReplacedAppCard extends ConsumerWidget {
  const ReplacedAppCard({
    super.key,
    required this.card,
    required this.bothInstalled,
    required this.onGet,
    required this.onOpen,
    required this.onRemove,
    required this.onDismiss,
  });

  final ReplacedCard card;

  /// The replacement is on the scooter too: Remove is the main button.
  final bool bothInstalled;
  final VoidCallback onGet, onOpen, onRemove, onDismiss;

  static const width = 720.0;

  /// Why, in a line: a projection app of OpenDash's own also shows the
  /// phone's turns on the dash.
  static String why(ReplacedCard c) => c.replacement.projection
      ? 'It is made for this scooter by the developer behind OpenDash: lighter, and it shows your turns on the dashboard.'
      : 'It does the same and is lighter on the scooter.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final oldName = card.oldName, newName = card.newName;
    final get = CardButton(key: const ValueKey('replaced-get'), label: 'Get $newName', filled: !bothInstalled, onTap: onGet);
    final open = CardButton(key: const ValueKey('replaced-open'), label: 'Open $oldName', onTap: onOpen);
    final remove = CardButton(key: const ValueKey('replaced-remove'), label: 'Remove $oldName', filled: bothInstalled, onTap: onRemove);
    return GestureDetector(
      key: const ValueKey('replaced-card'),
      behavior: HitTestBehavior.opaque,
      onTap: onDismiss,
      child: ColoredBox(
        color: DashModal.scrim(theme),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: width,
              padding: const EdgeInsets.all(DashSpace.dialogPad),
              decoration: DashModal.card(palette: theme),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(alignment: Alignment.centerLeft, child: MarkChip(color: theme.warning, ink: theme.ink)),
                  const SizedBox(height: 14),
                  Text('$oldName is replaced', key: const ValueKey('replaced-title'), style: DashText.title(28, color: theme.bone)),
                  const SizedBox(height: 12),
                  Text(
                    bothInstalled ? '$newName is installed. ${why(card)}' : '$newName takes its place. ${why(card)}',
                    key: const ValueKey('replaced-why'),
                    style: DashText.caption(22, color: theme.bone),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    bothInstalled ? 'Nothing is removed unless you choose to.' : 'Nothing is removed unless you choose to: you can remove $oldName once $newName is in.',
                    key: const ValueKey('replaced-keep'),
                    style: DashText.caption(22, color: theme.ash),
                  ),
                  const SizedBox(height: 28),
                  if (bothInstalled) ...[
                    remove,
                    const SizedBox(height: 16),
                    open,
                  ] else ...[
                    get,
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(child: open),
                        const SizedBox(width: 16),
                        Expanded(child: remove),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A word that marks a tile, filled in its colour with the ground's ink on
/// it: "Replaced" in the theme's caution colour (on the card too), "Not
/// trusted" in its fault red.
class MarkChip extends StatelessWidget {
  const MarkChip({super.key, required this.color, required this.ink, this.label = 'Replaced'});
  final Color color, ink;
  final String label;

  static const height = 28.0;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(DashRadius.chip)),
        alignment: Alignment.center,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(DashType.floor, color: ink).copyWith(height: 1.1)),
      );
}

/// A card's button: filled for the main one, outlined for the rest.
class CardButton extends ConsumerWidget {
  const CardButton({super.key, required this.label, required this.onTap, this.filled = false});
  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        height: DashTouch.control,
        constraints: const BoxConstraints(minWidth: DashTouch.min),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: filled ? theme.bone : theme.ink,
          borderRadius: BorderRadius.circular(DashRadius.button),
          border: filled ? null : Border.all(color: theme.slate, width: 1.5),
        ),
        alignment: Alignment.center,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(22, color: filled ? theme.ink : theme.bone)),
      ),
    );
  }
}
