import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card_actions.dart';
import '../../models/catalog_format.dart';
import '../../state/catalog_state.dart';
import '../../state/qr_card.dart';
import '../follow_codes.dart';
import '../../state/link_update.dart';
import '../../state/ota_state.dart';
import '../../state/prompt_turn.dart';
import '../../state/settings_state.dart';
import '../../state/theme_state.dart';
import '../../state/update_offer.dart';
import '../../theme/modal.dart';
import '../../theme/typography.dart';

/// An update checked and ready (`updateCardProvider`), the phone's or one
/// this dashboard downloaded, on its turn.
class UpdateCard extends ConsumerWidget {
  const UpdateCard({super.key});

  static String title(OtaRelease release, {required bool fromPhone}) =>
      fromPhone ? 'OpenDash ${release.version} arrived from your phone' : 'OpenDash ${release.version} is ready to install';

  static String body({required bool fromPhone}) =>
      '${fromPhone ? 'It is checked and ready.' : 'It is downloaded and checked.'} '
      'OpenDash closes for a few seconds while Android installs it. It stays in Settings, Updates.';

  /// A part of OpenDash that is an app of its own (OpenDash Link, the engine
  /// of over-the-air updates): its install or update is put to the rider on
  /// this same card, when no update of OpenDash itself is waiting (that one
  /// goes first, and takes a ready part along where Android can install the
  /// two together).
  ///
  /// A first install is a question about something the rider has not met, so
  /// its title asks to add it and its text starts with what it is for; an
  /// update only says that it is one.
  static String partTitle(CatalogPart part, PartUpdateData data) => data.fresh
      ? 'Add ${part.name} to OpenDash?'
      : '${part.name} ${data.release!.version} is ready to install';

  static String partBody(CatalogPart part, PartUpdateData data) => data.fresh
      ? '${part.why.isEmpty ? 'It is a part of OpenDash.' : part.why} '
          'It is a small app from the OpenDash project, downloaded and checked. Android asks you to confirm. '
          'It stays in Settings, Updates.'
      : 'An update to a part of OpenDash. '
          'It is downloaded and checked; Android asks you to confirm. It stays in Settings, Updates.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(updateCardProvider);
    if (ref.watch(promptTurnProvider) != DashPrompt.update) return const SizedBox.shrink();
    if (release == null) {
      final due = ref.watch(partUpdateCardProvider);
      if (due == null) return const SizedBox.shrink();
      final p = ref.watch(uiThemeProvider);
      final offer = ref.read(partUpdateOfferProvider.notifier);
      final (:part, :data) = due;
      final build = data.release!.build;
      return Positioned(
        left: 240,
        right: 240,
        top: 150,
        child: Container(
          key: const ValueKey('update-card'),
          padding: const EdgeInsets.all(28),
          decoration: DashModal.card(palette: p),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(partTitle(part, data), key: const ValueKey('update-title'), style: DashText.value(30, color: p.bone)),
              const SizedBox(height: 10),
              Text(partBody(part, data), style: DashText.caption(22, color: p.bone)),
              const SizedBox(height: 20),
              CardActions(
                log: {'build': build, 'from': part.id},
                links: [(id: 'update-later', label: 'Not now', onTap: () => offer.later(part.id, build))],
                primary: (id: 'update-install', label: 'Install now', onTap: () => offer.install(part.id, build)),
              ),
            ],
          ),
        ),
      );
    }
    final fromPhone = ref.watch(otaProvider.select((o) => o.fromPhone));
    final p = ref.watch(uiThemeProvider);
    final offer = ref.read(updateOfferProvider.notifier);

    return Positioned(
      left: 240,
      right: 240,
      top: 150,
      child: Container(
        key: const ValueKey('update-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title(release, fromPhone: fromPhone), key: const ValueKey('update-title'), style: DashText.value(30, color: p.bone)),
            const SizedBox(height: 10),
            Text(body(fromPhone: fromPhone), style: DashText.caption(22, color: p.bone)),
            const SizedBox(height: 20),
            CardActions(
              log: {'build': release.build, 'from': fromPhone ? 'phone' : 'dash'},
              links: [
                if (release.notes.trim().isNotEmpty)
                  (id: 'update-notes', label: "What's new", onTap: () => ref.read(otaScreenOpenProvider.notifier).open()),
                (id: 'update-later', label: 'Not now', onTap: () => offer.later(release.build)),
              ],
              primary: (id: 'update-install', label: 'Install now', onTap: () => offer.install(release.build)),
            ),
          ],
        ),
      ),
    );
  }
}

/// No check has been answered for days and the scooter is not on Wi-Fi
/// (`updateNudgeCardProvider`), on its turn: one tap to Wi-Fi settings.
class UpdateNudgeCard extends ConsumerWidget {
  const UpdateNudgeCard({super.key});

  static String title(int days) => "OpenDash hasn't checked for updates in $days days";
  static const body = 'Join Wi-Fi for a minute so it can look.';

  /// Over-the-air updates are on but not set up yet, and cannot be where the
  /// scooter is (`linkNudgeCardProvider`): the same ask, once.
  static const linkTitle = 'Over-the-air updates need Wi-Fi once';
  static const linkBody = 'Join Wi-Fi for a minute so OpenDash can set them up.';

  /// A newer OpenDash is known to exist (`updateHintCardProvider`): learnt
  /// on mobile data, where it cannot be fetched.
  static String hintTitle(String version) => 'OpenDash $version is out';

  /// A newer OpenDash was found in full and can be fetched from here
  /// (`updateAvailableCardProvider`): the rider chooses how.
  static String availableTitle(String version) => 'OpenDash $version is available';
  static const communityLine = 'New versions are announced in the OpenDash community.';
  static const hintBody = "Join Wi-Fi or a phone's hotspot to get it. It cannot arrive over the scooter's mobile data.";

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(updateAvailableCardProvider);
    final hint = found == null ? ref.watch(updateHintCardProvider) : null;
    final days = found == null && hint == null ? ref.watch(updateNudgeCardProvider) : null;
    final forLink = found == null && hint == null && days == null && ref.watch(linkNudgeCardProvider);
    if ((found == null && hint == null && days == null && !forLink) || ref.watch(promptTurnProvider) != DashPrompt.updateNudge) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final nudge = ref.read(updateNudgeProvider.notifier);
    // Where new versions are announced, for a scooter that cannot look
    // itself: one line and the code a tap away, where the list names one.
    final community = forLink || found != null ? null : ref.watch(followLinksProvider)[kCommunityLink];
    void wifi() => ref.read(settingsScreenOpenProvider.notifier).openAt(SettingsSection.connectivity);
    void answer(String a) => found != null
        ? nudge.answeredForAvailable(a, found.build)
        : hint != null
        ? nudge.answeredForHint(a, hint)
        : forLink
        ? nudge.answeredForLink(a)
        : nudge.answered(a, days!);

    return Positioned(
      left: 240,
      right: 240,
      top: 150,
      child: Container(
        key: const ValueKey('update-nudge-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              found != null
                  ? availableTitle(found.version)
                  : hint != null
                  ? hintTitle(hint)
                  : forLink
                  ? linkTitle
                  : title(days!),
              key: const ValueKey('update-nudge-title'),
              style: DashText.value(30, color: p.bone),
            ),
            const SizedBox(height: 10),
            Text(
              found != null
                  ? '${updateSizeLead(found.size)}$updateCardNote'
                  : hint != null
                  ? hintBody
                  : forLink
                  ? linkBody
                  : body,
              key: const ValueKey('update-nudge-body'),
              style: DashText.caption(22, color: p.bone),
            ),
            if (community != null) ...[
              const SizedBox(height: 10),
              Text(UpdateNudgeCard.communityLine, key: const ValueKey('update-nudge-community'), style: DashText.caption(20, color: p.ash)),
            ],
            const SizedBox(height: 20),
            CardActions(
              log: found != null
                  ? {'for': 'available', 'build': found.build}
                  : hint != null
                  ? {'for': 'hint', 'version': hint}
                  : forLink
                  ? const {'for': 'link'}
                  : {'days': days},
              links: [
                if (community != null)
                  (
                    id: 'update-nudge-code',
                    label: 'Show code',
                    onTap: () => ref.read(qrCardProvider.notifier).show(FollowCodes.communityCard(community), from: 'update-nudge'),
                  ),
                if (found != null)
                  (
                    id: 'update-nudge-wifi',
                    label: 'Wi-Fi',
                    onTap: () {
                      answer('wifi');
                      wifi();
                    },
                  ),
                (id: 'update-nudge-later', label: 'Not now', onTap: () => answer('later')),
              ],
              primary: found != null
                  ? (
                      id: 'update-nudge-download',
                      label: 'Download',
                      onTap: () {
                        answer('download');
                        ref.read(otaProvider.notifier).startDownload();
                      },
                    )
                  : (
                      id: 'update-nudge-wifi',
                      label: 'Wi-Fi',
                      onTap: () {
                        answer('wifi');
                        // Where the quick shade's Wi-Fi long press goes.
                        wifi();
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
