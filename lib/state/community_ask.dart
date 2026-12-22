import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/catalog_format.dart' show kCommunityLink;
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'catalog_state.dart';
import 'notices_state.dart';
import 'prompt_turn.dart';
import 'whats_new.dart';

/// The card that asks a rider to join the community (owner, 2026-12-22):
/// two days into an install, at a calm stop in Park, and again every
/// [again] after Not now, until the rider says they joined or not to ask
/// again. There is no way to know they joined, so the rider is taken at
/// their word. The state is [PrefsKeys.communityAskAt].
final communityAskProvider = NotifierProvider<CommunityAsk, int>(CommunityAsk.new);

class CommunityAsk extends Notifier<int> {
  static const firstAfter = Duration(days: 2);
  static const again = Duration(days: 3);
  static const done = -1;

  @override
  int build() {
    // The catalogue's own community notice asks the same: answered, on the
    // dash or the phone, it counts as Not now here, so the two never come
    // two days apart (owner, 2026-12-22). Known by its address, not its id.
    ref.listen(noticesProvider.select((n) => n.seen), (prev, seen) {
      final url = ref.read(followLinksProvider)[kCommunityLink];
      if (url == null) return;
      final fresh = seen.difference(prev ?? const {});
      if (ref.read(catalogNoticesProvider).any((n) => fresh.contains(n.id) && (n.qr?.url == url || n.action?.url == url))) {
        _noticeAnswered();
      }
    });
    return PrefsService.getInt(PrefsKeys.communityAskAt, 0);
  }

  void _noticeAnswered() {
    if (state == done || !TrustedClock.trusted) return;
    final at = TrustedClock.now().add(again).millisecondsSinceEpoch;
    if (state > at) return;
    _answer('notice', at);
  }

  void joined() => _answer('joined', done);

  void never() => _answer('never', done);

  void later() {
    if (!TrustedClock.trusted) return;
    _answer('later', TrustedClock.now().add(again).millisecondsSinceEpoch);
  }

  void _answer(String answer, int at) {
    logEvent('community', 'ask', {'answer': answer});
    PrefsService.setInt(PrefsKeys.communityAskAt, at);
    state = at;
  }
}

/// The community's address, when its card would come up now. Nothing is
/// decided by a clock that cannot be trusted, and the notes of a new build
/// go first.
final communityAskWantedProvider = Provider<String?>((ref) {
  final at = ref.watch(communityAskProvider);
  if (at == CommunityAsk.done || !TrustedClock.trusted) return null;
  final first = PrefsService.getInt(PrefsKeys.updateFirstTrusted, 0);
  if (first <= 0) return null;
  final due = at > 0 ? at : first + CommunityAsk.firstAfter.inMilliseconds;
  if (TrustedClock.now().millisecondsSinceEpoch < due) return null;
  if (!ref.watch(homeCalmProvider) || ref.watch(whatsNewPendingProvider) != null) return null;
  return ref.watch(followLinksProvider)[kCommunityLink];
});

/// [communityAskWantedProvider] on its turn (`promptTurnProvider`).
final communityAskShownProvider = Provider<String?>(
  (ref) => ref.watch(promptTurnProvider) == DashPrompt.community ? ref.watch(communityAskWantedProvider) : null,
);
