import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/scooter_model.dart';
import '../../providers/mock_provider.dart';
import '../../theme/colors.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import 'card_actions.dart';
import '../../state/prompt_turn.dart';

/// Shown, parked only, when the scooter's own software or its model is
/// one OpenDash has not been checked on. On unchecked software the
/// numbered commands are held until "Use OpenDash here": a command number
/// that has moved could do something other than what the button says.
class UncheckedScooterDialog extends ConsumerWidget {
  const UncheckedScooterDialog({super.key});

  static String body(UncheckedScooter u) => [
        if (u.serviceVersion != null) ...[
          'OpenDash has not been ridden on this scooter\'s software${u.serviceVersion!.isEmpty ? '' : ' (${u.serviceVersion})'}.',
          switch (u.source) {
            StockIdentity.sourceRead =>
              'It has read the scooter\'s own list of commands and will use that, so each button should do what it says, but nobody has tried.',
            StockIdentity.sourceFixture =>
              'It could not read the scooter\'s own list of commands and would use the one recorded for this software, which nobody has tried.',
            _ =>
              'It could not read the scooter\'s own list of commands and has no record of this software. It would use the list of the software it was made on: a button could do something other than what it says.',
          },
          'Its buttons that control the scooter are off until you allow them.',
        ],
        if (u.vehicleType != null)
          'This scooter model (type ${u.vehicleType}) has not been checked. Battery details and gauge scales were set up for the S1 Pro and may be wrong here.',
        'If anything looks wrong, use the stock dashboard.',
      ].join(' ');

  /// The two plain lines a rider reads; [body] is behind "More".
  static String summary(UncheckedScooter u) => u.serviceVersion != null
      ? "OpenDash hasn't been tested on this scooter's software yet. Scooter buttons stay off until you allow them."
      : "OpenDash hasn't been tested on this scooter model yet. Some readings may be wrong.";

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Its own gates (our screen, not riding) are in its want.
    final u = ref.watch(uncheckedScooterProvider);
    if (u == null || ref.watch(promptTurnProvider) != DashPrompt.uncheckedScooter) return const SizedBox.shrink();
    return Positioned.fill(key: const ValueKey('unchecked-scooter'), child: _Card(u));
  }
}

class _Card extends ConsumerStatefulWidget {
  const _Card(this.u);
  final UncheckedScooter u;

  @override
  ConsumerState<_Card> createState() => _CardState();
}

class _CardState extends ConsumerState<_Card> {
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final vehicle = ref.read(vehicleProvider.notifier);
    // A decision: a tap beside the card answers nothing.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: ColoredBox(
        color: DashModal.scrim(),
        child: Center(
          child: Container(
            width: 620,
            padding: const EdgeInsets.all(DashSpace.dialogPad),
            decoration: DashModal.card(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Not checked on this scooter', style: DashText.title(22, color: DashColors.bone)),
                const SizedBox(height: 10),
                Text(UncheckedScooterDialog.summary(widget.u),
                    key: const ValueKey('unchecked-summary'), style: DashText.caption(20, color: DashColors.bone)),
                if (_more) ...[
                  const SizedBox(height: 12),
                  Text(UncheckedScooterDialog.body(widget.u),
                      key: const ValueKey('unchecked-details'), style: DashText.caption(20, color: DashColors.ash)),
                ],
                const SizedBox(height: 24),
                CardActions(
                  links: [
                    if (!_more) (id: 'unchecked-more', label: 'More', onTap: () => setState(() => _more = true)),
                    (id: 'unchecked-later', label: 'Not now', onTap: vehicle.dismissUnchecked),
                  ],
                  primary: (id: 'unchecked-allow', label: 'Use OpenDash here', onTap: vehicle.allowUnchecked),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
