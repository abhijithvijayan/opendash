import 'update_hint.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'link_state.dart';
import 'link_update.dart';
import 'ota_state.dart';
import 'screen_state.dart';
import 'whats_new.dart';

/// The build whose card was answered during this stop in Park, or null.
/// "Not now" (or "Install now", whatever Android's installer then says)
/// puts it away until the scooter leaves Park, unlocked: the next stop in
/// Park brings it back. The bell and the Updates row keep saying it waits.
final updateOfferProvider = NotifierProvider<UpdateOffer, int?>(UpdateOffer.new);

class UpdateOffer extends Notifier<int?> {
  @override
  int? build() {
    ref.listen(vehicleProvider.select((v) => !v.locked && v.vehicleState == VehicleState.parked), (_, parked) {
      if (!parked && state != null) state = null;
    });
    return null;
  }

  // A build from the phone keeps the event it always had.
  void _log(int build, String answer) =>
      logEvent('selfupdate', ref.read(otaProvider).fromPhone ? 'phone_card' : 'update_card', {'build': build, 'answer': answer});

  void later(int build) {
    _log(build, 'later');
    state = build;
  }

  /// The install's own gates, passcode and Android's confirmation follow.
  void install(int build) {
    _log(build, 'install');
    state = build;
    ref.read(otaProvider.notifier).startInstall();
  }
}

/// An update verified and ready, the phone's or one this dashboard
/// downloaded, that the card would show now: in Park on our own home
/// screen, unlocked, proven stopped and calm (`homeCalmProvider`), not
/// skipped, not answered during this stop. Gone once it is installing,
/// installed or replaced.
final updateCardProvider = Provider<OtaRelease?>((ref) {
  final ota = ref.watch(otaProvider);
  final release = ota.release;
  if (ota.status != OtaStatus.ready || release == null || !ota.offered) return null;
  if (ref.watch(updateOfferProvider) == release.build) return null;
  if (ref.watch(screenStateProvider) != ScreenState.parked) return null;
  // OpenDash Link is coming down too: a few seconds more and the two go to
  // Android together, instead of the rider being asked twice.
  if (ref.watch(linkUpdateProvider.select((l) => l.status == LinkUpdateStatus.downloading))) return null;
  return ref.watch(homeCalmProvider) ? release : null;
});

/// With no answered check for this long, a card asks for Wi-Fi: on the
/// scooter's mobile data GitHub mostly never answers.
const staleCheckAfter = Duration(days: 10);

/// The card asking for Wi-Fi, once answered, stays away this long.
const staleNudgeQuiet = Duration(days: 3);

/// The days since a check last got an answer (or, never answered, since
/// this install first had a trusted clock, [firstTrustedMs]) when the card
/// asking for Wi-Fi is due by its own rules, else null: automatic checks
/// on, a trusted clock, at least [staleCheckAfter], not on Wi-Fi now (where
/// the check runs by itself), no update already offered, and not answered
/// in the last [staleNudgeQuiet].
int? staleCheckDays({
  required OtaData ota,
  required bool trusted,
  required int nowMs,
  required int firstTrustedMs,
  required bool wifi,
  required int laterMs,
}) {
  if (!ota.auto || !trusted || wifi || ota.checking) return null;
  if (ota.offered && ota.status != OtaStatus.upToDate) return null;
  final since = ota.checkedAtMs ?? (firstTrustedMs > 0 ? firstTrustedMs : null);
  if (since == null || nowMs < since) return null;
  final days = (nowMs - since) ~/ Duration.millisecondsPerDay;
  if (days < staleCheckAfter.inDays) return null;
  if (laterMs > 0 && nowMs >= laterMs && nowMs - laterMs < staleNudgeQuiet.inMilliseconds) return null;
  return days;
}

/// When the rider last answered the card asking for Wi-Fi (trusted clock,
/// ms; 0 for never).
final updateNudgeProvider = NotifierProvider<UpdateNudge, int>(UpdateNudge.new);

class UpdateNudge extends Notifier<int> {
  @override
  int build() => PrefsService.getInt(PrefsKeys.updateNudgeLater, 0);

  /// [answer]: `wifi` or `later`. Either keeps the card away for
  /// [staleNudgeQuiet]; once Wi-Fi joins the check runs by itself.
  /// The same card asking for Wi-Fi so over-the-air updates can be set up
  /// ([linkNudgeCardProvider]); the same quiet follows.
  void answeredForLink(String answer) {
    logEvent('link', 'wifi_card', {'answer': answer});
    final now = TrustedClock.now().millisecondsSinceEpoch;
    PrefsService.setInt(PrefsKeys.updateNudgeLater, now);
    state = now;
  }

  /// The card for a release found and not fetched ([updateAvailableCardProvider]).
  void answeredForAvailable(String answer, int build) {
    logEvent('selfupdate', 'available_card', {'build': build, 'answer': answer});
    final now = TrustedClock.now().millisecondsSinceEpoch;
    PrefsService.setInt(PrefsKeys.updateNudgeLater, now);
    state = now;
  }

  /// The same card naming a newer version ([updateHintCardProvider]).
  void answeredForHint(String answer, String version) {
    logEvent('selfupdate', 'hint_card', {'version': version, 'answer': answer});
    final now = TrustedClock.now().millisecondsSinceEpoch;
    PrefsService.setInt(PrefsKeys.updateNudgeLater, now);
    state = now;
  }

  void answered(String answer, int days) {
    logEvent('selfupdate', 'stale_card', {'days': days, 'answer': answer});
    final now = TrustedClock.now().millisecondsSinceEpoch;
    PrefsService.setInt(PrefsKeys.updateNudgeLater, now);
    state = now;
  }
}

/// Whether over-the-air updates are on but cannot set themselves up where the
/// scooter is: the link's config or its engine app (OpenDash Link) is still
/// missing, this build could fetch them, and the scooter is on mobile data
/// with no link, where nothing answers. A minute of Wi-Fi does it, once.
///
/// Not when the engine is already downloaded and waiting (its own card asks),
/// and not in a build that cannot ask for the config itself (the companion
/// sets that one up).
bool linkSetupNeedsWifi({
  required bool enabled,
  required bool canFetch,
  required bool wifi,
  required bool up,
  required bool hasConfig,
  required bool engineMissing,
  required bool engineReady,
}) {
  if (!enabled || !canFetch || wifi || up) return false;
  if (engineMissing && engineReady) return false;
  return !hasConfig || engineMissing;
}

/// [linkSetupNeedsWifi] at a calm stop in Park on our own home screen, on
/// the same card and the same quiet as the stale-check one: answered, either
/// stays away for [staleNudgeQuiet], and the stale-check card goes first.
final linkNudgeCardProvider = Provider<bool>((ref) {
  if (ref.watch(screenStateProvider) != ScreenState.parked || !ref.watch(homeCalmProvider)) return false;
  if (ref.watch(updateNudgeCardProvider) != null) return false;
  final link = ref.watch(linkStateProvider);
  final engine = ref.watch(linkUpdateProvider);
  if (!linkSetupNeedsWifi(
    enabled: link.enabled,
    canFetch: LinkNotifier.canFetch,
    wifi: ref.watch(vehicleProvider.select((v) => v.wifiConnected)),
    up: link.up && link.hasConfig && !engine.fresh,
    hasConfig: link.hasConfig,
    engineMissing: engine.fresh,
    engineReady: engine.status == LinkUpdateStatus.ready,
  )) {
    return false;
  }
  if (!TrustedClock.trusted) return true;
  final laterMs = ref.watch(updateNudgeProvider);
  final nowMs = TrustedClock.now().millisecondsSinceEpoch;
  return !(laterMs > 0 && nowMs >= laterMs && nowMs - laterMs < staleNudgeQuiet.inMilliseconds);
});

/// A newer OpenDash is known to exist, learnt on mobile data where it cannot
/// be fetched ([updateHintProvider]): the version to name on the card that
/// asks for Wi-Fi, at a calm stop in Park on our own home screen, unless the
/// rider answered that card in the last [staleNudgeQuiet]. Before the other
/// two reasons for the same card: this one is a fact, not a guess.
final updateHintCardProvider = Provider<String?>((ref) {
  final version = ref.watch(updateHintProvider);
  if (version == null) return null;
  // Found in full (the link carried the check): that card offers it.
  if (ref.watch(otaProvider.select((o) => o.release != null))) return null;
  if (ref.watch(screenStateProvider) != ScreenState.parked || !ref.watch(homeCalmProvider)) return null;
  if (ref.watch(vehicleProvider.select((v) => v.wifiConnected))) return null;
  final laterMs = ref.watch(updateNudgeProvider);
  final nowMs = TrustedClock.now().millisecondsSinceEpoch;
  if (laterMs > 0 && nowMs >= laterMs && nowMs - laterMs < staleNudgeQuiet.inMilliseconds) return null;
  return version;
});

/// A newer OpenDash was found and is not fetched, away from Wi-Fi: the
/// release to offer at a calm stop in Park on our own home screen, unless
/// the rider answered the card in the last [staleNudgeQuiet].
///
/// The update link exists to bring the news of an update to a scooter on
/// its SIM; fetching it there is the rider's choice, and a slow one (47 MB
/// took 15 minutes on the owner's, 2026-12-22). Until then a release
/// found in the background lit the bell and nothing else. On Wi-Fi it
/// downloads by itself and its own card follows.
final updateAvailableCardProvider = Provider<OtaRelease?>((ref) {
  final ota = ref.watch(otaProvider);
  final release = ota.release;
  if (ota.status != OtaStatus.available || release == null || !ota.offered) return null;
  if (ref.watch(screenStateProvider) != ScreenState.parked || !ref.watch(homeCalmProvider)) return null;
  if (ref.watch(vehicleProvider.select((v) => v.wifiConnected))) return null;
  final laterMs = ref.watch(updateNudgeProvider);
  final nowMs = TrustedClock.now().millisecondsSinceEpoch;
  if (laterMs > 0 && nowMs >= laterMs && nowMs - laterMs < staleNudgeQuiet.inMilliseconds) return null;
  return release;
});

/// A size as Updates has always said it.
int updateMegabytes(num bytes) => (bytes / (1024 * 1024)).round();

/// "45 MB. " or nothing when the release does not say its size.
String updateSizeLead(int bytes) => bytes > 0 ? '${updateMegabytes(bytes)} MB. ' : '';

/// What a download away from Wi-Fi costs, said before it starts.
const updateOnMobileNote = 'Over mobile data it can take 15 minutes or more, and keeps going while you ride. Wi-Fi is much quicker.';

/// The same on the home card, in fewer words.
const updateCardNote = 'It can take 15 minutes or more. Wi-Fi is quicker.';

/// [staleCheckDays] at a calm stop in Park on our own home screen. Decided
/// again at every change of screen, so the days are counted at each stop.
final updateNudgeCardProvider = Provider<int?>((ref) {
  if (ref.watch(screenStateProvider) != ScreenState.parked || !ref.watch(homeCalmProvider)) return null;
  return staleCheckDays(
    ota: ref.watch(otaProvider),
    trusted: TrustedClock.trusted,
    nowMs: TrustedClock.now().millisecondsSinceEpoch,
    firstTrustedMs: PrefsService.getInt(PrefsKeys.updateFirstTrusted, 0),
    wifi: ref.watch(vehicleProvider.select((v) => v.wifiConnected)),
    laterMs: ref.watch(updateNudgeProvider),
  );
});
