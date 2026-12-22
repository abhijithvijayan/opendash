import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card_actions.dart';
import '../follow_codes.dart';
import '../../state/community_ask.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// Asks the rider to join the community, with its code to scan
/// (`communityAskShownProvider`). "I've joined" and "Don't ask again" end
/// it; Not now brings it back in [CommunityAsk.again].
class CommunityCard extends ConsumerWidget {
  const CommunityCard({super.key});

  static const title = 'Join the OpenDash community';
  static const body = 'Riders help each other there with installing, apps like Google Maps, and every release. '
      'Scan the code with your phone to join on Telegram.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(communityAskShownProvider);
    if (url == null) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final ask = ref.read(communityAskProvider.notifier);
    return Positioned(
      left: 200,
      right: 200,
      top: 130,
      child: Container(
        key: const ValueKey('community-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                RepaintBoundary(
                  child: Container(
                    key: const ValueKey('community-code'),
                    width: 180,
                    height: 180,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(DashRadius.card)),
                    child: CustomPaint(painter: FollowCodes.painter(url)),
                  ),
                ),
                const SizedBox(width: 28),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, key: const ValueKey('community-title'), style: DashText.value(30, color: p.bone)),
                      const SizedBox(height: 10),
                      Text(body, key: const ValueKey('community-body'), style: DashText.caption(22, color: p.bone)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            CardActions(
              links: [
                (id: 'community-never', label: "Don't ask again", onTap: ask.never),
                (id: 'community-later', label: 'Not now', onTap: ask.later),
              ],
              primary: (id: 'community-joined', label: "I've joined", onTap: ask.joined),
            ),
          ],
        ),
      ),
    );
  }
}
