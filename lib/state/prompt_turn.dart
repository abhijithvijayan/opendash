import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/scooter_model.dart';
import '../providers/mock_provider.dart';
import 'access_state.dart';
import 'ask_quota.dart';
import 'community_ask.dart';
import 'crash_recovery.dart';
import 'firmware_state.dart';
import 'flagged_prompt.dart';
import 'gallery_state.dart' show galleryOfferWantedProvider;
import 'hints.dart';
import 'notices_state.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';
import 'storage_wear_state.dart';
import 'terms.dart';
import 'theme_offer.dart';
import 'theme_rate_ask.dart';
import 'theme_states.dart';
import 'link_update.dart';
import 'update_offer.dart';
import 'whats_new.dart';

/// Every prompt, card or dialog that comes up by itself, in the order they
/// take turns: one at a time, the first that wants the screen. Safety layers
/// (side stand, faults, low battery, lock countdowns, alert banners) are not
/// here: they are drawn above all of these whatever is up.
enum DashPrompt {
  /// Nothing else is answered before the terms.
  terms,

  /// What OpenDash needs from Android: the set-up after an install, or what
  /// an app the rider just tapped needs.
  access,

  /// Whether the scooter's buttons may send anything on software or a model
  /// nobody has ridden: decides what the dashboard does.
  uncheckedScooter,

  /// The scooter's software changed under OpenDash: what is shown may be wrong.
  firmwareChanged,

  /// The dashboard just went back to Classic by itself: say why at once.
  themeWithdrawn,

  /// The tour after the rider's own Keep: an answer to their tap.
  themeGuide,

  /// An installed app the catalogue flags: what it does and a one-tap
  /// Remove, at a calm stop in Park.
  flaggedApp,

  /// The head unit's storage is wearing out: about the hardware, before
  /// news about the app.
  storageWarning,

  /// An update is downloaded, checked and ready: one the rider sent from
  /// the phone (an answer to what they just did) or one this dashboard
  /// found and fetched on Wi-Fi. Before the app's own news.
  update,

  /// A notice from the project in the signed catalogue: a known problem,
  /// an update to take, news. Before the app's own news.
  notice,

  /// An update's notes (or the way back to them after a Show me).
  whatsNew,

  /// No check for updates has been answered for days: join Wi-Fi. After
  /// the notes of the build that runs, before tours and offers.
  updateNudge,

  /// A fresh install's tour of its dashboard, once, before any theme card.
  welcomeTour,

  /// A new theme to try; while What's new is unread, its notes are the offer.
  themeOffer,

  /// New themes in the gallery: one card per batch, at most one in 14 days.
  galleryOffer,

  /// The community, with its code: two days into an install, then every
  /// three days after Not now, until joined or Don't ask again.
  community,

  /// The theme the rider keeps, to rate: after three days of use, until
  /// they rate it, say Not now (that theme again in 14 days) or Don't ask
  /// again (that theme, for good). At most one ask in two days.
  themeRating,

  /// Where something moved on the rider's own theme after an update.
  themeMoved,

  /// A one-line tip about a gesture: last, and only at a stop where nothing
  /// else came up (`lib/state/hints.dart`).
  hint,
}

/// [UncheckedScooter] as a provider, for the turn.
final uncheckedScooterProvider = Provider<UncheckedScooter?>((ref) {
  final unchecked = ref.watch(vehicleProvider.notifier).unchecked;
  void changed() => ref.invalidateSelf();
  unchecked.addListener(changed);
  ref.onDispose(() => unchecked.removeListener(changed));
  return unchecked.value;
});

/// Whether [p] would be up now, by its own gates (the rider's and the
/// scooter's state), with no other prompt in the way.
final promptWantsProvider = Provider.family<bool, DashPrompt>((ref, p) {
  final wants = _wants(ref, p);
  // One optional ask a day (`askPrompts`), whichever comes first.
  if (!wants || !askPrompts.contains(p)) return wants;
  ref.watch(askQuotaProvider);
  return ref.read(askQuotaProvider.notifier).allows(p);
});

bool _wants(Ref ref, DashPrompt p) => switch (p) {
      // Holds the floor on our own screen unlocked, READY included, though it
      // is drawn parked only: nothing is put to the rider before it.
      DashPrompt.terms => ref.watch(termsPendingProvider) &&
          !ref.watch(vehicleProvider.select((v) => v.locked)) &&
          ref.watch(ownScreenVisibleProvider) &&
          !ref.watch(crashRecoveryProvider.select((c) => c.safeMode)),
      DashPrompt.access => ref.watch(accessProvider.select((a) => a.request != null)),
      DashPrompt.uncheckedScooter =>
        ref.watch(uncheckedScooterProvider) != null && ref.watch(ownScreenVisibleProvider) && !ref.watch(ridingLockoutProvider),
      DashPrompt.firmwareChanged => ref.watch(firmwareChangeNoticeProvider) != null,
      DashPrompt.themeWithdrawn => ref.watch(themeWithdrawnCardProvider) != null,
      DashPrompt.themeGuide => ref.watch(themeGuideProvider) != null,
      DashPrompt.flaggedApp => ref.watch(flaggedPromptProvider.select((a) => a.isNotEmpty)) && ref.watch(homeCalmProvider),
      DashPrompt.storageWarning => ref.watch(storageWarningProvider) != null && ref.watch(homeCalmProvider),
      DashPrompt.update => ref.watch(updateCardProvider) != null || ref.watch(partUpdateCardProvider) != null,
      DashPrompt.notice => ref.watch(noticeWantedProvider) != null,
      DashPrompt.whatsNew => ref.watch(whatsNewCardProvider) != null || ref.watch(whatsNewReturnProvider) != null,
      DashPrompt.updateNudge =>
        ref.watch(updateAvailableCardProvider) != null || ref.watch(updateHintCardProvider) != null || ref.watch(updateNudgeCardProvider) != null || ref.watch(linkNudgeCardProvider),
      DashPrompt.welcomeTour => ref.watch(welcomeTourWantedProvider) != null,
      DashPrompt.themeOffer => ref.watch(themeOfferWantedProvider) != null,
      DashPrompt.galleryOffer => ref.watch(galleryOfferWantedProvider) != null,
      DashPrompt.community => ref.watch(communityAskWantedProvider) != null,
      DashPrompt.themeRating => ref.watch(themeRateAskWantedProvider) != null,
      DashPrompt.themeMoved => ref.watch(themeMovedWantedProvider) != null,
      DashPrompt.hint => ref.watch(hintWantedProvider) != null,
    };

/// The one prompt that may be up now: the first in [DashPrompt]'s order
/// that wants to be. When it is answered the next one comes up.
final promptTurnProvider = Provider<DashPrompt?>((ref) {
  for (final p in DashPrompt.values) {
    if (ref.watch(promptWantsProvider(p))) return p;
  }
  return null;
});

/// A prompt ahead of [p] wants the screen: [p] would not be shown if it
/// asked now. Watches only those ahead, so a prompt can read it for itself.
final promptHeldProvider = Provider.family<bool, DashPrompt>((ref, p) {
  for (final q in DashPrompt.values.takeWhile((q) => q != p)) {
    if (ref.watch(promptWantsProvider(q))) return true;
  }
  return false;
});
