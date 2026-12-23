import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/release_notes.dart';
import '../providers/mock_provider.dart';
import '../screens/diagnostics/diagnostics_screen.dart' show diagTabProvider, DiagTab;
import '../screens/diagnostics/system_tab.dart' show diagSystemFocusProvider, SystemFocus;
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../themes/engine/theme_api.dart';
import '../themes/registry.dart';
import 'active_theme.dart';
import 'alert_state.dart';
import 'apps_state.dart';
import 'control_panel.dart';
import 'crash_recovery.dart';
import 'gallery_state.dart' show galleryOfferProvider, openThemeListAtGallery;
import 'greeting_state.dart';
import 'helper_status.dart';
import 'island_guide.dart';
import 'media_state.dart';
import 'ota_state.dart';
import 'qr_card.dart' show qrCardProvider;
import 'passcode_gate.dart';
import 'prompt_surface.dart';
import 'prompt_turn.dart';
import 'riding_lockout.dart';
import 'riding_settings.dart';
import 'safety_screen.dart';
import 'scooter_capabilities.dart';
import 'screen_state.dart';
import 'settings_state.dart';
import 'theme_offer.dart';
import 'theme_states.dart';
import 'theme_trial.dart';
import 'widget_panel_state.dart';

/// The notes of an update the rider has not closed yet; null on a fresh
/// install, and once closed (`PrefsKeys.whatsNewSeen`).
///
/// It carries a theme the update brought: while it is pending the theme
/// card stays down, its themes line is the offer, and closing it answers
/// the offer, so one update never asks twice in a row.
final whatsNewPendingProvider = NotifierProvider<WhatsNew, ReleaseNotes?>(WhatsNew.new);

/// The version What's New reads its notes for: the app's own, except that
/// tests pin it to a version whose notes they are written against. Anything
/// that reads the notes of "this version" reads it here.
String whatsNewVersion = appVersion;

class WhatsNew extends Notifier<ReleaseNotes?> {
  /// Once per start, before anything of this run is stored: an install that
  /// ran before has seen no notes ("0"); a fresh install has nothing to be
  /// told and starts at this version.
  static void decideSeen() {
    if (PrefsService.has(PrefsKeys.whatsNewSeen)) return;
    PrefsService.setString(PrefsKeys.whatsNewSeen, _ranBefore() ? '0' : whatsNewVersion);
  }

  /// A fresh install's first start: nothing decided yet and no sign of an
  /// earlier run (counted, welcomed, a look stored). Read before
  /// [decideSeen] stores anything.
  static bool firstStart() => !PrefsService.has(PrefsKeys.whatsNewSeen) && !_ranBefore();

  static bool _ranBefore() =>
      PrefsService.getBool(PrefsKeys.usagePingCounted, false) ||
      PrefsService.getBool(PrefsKeys.accessWelcomed, false) ||
      PrefsService.has(PrefsKeys.theme) ||
      PrefsService.has(PrefsKeys.themeChoice) ||
      PrefsService.has(PrefsKeys.themeSeen);

  @override
  ReleaseNotes? build() {
    if (!PrefsService.has(PrefsKeys.whatsNewSeen)) return null;
    final seen = PrefsService.getString(PrefsKeys.whatsNewSeen, whatsNewVersion);
    // From 0.4 or 0.5: the guide to all of 0.6 in place of one update's list.
    final guide = seen == whatsNewVersion ? null : upgradeGuideFor(seen, whatsNewVersion);
    if (guide != null) return guide;
    final notes = notesFor(whatsNewVersion);
    if (notes == null) return null;
    return compareVersions(notes.version, seen) > 0 ? notes : null;
  }

  bool _cardLogged = false;

  /// Logged once a run, however often a ride hides it and a stop brings it back.
  void cardShown() {
    final notes = state;
    if (notes == null || _cardLogged) return;
    _cardLogged = true;
    logEvent('whats_new', 'shown', {'version': notes.version, 'via': 'card'});
    // The guide's island page is shown on the island itself: its own guide,
    // again, the first time it is over an app.
    if (notes.guide) ref.read(islandGuideProvider.notifier).replay();
  }

  /// The card's own close, without opening the list.
  void dismiss() {
    final notes = state;
    if (notes == null) return;
    logEvent('whats_new', 'dismissed', {'version': notes.version, 'via': 'card'});
    seen();
  }

  /// Closed: stored, the way back dropped, and a theme the update brought
  /// that was not tried is answered "Not now" (its dot on Settings → Display).
  void seen() {
    ref.read(whatsNewVisitProvider.notifier).clear();
    final notes = state;
    if (notes == null) return;
    PrefsService.setString(PrefsKeys.whatsNewSeen, whatsNewVersion);
    state = null;
    // The guide has a page for the gallery: its card right after would ask
    // again (upgrade from 0.4.0, 2026-12-16). Its dot stays.
    if (notes.guide) ref.read(galleryOfferProvider.notifier).answered('guide');
    ref.read(themeOfferProvider.notifier).notNow();
  }
}

/// The upgrade guide's heading, named for the release the rider last saw:
/// a 0.4 rider was told "since 0.5" (upgrade from 0.4.0 on api29_test,
/// 2026-12-12). Read while the guide is up, before it is closed and stored.
String upgradeGuideHeading() {
  final seen = PrefsService.getString(PrefsKeys.whatsNewSeen, '');
  final m = RegExp(r'^0\.(\d+)\.').firstMatch(seen);
  final minor = m == null ? null : int.tryParse(m.group(1)!);
  return minor != null && minor >= 3 && minor <= 5 ? "What's changed since 0.$minor" : "What's new in 0.6";
}

/// The lines to show for [notes]: a theme on offer that the notes do not
/// mention gets a line of its own at the top, and a line for something
/// [scooter] lacks is left out.
/// Several on offer at once are one line to the theme list, unless the
/// notes already have one.
List<ReleaseNote> linesFor(ReleaseNotes notes, List<String> offered, ScooterCapabilities scooter) => [
      // The guide has its own page for themes.
      if (!notes.guide && offered.length == 1 && !notes.items.any((n) => n.showMe == ShowMe.tryTheme && n.theme == offered.single))
        ReleaseNote('theme-${offered.single}', 'Theme: ${themeById(offered.single).name}. Try it for ${ThemeTrialNotifier.length} seconds.',
            kind: NoteKind.added, showMe: ShowMe.tryTheme, theme: offered.single),
      if (!notes.guide && offered.length > 1 && !notes.items.any((n) => n.showMe == ShowMe.themes))
        ReleaseNote('themes-new', '${offered.length} new themes to try: ${themeById(offered.first).name} and more, in Settings → Display.',
            kind: NoteKind.added, showMe: ShowMe.themes),
      for (final n in notes.items)
        if (switch (n.needs) {
          null => true,
          NoteNeed.customRide => scooter.customRide,
        })
          n,
    ];

final whatsNewLinesProvider = Provider.family<List<ReleaseNote>, ReleaseNotes>(
    (ref, notes) => linesFor(notes, ref.watch(themeOfferBatchProvider), ref.watch(scooterCapabilitiesProvider)));

/// Lines with somewhere to go here that the rider has not opened.
final whatsNewLeftProvider = Provider.family<int, ReleaseNotes>((ref, notes) {
  final visit = ref.watch(whatsNewVisitProvider);
  final here = ref.watch(showMeHereProvider);
  return ref
      .watch(whatsNewLinesProvider(notes))
      .where((n) => showMeLabel(n, here) != null && !(visit?.of(notes).contains(n.id) ?? false))
      .length;
});

/// What decides whether a Show me has anything to show: the rider's kept
/// theme, the themes they may pick, the theme on screen, True Range, and
/// DIY mode as the scooter has sent it.
typedef ShowMeHere = ({String kept, Set<String> selectable, DashSkin skin, bool trueRange, bool customRide, bool helper});

final showMeHereProvider = Provider<ShowMeHere>((ref) => (
      kept: ref.watch(storedThemeIdProvider),
      selectable: {for (final t in ref.watch(selectableThemesProvider)) t.id},
      skin: ref.watch(activeSkinProvider),
      trueRange: ref.watch(ridingSettingsProvider.select((s) => s.isOn(RidingFeature.predictedRange))),
      customRide: ref.watch(vehicleProvider.select((v) => v.customRide.known)),
      helper: ref.watch(helperStatusProvider.select((s) => s.carried)),
    ));

/// The label of a line's key, or null when tapping it would not land on
/// what the line says ([act]); then the line has no key.
String? showMeLabel(ReleaseNote n, ShowMeHere here) => switch (n.showMe) {
      null => null,
      // On the theme already: it is what the rider is looking at.
      // Beta, withdrawn or on an unknown channel: the trial would refuse it.
      ShowMe.tryTheme => here.kept == n.theme || !here.selectable.contains(n.theme) ? null : 'Try ${themeById(n.theme!).name}',
      // Only with a theme to try there: on stable, a beta one is not listed.
      ShowMe.themes => here.selectable.any((t) => t != here.kept && t != classicTheme.id) ? 'Show me' : null,
      ShowMe.themeList => 'Show me',
      ShowMe.themePage => 'Show me',
      ShowMe.tripPage => here.skin.tour?.panel?.trip == null ? null : 'Show me',
      ShowMe.themeGuide => 'Show me',
      ShowMe.helper => here.helper ? 'Show me' : null,
      // Its figures are in Diagnostics only while it is on.
      ShowMe.trueRange => here.trueRange ? 'Show me' : null,
      ShowMe.customRide => here.customRide ? 'Show me' : null,
      // The line says "pull down from the top".
      ShowMe.quickControls => here.skin.host.quickControls == QuickControlsPull.rightEdge ? null : 'Show me',
      ShowMe.connectivity => 'Show me',
      ShowMe.appearance => 'Show me',
      ShowMe.diagnostics => 'Show me',
      ShowMe.firmware => 'Show me',
      ShowMe.memory => 'Show me',
      ShowMe.storage => 'Show me',
      ShowMe.store => 'Show me',
      ShowMe.companion => 'Show me',
      ShowMe.updates => 'Show me',
      ShowMe.search => 'Show me',
      ShowMe.apps => 'Show me',
      ShowMe.settings => 'Show me',
      ShowMe.shortcutKey => 'Show me',
    };

/// The card at a stop: an update's notes not yet closed, the dash on our own
/// screen with nothing else open, unlocked, proven stopped, and nothing
/// asking for the rider's attention.
final whatsNewCardProvider = Provider<ReleaseNotes?>((ref) {
  final notes = ref.watch(whatsNewPendingProvider);
  if (notes == null || ref.watch(whatsNewListProvider) != null || ref.watch(whatsNewVisitProvider) != null) return null;
  return ref.watch(homeCalmProvider) ? notes : null;
});

/// The lines a Show me has opened from a list the rider has not closed:
/// the list is left for a look and comes back, as a link in a list does.
class WhatsNewVisit {
  const WhatsNewVisit(this.notes, this.ids, [this.stops = 0]);
  final ReleaseNotes notes;
  final Set<String> ids;

  /// Stops begun since the last Show me; a ride sets it to the cap.
  final int stops;

  Set<String> of(ReleaseNotes n) => identical(n, notes) ? ids : const {};
}

/// Kept as `version|id,id|stops` so a restart keeps the ticks and the way
/// back; closing the list (the version seen) clears it.
final whatsNewVisitProvider = NotifierProvider<WhatsNewVisits, WhatsNewVisit?>(WhatsNewVisits.new);

class WhatsNewVisits extends Notifier<WhatsNewVisit?> {
  /// "Back to What's new" goes after this many stops, or one ride.
  static const stopCap = 2;

  @override
  WhatsNewVisit? build() {
    // A write at most once per stop and once per ride, and only while the
    // way back is still offered (the eMMC rule).
    ref.listen(screenStateProvider, (was, now) {
      final v = state;
      if (v == null || v.stops >= stopCap) return;
      if (now == ScreenState.riding && was != ScreenState.riding) {
        _save(WhatsNewVisit(v.notes, v.ids, stopCap));
      } else if (now == ScreenState.parked && was != ScreenState.parked && was != null) {
        _save(WhatsNewVisit(v.notes, v.ids, v.stops + 1));
      }
    });
    final notes = ref.read(whatsNewPendingProvider);
    final parts = PrefsService.getString(PrefsKeys.whatsNewVisited, '').split('|');
    if (notes == null || parts.length < 2 || parts[0] != notes.version) return null;
    final ids = parts[1].split(',').where((i) => i.isNotEmpty).toSet();
    final stops = parts.length > 2 ? int.tryParse(parts[2]) ?? 0 : 0;
    return ids.isEmpty ? null : WhatsNewVisit(notes, ids, stops);
  }

  void _save(WhatsNewVisit v) {
    state = v;
    PrefsService.setString(PrefsKeys.whatsNewVisited, '${v.notes.version}|${v.ids.join(',')}|${v.stops}');
  }

  void add(ReleaseNotes notes, String id) => _save(WhatsNewVisit(notes, {...?state?.of(notes), id}));

  void clear() {
    state = null;
    PrefsService.remove(PrefsKeys.whatsNewVisited);
  }
}

/// The way back to the list after a Show me: once the place it opened is
/// closed or done with and the dash is calm, the same gate as the card's.
/// It is offered at [WhatsNewVisits.stopCap] stops at most, and a ride ends it.
final whatsNewReturnProvider = Provider<WhatsNewVisit?>((ref) {
  final visit = ref.watch(whatsNewVisitProvider);
  if (visit == null || visit.stops >= WhatsNewVisits.stopCap || ref.watch(whatsNewListProvider) != null) return null;
  return ref.watch(homeCalmProvider) ? visit : null;
});

/// The card or the way back may be up: What's new's turn
/// (`promptTurnProvider`). The list, opened by the rider, does not wait.
final whatsNewTurnProvider = Provider<bool>((ref) => ref.watch(promptTurnProvider) == DashPrompt.whatsNew);

/// The dash on our own screen in PARK with nothing else open, unlocked,
/// proven stopped, and nothing asking for the rider's attention: where a
/// card about the app itself may come up. Never in READY: the throttle is
/// live at a red light (UX audit 2026-12-06, C1). Which card, when several
/// want to, is `promptTurnProvider`'s to decide, not this gate's.
final homeCalmProvider = Provider<bool>((ref) {
  final home = ref.watch(screenStateProvider) == ScreenState.parked &&
      !ref.watch(settingsScreenOpenProvider) &&
      !ref.watch(appLauncherOpenProvider) &&
      !ref.watch(diagnosticsOpenProvider) &&
      !ref.watch(btScreenOpenProvider) &&
      !ref.watch(otaScreenOpenProvider) &&
      !ref.watch(controlPanelOpenProvider) &&
      ref.watch(whatsNewListProvider) == null;
  final calm = ref.watch(vehicleProvider.select((v) => !v.locked && v.provenStopped)) &&
      !ref.watch(ridingLockoutProvider) &&
      ref.watch(ownScreenVisibleProvider) &&
      ref.watch(visibleAlertsProvider.select((a) => a.isEmpty)) &&
      ref.watch(safetyScreenProvider.select((s) => s.screen == null)) &&
      ref.watch(themeTrialProvider) == null &&
      ref.watch(greetingProvider) == null &&
      !ref.watch(passcodeGateProvider.select((g) => g.open));
  return home && calm;
});

/// The page of [upgradeGuide] on screen: kept while a Show me is away, so
/// the way back lands where the rider left. In memory: a restart starts
/// the guide again at its first page, the ticks kept.
final guidePageProvider = NotifierProvider<GuidePage, int>(GuidePage.new);

class GuidePage extends Notifier<int> {
  @override
  int build() => 0;
  void set(int page) => state = page.clamp(0, upgradeGuide.items.length - 1);
}

/// The list, open from the card or from Settings → About. It closes at a
/// lock, on the move, with our screen gone or a new session, and those
/// closes leave it unseen, so the card comes back at the next stop.
final whatsNewListProvider = NotifierProvider<WhatsNewList, ReleaseNotes?>(WhatsNewList.new);

class WhatsNewList extends Notifier<ReleaseNotes?> {
  @override
  ReleaseNotes? build() {
    autoCloseOverlay(ref, _drop);
    onOwnScreenLost(ref, _drop);
    return null;
  }

  void _drop() => state = null;

  bool get _canOpen => !ridingOrLocked(ref) && ref.read(ownScreenVisibleProvider);

  void open({required String via}) {
    final notes = ref.read(whatsNewVisitProvider)?.notes ?? ref.read(whatsNewPendingProvider) ?? notesFor(whatsNewVersion);
    if (notes == null || !_canOpen) return;
    logEvent('whats_new', 'shown', {'version': notes.version, 'via': via});
    state = notes;
  }

  /// The guide to 0.6 again, or for a rider who never got it (a fresh
  /// install, a beta), from Settings → General → Guides.
  void openGuide() {
    if (!_canOpen) return;
    ref.read(whatsNewVisitProvider.notifier).clear();
    ref.read(guidePageProvider.notifier).set(0);
    logEvent('whats_new', 'shown', {'version': upgradeGuide.version, 'via': 'guides'});
    state = upgradeGuide;
  }

  /// Back from a Show me, where the rider left it.
  void reopen() {
    final notes = ref.read(whatsNewVisitProvider)?.notes;
    if (notes == null || !_canOpen) return;
    logEvent('whats_new', 'return', {'version': notes.version, 'left': ref.read(whatsNewLeftProvider(notes))});
    state = notes;
  }

  /// Closed by the rider: seen, and no way back offered.
  void close() {
    final notes = state;
    if (notes == null) return;
    logEvent('whats_new', 'dismissed', {'version': notes.version, 'via': 'list'});
    state = null;
    ref.read(whatsNewPendingProvider.notifier).seen();
  }

  /// A Show me: a detour, not a close. The line is marked, the notes stay
  /// unseen, and [whatsNewReturnProvider] brings the rider back.
  void act(ReleaseNote n) {
    final notes = state;
    if (notes == null || ridingOrLocked(ref)) return;
    logEvent('whats_new', 'action', {'version': notes.version, 'item': n.id});
    ref.read(whatsNewVisitProvider.notifier).add(notes, n.id);
    state = null;
    runShowMe(ref, n.showMe, theme: n.theme);
  }
}

/// Where a Show me goes: What's new's lines and the tips (`hints.dart`).
void runShowMe(Ref ref, ShowMe? showMe, {String? theme}) {
  void home() {
    ref.read(settingsScreenOpenProvider.notifier).close();
    ref.read(diagnosticsOpenProvider.notifier).close();
  }

  void settings(SettingsSection s) {
    ref.read(diagnosticsOpenProvider.notifier).close();
    ref.read(settingsScreenOpenProvider.notifier).open();
    ref.read(settingsSectionProvider.notifier).set(s);
  }

  switch (showMe) {
    case ShowMe.tryTheme:
      home();
      if (ref.read(themeOfferProvider) == theme) {
        ref.read(themeOfferProvider.notifier).tryIt(source: 'whats_new');
      } else {
        ref.read(themeTrialProvider.notifier).start(theme!, source: 'whats_new');
      }
    case ShowMe.themePage:
      ref.read(diagnosticsOpenProvider.notifier).close();
      openThemeList(ref);
    case ShowMe.themes || ShowMe.themeList:
      ref.read(diagnosticsOpenProvider.notifier).close();
      if (ref.read(themeOfferProvider) != null) {
        ref.read(themeOfferProvider.notifier).seeAll();
      } else if (showMe == ShowMe.themeList) {
        // Its lines are about the gallery: Get themes.
        openThemeListAtGallery(ref);
      } else {
        openThemeList(ref);
      }
    case ShowMe.tripPage:
      home();
      final panel = ref.read(activeSkinProvider).tour?.panel;
      if (panel?.trip case final page?) {
        if (panel!.id == ClassicParts.widgetPagesId) {
          // Already there: no turn (a set swung the panel 2 → 1 → 2, owner's log).
          if (ref.read(widgetPageProvider) != page) ref.read(widgetPageProvider.notifier).set(page);
        } else {
          ref.read(clusterPageRequestProvider.notifier).show(panel.id, page);
        }
      }
    case ShowMe.themeGuide:
      home();
      ref.read(themeGuideProvider.notifier).replay();
    case ShowMe.helper:
      ref.read(otaScreenOpenProvider.notifier).open(helperFirst: true);
    case ShowMe.trueRange:
      ref.read(diagTabProvider.notifier).set(DiagTab.battery);
      ref.read(diagnosticsOpenProvider.notifier).open();
    case ShowMe.customRide:
      settings(SettingsSection.riding);
    case ShowMe.quickControls:
      // As a pull from the top: at a stop only (refused above), and the
      // way back comes once it is closed ([homeCalmProvider]).
      home();
      ref.read(controlPanelOpenProvider.notifier).open();
    case ShowMe.connectivity:
      settings(SettingsSection.connectivity);
    case ShowMe.appearance:
      settings(SettingsSection.display);
    case ShowMe.diagnostics:
      ref.read(diagTabProvider.notifier).set(DiagTab.overview);
      ref.read(diagnosticsOpenProvider.notifier).open();
    case ShowMe.firmware:
      ref.read(otaScreenOpenProvider.notifier).open(firmwareFirst: true);
    case ShowMe.memory:
      ref.read(diagSystemFocusProvider.notifier).set(SystemFocus.memory);
      ref.read(diagTabProvider.notifier).set(DiagTab.system);
      ref.read(diagnosticsOpenProvider.notifier).open();
    case ShowMe.storage:
      ref.read(diagSystemFocusProvider.notifier).set(SystemFocus.storage);
      ref.read(diagTabProvider.notifier).set(DiagTab.system);
      ref.read(diagnosticsOpenProvider.notifier).open();
    case ShowMe.apps:
      home();
      ref.read(appLauncherOpenProvider.notifier).open();
    case ShowMe.settings:
      ref.read(diagnosticsOpenProvider.notifier).close();
      ref.read(settingsScreenOpenProvider.notifier).open();
    case ShowMe.shortcutKey:
      settings(SettingsSection.display);
      ref.read(shortcutFocusProvider.notifier).open();
    case ShowMe.store:
      home();
      ref.read(appLauncherOpenProvider.notifier).open(store: true);
    case ShowMe.companion:
      home();
      ref.read(qrCardProvider.notifier).companionApp(from: 'guide');
    case ShowMe.updates:
      ref.read(otaScreenOpenProvider.notifier).open();
    case ShowMe.search:
      ref.read(diagnosticsOpenProvider.notifier).close();
      ref.read(settingsScreenOpenProvider.notifier).open();
      ref.read(settingsSearchFocusProvider.notifier).open();
    case null:
      break;
  }
}
