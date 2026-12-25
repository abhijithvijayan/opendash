import 'prefs_service.dart';

/// Which stored keys belong to the rider who unlocked and which to the head
/// unit, and which rider a profile is.
///
/// A rider is known by a key Kotlin derives from the profile HPMS says is
/// unlocked (`riderIdentity`): a digest, never the profile's own id, and
/// never logged. Every rider's per-rider values, the owner's too, live
/// under `rider.<key>.`; until the owner is known they are held under
/// `rider.pending.`, which the first owner seen takes. A rider seen for
/// the first time is seeded by [seed]: the owner's look, protections on,
/// guides unseen. Device keys stay plain.
/// Research: `research/superpowers/plans/progress/per-rider.md`.
abstract final class RiderPrefs {
  /// Not hex, so never a rider key.
  static const pending = 'pending';

  /// What the rider chooses for how OpenDash looks and behaves, and the
  /// scooter settings HPMS keeps per profile that OpenDash also stores.
  static const perRider = <String>{
    PrefsKeys.volume,
    PrefsKeys.brightness,
    PrefsKeys.autoBrightnessDay,
    PrefsKeys.autoBrightnessNight,
    PrefsKeys.theme,
    PrefsKeys.customAccent,
    PrefsKeys.themeChoice,
    PrefsKeys.themeLastDark,
    PrefsKeys.themeLastLight,
    PrefsKeys.autoDark,
    PrefsKeys.autoThemeDecision,
    PrefsKeys.use24h,
    PrefsKeys.useMiles,
    PrefsKeys.useFahrenheit,
    PrefsKeys.chargingPercentDecimal,
    PrefsKeys.appsPasscode,
    PrefsKeys.lockDate,
    PrefsKeys.shortcutKey,
    PrefsKeys.tempsAll,
    PrefsKeys.tripShowsRide,
    PrefsKeys.islandGuide,
    PrefsKeys.hintsOn,
    PrefsKeys.welcomeTourSeen,
    PrefsKeys.hintsUsed,
    PrefsKeys.hintsShown,
    PrefsKeys.hintsDay,
    PrefsKeys.hintsUnlocks,
    PrefsKeys.hintsParks,
    PrefsKeys.sound,
    PrefsKeys.riding,
    // What True Range has learned of how this rider rides (owner, 2026-12-07:
    // two riders got one blended estimate).
    PrefsKeys.rideSegments,
    PrefsKeys.rangeBasis,
  };

  /// How a rider seen for the first time gets each [perRider] key, and
  /// what "Reset my dashboard settings" leaves.
  static const seed = <String, RiderSeed>{
    PrefsKeys.volume: RiderSeed.fromOwner,
    PrefsKeys.sound: RiderSeed.fromOwner,
    PrefsKeys.brightness: RiderSeed.fromOwner,
    PrefsKeys.autoBrightnessDay: RiderSeed.fromOwner,
    PrefsKeys.autoBrightnessNight: RiderSeed.fromOwner,
    PrefsKeys.theme: RiderSeed.fromOwner,
    PrefsKeys.customAccent: RiderSeed.fromOwner,
    PrefsKeys.themeChoice: RiderSeed.fromOwner,
    PrefsKeys.themeLastDark: RiderSeed.fromOwner,
    PrefsKeys.themeLastLight: RiderSeed.fromOwner,
    PrefsKeys.autoDark: RiderSeed.fromOwner,
    PrefsKeys.autoThemeDecision: RiderSeed.fromOwner,
    PrefsKeys.use24h: RiderSeed.fromOwner,
    PrefsKeys.useMiles: RiderSeed.fromOwner,
    PrefsKeys.useFahrenheit: RiderSeed.fromOwner,
    PrefsKeys.chargingPercentDecimal: RiderSeed.fromOwner,
    // A new rider is asked for the passcode, whatever the owner chose.
    PrefsKeys.appsPasscode: RiderSeed.safeDefault,
    PrefsKeys.lockDate: RiderSeed.fromOwner,
    // The speed-limit warning, and the regen, alarm and sensitivity the
    // scooter replays over whatever is here.
    PrefsKeys.riding: RiderSeed.safeDefault,
    PrefsKeys.shortcutKey: RiderSeed.fresh,
    PrefsKeys.tempsAll: RiderSeed.fresh,
    PrefsKeys.tripShowsRide: RiderSeed.fresh,
    PrefsKeys.islandGuide: RiderSeed.fresh,
    PrefsKeys.hintsOn: RiderSeed.fresh,
    PrefsKeys.welcomeTourSeen: RiderSeed.fresh,
    PrefsKeys.hintsUsed: RiderSeed.fresh,
    PrefsKeys.hintsShown: RiderSeed.fresh,
    PrefsKeys.hintsDay: RiderSeed.fresh,
    PrefsKeys.hintsUnlocks: RiderSeed.fresh,
    PrefsKeys.hintsParks: RiderSeed.fresh,
    PrefsKeys.rideSegments: RiderSeed.learned,
    PrefsKeys.rangeBasis: RiderSeed.learned,
  };

  /// [seed] for the per-rider `riding_<name>` switches, by name.
  static const ridingSeed = <String, RiderSeed>{
    'adaptivePowerBoost': RiderSeed.scooter,
    'apb': RiderSeed.scooter,
    'hillHold': RiderSeed.scooter,
    'proximityUnlock': RiderSeed.scooter,
    'smartHeadlight': RiderSeed.scooter,
    'smartDrl': RiderSeed.scooter,
    'autoHeadlight': RiderSeed.scooter,
    'autoTurnOff': RiderSeed.scooter,
    'motorCutOff': RiderSeed.scooter,
    'predictedRange': RiderSeed.scooter,
    'takeMeHome': RiderSeed.scooter,
    'smartPark': RiderSeed.scooter,
    'autoBrightness': RiderSeed.fromOwner,
  };

  /// Fresh values that are not what an absent key reads as: an absent
  /// tour is an older install's, already seen.
  static const freshValues = <String, Object>{PrefsKeys.welcomeTourSeen: false};

  static RiderSeed? seedOf(String key) => key.startsWith(_ridingPrefix)
      ? ridingSeed[key.substring(_ridingPrefix.length)]
      : seed[key];

  /// The head unit's, the scooter's and the install's: updates, catalogue,
  /// helper, diagnostics, analytics, crash and theme recovery, storage
  /// wear, the clock, first-run and What's new, terms, last-known vehicle
  /// data and the VIN, the bus log, Bluetooth, the side stand, the charge
  /// limit.
  static const device = <String>{
    PrefsKeys.communityAskAt,
    PrefsKeys.firmwareBlockOff,
    PrefsKeys.driveLteLeave,
    PrefsKeys.snapshotsLeave,
    PrefsKeys.snapshotsBoot,
    PrefsKeys.snapshotsCopy,
    PrefsKeys.driveLteWeek,
    // The update link is the scooter's: one engine app, one config from the
    // companion, whoever is riding.
    PrefsKeys.linkEnabled,
    PrefsKeys.linkRiderSet,
    PrefsKeys.linkConfig,
    PrefsKeys.linkConfigAt,
    PrefsKeys.linkDeviceId,
    PrefsKeys.exitSeenAt,
    PrefsKeys.projectionMusicAsked,
    PrefsKeys.appInstalledTag,
    PrefsKeys.accessWelcomed,
    PrefsKeys.accessDeclined,
    PrefsKeys.islandRecentApps,
    PrefsKeys.appsRecentClosed,
    PrefsKeys.rideOverlaysHidden,
    PrefsKeys.islandOpened,
    PrefsKeys.islandTuckHints,
    PrefsKeys.islandBackWanted,
    PrefsKeys.helperWanted,
    PrefsKeys.helperDeclinedVersion,
    PrefsKeys.helperDeclinedAt,
    PrefsKeys.helperRefused,
    PrefsKeys.themeSeen,
    PrefsKeys.themeRaterPreviousId,
    PrefsKeys.themeRaterPairId,
    PrefsKeys.themeRaterUnmerged,
    PrefsKeys.themeRatingKey,
    PrefsKeys.appsSeen,
    PrefsKeys.appsKept,
    PrefsKeys.flaggedAnswered,
    PrefsKeys.appsReplacedOpened,
    PrefsKeys.themeDot,
    PrefsKeys.gallerySeen,
    PrefsKeys.galleryDot,
    PrefsKeys.galleryBatch,
    PrefsKeys.galleryNewAt,
    PrefsKeys.galleryTabSeenAt,
    PrefsKeys.galleryCardAt,
    PrefsKeys.galleryIssued,
    PrefsKeys.themeMigration,
    PrefsKeys.whatsNewSeen,
    PrefsKeys.whatsNewVisited,
    PrefsKeys.themeMoved,
    PrefsKeys.themeGuided,
    PrefsKeys.themeStrikes,
    PrefsKeys.themeHangs,
    PrefsKeys.themeSetAside,
    PrefsKeys.themeWithdrawnShown,
    PrefsKeys.themeWithdrawnPending,
    PrefsKeys.themeRaterId,
    PrefsKeys.themeRatingVotes,
    PrefsKeys.themeRateAsk,
    PrefsKeys.askDay,
    PrefsKeys.askPrompt,
    PrefsKeys.chargeHistory,
    PrefsKeys.greetedAt,
    PrefsKeys.chargeLimit,
    PrefsKeys.hillHoldOnOnce,
    PrefsKeys.standBypassConfirmed,
    PrefsKeys.flatCheckPassed,
    PrefsKeys.standBypassIgnored,
    PrefsKeys.analyticsEnabled,
    PrefsKeys.rideSeq,
    PrefsKeys.energyUsedToday,
    PrefsKeys.crashCount,
    PrefsKeys.updateAuto,
    PrefsKeys.updateBeta,
    PrefsKeys.updateEtag,
    PrefsKeys.updateEtags,
    PrefsKeys.updateSource,
    PrefsKeys.updateFirstTrusted,
    PrefsKeys.updateNudgeLater,
    PrefsKeys.updateLater,
    PrefsKeys.updateCheckedAt,
    PrefsKeys.updateCheckedBuild,
    PrefsKeys.updateFound,
    PrefsKeys.updateSeen,
    PrefsKeys.updateSkipped,
    PrefsKeys.catalogJson,
    PrefsKeys.catalogSig,
    PrefsKeys.catalogEtag,
    PrefsKeys.catalogVerified,
    PrefsKeys.appEntry,
    PrefsKeys.appRollback,
    PrefsKeys.passcodeLockoutEnd,
    PrefsKeys.clockLastGood,
    PrefsKeys.ambientHealth,
    PrefsKeys.packSoh,
    PrefsKeys.vin,
    PrefsKeys.vehicleType,
    PrefsKeys.featureAvailable,
    PrefsKeys.customRide,
    PrefsKeys.smartHeadlightPaused,
    PrefsKeys.highBeamOverride,
    PrefsKeys.backupControls,
    PrefsKeys.handlebarLockCheck,
    PrefsKeys.smartHeadlightOffIsOurs,
    PrefsKeys.phoneCalls,
    PrefsKeys.btOn,
    PrefsKeys.btLastPhone,
    PrefsKeys.fwMode,
    PrefsKeys.fwStockAutoDownloadFirst,
    PrefsKeys.fwRestored,
    PrefsKeys.fwBlockLast,
    PrefsKeys.fwBlockRemovedUnseen,
    PrefsKeys.fwLastNotice,
    PrefsKeys.fwNoticeSeen,
    PrefsKeys.fwVersions,
    PrefsKeys.fwVersionsSeen,
    PrefsKeys.fwChange,
    PrefsKeys.scooterPeaks,
    PrefsKeys.rpmPerKmh,
    PrefsKeys.speedOverRead,
    PrefsKeys.uncheckedAllowed,
    PrefsKeys.uncheckedLater,
    PrefsKeys.phoneCallsConsent,
    PrefsKeys.usagePing,
    PrefsKeys.usagePingWeek,
    PrefsKeys.flowProbeAt,
    PrefsKeys.updateHintAt,
    PrefsKeys.usagePingCounted,
    PrefsKeys.usagePingPreparingSeen,
    PrefsKeys.usagePingWeekCode,
    PrefsKeys.busLog,
    PrefsKeys.busLogMinutesLeft,
    PrefsKeys.storageWarned,
    PrefsKeys.noticesSeen,
    PrefsKeys.tripHintDone,
    PrefsKeys.termsAccepted,
    PrefsKeys.termsAcceptedVia,
    PrefsKeys.termsDeclined,
    PrefsKeys.termsAcceptedAt,
    PrefsKeys.riderLast,
    PrefsKeys.riderOwner,
    PrefsKeys.ridersKnown,
    PrefsKeys.riderMigrating,
  };

  static const _ridingPrefix = 'riding_';

  /// Riding switches the scooter keeps for whoever rides it (the stand
  /// bypass and vacation in the VCU, fall and tow detection in the vehicle
  /// service's own preferences), not in a rider's profile.
  static const _deviceRiding = {
    'sideStandCutOff',
    'vacationMode',
    'fallDetection',
    'tamper',
  };

  static bool isPerRider(String key) {
    if (key.startsWith(_ridingPrefix)) {
      return !_deviceRiding.contains(key.substring(_ridingPrefix.length));
    }
    return perRider.contains(key);
  }

  static String prefix(String namespace) => 'rider.$namespace.';

  /// Where [key] is stored for [namespace].
  static String storedAs(String namespace, String key) =>
      isPerRider(key) ? '${prefix(namespace)}$key' : key;

  /// The key as callers know it, for one stored under [namespace]; null
  /// for another namespace's, and for a per-rider key stored plain.
  static String? callerKey(String namespace, String stored) {
    final p = prefix(namespace);
    if (stored.startsWith(p)) return stored.substring(p.length);
    if (stored.startsWith('rider.') || isPerRider(stored)) return null;
    return stored;
  }

  static final _digest = RegExp(r'^[0-9a-f]{1,64}$');

  /// The namespace for a rider known by [key] with HPMS profile [type],
  /// and the owner key to keep; null when nothing can be decided, which
  /// leaves the settings on screen as they are.
  static ({String namespace, String? owner})? resolve({
    required String? key,
    required String? type,
    required String? owner,
  }) {
    if (key == null || !_digest.hasMatch(key)) return null;
    if (key == owner) return (namespace: key, owner: owner);
    if (type == 'OWNER' && owner == null) return (namespace: key, owner: key);
    if (type == null && owner == null) return null;
    return (namespace: key, owner: owner);
  }
}

/// How a rider seen for the first time gets a per-rider key (`RiderPrefs.seed`).
enum RiderSeed {
  /// A copy of the owner's: how the dash looks, reads and sounds.
  fromOwner,

  /// Left to the app's default, its protections on.
  safeDefault,

  /// Left to the app's default (or `RiderPrefs.freshValues`): guides not
  /// yet seen, personal choices not yet made.
  fresh,

  /// The scooter's own per-profile switch, replayed by HHMIS at unlock
  /// (`BOOL_*_PERSIST_TOGGLE_STAT`): never seeded or reset, nothing sent;
  /// the scooter's value fills it.
  scooter,

  /// What OpenDash has learned from this rider's riding (True Range): a new
  /// rider starts from the owner's, so the estimate is useful from the first
  /// ride, and "Reset my dashboard settings" keeps it.
  learned,
}
