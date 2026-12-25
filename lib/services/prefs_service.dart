import 'package:shared_preferences/shared_preferences.dart';

import 'analytics_logger.dart';
import 'rider_prefs.dart';

/// Every persisted key in one place.
abstract final class PrefsKeys {
  static const volume = 'volume';
  static const projectionMusicAsked = 'projectionMusicAsked';
  static const appInstalledTag = 'appInstalledTag';

  /// Per-rider settings (`RiderPrefs`): the namespace in use, so a start
  /// shows the last rider's; the owner's rider key; the namespaces whose
  /// first seeding from the owner's settings has been made, comma separated;
  /// the namespace plain settings from before were copied into, set only
  /// between that copy and the plain copies' removal.
  static const riderLast = 'rider.last';
  static const riderOwner = 'rider.owner';
  static const ridersKnown = 'rider.known';
  static const riderMigrating = 'rider.migrating';

  /// The access prompt was shown once after this install; and, per access,
  /// `accessDeclined.<name>`: an optional one the rider left off.
  static const accessWelcomed = 'accessWelcomed';
  static const accessDeclined = 'accessDeclined';

  /// The apps opened from Apps that the island offers, newest first, comma
  /// separated catalog ids.
  static const islandRecentApps = 'island.recentApps';
  static const appsRecentClosed = 'apps.recentClosed';

  /// The rider turned the firmware block off (behind the passcode); on by
  /// default (`firmware_block_state.dart`).
  static const firmwareBlockOff = 'firmware.blockOff';

  /// The rider turned "Keep mobile data while riding" off: OpenDash leaves
  /// Ola's drive-mode switch-off latched (`drive_lte_state.dart`).
  static const driveLteLeave = 'connectivity.driveLteLeave';

  /// The rider turned "Reduce data aggregator writes" off: the aggregator's
  /// snapshots stay as Ola made them (`firmware_block_state.dart`).
  static const snapshotsLeave = 'storage.snapshotsLeave';

  /// The head unit's boot id while the snapshots switch in the file is not
  /// what the aggregator runs on: it reads it only as it starts, so a change
  /// counts once it was restarted, or from the next boot.
  static const snapshotsBoot = 'storage.snapshotsBoot';

  /// sha256 of the services config OpenDash made from the factory copy for
  /// the snapshots switch alone, the firmware block off: still that, it is
  /// OpenDash's to make again or remove; anything else is Ola's.
  static const snapshotsCopy = 'storage.snapshotsCopy';

  /// What happened to Ola's drive-mode switch-off this week, for the weekly
  /// count: 'fixed' (found on, turned back off) or 'stuck' (found on, still
  /// on). Cleared with the week (`usage_ping.dart`).
  static const driveLteWeek = 'connectivity.driveLteWeek';

  /// Packages whose floating windows are hidden for the ride
  /// (`ride_overlays.dart`), comma-separated.
  static const rideOverlaysHidden = 'apps.rideOverlaysHidden';

  /// The over-the-air update link (`lib/state/link_state.dart`). [linkEnabled]
  /// is the rider's on/off, default on; the companion's handoff sets it on a
  /// first install, the scooter's Settings → Updates overrides after, and
  /// [linkRiderSet] records that override so a later handoff does not undo it.
  /// [linkConfig] is the last usable config the companion handed over, kept so
  /// the link can come up after a reboot without waiting for a fresh handoff;
  /// written only when it changes (eMMC wear).
  static const linkEnabled = 'link.enabled';
  static const linkRiderSet = 'link.riderSet';
  static const linkConfig = 'link.config';

  /// [linkConfigAt]: when the config was last fetched from the control plane
  /// by this dashboard (trusted clock, ms), so it is asked again only now and
  /// then. [linkDeviceId]: a random id made once for this install, sent with
  /// that request so it can be told from a replay; it says nothing of the
  /// rider or the scooter and is used for nothing else.
  static const linkConfigAt = 'link.configAt';
  static const linkDeviceId = 'link.deviceId';

  /// The system log's time of the newest kill of an OpenDash process
  /// already logged (`exit_seen.dart`), in ms since the epoch.
  static const exitSeenAt = 'app.exitSeenAt';

  /// The rider has opened the island's panel once: its "Tap for more" hint
  /// is not shown again.
  static const islandOpened = 'island.opened';

  /// How many idle tucks have said how to bring the island back (0-3).
  static const islandTuckHints = 'island.tuckHints';

  /// The island guide's next step (0-5; 5: done or skipped).
  static const islandGuide = 'island.guide';

  /// When each rider was last greeted (`GreetingNotifier`): at most
  /// `GreetingNotifier.ridersKept` entries of a short hash and a time.
  static const greetedAt = 'greeting.greetedAt';

  /// The island's Back was on once: Android drops an accessibility service
  /// when its app is force-stopped (the companion app does that), so it is
  /// asked about again at start while this holds.
  static const islandBackWanted = 'island.backWanted';

  /// OpenDash Helper was on: asked again at start when it goes off.
  static const helperWanted = 'helper.wanted';

  /// The bundled helper version the rider left off, when, and whether that
  /// holds until a newer one ships (`AccessNotifier._helperHeld`).
  static const helperDeclinedVersion = 'helper.declinedVersion';
  static const helperDeclinedAt = 'helper.declinedAt';
  static const helperRefused = 'helper.refused';
  static const brightness = 'brightness';

  /// Auto brightness: the rider's usual level by day and by night.
  static const autoBrightnessDay = 'autoBrightnessDay';
  static const autoBrightnessNight = 'autoBrightnessNight';
  static const theme = 'theme';

  /// This install's own random rating id: never handed over or replaced.
  static const themeRaterId = 'theme.ratingId';

  /// The 0.6 betas' single prior rating id, read into [themeRaterUnmerged].
  static const themeRaterPreviousId = 'theme.ratingPreviousId';

  /// The id of this scooter and the paired phone, which votes go out as.
  static const themeRaterPairId = 'theme.ratingPairId';

  /// Ids no longer voted as whose votes the server has not merged yet (JSON list).
  static const themeRaterUnmerged = 'theme.ratingUnmerged';

  /// Not secret: published to the companion, which derives the pair id from it.
  static const themeRatingKey = 'theme.ratingKey';

  /// This installation's last submitted star for each rated theme.
  static const themeRatingVotes = 'theme.ratingVotes';
  static const customAccent = 'customAccent';

  /// The rider's theme, palettes and accents as one JSON value
  /// (`ThemeChoice`). Replaces [theme], [customAccent], [themeLastLight] and
  /// [themeLastDark], which are read once to migrate and then left alone.
  static const themeChoice = 'theme.choice';

  /// The carried Cockpit pack was installed for a rider who kept Cockpit
  /// (or there was none to install), and the SHA-256 of what was installed.

  /// The registered theme ids the rider has been offered or has kept, comma
  /// separated: a theme not in it is new to them (the card after an update).
  static const themeSeen = 'theme.seen';

  /// The app ids the rider has been shown on Apps, comma separated: a shown
  /// app not in it is new to them. Absent until the first start that knows
  /// of it, which marks every app then offered as seen.
  static const appsSeen = 'apps.seen';
  static const appsKept = 'apps.kept';

  /// Each flagged app's removal card as last answered, by the catalogue's
  /// id: `{d: day, k?: day kept, p?: flag print}` (UTC days since 1970, -1
  /// while the clock was not trusted), at most `FlaggedPrompt.cap` ids.
  static const flaggedAnswered = 'flagged.answered';

  /// When the rider last chose "Open" on a replaced app's card, by the
  /// catalogue's id of the old app: `{id: day}` (UTC days since 1970, -1
  /// while the clock was not trusted). Asked again a week later.
  static const appsReplacedOpened = 'apps.replaced_opened';

  /// A theme was offered and the rider said "Not now": a dot on Settings →
  /// Display until they open it.
  static const themeDot = 'theme.dot';

  /// The gallery's pack ids the scooter has been told of, comma separated;
  /// absent until the first verified gallery index.
  static const gallerySeen = 'gallery.seen';

  /// Gallery themes it has not looked at yet: a dot on Settings → Display
  /// until More themes is open.
  static const galleryDot = 'gallery.dot';

  /// Gallery ids told of and not yet on a card (comma separated), and when
  /// the last card was answered (ms since 1970, by `TrustedClock`): at most
  /// one card in `GalleryOffer.every`.
  static const galleryBatch = 'gallery.batch';

  /// When each gallery theme was first seen here (`id@ms`, comma-joined):
  /// its card says NEW for a week.
  static const galleryNewAt = 'gallery.newAt';
  static const galleryTabSeenAt = 'gallery.tabSeenAt';
  static const galleryCardAt = 'gallery.cardAt';

  /// The highest `issued` of a gallery index OpenDash has verified: an older
  /// signed index is never taken again, whatever happened to the kept file.
  static const galleryIssued = 'gallery.issued';

  /// Version of the offline compatibility migration that moves saved
  /// gallery-theme choices into durable app storage.
  static const themeMigration = 'theme.migration';

  /// The newest app version whose What's new the rider has closed; "0" for
  /// an install that ran before the notes existed.
  static const whatsNewSeen = 'whatsNew.seen';
  static const whatsNewVisited = 'whatsNew.visited';

  /// The theme whose quick controls moved in an update, told once by the
  /// guide card (`ThemeMoved`); empty once told, or when nothing moved.
  static const themeMoved = 'theme.moved';

  /// JSON {themeId: the tour last shown after a Keep, its lines joined}: a
  /// theme kept again is toured only if its tour has changed since.
  static const themeGuided = 'theme.guided';

  /// False from a fresh install's first start, and from a new rider's
  /// first unlock, until the welcome tour (the theme guide, `WelcomeTour`)
  /// is closed; absent (an older install) is seen.
  static const welcomeTourSeen = 'tour.welcomeSeen';

  /// Settings → General → Guides → Tips (`lib/state/hints.dart`).
  static const hintsOn = 'hints.on';

  /// Each tip's gesture the rider has used, one bit per `Hint`: set once.
  static const hintsUsed = 'hints.used';

  /// Times each tip was shown, two bits per `Hint` (2 at most).
  static const hintsShown = 'hints.shown';

  /// The trusted day of the last tip (days since 1970), -1 when the clock
  /// could not be trusted then.
  static const hintsDay = 'hints.day';

  /// Unlocks since the last tip, counted up to the spacing only.
  static const hintsUnlocks = 'hints.unlocks';

  /// Calm stops in PARK since install, counted up to the first tip's wait.
  static const hintsParks = 'hints.parks';

  /// `<themeId>:<boots>`: boots on the kept theme with no stable session
  /// since (`ThemeBootGuard`).
  static const themeStrikes = 'theme.strikes';

  /// `<themeId>:<n>`: times the dash froze on the kept theme and never came
  /// back, as the Android watchdog saw it (`ThemeBootGuard`).
  static const themeHangs = 'theme.hangs';

  /// The theme `ThemeBootGuard` set aside at boot, until the rider is told.
  static const themeSetAside = 'theme.setAside';

  /// The theme ids the catalogue took off that the rider has been moved off
  /// and told about, comma separated: told once per id (`ThemeWithdrawal`).
  static const themeWithdrawnShown = 'theme.withdrawnShown';

  /// The theme id whose "taken off" dialog waits for a calm stop, kept so it
  /// survives a ride, a lock and a restart until the rider taps OK.
  static const themeWithdrawnPending = 'theme.withdrawnPending';
  static const use24h = 'use24h';

  /// The dashboard's shortcut key: a catalog app id, `lock` or `none`. Unset
  /// until the rider chooses (`lib/state/shortcut_key.dart`).
  static const shortcutKey = 'shortcutKey';
  static const useMiles = 'useMiles';
  static const useFahrenheit = 'useFahrenheit';
  static const chargingPercentDecimal = 'chargingPercentDecimal';

  /// Whether protected apps and Android's pages ask for the passcode
  /// (`lib/state/apps_passcode.dart`).
  static const appsPasscode = 'appsPasscode';

  /// The dash's temperature figure shows all four parts, not one: the
  /// rider's tap on it, kept until they tap again (`lib/state/temp_readout.dart`).
  static const tempsAll = 'temps.all';

  /// The dash's trip figure shows this ride, not the trip meter: the rider's
  /// tap on it, kept until they tap again (`lib/state/trip_readout.dart`).
  static const tripShowsRide = 'trip.ride';
  static const lockDate = 'lockDate';
  static const autoDark = 'autoDark';
  static const sound = 'sound';
  static const chargeHistory = 'chargeHistory';
  static const rideSegments = 'rideSegments';
  static const rangeBasis = 'rangeBasis';
  static const chargeLimit = 'chargeLimit';
  static const riding = 'riding';

  /// Hill hold has been switched on once: stock asks for level ground only
  /// before that (`saveSharedPrefHillHoldClick`).
  static const hillHoldOnOnce = 'hillHoldOnOnce';

  /// Set only by the rider's own side-stand bypass (passcode and warning).
  /// A stored "sensor off" without it is not honoured.
  static const standBypassConfirmed = 'standBypassConfirmed';

  /// Stock `tow_tamper_auto_indicator_fall_detection_checkbox_click`: once
  /// fall, tamper or auto turn-off has been switched on, the flat-ground
  /// check is not made again.
  static const flatCheckPassed = 'flatCheckPassed';

  /// The scooter refused over the stand while bypassed: its VCU does not
  /// take the bypass. Cleared by a bypass that holds.
  static const standBypassIgnored = 'standBypassIgnored';
  static const analyticsEnabled = 'analyticsEnabled';
  static const rideSeq = 'rideSeq';

  /// `<local date>|<Wh>`: pack energy drawn so far today.
  static const energyUsedToday = 'energyUsedToday';

  /// Unhandled errors since the last stable boot; see crash_recovery.dart.
  static const crashCount = 'crashCount';

  /// OpenDash updating itself (`lib/state/ota_state.dart`). `updateAuto`:
  /// check by itself (default) or only when asked. `updateEtags` (by
  /// source, JSON) / `updateCheckedAt`: the last answered check, and
  /// `updateCheckedBuild` the build that made it (another build looks anew).
  /// `updateSource`: the source list and the one in it that answered last
  /// (JSON). `updateFirstTrusted`: when this install first had a trusted
  /// clock, and `updateNudgeLater` when the rider last answered the card
  /// that asks for Wi-Fi (`lib/state/update_offer.dart`). `updateFound`: the newer
  /// release it found, kept so a "not modified" answer still has it.
  /// `updateSeen` / `updateSkipped`: the build numbers the rider has seen on
  /// the screen, or skipped. `updateBeta`: the beta channel, off by default.
  static const updateAuto = 'updateAuto';
  static const updateBeta = 'updateBeta';
  static const updateEtag = 'updateEtag';
  static const updateEtags = 'updateEtags';
  static const updateSource = 'updateSource';
  static const updateFirstTrusted = 'updateFirstTrusted';
  static const updateNudgeLater = 'updateNudgeLater';

  /// When the community card may come up again (ms since 1970, by
  /// `TrustedClock`); -1 once the rider joined or said never. Absent: two
  /// days after [updateFirstTrusted].
  static const communityAskAt = 'community.askAt';
  static const themeRateAsk = 'theme.rateAsk';
  static const askDay = 'prompt.askDay';
  static const askPrompt = 'prompt.askPrompt';

  /// When "Not now" was answered on a ready update's card (`UpdateLater`).
  static const updateLater = 'updateLater';
  static const updateCheckedAt = 'updateCheckedAt';
  static const updateCheckedBuild = 'updateCheckedBuild';
  static const updateFound = 'updateFound';
  static const updateSeen = 'updateSeen';
  static const updateSkipped = 'updateSkipped';

  /// The last catalogue fetched that verified (`lib/state/catalog_state.dart`):
  /// the file as served, its signature, and the ETag to ask with next time.
  static const catalogJson = 'catalog.json';
  static const catalogSig = 'catalog.sig';
  static const catalogEtag = 'catalog.etag';

  /// The digest of the [catalogJson] bytes last seen to verify, so the boot
  /// path, which cannot wait for a signature check, can trust that copy.
  static const catalogVerified = 'catalog.verified';

  /// `appEntry.<id>`: the catalogue entry of a downloadable app last seen
  /// installed, as JSON, so it stays on Apps for that rider if a later
  /// catalogue drops it.
  static const appEntry = 'appEntry';

  /// `appRollback.<id>`: the release OpenDash removed an app to go back to,
  /// until it is installed again, so its tile stays (with Install) after a
  /// restart.
  static const appRollback = 'appRollback';

  /// Wall-clock ms-since-epoch when the passcode lockout ends. Restored
  /// across Doze/LMK restarts so the countdown survives a sleep cycle.
  static const passcodeLockoutEnd = 'passcodeLockoutEnd';

  /// The last wall-clock reading `TrustedClock` believed, ms since epoch.
  static const clockLastGood = 'clockLastGood';

  /// `AmbientHealth`: milliseconds the ambient value has spent at each level.
  static const ambientHealth = 'ambientHealth';

  static String ridingFeature(String name) => 'riding_$name';

  /// The pack health flag as the scooter last reported it, with when:
  /// `<1 degraded, 0 good>|<epoch ms, 0 when the clock was not trusted>`.
  static const packSoh = 'packSoh';

  /// The VIN and model number as the scooter last reported them. The stock
  /// service pushes them once, and a session that binds after that never
  /// gets them; shown until the scooter sends its own. Never logged.
  static const vin = 'scooterVin';
  static const vehicleType = 'scooterVehicleType';

  /// The last `featureAvailable` map the vehicle reported, as JSON.
  static const featureAvailable = 'featureAvailable';

  /// The rider's custom ride mode settled config (MoveOS 5), as JSON, so
  /// the mode shows from boot before HHMIS re-sends it.
  static const customRide = 'customRide';

  /// The rider paused the smart headlight from the beam button and it has
  /// not resumed yet (the vehicle was told "off"; the setting stays on).
  static const smartHeadlightPaused = 'smartHeadlightPaused';

  /// OpenDash lit the high beam itself (`PARTY_MODE_HIGH_BEAM_ON`) and has
  /// not put it out yet.
  static const highBeamOverride = 'highBeamOverride';

  /// Settings → My scooter → Backup controls: the on-screen stand-ins for a
  /// broken handlebar switch that are on, as a comma-separated list of
  /// `BackupControl` names. The scooter's, not a rider's.
  static const backupControls = 'backupControls';

  /// Settings → My scooter → Backup controls → Handlebar lock check: say when
  /// the handlebar did not lock, with Lock handlebar. On unless the rider
  /// turned it off for a broken handlebar lock. The scooter's.
  static const handlebarLockCheck = 'handlebarLockCheck';

  /// The vehicle's stored "smart headlight off" was written by a pause of
  /// ours and has not yet been seen replaced by "on".
  static const smartHeadlightOffIsOurs = 'smartHeadlightOffIsOurs';

  /// "Phone calls on the dashboard": 1 on, 0 off, absent until the rider
  /// or the vehicle profile has said. And whether the consent was given.
  static const phoneCalls = 'phoneCalls';

  /// The rider's Bluetooth switch (stock `bt_toggle_status`), put back
  /// whenever HSSS binds; absent means on.
  static const btOn = 'btOn';

  /// The phone last connected, reconnected at unlock as stock does. Never
  /// logged.
  static const btLastPhone = 'btLastPhone';

  /// Scooter firmware control (`lib/state/firmware_state.dart`). `fwMode`:
  /// `off` / `ask`. `fwStockAutoDownloadFirst`: the stock auto-download
  /// value first seen, never overwritten; the undo puts it back.
  /// `fwRestored`: the rider restored stock update settings, so OpenDash
  /// neither switches auto-download off nor watches the update callbacks.
  /// `fwBlockLast` / `fwBlockRemovedUnseen`: left by the firmware-block
  /// reading OTA Shield replaced; cleared at start.
  /// `fwVersions`: the firmware versions seen at the last start.
  static const fwMode = 'fwMode';
  static const fwStockAutoDownloadFirst = 'fwStockAutoDownloadFirst';
  static const fwRestored = 'fwRestored';
  static const fwBlockLast = 'fwBlockLast';
  static const fwBlockRemovedUnseen = 'fwBlockRemovedUnseen';
  static const fwLastNotice = 'fwLastNotice';
  static const fwNoticeSeen = 'fwNoticeSeen';
  static const fwVersions = 'fwVersions';
  static const fwVersionsSeen = 'fwVersionsSeen';
  static const fwChange = 'fwChange';
  static const scooterPeaks = 'scooterPeaks';
  static const rpmPerKmh = 'rpmPerKmh';

  /// How far this scooter's speedometer reads over its GPS speed
  /// (`SpeedOverRead.encode`), learned on steady riding; phones are told
  /// the dash speed over it (`lib/state/speed_over_read_state.dart`).
  static const speedOverRead = 'speedOverRead';
  static const uncheckedAllowed = 'uncheckedAllowed';

  /// "Not now" on the unchecked-scooter card: `<build key>|<ms>`, the one
  /// build it was said for and when, by `TrustedClock`. Asked again after
  /// `AidlVehicleNotifier.uncheckedLaterFor`.
  static const uncheckedLater = 'uncheckedLater';
  static const phoneCallsConsent = 'phoneCallsConsent';

  /// The anonymous weekly usage ping (`lib/state/usage_ping.dart`):
  /// `usagePing` on until turned off, `usagePingWeek` the ISO week last
  /// counted, `usagePingCounted` this install has been counted once,
  /// `usagePingPreparingSeen` when (ms) a companion marker dated ahead of
  /// our clock was first seen, `usagePingWeekCode` this week's random code
  /// and what the server has for it (JSON, replaced when the week ends).
  static const usagePing = 'usagePing';
  static const usagePingWeek = 'usagePingWeek';

  /// `flowProbeAt`: when (ms) the scooter last measured how much of a
  /// download gets through on its mobile data (`lib/state/flow_probe.dart`).
  static const flowProbeAt = 'flowProbeAt';

  /// `updateHintAt`: when (ms) the scooter last asked, on mobile data,
  /// whether a newer OpenDash exists (`lib/state/update_hint.dart`).
  static const updateHintAt = 'updateHintAt';
  static const usagePingCounted = 'usagePingCounted';
  static const usagePingPreparingSeen = 'usagePingPreparingSeen';
  static const usagePingWeekCode = 'usagePingWeekCode';

  /// Auto theme's last decision and when, `light|<ms>` or `dark|<ms>`: it switches the theme
  /// only when that decision changes, so a theme the rider picks holds
  /// until the next sunrise or sunset, across a restart too.
  static const autoThemeDecision = 'autoThemeDecision';

  /// The rider's dark theme, by name, for auto theme to go back to at night
  /// after a restart spent on Light.
  static const themeLastDark = 'themeLastDark';

  /// The rider's light theme, by name, for auto theme to go back to by day
  /// after a restart spent on a dark theme. Keeps a chosen light variant
  /// (not just stock Light) across sunrises.
  static const themeLastLight = 'themeLastLight';

  /// Settings → Developer → "Bus log" before 0.5.0: on until turned off,
  /// and on by default. No longer read: it is removed at start so a log a
  /// rider never asked for does not come back (`BusLogNotifier`).
  static const busLog = 'busLog';

  /// Minutes of bus logging left; the log runs only while this is above 0.
  static const busLogMinutesLeft = 'busLogMinutesLeft';

  /// The eMMC spare-block level (2 or 3) the rider was last told about.
  static const storageWarned = 'storageWarned';

  /// The ids of `once` catalogue notices answered on this head unit, as a
  /// JSON list (`lib/state/notices_state.dart`).
  static const noticesSeen = 'notices.seen';

  /// The "Trip has never been reset" hint has been tapped, or the trip reset.
  static const tripHintDone = 'tripHintDone';

  /// The terms version the rider accepted (`lib/state/terms.dart`), where
  /// ('dash' or 'companion') and when, in ms (absent while the clock was
  /// untrusted).
  static const termsAccepted = 'termsAccepted';
  static const termsAcceptedVia = 'termsAcceptedVia';
  static const termsDeclined = 'termsDeclined';
  static const termsAcceptedAt = 'termsAcceptedAt';
}

/// Thin static wrapper so notifiers can read settings synchronously in
/// `build()`. Before [init] (and in tests) every read returns its fallback
/// and writes are dropped, which keeps the Phase 1 defaults intact.
///
/// Keys `RiderPrefs` calls per rider are read and written in the namespace
/// of the rider in use ([rider], [useRider]); callers never see it.
class PrefsService {
  static SharedPreferences? _prefs;
  static String _rider = RiderPrefs.pending;

  static bool get ready => _prefs != null;

  static Future<void> init() async {
    final prefs = _prefs = await SharedPreferences.getInstance();
    await _migrate(prefs);
    _rider = _startingRider(prefs);
    await _finishAdoption(prefs);
  }

  static void resetForTest() {
    _prefs = null;
    _rider = RiderPrefs.pending;
  }

  /// The rider whose settings are read and written: a rider key, or
  /// [RiderPrefs.pending] until the owner is known.
  static String get rider => _rider;

  static Set<String> get _known =>
      (_stringIn(_prefs, PrefsKeys.ridersKnown) ?? '')
          .split(',')
          .where((s) => s.isNotEmpty)
          .toSet();

  /// Rider namespaces whose saved theme choices may need migration. This
  /// includes every known scooter profile and settings still held for the
  /// first owner, without changing the active rider.
  static Set<String> get riderNamespaces => {
    for (final ns in _known)
      if (RegExp(r'^[0-9a-f]{1,64}$').hasMatch(ns)) ns,
    if (_rider == RiderPrefs.pending ||
        _prefs != null && _valid(_prefs!, _rider))
      _rider,
  };

  /// Reads one rider's per-rider string without switching the settings
  /// namespace used by the running dashboard.
  static String getStringForRider(
    String namespace,
    String key,
    String fallback,
  ) {
    if (!RiderPrefs.isPerRider(key)) return fallback;
    final value = _prefs?.get(RiderPrefs.storedAs(namespace, key));
    return value is String ? value : fallback;
  }

  /// A stored string, null for one of another type: these are read before
  /// anything else at start, where a throw would stop OpenDash coming up.
  static String? _stringIn(SharedPreferences? prefs, String key) {
    final v = prefs?.get(key);
    return v is String ? v : null;
  }

  static String? _owner(SharedPreferences prefs) {
    final o = _stringIn(prefs, PrefsKeys.riderOwner) ?? '';
    return o.isEmpty ? null : o;
  }

  static String? _knownOwner(SharedPreferences prefs) {
    final o = _owner(prefs);
    return o != null && _known.contains(o) ? o : null;
  }

  static bool _valid(SharedPreferences prefs, String? ns) =>
      ns != null &&
      (ns == RiderPrefs.pending
          ? _knownOwner(prefs) == null
          : _known.contains(ns));

  static String _startingRider(SharedPreferences prefs) {
    final last = _stringIn(prefs, PrefsKeys.riderLast);
    if (_valid(prefs, last)) return last!;
    return _knownOwner(prefs) ?? RiderPrefs.pending;
  }

  /// Per-rider values stored plain, by a build from before every rider had
  /// a namespace: moved into the owner's, or held for the owner when none
  /// is known yet. Copied first, then marked, then removed, so a start cut
  /// short anywhere finishes at the next.
  static Future<void> _migrate(SharedPreferences prefs) async {
    final plain = prefs
        .getKeys()
        .where((k) => !k.startsWith('rider.') && RiderPrefs.isPerRider(k))
        .toList();
    final resumed = _stringIn(prefs, PrefsKeys.riderMigrating);
    if (plain.isEmpty && resumed == null) return;
    if (resumed == null) {
      final owner = _owner(prefs);
      final to = owner ?? RiderPrefs.pending;
      // Every rider known so far saw the plain value (a key made per rider
      // after they were first seen): each keeps it.
      for (final ns in {to, ..._known}) {
        await _copy(prefs, plain.map((k) => (k, RiderPrefs.storedAs(ns, k))));
      }
      if (owner != null) {
        await prefs.setString(
          PrefsKeys.ridersKnown,
          {..._known, owner}.join(','),
        );
      }
      if (!_valid(prefs, _stringIn(prefs, PrefsKeys.riderLast))) {
        await prefs.setString(PrefsKeys.riderLast, to);
      }
      await prefs.setString(PrefsKeys.riderMigrating, to);
      logEvent('rider', 'migrate', {
        'moved': plain.length,
        'to': owner == null ? 'pending' : 'owner',
      });
    }
    for (final k in plain) {
      await prefs.remove(k);
    }
    await prefs.remove(PrefsKeys.riderMigrating);
  }

  /// The owner recorded but their taking of the held settings cut short;
  /// or done, with held copies left behind.
  static Future<void> _finishAdoption(SharedPreferences prefs) async {
    final owner = _owner(prefs);
    if (owner == null) return;
    if (!_known.contains(owner)) {
      await _adopt(prefs, owner);
    } else {
      await _dropHeld(prefs);
    }
  }

  static Iterable<String> _keysOf(SharedPreferences prefs, String namespace) {
    final p = RiderPrefs.prefix(namespace);
    return prefs
        .getKeys()
        .where((k) => k.startsWith(p))
        .map((k) => k.substring(p.length));
  }

  /// Copies each value; one already at its destination is newer and kept.
  static Future<void> _copy(
    SharedPreferences prefs,
    Iterable<(String, String)> moves,
  ) async {
    for (final (from, to) in moves.toList()) {
      if (prefs.containsKey(to)) continue;
      switch (prefs.get(from)) {
        case bool b:
          await prefs.setBool(to, b);
        case int i:
          await prefs.setInt(to, i);
        case double d:
          await prefs.setDouble(to, d);
        case String s:
          await prefs.setString(to, s);
        case List<String> l:
          await prefs.setStringList(to, l);
      }
    }
  }

  static Future<void> _copyRider(
    SharedPreferences prefs,
    String from,
    String to,
  ) => _copy(
    prefs,
    _keysOf(prefs, from).map(
      (k) => ('${RiderPrefs.prefix(from)}$k', '${RiderPrefs.prefix(to)}$k'),
    ),
  );

  static Future<void> _dropHeld(SharedPreferences prefs) async {
    final p = RiderPrefs.prefix(RiderPrefs.pending);
    for (final k in _keysOf(prefs, RiderPrefs.pending).toList()) {
      await prefs.remove('$p$k');
    }
  }

  static Future<void> _adopt(SharedPreferences prefs, String owner) async {
    await _copyRider(prefs, RiderPrefs.pending, owner);
    await prefs.setString(PrefsKeys.ridersKnown, {..._known, owner}.join(','));
    final last = _stringIn(prefs, PrefsKeys.riderLast);
    if (_rider == RiderPrefs.pending || last == RiderPrefs.pending) {
      _rider = owner;
      await prefs.setString(PrefsKeys.riderLast, owner);
    }
    await _dropHeld(prefs);
  }

  /// [key] is the owner. The first owner seen takes the settings held
  /// for them: those from before any rider was known.
  static Future<void> recordOwner(String key) async {
    final prefs = _prefs;
    if (prefs == null) {
      if (_rider == RiderPrefs.pending) _rider = key;
      return;
    }
    if (_owner(prefs) == key) return;
    await prefs.setString(PrefsKeys.riderOwner, key);
    if (!_known.contains(key)) await _adopt(prefs, key);
  }

  /// Reads and writes [namespace]'s settings from now on. A rider never
  /// seen before is seeded (`RiderPrefs.seed`) from the owner's, or from
  /// those held for the owner while none is known.
  static Future<void> useRider(String namespace) async {
    final prefs = _prefs;
    _rider = namespace;
    if (prefs == null) return;
    if (namespace != RiderPrefs.pending && !_known.contains(namespace)) {
      final from = _knownOwner(prefs) ?? RiderPrefs.pending;
      if (from != namespace) {
        await _copy(prefs, [
          for (final k in _keysOf(prefs, from))
            if (RiderPrefs.seedOf(k)
                case RiderSeed.fromOwner || RiderSeed.learned)
              (
                '${RiderPrefs.prefix(from)}$k',
                '${RiderPrefs.prefix(namespace)}$k',
              ),
        ]);
        await _writeFresh(prefs, namespace);
      }
      await prefs.setString(
        PrefsKeys.ridersKnown,
        {..._known, namespace}.join(','),
      );
    }
    await prefs.setString(PrefsKeys.riderLast, namespace);
  }

  /// The rider in use back to the app's defaults, protections on and
  /// guides unseen; the scooter's own switches stay as it replayed them, and
  /// what True Range has learned stays.
  static Future<void> resetRider() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final p = RiderPrefs.prefix(_rider);
    for (final k in _keysOf(prefs, _rider).toList()) {
      if (RiderPrefs.seedOf(k) case RiderSeed.scooter || RiderSeed.learned) {
        continue;
      }
      await prefs.remove('$p$k');
    }
    await _writeFresh(prefs, _rider);
  }

  static Future<void> _writeFresh(
    SharedPreferences prefs,
    String namespace,
  ) async {
    for (final MapEntry(:key, :value) in RiderPrefs.freshValues.entries) {
      final to = RiderPrefs.storedAs(namespace, key);
      switch (value) {
        case bool b:
          await prefs.setBool(to, b);
        case int i:
          await prefs.setInt(to, i);
        case String s:
          await prefs.setString(to, s);
      }
    }
  }

  static String _k(String key) => RiderPrefs.storedAs(_rider, key);

  static bool has(String key) => _prefs?.containsKey(_k(key)) ?? false;

  static bool getBool(String key, bool fallback) =>
      _typed<bool>(key) ?? fallback;
  static int getInt(String key, int fallback) => _typed<int>(key) ?? fallback;
  static double getDouble(String key, double fallback) =>
      _typed<double>(key) ?? fallback;
  static String getString(String key, String fallback) =>
      _typed<String>(key) ?? fallback;

  /// The stored value when it has the type asked for. The file is only
  /// OpenDash's, but a value of another type (written by hand as root, or by
  /// an older build under the same key) would throw in the plugin's own
  /// getter; it reads as unset instead, and is logged once per key. Left in
  /// place: the next write replaces it.
  static T? _typed<T>(String key) {
    final v = _prefs?.get(_k(key));
    if (v == null || v is T) return v as T?;
    if (_wrongType.add(key)) {
      logEvent('prefs', 'wrong_type', {
        'key': key,
        'found': v.runtimeType.toString(),
      });
    }
    return null;
  }

  static final _wrongType = <String>{};

  static Future<void> setBool(String key, bool v) async =>
      _prefs?.setBool(_k(key), v);
  static Future<void> setInt(String key, int v) async =>
      _prefs?.setInt(_k(key), v);
  static Future<void> setDouble(String key, double v) async =>
      _prefs?.setDouble(_k(key), v);
  static Future<void> setString(String key, String v) async =>
      _prefs?.setString(_k(key), v);
  static Future<void> remove(String key) async => _prefs?.remove(_k(key));

  /// Every key that starts with [prefix], as callers know it.
  static Iterable<String> keysStartingWith(String prefix) =>
      (_prefs?.getKeys() ?? const <String>{})
          .map((k) => RiderPrefs.callerKey(_rider, k))
          .whereType<String>()
          .where((k) => k.startsWith(prefix));
}
