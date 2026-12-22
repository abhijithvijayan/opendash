import 'package:flutter/widgets.dart';

import '../../screens/settings/widgets.dart' show PrimaryButton, TextButtonLink;
import '../../services/analytics_logger.dart';

/// One key of a card: its id is its widget key and what a tap logs.
typedef CardAction = ({String id, String label, VoidCallback onTap});

/// The keys of every card core puts up, modal or floating (UX audit
/// 2026-12-06, §3.1): the one [primary] as core's [PrimaryButton], the
/// others as text links to its left. Words, one per role: "Not now"
/// defers, "Got it" acknowledges, "Cancel" aborts, "Close" leaves a list.
class CardActions extends StatelessWidget {
  const CardActions({super.key, required this.primary, this.links = const [], this.log});
  final CardAction primary;
  final List<CardAction> links;

  /// Logged with each tap.
  final Map<String, Object?>? log;

  VoidCallback _tap(CardAction a) => () {
        uiTap(a.id, log);
        a.onTap();
      };

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in links) ...[
                TextButtonLink(a.label, key: ValueKey(a.id), onTap: _tap(a)),
                const SizedBox(width: 8),
              ],
              PrimaryButton(primary.label, key: ValueKey(primary.id), onTap: _tap(primary)),
            ],
          ),
        ),
      );
}
