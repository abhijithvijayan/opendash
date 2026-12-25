import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';

import '../services/log_privacy.dart';
import '../models/app_catalog.dart';
import '../models/catalog_format.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/mock_platform_service.dart';
import '../services/platform_provider.dart';
import '../services/analytics_logger.dart';
import '../services/recovery_service.dart';
import 'apps_sheet_state.dart';
import 'catalog_state.dart';
import 'dash_island.dart';
import 'ota_state.dart' show OtaNotifier;
import 'outside_apps.dart';
import 'passcode_gate.dart';
import 'presence_hold.dart';
import 'prompt_surface.dart';
import 'apps_passcode.dart';
import 'riding_lockout.dart';
import 'safety_screen.dart';
import 'dash_snapshot.dart';
import 'screen_state.dart';
import 'settings_state.dart';
import 'official_build.dart';
import 'toast_state.dart';
import 'usage_ping.dart' show updSourceIn;
import '../services/platform_service.dart';
import '../services/prefs_service.dart';

final appLauncherOpenProvider = NotifierProvider<AppLauncherOpen, bool>(
  AppLauncherOpen.new,
);

class AppLauncherOpen extends Notifier<bool> {
  @override
  bool build() {
    autoCloseOverlay(ref, close);
    return false;
  }

  /// [focus]: the tile it opens on, for an app the dashboard offered that
  /// is not installed.
  /// [store]: on its Store list, as the guide's Show me asks.
  void open({String? focus, bool store = false}) {
    final v = ref.read(vehicleProvider);
    if (ref.read(ridingLockoutProvider) || v.locked) return;
    closeAllOverlays(ref, self: appLauncherOpenProvider);
    storeFirst = store;
    ref.read(appsFocusProvider.notifier).set(focus);
    ref.read(appsSectionProvider.notifier).set(appCatalog.where((x) => x.id == focus).firstOrNull?.section ?? AppSection.ride);
    if (!state) {
      openedMicros = AnalyticsLogger.instance.monoMicros;
      ref.read(dashSnapshotProvider.notifier).takeSoon();
    }
    state = true;
  }

  /// The next opening starts on the Store; taken by the sheet as it opens.
  bool storeFirst = false;

  /// When the sheet over the dash was asked for: its first frame is timed
  /// from here (`apps.sheet_open`).
  int? openedMicros;

  void close() {
    final was = state;
    state = false;
    ref.read(appsFocusProvider.notifier).set(null);
    if (was) ref.read(dashSnapshotProvider.notifier).drop();
  }

  /// The swipe up from the dashboard's bottom edge. Refused as [open] is,
  /// riding or locked.
  void openBySwipe() {
    open();
    uiSwipe('apps-swipe-up', {'opened': state});
    // As the Apps key says it; refused in silence, the swipe looked broken.
    if (!state && ref.read(ridingLockoutProvider)) {
      ref.read(toastProvider.notifier).show('Apps open when the scooter is stopped');
    }
  }
}

final appsSectionProvider = NotifierProvider<AppsSectionNotifier, AppSection>(AppsSectionNotifier.new);

/// The part of Apps on show: for the ride when Apps opens, or the part of
/// the tile it was opened on.
class AppsSectionNotifier extends Notifier<AppSection> {
  @override
  AppSection build() => AppSection.ride;

  void set(AppSection section) => state = section;
}

final appsFocusProvider = NotifierProvider<AppsFocus, String?>(AppsFocus.new);

/// The tile Apps was opened on ("GET MAPS"), marked until Apps closes.
class AppsFocus extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? id) => state = id;
}

final stockMissingProvider = NotifierProvider<StockMissing, String?>(StockMissing.new);

/// Why the stock dashboard cannot be opened on this scooter: `uninstalled`,
/// `disabled` (`pm disable-user`, or Android Settings) or `no_launcher`;
/// null while it can, or before Android has answered. Its ways in are
/// hidden then, with [text] in their place. OpenDash never turns it back on
/// or reinstalls it: what is on the scooter is the rider's choice.
class StockMissing extends Notifier<String?> {
  static const reasons = {'uninstalled', 'disabled', 'no_launcher'};

  /// `apps.stock_missing` is written once per run, not once per container.
  static bool _logged = false;
  @visibleForTesting
  static void resetForTest() => _logged = false;

  @override
  String? build() {
    unawaited(check());
    return null;
  }

  /// Asks Android again; the answer, as [state] now holds it.
  Future<String?> check() async {
    final String answer;
    try {
      answer = await ref.read(platformServiceProvider).appState(stockDashboardPackage);
    } catch (_) {
      return ref.mounted ? state : null;
    }
    if (!ref.mounted) return null;
    final reason = reasons.contains(answer) ? answer : null;
    if (reason != null && !_logged) {
      _logged = true;
      logEvent('apps', 'stock_missing', {'reason': reason});
    }
    state = reason;
    return reason;
  }

  static String text(String reason) => switch (reason) {
    'disabled' => 'The stock dashboard is turned off on this scooter',
    'uninstalled' => 'The stock dashboard is not on this scooter',
    _ => "The stock dashboard can't be opened on this scooter",
  };
}

/// Asks once more before the stock dashboard is opened; true (and the rider
/// told why) when it is not there to open.
Future<bool> stockRefused(Ref ref, String from) async {
  final missing = await ref.read(stockMissingProvider.notifier).check();
  if (missing == null || !ref.mounted) return false;
  logEvent('apps', 'launch_refused', {'id': CatalogApp.stockDashboardId, 'reason': missing, 'from': from});
  ref.read(toastProvider.notifier).show(StockMissing.text(missing));
  return true;
}

final appManagerProvider =
    NotifierProvider<AppManagerNotifier, Map<String, AppStatus>>(
      AppManagerNotifier.new,
    );

/// The head unit's apps have been looked at once this run: before that,
/// every app reads as not installed.
final appsScannedProvider = NotifierProvider<AppsScanned, bool>(AppsScanned.new);

class AppsScanned extends Notifier<bool> {
  @override
  bool build() => false;

  void done() {
    if (!state) state = true;
  }
}

/// What the rider reads when an app's download failed for [reason]: a
/// [FetchFailure] reason, or `verify` for a file that was refused.
/// [mobileData]: GitHub has connected and then never answered on the
/// scooter's mobile data, where Wi-Fi works.
String downloadFailureText(String reason, {required bool mobileData}) => switch (reason) {
      'offline' => 'No internet. Connect to Wi-Fi and try again.',
      'rate_limited' => 'GitHub is busy right now. Try again in an hour.',
      'timeout' => mobileData ? 'The download timed out on mobile data. Try again, or on Wi-Fi.' : 'The download timed out. Try again.',
      'not_found' => 'This app has no download for your scooter right now.',
      'no_space' => 'Not enough space on the scooter for this app.',
      'verify' => "The file didn't check out, so it wasn't installed.",
      _ => 'Download failed. Try again.',
    };

final _githubReleases = RegExp(r'^https://github\.com/[^/]+/[^/]+/releases/?$');

/// Where a catalogue app's release list and file are asked for, in order:
/// null for the project's own host, and for a project on GitHub each update
/// source that is a mirror, in the order OpenDash's own updates use
/// (`OtaNotifier.sourceOrder`: pinned addresses first on bare mobile data,
/// [bareMobile]). GitHub answers a client without a token 60 times an hour
/// per address, and riders behind a carrier share addresses ("GitHub is
/// busy", 2026-12-22); a mirror also still has a project GitHub took down.
/// Codeberg and Mozilla's archive have no mirror.
List<UpdateSource?> appReleaseSources(String releaseUrl, List<UpdateSource> sources, {bool bareMobile = false}) {
  if (!_githubReleases.hasMatch(releaseUrl)) return const [null];
  final out = <UpdateSource?>[
    for (final s in OtaNotifier.sourceOrder(sources, null, preferPinned: bareMobile)) s.url == kGitHubApi ? null : s,
  ];
  if (!out.contains(null)) out.insert(0, null);
  return out;
}

/// How far each app's download has got, 0 to 1, while it runs and GitHub
/// gave its size; absent otherwise (the card then says only Downloading).
final appDownloadProgressProvider = NotifierProvider<AppDownloadProgress, Map<String, double>>(AppDownloadProgress.new);

class AppDownloadProgress extends Notifier<Map<String, double>> {
  @override
  Map<String, double> build() => const {};

  void set(String id, double fraction) {
    if (state[id] != fraction) state = {...state, id: fraction};
  }

  void clear(String id) {
    if (state.containsKey(id)) state = {...state}..remove(id);
  }
}

/// The rider's text for each app whose last download failed this session
/// (`downloadFailureText`). In memory only: a new attempt, a success or
/// the next start clears it.
final appFailuresProvider = NotifierProvider<AppFailures, Map<String, String>>(AppFailures.new);

class AppFailures extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void set(String id, String text) => state = {...state, id: text};

  void clear(String id) {
    if (state.containsKey(id)) state = {...state}..remove(id);
  }
}

/// Free space a download needs besides the APK and the installer's copy.
const downloadSpaceMargin = 32 * 1000 * 1000;

/// What must be free for an APK whose size GitHub did not give.
const downloadSpaceUnknownSize = 100 * 1000 * 1000;

/// An app the island may offer and open over another app: one installed
/// from Apps without the passcode, whose prompt would be on OpenDash's
/// screen behind the app. Not Android's own screens or the stock dashboard.
bool islandSwitchable(CatalogApp app, {bool askPasscode = true}) =>
    (app.downloadable || app.outside) && !(app.passcode && askPasscode);

/// Withdrawn in the catalogue as it is now, whatever an older copy of the
/// entry in hand says. OpenDash opens, installs and updates none of these.
bool revokedNow(String id) => appCatalog.any((a) => a.id == id && a.revoked);

class AppManagerNotifier extends Notifier<Map<String, AppStatus>> {
  static const recentKept = 6;
  List<String>? _recent;

  /// The [islandSwitchable] apps opened from here, newest first.
  List<String> get recent => _recent ??= [
        for (final id in PrefsService.getString(PrefsKeys.islandRecentApps, '').split(','))
          if (id.isNotEmpty) id,
      ];

  void _noteRecent(CatalogApp app) {
    if (!islandSwitchable(app, askPasscode: ref.read(appsPasscodeProvider))) return;
    _recent = [app.id, ...recent.where((id) => id != app.id)].take(recentKept).toList();
    PrefsService.setString(PrefsKeys.islandRecentApps, _recent!.join(','));
  }

  @override
  Map<String, AppStatus> build() {
    ref.onDispose(() {
      _recheck?.cancel();
      _frontTimer?.cancel();
      _lockHold?.cancel();
    });
    ref.listen(ridingLockoutProvider, (_, moving) => _returnIfMoving(moving));
    ref.listen(ownScreenVisibleProvider, (_, shown) => _watchFront(!shown));
    ref.listen(vehicleProvider.select(_criticalKinds), (prev, next) {
      final fresh = next.difference(prev ?? const {});
      if (fresh.isNotEmpty) _emergencyReturn(fresh);
    });
    ref.listen(safetyScreenProvider.select((s) => s.screen), (_, screen) {
      if (screen != null) _emergencyReturn({screen.name}, screen: true);
    }, fireImmediately: true);
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      _returnedFromLockedProjection = false;
      _lockReturnFront = null;
      _lockHold?.cancel();
      _lockHold = null;
      // The vehicle state can read LOCK for 20-200 ms with the head unit
      // still powered and come straight back: three times in a minute over
      // NewPipe and a music app, each taking the rider to the dashboard
      // (owner's log, 2026-12-22). Only a lock that holds takes the screen.
      if (locked) {
        _lockHold = Timer(lockSettle, () {
          _lockHold = null;
          if (ref.read(vehicleProvider).locked) _lockReturn();
        });
      }
    });
    ref.listen(vehicleProvider.select(_awaitingAnswer), (_, _) => _answerReturn());
    ref.listen(promptSurfaceVisibleProvider, (_, _) => _answerReturn());
    // Listened, not watched: a rebuild would drop the downloads in flight.
    final changes = ref.read(platformServiceProvider).packageChanges.listen((change) {
      final app = appCatalog.where((a) => a.package == change.package).firstOrNull;
      if (app != null && state[app.id] == AppStatus.updateAvailable) unawaited(_refreshAll());
    });
    ref.onDispose(changes.cancel);
    ref.listen(catalogProvider, (_, _) {
      // A catalogue that holds other versions may offer another way back.
      _rollbackTo.clear();
      _lookedBackAt.clear();
      _noFixYet.clear();
      _heldCleared.clear();
      _refreshAll();
    });
    // An unofficial build read after a check offered updates takes them back.
    ref.listen(catalogWithheldProvider, (_, withheld) {
      if (!withheld) return;
      _newer.clear();
      state = {for (final e in state.entries) e.key: e.value == AppStatus.updateAvailable ? AppStatus.installed : e.value};
    });
    _refreshAll();
    return {
      for (final app in appCatalog)
        app.id: app.systemApp ? AppStatus.installed : AppStatus.notInstalled,
    };
  }

  Future<void> _refreshAll() async {
    final platform = ref.read(platformServiceProvider);
    final updated = <String, AppStatus>{};
    final held = <String, String>{};
    final caughtUp = <String>{};
    for (final app in appCatalog) {
      if (app.comingSoon || app.systemApp) {
        updated[app.id] = app.systemApp
            ? AppStatus.installed
            : AppStatus.notInstalled;
        continue;
      }
      var installed = await tracedPlatformCall(
        'isInstalled',
        () => platform.isInstalled(app.package),
        args: app.package,
        ok: (_) => true,
      );
      // An outside app is the catalogue's only when its developer signed
      // the copy there: any APK can take the name. Matched by any key in
      // its history, as the Apps list does: a key the app rotated to on
      // a newer Android still carries the one the entry names.
      if (installed && app.outside) {
        final info = await platform.installedInfo(app.package);
        installed = info != null && (info.signer == app.signer || info.signers.contains(app.signer));
      }
      // One question per catalog entry: the notifier can be gone before
      // the last answer is in.
      if (!ref.mounted) return;
      updated[app.id] = installed
          ? AppStatus.installed
          : AppStatus.notInstalled;
      if (installed && !app.outside) _remember(app);
      final offered = _newer[app.id];
      if (installed && offered != null) {
        final info = await platform.installedInfo(app.package);
        if (!ref.mounted) return;
        if (info != null && !isNewer(offered, info.versionName)) caughtUp.add(app.id);
      }
      // Back on a version, or still on the old one with no way back in
      // hand: nothing is owed for an earlier uninstall.
      if ((installed && !_armed.containsKey(app.id)) || !_owedFor(app.id)) _clearPendingRollback(app.id);
      // Only an entry that holds versions costs the question. The tag it
      // was installed from counts too: Android Auto's `4.10-beta2` installs
      // as 4.1.0-beta2.
      if (installed && !app.revoked && app.pinned && (app.skipVersions.isNotEmpty || app.maxVersion.isNotEmpty)) {
        final version = (await platform.installedInfo(app.package))?.versionName;
        if (!ref.mounted) return;
        final tag = _installedTag(app.id);
        if (version != null &&
            _heldCleared[app.id] != version &&
            (app.holds(version) || (tag.isNotEmpty && app.holds(tag)))) {
          held[app.id] = version;
        }
      }
    }
    // A download keeps running when the Apps screen closes; reopening it must
    // not paint that app as "not installed" mid-download.
    for (final MapEntry(:key, :value) in state.entries) {
      if (value == AppStatus.queued ||
          value == AppStatus.downloading ||
          value == AppStatus.installing) {
        updated[key] = value;
      }
      if (value == AppStatus.ready) {
        if (updated[key] == AppStatus.installed) {
          _downloaded.remove(key);
          _notOffered.remove(key);
        } else if (_downloaded.containsKey(key)) {
          updated[key] = value;
        }
      }
      // A newer release found earlier is still newer, unless the app has
      // been withdrawn since, or was updated from elsewhere (the Companion).
      if (value == AppStatus.updateAvailable &&
          updated[key] == AppStatus.installed &&
          !caughtUp.contains(key) &&
          !revokedNow(key) &&
          !(_entry(key)?.holds(_newer[key] ?? '') ?? false)) {
        updated[key] = value;
      }
    }
    _noteSeen([for (final MapEntry(:key, :value) in updated.entries) if (value == AppStatus.installed && _entry(key)?.downloadable == true) key]);
    _held
      ..clear()
      ..addAll(held);
    _rollbackTo.removeWhere((id, _) => !held.containsKey(id));
    _noFixYet.removeWhere((id) => !held.containsKey(id));
    state = updated;
    ref.read(appsScannedProvider.notifier).done();
    _dropGoneWayBack();
    unawaited(_lookBackThenCheck());
  }

  /// The way back for each bad version found, then the usual update check,
  /// which then finds the same answers in [_looked]. As sparing with GitHub
  /// as [_checkUpdates]: an app is asked again only after
  /// [updateCheckEvery] (or [retryCheckAfter] after no answer), the first
  /// app GitHub does not answer for ends the round, and one round runs at
  /// a time.
  Future<void> _lookBackThenCheck() async {
    if (!_lookingBack) {
      _lookingBack = true;
      try {
        for (final id in _held.keys.toList()) {
          final app = _entry(id);
          if (app == null || !app.pinned || _rollbackTo.containsKey(id)) continue;
          final last = _lookedBackAt[id];
          final now = AnalyticsLogger.instance.monoMicros;
          if (last != null && now - last.at < (last.answered ? updateCheckEvery : retryCheckAfter).inMicroseconds) continue;
          final answered = await _lookBack(app);
          if (!ref.mounted) return;
          if (!answered) break;
        }
      } finally {
        _lookingBack = false;
      }
    }
    await _checkUpdates();
  }

  bool _lookingBack = false;
  final _lookedBackAt = <String, ({int at, bool answered})>{};

  /// Installed versions the catalogue holds riders off (`skipVersions`,
  /// `maxVersion`), by app id.
  final _held = <String, String>{};

  /// Versions found held by name that are the offered release by tag:
  /// what is installed is the good one after all.
  final _heldCleared = <String, String>{};

  /// The release each [_held] app would go back to, once GitHub has said.
  final _rollbackTo = <String, String>{};

  /// [_held] apps GitHub has answered for with nothing offered.
  final _noFixYet = <String>{};

  /// The installed version of [id] when the catalogue holds riders off it.
  String? heldVersion(String id) => _held[id];

  /// The release [rollback] would install for [id]; null when none is
  /// offered (or GitHub has not said yet).
  String? rollbackVersion(String id) => _rollbackTo[id];

  /// GitHub has answered for [id]'s bad version, and nothing is offered.
  bool noFixYet(String id) => _noFixYet.contains(id);

  /// What [app]'s bad version can move to. A release newer than it is an
  /// ordinary update, which keeps the app's data; only an older one needs
  /// the app removed first, as Android refuses a downgrade. False when
  /// GitHub did not answer.
  Future<bool> _lookBack(CatalogApp app) async {
    final from = _held[app.id];
    if (from == null || !app.pinned) return true;
    final ({Release? release, bool answered, String? failure}) found;
    try {
      found = await _release(app, app.assetFor(await _abis()));
    } catch (_) {
      return false;
    }
    if (!ref.mounted || _held[app.id] != from) return true;
    _lookedBackAt[app.id] = (at: AnalyticsLogger.instance.monoMicros, answered: found.answered);
    final offered = found.release;
    if (offered == null) {
      if (found.answered && _noFixYet.add(app.id)) state = {...state};
      return found.answered;
    }
    _noFixYet.remove(app.id);
    // Installed from the offered release, under a name that is held: the
    // good one after all.
    if (_installedTag(app.id) == offered.version) {
      _held.remove(app.id);
      _heldCleared[app.id] = from;
      state = {...state};
      return true;
    }
    if (isNewer(offered.version, from)) {
      if (state[app.id] == AppStatus.installed) {
        _newer[app.id] = offered.version;
        state = {...state, app.id: AppStatus.updateAvailable};
      }
      return true;
    }
    _rollbackTo[app.id] = offered.version;
    logEvent('apps', 'rollback', {'id': app.id, 'from': from, 'to': offered.version, 'step': 'offered'});
    state = {...state};
    return true;
  }

  /// How long a downloaded way back stays armed once Android's uninstall
  /// dialog has opened: the app gone within it, the file is installed.
  /// Polled, as Android says nothing when the dialog closes.
  static const uninstallWaitFor = Duration(minutes: 2);
  static const _uninstallPoll = Duration(seconds: 1);

  /// The downloaded, checked release waiting for each app to be removed,
  /// and the arming it belongs to. Kept files are by release.
  final _armed = <String, Object>{};
  final _rollbackFiles = <String, ({String path, String version})>{};

  /// The rider came back from the uninstall dialog while it was armed.
  final _backFromUninstall = <String>{};

  /// An uninstall OpenDash asked for that has not been followed by an
  /// install yet, kept across a restart: the app keeps its tile (a hidden
  /// one would lose it) and can be installed from there.
  /// Not for an entry since revoked or dropped from the catalogue (kept only
  /// as remembered): that debt is let go at the next refresh.
  bool rollbackPending(String id) => PrefsService.has('${PrefsKeys.appRollback}.$id') && _owedFor(id);
  bool _owedFor(String id) => !revokedNow(id) && _entry(id) != null && ref.read(catalogProvider.notifier).lists(id);
  void _clearPendingRollback(String id) {
    if (PrefsService.has('${PrefsKeys.appRollback}.$id')) PrefsService.remove('${PrefsKeys.appRollback}.$id');
  }

  /// Takes [app] back from a bad version to [rollbackVersion]. The release
  /// is downloaded and checked first, so a failure leaves the app as it
  /// was; then Android's uninstall dialog; and once the app is gone, the
  /// file goes to the normal installer (held while moving or locked). The
  /// app's data goes with it; the rider has been told. Cancelled, nothing
  /// else happens.
  Future<void> rollback(CatalogApp app) async {
    final from = _held[app.id], to = _rollbackTo[app.id];
    if (from == null || to == null || !app.pinned || _refuseRevoked(app)) return;
    final busy = state[app.id];
    if (busy == AppStatus.queued || busy == AppStatus.downloading || busy == AppStatus.installing) return;
    bool moving() =>
        refuseUnlessStopped(ref, ref.read(vehicleProvider), 'app_rollback', 'Stop to go back to an older ${app.name}');
    if (moving()) return;
    void step(String step) => logEvent('apps', 'rollback', {'id': app.id, 'from': from, 'to': to, 'step': step});
    step('confirmed');
    final platform = ref.read(platformServiceProvider);

    var file = _rollbackFiles[app.id];
    if (file == null || file.version != to) {
      final job = _jobs[app.id] = Object();
      state = {...state, app.id: AppStatus.queued};
      final path = await _inTurn(() => _fetch(app, job));
      if (!ref.mounted) return;
      _jobs.remove(app.id);
      // Not fetched (no link, a bad signer, or cancelled): the app is
      // still there, untouched.
      if (path == null) {
        step('download_failed');
        state = {...state, app.id: platform.isInstalled(app.package) ? AppStatus.installed : AppStatus.notInstalled};
        return;
      }
      file = _rollbackFiles[app.id] = (path: path, version: to);
      state = {...state, app.id: AppStatus.installed};
      step('downloaded');
    }
    if (moving()) return;

    final opened = await tracedPlatformCall('requestUninstall', () => platform.requestUninstall(app.package), args: app.package);
    if (!ref.mounted) return;
    if (!opened) {
      step('not_opened');
      ref.read(toastProvider.notifier).show("Couldn't remove ${app.name}", type: ToastType.error);
      return;
    }
    step('uninstall_opened');
    PrefsService.setString('${PrefsKeys.appRollback}.${app.id}', to);
    _outside = _systemFlow('system-uninstall', 'Uninstall');
    final token = _armed[app.id] = Object();
    _backFromUninstall.remove(app.id);
    var waited = Duration.zero;
    while (platform.isInstalled(app.package)) {
      if (waited >= uninstallWaitFor) {
        _armed.remove(app.id);
        _clearPendingRollback(app.id);
        step(_backFromUninstall.remove(app.id) ? 'cancelled' : 'timeout');
        return;
      }
      await Future<void>.delayed(_uninstallPoll);
      if (!ref.mounted || _armed[app.id] != token) return;
      waited += _uninstallPoll;
    }
    _armed.remove(app.id);
    _backFromUninstall.remove(app.id);
    _rollbackFiles.remove(app.id);
    step('removed');
    _held.remove(app.id);
    _rollbackTo.remove(app.id);
    _newer.remove(app.id);
    // Whatever is installed next is looked at afresh.
    _lookedBackAt.remove(app.id);
    _downloaded[app.id] = file.path;
    // The entry as it is now; the one remembered for it (`appEntry`) stays
    // for a catalogue that has since dropped it.
    final handed = await _installFrom(_entry(app.id) ?? app, file.path, auto: true);
    // Refused or failed (not merely waiting for a stop): the older file is
    // for nothing else.
    if (ref.mounted && !handed && state[app.id] != AppStatus.ready) _downloaded.remove(app.id);
  }

  /// An app the rider has is not news when it is gone for a moment (going
  /// back from a bad version removes it): it joins `apps.seen`. Only once
  /// that record exists; the first run writes it itself.
  void _noteSeen(List<String> installed) {
    if (!PrefsService.has(PrefsKeys.appsSeen)) return;
    final seen = PrefsService.getString(PrefsKeys.appsSeen, '').split(',').where((id) => id.isNotEmpty).toSet();
    if (seen.containsAll(installed)) return;
    PrefsService.setString(PrefsKeys.appsSeen, (seen..addAll(installed)).join(','));
  }

  /// Keeps [app]'s entry as last seen installed, for the catalogue to fall
  /// back on if a later one drops it (`mergeCatalog`). Written only when it
  /// changed.
  void _remember(CatalogApp app) {
    final key = '${PrefsKeys.appEntry}.${app.id}';
    final json = jsonEncode(app.toJson());
    if (PrefsService.getString(key, '') != json) PrefsService.setString(key, json);
  }

  /// Logs and refuses opening, installing or updating a withdrawn app.
  bool _refuseRevoked(CatalogApp app) {
    if (!app.revoked && !revokedNow(app.id)) return false;
    logEvent('apps', 'refused', {'id': app.id, 'reason': 'revoked'});
    return true;
  }

  /// Refuses installing or updating from OpenDash's app list in an
  /// unofficial build (`catalogWithheldProvider`).
  bool _refuseWithheld(CatalogApp app, String what) {
    if (!ref.read(catalogWithheldProvider)) return false;
    logEvent('apps', '${what}_refused', {'id': app.id, 'reason': 'unofficial'});
    ref.read(toastProvider.notifier).show('Apps come with the official OpenDash', type: ToastType.warning);
    return true;
  }

  /// The processor types this head unit runs, most preferred first; empty
  /// where the platform does not say (the mock), which means the build that
  /// runs anywhere.
  List<String>? _abiList;
  Future<List<String>> _abis() async {
    final known = _abiList;
    if (known != null) return known;
    try {
      final abis = ref.read(platformServiceProvider).deviceInfo()['abis'] ?? '';
      return _abiList = [
        for (final a in abis.split(','))
          if (a.isNotEmpty) a,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// GitHub has had bad days: past this, it is treated as out of reach and
  /// the rider is told so, instead of a spinner that never ends.
  static const releaseAnswerWithin = Duration(seconds: 25);

  /// The newest release of [app] on its channel that carries its APK, or
  /// null when there is none or GitHub does not answer in time. One found
  /// in the last few minutes is used again: the install dialog asks first,
  /// for the download's size, and the install that follows needs no second
  /// question to GitHub (60 an hour).
  Future<Release?> _newest(CatalogApp app, String asset) async => (await _release(app, asset)).release;

  /// [_newest], whether GitHub answered at all, and why there is no release
  /// (a [FetchFailure] reason) when there is none.
  Future<({Release? release, bool answered, String? failure})> _release(CatalogApp app, String asset) async {
    final now = AnalyticsLogger.instance.monoMicros;
    final seen = _looked[app.id];
    if (seen != null &&
        seen.asset == asset &&
        now - seen.at < lookupKeptFor.inMicroseconds &&
        // Not one a catalogue since has held.
        app.offered([seen.release]) == seen.release) {
      return (release: seen.release, answered: true, failure: null);
    }
    // Every source in turn until one has the project's releases. Any failure
    // moves on: a rate limit (403/429), a refusal (401/403), the project
    // gone (an empty list for a 404, 451 for a takedown), a server error, a
    // timeout, a name or TLS failure. The rider hears the first source's
    // reason, and only when none answered.
    final sources = await _sourcesFor(app);
    final platform = ref.read(platformServiceProvider);
    List<Release>? listed;
    UpdateSource? via;
    String? failure;
    var outOfTime = false;
    final budget = Timer(releaseAnswerWithin + mirrorAnswerWithin, () => outOfTime = true);
    try {
      for (final (i, source) in sources.indexed) {
        if (outOfTime || !ref.mounted) break;
        var reason = 'other';
        List<Release>? got;
        try {
          got = await platform
              .appReleases(app.releaseUrl, asset: asset, count: app.releasesToSearch, base: source?.url, cert: source?.certSha256)
              .timeout(i == 0 ? releaseAnswerWithin : mirrorAnswerWithin, onTimeout: () {
            reason = 'timeout';
            return null;
          });
        } on FetchFailure catch (e) {
          reason = e.reason;
        }
        final empty = got != null && got.isEmpty && sources.length > 1;
        if (sources.length > 1) {
          logEvent('apps', 'release_source', {
            'id': app.id,
            'source': _sourceLabel(source),
            'ok': got != null && !empty,
            if (got == null) 'reason': reason,
            if (empty) 'reason': 'empty',
          });
        }
        if (got != null && !empty) {
          listed = got;
          via = source;
          break;
        }
        if (got != null) {
          listed ??= got;
        } else {
          failure ??= reason;
        }
      }
    } finally {
      budget.cancel();
    }
    if (listed == null) return (release: null, answered: false, failure: failure ?? 'other');
    final r = app.offered(listed);
    final passed = r == null ? listed.length : listed.indexOf(r);
    if (passed > 0) logEvent('apps', 'release_pick', {'id': app.id, 'picked': r?.version, 'passed_over': passed});
    if (r != null) {
      _looked[app.id] = (release: r, asset: asset, at: now);
      _foundAt[app.id] = (version: r.version, via: via);
    }
    return (release: r, answered: true, failure: r == null ? 'not_found' : null);
  }

  /// After GitHub's own time ([releaseAnswerWithin]), each mirror's.
  static const mirrorAnswerWithin = Duration(seconds: 15);

  /// [appReleaseSources] for [app] on the network the head unit has now.
  Future<List<UpdateSource?>> _sourcesFor(CatalogApp app) async {
    final list = ref.read(updateSourcesProvider).list;
    if (!_githubReleases.hasMatch(app.releaseUrl)) return const [null];
    final bare = list.any((s) => s.certSha256 != null) &&
        await OtaNotifier.onBareMobile(ref.read(platformServiceProvider), ref.read(vehicleProvider).wifiConnected);
    return appReleaseSources(app.releaseUrl, list, bareMobile: bare);
  }

  /// A source by its place in the build's list, never its address.
  String _sourceLabel(UpdateSource? s) => s == null ? 'gh' : updSourceIn(s.url, ref.read(builtInUpdateSourcesProvider));

  /// [app]'s file for [version]: from the source its release was found at,
  /// then from each other one ([_sourcesFor]) when that fails for any
  /// reason but a full disk. A mirror's file goes through the same checks
  /// (package, signer, version) as GitHub's, so it cannot change what is
  /// installed. Throws [FetchFailure] with the first source's reason when
  /// none gave it.
  Future<String?> _download(CatalogApp app, String filename, String version, String asset, bool Function() cancelled) async {
    final platform = ref.read(platformServiceProvider);
    final seen = _foundAt[app.id];
    final first = seen?.version == version ? seen!.via : null;
    final sources = await _sourcesFor(app);
    final order = [first, ...sources.where((s) => s != first)];
    String? failure;
    for (final source in order) {
      if (cancelled() || !ref.mounted) return null;
      var reason = 'other';
      String? path;
      try {
        path = await platform.downloadFile(app.releaseUrl, filename, version: version, asset: asset, base: source?.url, cert: source?.certSha256);
      } on FetchFailure catch (e) {
        reason = e.reason;
      }
      if (order.length > 1) {
        logEvent('apps', 'download_source', {
          'id': app.id,
          'source': _sourceLabel(source),
          'ok': path != null,
          if (path == null) 'reason': reason,
        });
      }
      if (path != null) return path;
      failure ??= reason;
      if (reason == 'no_space') break;
    }
    if (cancelled()) return null;
    throw FetchFailure(failure ?? 'other');
  }

  final _looked = <String, ({Release release, String asset, int at})>{};

  /// Where each app's release was last found (null: its own host), for its
  /// download to go there first.
  final _foundAt = <String, ({String version, UpdateSource? via})>{};
  static const lookupKeptFor = Duration(minutes: 5);

  /// The release an install of [app] would fetch, for the install dialog
  /// (its size); null when GitHub does not say.
  Future<Release?> lookup(CatalogApp app) async => _newest(app, app.assetFor(await _abis()));

  int? _networkLoggedAtMicros;

  /// After a release lookup got no answer: what the head unit is connected
  /// to, which DNS servers it was given and where GitHub stops, in the log
  /// (`net.check`) without the rider having to run the check. Lookups away
  /// from Wi-Fi have failed on the name itself, and which servers
  /// had been asked was not recorded. At most once a minute.
  Future<void> _logNetwork() async {
    final now = AnalyticsLogger.instance.monoMicros;
    final last = _networkLoggedAtMicros;
    if (last != null && now - last < const Duration(minutes: 1).inMicroseconds) {
      return;
    }
    _networkLoggedAtMicros = now;
    try {
      final networks = await ref.read(platformServiceProvider).networkCheck();
      if (!ref.mounted) return;
      final v = ref.read(vehicleProvider);
      logEvent('net', 'check', {
        'auto': true,
        'wifi': v.wifiConnected,
        'signal': v.signalBars,
        'networks': LogPrivacy.networks(networks),
      });
    } catch (e) {
      logEvent('net', 'check', {'auto': true, 'error': e.toString()});
    }
  }

  /// The newer release on offer for each app, by id.
  final Map<String, String> _newer = {};
  int? _updatesCheckedAtMicros;

  /// GitHub is asked at most this often: 60 unauthenticated requests an hour
  /// is its limit, and the answer does not change by the minute.
  static const updateCheckEvery = Duration(minutes: 30);
  static const retryCheckAfter = Duration(minutes: 5);

  /// With Apps opened by the rider an answer is this old at most: one from
  /// before a release came out offered the version before it for half an
  /// hour, however often Apps was opened (owner, 2026-12-25).
  static const openedCheckAfter = lookupKeptFor;
  bool _opened = false;
  bool _checkAnswered = true;

  /// Marks installed apps that have a newer release upstream. Asking costs
  /// one small request per installed app and downloads nothing, so it runs
  /// on whatever link the head unit has (it used to be Wi-Fi only, for no
  /// good reason). Nothing is updated until the rider
  /// taps Update. The first app GitHub does not answer for ends the round:
  /// on a link that cannot reach it, the rest would each wait out a timeout.
  Future<void> _checkUpdates() async {
    final now = AnalyticsLogger.instance.monoMicros;
    final last = _updatesCheckedAtMicros;
    final every = !_checkAnswered ? retryCheckAfter : _opened ? openedCheckAfter : updateCheckEvery;
    _opened = false;
    if (last != null && now - last < every.inMicroseconds) return;
    _updatesCheckedAtMicros = now;
    _checkAnswered = true;
    if (ref.read(catalogWithheldProvider)) return;
    final platform = ref.read(platformServiceProvider);
    // A withdrawn app is not trusted for an update, so GitHub is not asked.
    for (final app in appCatalog.where((a) => a.downloadable && a.pinned && !a.revoked)) {
      if (!ref.mounted) return;
      if (state[app.id] != AppStatus.installed && state[app.id] != AppStatus.updateAvailable) continue;
      try {
        final latest = await _newest(app, app.assetFor(await _abis()));
        final installed = await platform.installedInfo(app.package);
        if (!ref.mounted) return;
        // No answer is not "nothing newer": ask again sooner, but not at
        // every return to the dashboard, which is when GitHub is least
        // likely to have changed its mind (its hourly limit, a dead link).
        if (latest == null) _checkAnswered = false;
        final newer =
            latest != null &&
            installed != null &&
            isNewer(latest.version, installed.versionName) &&
            _installedTag(app.id) != latest.version;
        logEvent('apps', 'update_check', {
          'id': app.id,
          'latest': latest?.version,
          'installed': installed?.versionName,
          'available': newer,
          'wifi': ref.read(vehicleProvider).wifiConnected,
          'signal': ref.read(vehicleProvider).signalBars,
        });
        if (latest == null) break;
        if (!newer || (state[app.id] != AppStatus.installed && state[app.id] != AppStatus.updateAvailable)) continue;
        _newer[app.id] = latest.version;
        state = {...state, app.id: AppStatus.updateAvailable};
      } catch (e) {
        logEvent('apps', 'update_check', {'id': app.id, 'error': e.toString()});
      }
    }
  }

  /// The release tag whose file is what is installed or older than it, where
  /// the name does not say so: Android Auto's `4.10-beta2` installs as
  /// 4.1.0-beta2 and was offered as an update to itself at every check
  /// (2026-11-27, downloaded three times in a day), and an OTA Shield newer
  /// than its latest release was offered that release (2026-11-28).
  final _tagInstalled = <String, String>{};
  final _updatingFrom = <String, int>{};
  String _installedTag(String id) =>
      _tagInstalled[id] ?? PrefsService.getString('${PrefsKeys.appInstalledTag}.$id', '');
  void _rememberInstalledTag(String id, String tag) {
    _tagInstalled[id] = tag;
    PrefsService.setString('${PrefsKeys.appInstalledTag}.$id', tag);
  }

  /// A release tag against an installed version name: `v0.29.3` is 0.29.3,
  /// and a tag may carry more than the name does (`2026.11.11-39-android`).
  static bool sameVersion(String tag, String versionName) => versionSame(tag, versionName);

  /// Whether the release tagged [tag] is newer than the installed
  /// [versionName]. An older one is never an update: Android refuses the
  /// downgrade, and a rider on a beta (Android Auto 4.1.0-beta2, installed
  /// before pre-releases were left out) would be offered the older stable
  /// release at every check. A version that does not start with numbers is
  /// compared only for being different, as before.
  static bool isNewer(String tag, String versionName) => versionNewer(tag, versionName);

  /// The version [update] would fetch for [id], for the Apps screen.
  String? newerVersion(String id) => _newer[id];

  /// Fetches the newer release and hands it to Android's installer, once it
  /// is what an install has to be (the catalog's package, signed with the
  /// catalog's certificate), signed like the copy that is installed, and
  /// newer than it. Android checks the signer again itself.
  Future<void> update(CatalogApp app, {bool overApp = false}) async {
    final found = _newer[app.id];
    if (found == null || state[app.id] != AppStatus.updateAvailable) return;
    var version = found;
    if (overApp) _askOver(app);
    if (_refuseRevoked(app)) return;
    if (_refuseWithheld(app, 'update')) return;
    if (app.holds(version)) {
      _newer.remove(app.id);
      state = {...state, app.id: AppStatus.installed};
      return;
    }
    if (refuseUnlessStopped(
      ref,
      ref.read(vehicleProvider),
      'app_update',
      'Stop to update ${app.name}',
    )) {
      return;
    }
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    void refuse(String reason, String message) {
      _jobs.remove(app.id);
      logEvent('apps', 'update_refused', {
        'id': app.id,
        'version': version,
        'reason': reason,
      });
      state = {...state, app.id: AppStatus.updateAvailable};
      toast.show(message, type: ToastType.error);
    }

    final asset = app.assetFor(await _abis());
    final job = _jobs[app.id] = Object();
    bool cancelled() => _jobs[app.id] != job;
    state = {...state, app.id: AppStatus.queued};
    var reason = 'other';
    final path = await _inTurn(() async {
      if (cancelled()) return null;
      state = {...state, app.id: AppStatus.downloading};
      // The offer may be older than the newest release by now.
      final newest = await _newest(app, asset);
      if (cancelled()) return null;
      if (newest != null && isNewer(newest.version, version)) {
        logEvent('apps', 'update_moved_on', {'id': app.id, 'from': version, 'to': newest.version});
        _newer[app.id] = version = newest.version;
      }
      final seen = _looked[app.id]?.release;
      if (await _noSpaceFor(seen?.version == version ? seen : null)) {
        reason = 'no_space';
        return null;
      }
      if (cancelled()) return null;
      try {
        return await _counted(
          app.id,
          '${app.id}-update.apk',
          seen?.version == version ? seen?.size : null,
          () => tracedPlatformCall(
            'downloadFile',
            () => _download(app, '${app.id}-update.apk', version, asset, cancelled),
            args: app.releaseUrl,
          ),
        );
      } on FetchFailure catch (e) {
        reason = e.reason;
        return null;
      }
    });
    if (cancelled()) return;
    if (path == null) {
      final text = downloadFailureText(reason, mobileData: !ref.read(vehicleProvider).wifiConnected);
      return refuse(reason == 'no_space' ? 'no_space' : 'download', '${app.name}: $text');
    }
    _jobs.remove(app.id);
    // A file that will not be installed goes at once.
    Future<void> drop(String reason, String message) async {
      await platform.deleteFile(path);
      refuse(reason, message);
    }

    final refusal = await _refusal(app, path, version, 'update_verify');
    if (refusal != null) return drop(refusal.$1, refusal.$2);
    final file = await platform.apkInfo(path);
    final installed = await platform.installedInfo(app.package);
    if (file == null || installed == null) {
      return drop(
        'unreadable',
        "Couldn't check the ${app.name} update. Not installing",
      );
    }
    if (file.signer != installed.signer) {
      return drop(
        'signer',
        "The ${app.name} update isn't signed like the copy that is installed. Not installing",
      );
    }
    if (file.versionCode <= installed.versionCode) {
      await platform.deleteFile(path);
      _newer.remove(app.id);
      _rememberInstalledTag(app.id, version);
      state = {...state, app.id: AppStatus.installed};
      toast.show('${app.name} is already up to date');
      return;
    }
    _updatingFrom[app.id] = installed.versionCode;
    _updateFiles[app.id] = path;
    await _installFrom(app, path, update: true);
  }

  Future<void> refresh() {
    _opened = true;
    unawaited(ref.read(stockMissingProvider.notifier).check());
    return _refreshAll();
  }

  /// What Android says now about [app], a download: the tile is put right
  /// where it went stale (removed in Android Settings or over adb).
  bool _installedNow(CatalogApp app) {
    final there = ref.read(platformServiceProvider).isInstalled(app.package);
    final status = state[app.id];
    if (!there && (status?.present ?? false)) {
      state = {...state, app.id: AppStatus.notInstalled};
      _dropGoneWayBack();
    } else if (there && (status == null || status == AppStatus.notInstalled)) {
      state = {...state, app.id: AppStatus.installed};
    }
    return there;
  }

  /// No "Back to …" for an app that is no longer there.
  void _dropGoneWayBack() {
    final back = ref.read(projectionResumeProvider);
    if (back != null && back.downloadable && state[back.id] == AppStatus.notInstalled) {
      ref.read(projectionResumeProvider.notifier).clear();
    }
  }

  /// [app] is not installed: Apps opens on its tile, where it can be
  /// downloaded. At a stop only, as installs are; never a failed launch.
  void offerInstall(CatalogApp app, {required String from}) {
    final refused = refuseUnlessStopped(
      ref,
      ref.read(vehicleProvider),
      'app_get',
      "${app.name} isn't installed. Get it from Apps when stopped",
    );
    if (!refused) ref.read(appLauncherOpenProvider.notifier).open(focus: app.id);
    logEvent('apps', 'get_offered', {'id': app.id, 'from': from, 'opened': ref.read(appLauncherOpenProvider)});
  }

  /// APKs already downloaded this session: a second tap (after the
  /// permission detour, or a cancelled installer) installs the same file
  /// instead of fetching 21 MB again (it was once downloaded three times).
  final Map<String, String> _downloaded = {};

  /// The update file handed to the installer for each app, deleted once the
  /// new version is in. Backed out of, it stays until the next update
  /// overwrites it, or OpenDash next starts (which empties the folder).
  final Map<String, String> _updateFiles = {};

  /// Waiting on Android's "Install unknown apps" switch for OpenDash.
  (CatalogApp, String)? _awaitingPermission;

  /// The system installer is up for these; the result is known on resume,
  /// or, for one opened over an app, once that app is back in front.
  final Set<String> _awaitingInstaller = {};

  /// The app the rider was in when they asked for an install or an update
  /// from the Apps sheet over it: the installer opens over that app, not
  /// over the dashboard, and they are back in it after. Taking them to the
  /// dash first and opening the installer there was what riders saw as
  /// "Install took me to the dashboard" (owner, 2026-12-12).
  final Map<String, CatalogApp> _askedOver = {};

  /// The app an installer was opened over, until the installer has gone.
  CatalogApp? _installerOver;

  /// An installer may open over what is in front: an app the rider opened,
  /// not one of Android's pages (their own flows) or the stock dashboard.
  bool get installsOverApp {
    final over = _outside;
    return over != null && over.package.isNotEmpty && over.id != CatalogApp.stockDashboardId;
  }

  void _askOver(CatalogApp app) {
    if (installsOverApp) _askedOver[app.id] = _outside!;
  }

  /// When the installer was opened for each, for `install_result`.
  final Map<String, int> _installerOpenedAt = {};

  /// The rider is reading an installer OpenDash opened: present for the
  /// idle lock until it is answered.
  void _holdForInstaller() =>
      ref.read(presenceHoldProvider.notifier).set('install', _awaitingInstaller.isNotEmpty);

  Future<void> install(CatalogApp app, {bool overApp = false}) async {
    if (app.comingSoon || _refuseRevoked(app)) return;
    if (_refuseWithheld(app, 'install')) return;
    final current = state[app.id];
    if (current == AppStatus.queued ||
        current == AppStatus.downloading ||
        current == AppStatus.installing) {
      return;
    }
    if (overApp) _askOver(app);
    final toast = ref.read(toastProvider.notifier);

    // Nothing reaches the
    // head unit's installer unless it is the catalog's package, signed with
    // the certificate the catalog names for it. Which release is the
    // newest is GitHub's to say; who signed it is not.
    if (!app.pinned) {
      logEvent('apps', 'install_refused', {'id': app.id, 'reason': 'unpinned'});
      toast.show(
        '${app.name} is unverified: not installing',
        type: ToastType.warning,
      );
      return;
    }

    ref.read(appFailuresProvider.notifier).clear(app.id);
    final had = _downloaded[app.id];
    if (had != null) {
      await _installFrom(app, had);
      return;
    }
    final job = _jobs[app.id] = Object();
    state = {...state, app.id: AppStatus.queued};
    final path = await _inTurn(() => _fetch(app, job));
    if (path == null) return;
    _jobs.remove(app.id);
    _downloaded[app.id] = path;
    await _installFrom(app, path, auto: true);
  }

  /// The download each app is queued for or busy with. [cancel] takes the
  /// entry away, and a download that finds its own entry gone stops where
  /// it is and says nothing: the tile already shows what the rider chose.
  final Map<String, Object> _jobs = {};

  /// Takes [app] out of the queue, or stops its download.
  void cancel(CatalogApp app) {
    final was = state[app.id];
    if (was != AppStatus.queued && was != AppStatus.downloading) return;
    _jobs.remove(app.id);
    final update = _newer.containsKey(app.id);
    logEvent('apps', 'download_cancelled', {
      'id': app.id,
      'was': was!.name,
      'update': update,
    });
    state = {
      ...state,
      app.id: update ? AppStatus.updateAvailable : AppStatus.notInstalled,
    };
    if (was == AppStatus.downloading) {
      unawaited(
        ref
            .read(platformServiceProvider)
            .cancelDownload(update ? '${app.id}-update.apk' : '${app.id}.apk'),
      );
    }
  }

  /// Downloads run one at a time, in the order they were asked for: a
  /// catalog's worth tapped in a row would otherwise share the link and the
  /// head unit's storage all at once.
  Future<void> _downloads = Future.value();

  /// One download at a time, OpenDash's own update included.
  Future<T> inTurn<T>(Future<T> Function() job) => _inTurn(job);

  Future<T> _inTurn<T>(Future<T> Function() job) {
    final done = Completer<void>();
    final before = _downloads;
    _downloads = done.future;
    return before.then((_) => job()).whenComplete(done.complete);
  }

  static const progressEvery = Duration(milliseconds: 500);

  /// [run], a download of [file], with its bytes read every
  /// [progressEvery] into [appDownloadProgressProvider] when [size] is
  /// known. Never 100 % before the file is checked.
  Future<String?> _counted(String id, String file, int? size, Future<String?> Function() run) async {
    final progress = ref.read(appDownloadProgressProvider.notifier);
    Timer? timer;
    if (size != null && size > 0) {
      progress.set(id, 0);
      timer = Timer.periodic(progressEvery, (_) {
        if (!ref.mounted) return;
        final bytes = ref.read(platformServiceProvider).downloadProgress(file);
        progress.set(id, (bytes / size).clamp(0.0, 0.99));
      });
    }
    try {
      return await run();
    } finally {
      timer?.cancel();
      if (ref.mounted) progress.clear(id);
    }
  }

  /// The newest release of [app], downloaded and checked: the file's path,
  /// or null when there is nothing to install (the rider has been told).
  Future<String?> _fetch(CatalogApp app, Object job) async {
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    bool cancelled() => _jobs[app.id] != job;
    if (cancelled()) return null;
    {
      state = {...state, app.id: AppStatus.downloading};
      // [reason] is what the rider is told (`downloadFailureText`), [step]
      // where it stopped.
      String? failed(String reason, String step) {
        _jobs.remove(app.id);
        final v = ref.read(vehicleProvider);
        logEvent('apps', 'install_refused', {
          'id': app.id,
          'reason': reason,
          'step': step,
          'wifi': v.wifiConnected,
          'signal': v.signalBars,
        });
        if (step == 'release') unawaited(_logNetwork());
        state = {...state, app.id: AppStatus.notInstalled};
        final text = downloadFailureText(reason, mobileData: !v.wifiConnected);
        ref.read(appFailuresProvider.notifier).set(app.id, text);
        toast.show('${app.name}: $text', type: ToastType.error);
        return null;
      }

      final asset = app.assetFor(await _abis());
      final found = await tracedPlatformCall(
        'appReleases',
        () => _release(app, asset),
        args: app.releaseUrl,
        ok: (r) => r.release != null,
      );
      if (cancelled()) return null;
      final latest = found.release;
      if (latest == null) return failed(found.failure ?? 'other', 'release');
      if (await _noSpaceFor(latest)) {
        if (cancelled()) return null;
        return failed('no_space', 'space');
      }
      if (cancelled()) return null;
      String? path;
      var reason = 'other';
      try {
        path = await _counted(
          app.id,
          '${app.id}.apk',
          latest.size,
          () => tracedPlatformCall(
            'downloadFile',
            () => _download(app, '${app.id}.apk', latest.version, asset, cancelled),
            args: app.releaseUrl,
          ),
        );
      } on FetchFailure catch (e) {
        reason = e.reason;
      }
      if (cancelled()) return null;
      if (path == null) return failed(reason, 'download');
      final refusal = await _refusal(
        app,
        path,
        latest.version,
        'install_verify',
      );
      if (cancelled()) return null;
      if (refusal != null) {
        await platform.deleteFile(path);
        return failed('verify', refusal.$1);
      }
      ref.read(appFailuresProvider.notifier).clear(app.id);
      return path;
    }
  }

  /// Whether [release]'s APK will not fit where downloads go: told before a
  /// byte is fetched, not when a download half the size of the storage
  /// breaks off. Free space that cannot be read is not held against it.
  Future<bool> _noSpaceFor(Release? release) async {
    final free = await ref.read(platformServiceProvider).apkSpace();
    if (free == null) return false;
    final size = release?.size;
    // Twice the APK: Android's installer copies it onto the same storage
    // while the download is still there.
    return free < (size == null ? downloadSpaceUnknownSize : 2 * size + downloadSpaceMargin);
  }

  /// Downloaded, and Android's installer has not been opened for them yet:
  /// offered, one at a time, when the dashboard is next back in front.
  final Set<String> _notOffered = {};

  /// Why Android's installer may not take the screen right now, or null.
  /// It covers the whole display, so: not on the move, not over the lock
  /// screen, not over another app or another installer. One that opens by
  /// itself ([auto], a download that just finished) also waits for the
  /// scooter to be parked: stopped at a light is not the time.
  String? _installerHeld({required bool auto, CatalogApp? over}) {
    final v = ref.read(vehicleProvider);
    if (ref.read(ridingLockoutProvider)) return 'riding';
    if (v.locked) return 'locked';
    // Asked for over an app the rider is still in: the installer opens over it.
    final inIt = over != null && _outside?.id == over.id && _awaitingInstaller.isEmpty;
    if (_awaitingPermission != null ||
        (!inIt && (_outside != null || !ref.read(ownScreenVisibleProvider)))) {
      return 'busy';
    }
    if (auto &&
        v.vehicleState != VehicleState.parked &&
        v.vehicleState != VehicleState.charging) {
      return 'not_parked';
    }
    return null;
  }

  /// [id]'s entry in the catalogue as it is now. Null once a newer
  /// catalogue dropped it: one that is not on the head unit has no kept
  /// entry to fall back on.
  CatalogApp? _entry(String id) => appCatalog.where((a) => a.id == id).firstOrNull;

  /// Lets go of [id], dropped from the catalogue between a download and its
  /// installer: no tile is left to show it on.
  void _forgetDropped(String id) {
    logEvent('apps', 'dropped', {'id': id});
    _notOffered.remove(id);
    _downloaded.remove(id);
    _updateFiles.remove(id);
    _newer.remove(id);
    _updatingFrom.remove(id);
    _installerOpenedAt.remove(id);
    if (_awaitingInstaller.remove(id)) _holdForInstaller();
    state = {...state}..remove(id);
  }

  /// The next downloaded app whose installer is still owed, if it may open.
  Future<void> _offerNext() async {
    for (final id in _notOffered.toList()) {
      final path = _downloaded[id];
      if (path == null || state[id] != AppStatus.ready) {
        _notOffered.remove(id);
        continue;
      }
      final app = _entry(id);
      if (app == null) {
        _forgetDropped(id);
        await ref.read(platformServiceProvider).deleteFile(path);
        continue;
      }
      // The rider tapped Install for it while another installer was up:
      // the queue going on, not an installer opening by itself.
      if (await _installFrom(
        app,
        path,
        auto: true,
        quiet: true,
      )) {
        logEvent('apps', 'install_next', {'id': id, 'queued': true});
      }
      return;
    }
  }

  /// Why the file at [path] may not be installed as [app], or null when it
  /// may: it has to be an APK, the catalog's package, and signed with the
  /// catalog's certificate. Logged as [event] either way.
  Future<(String, String)?> _refusal(
    CatalogApp app,
    String path,
    String version,
    String event,
  ) async {
    final file = await ref.read(platformServiceProvider).apkInfo(path);
    logEvent('apps', event, {
      'id': app.id,
      'version': version,
      'package': file?.package == app.package,
      'signer': file?.signer != null && file?.signer == app.signer,
    });
    if (file == null) {
      return (
        'unreadable',
        "Couldn't check the ${app.name} download. Not installing",
      );
    }
    if (file.package != app.package) {
      return ('package', "That download isn't ${app.name}. Not installing");
    }
    if (file.signer == null || file.signer != app.signer) {
      return (
        'signer',
        "The ${app.name} download isn't signed by its developer's key. Not installing",
      );
    }
    return null;
  }

  /// Hands [path] to Android's installer, if it may take the screen now
  /// ([_installerHeld]). True when the installer (or the permission page
  /// before it) was opened. Held, a first install stays on the tile as
  /// "Ready to install" and an update as "Update": the next tap uses the
  /// same file. It used to wait in a loop and open the installer the
  /// moment the scooter stopped, wherever that was.
  Future<bool> _installFrom(
    CatalogApp app,
    String path, {
    bool auto = false,
    bool update = false,
    bool quiet = false,
  }) async {
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    // Withdrawn while it downloaded or waited its turn: the file goes, not
    // to the installer.
    if (_refuseRevoked(app)) {
      _notOffered.remove(app.id);
      _downloaded.remove(app.id);
      _updateFiles.remove(app.id);
      _newer.remove(app.id);
      await platform.deleteFile(path);
      state = {...state, app.id: update ? AppStatus.installed : AppStatus.notInstalled};
      toast.show('${app.name} can no longer be trusted. ${update ? 'Not updating' : 'Not installing'}', type: ToastType.warning);
      return false;
    }
    final waiting = update ? AppStatus.updateAvailable : AppStatus.ready;
    final asked = _askedOver.remove(app.id);
    final held = _installerHeld(auto: auto, over: asked);
    final over = held == null && asked != null && !ref.read(ownScreenVisibleProvider) ? asked : null;
    if (held != null) {
      logEvent('apps', 'install_held', {
        'id': app.id,
        'reason': held,
        'auto': auto,
      });
      state = {...state, app.id: waiting};
      if (auto && !update) _notOffered.add(app.id);
      // Behind another installer it is simply next: nothing to tell.
      if (!quiet && held != 'busy') {
        toast.show(
          auto
              ? '${app.name} is downloaded. ${update ? 'Tap Update' : 'Tap Install'} when parked'
              : 'Stop to install ${app.name}',
        );
      }
      return false;
    }
    _notOffered.remove(app.id);
    state = {...state, app.id: AppStatus.installing};
    if (!await tracedPlatformCall(
      'canInstallApks',
      platform.canInstallApks,
      ok: (_) => true,
    )) {
      _awaitingPermission = (app, path);
      state = {...state, app.id: waiting};
      toast.show('Allow OpenDash to install apps, then come back');
      await tracedPlatformCall(
        'openInstallPermissionSettings',
        platform.openInstallPermissionSettings,
      );
      _outside = _systemFlow('system-install-permission', 'Install permission');
      return true;
    }
    // Android's installer hides app overlays: the sheet goes first, and the
    // installer opens over the app (Kotlin starts it in a task of its own
    // while the dashboard is not in front).
    if (over != null) await ref.read(overlaySheetProvider.notifier).close('installer');
    final ok = await tracedPlatformCall(
      'installApk',
      () => platform.installApk(path),
      args: path,
    );
    if (!ok) {
      _downloaded.remove(app.id);
      _updateFiles.remove(app.id);
      await platform.deleteFile(path);
      state = {
        ...state,
        app.id: update ? AppStatus.updateAvailable : AppStatus.notInstalled,
      };
      toast.show('${app.name}: installation failed', type: ToastType.error);
      return false;
    }
    // On the head unit this only opens the system installer; the rider
    // still has to confirm. The answer comes on resume. The island's
    // "‹ OpenDash" is the way back if the installer or its "unknown apps"
    // detour strands the rider.
    _awaitingInstaller.add(app.id);
    _installerOpenedAt[app.id] = AnalyticsLogger.instance.monoMicros;
    _holdForInstaller();
    _installerOver = over;
    if (over != null) logEvent('apps', 'installer_over', {'id': app.id, 'over': over.id});
    _outside = _systemFlow('system-installer', 'Installer');
    // Where installing is instant (the mock). An update's package is
    // installed already: its answer is the version, read on the way back.
    if (!update && platform.isInstalled(app.package)) await onResume();
    return true;
  }

  Timer? _recheck;

  /// Reads what each installer OpenDash opened did, once the rider is out
  /// of it: back on the dashboard, or back in the app it was opened over.
  Future<void> _settleInstallers() async {
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    _installerOver = null;
    for (final id in _awaitingInstaller.toList()) {
      final app = _entry(id);
      // The file stays: the installer may still be reading it. OpenDash
      // empties the folder at its next start.
      if (app == null) {
        _forgetDropped(id);
        continue;
      }
      final installed = await tracedPlatformCall(
        'isInstalled',
        () => platform.isInstalled(app.package),
        args: app.package,
        ok: (_) => true,
      );
      _awaitingInstaller.remove(id);
      _holdForInstaller();
      final openedAt = _installerOpenedAt.remove(id);
      final heldMs = openedAt == null ? null : (AnalyticsLogger.instance.monoMicros - openedAt) ~/ 1000;
      // Not installed: backed out of, or still installing behind the
      // dashboard (setting off closes the installer's page, not the
      // install). The file is kept, so the tile offers it again, and what
      // is installed is read once more shortly.
      // Back from an update: whether it went in is read from the version
      // now installed. (GitHub used to be asked again for every app after
      // each installer; seven installs in a row made 34 such checks in
      // twelve minutes and ran into its hourly limit.)
      final newer = _newer[id];
      if (newer != null) {
        final now = await platform.installedInfo(app.package);
        final from = _updatingFrom[id];
        final updated =
            now != null &&
            (sameVersion(newer, now.versionName) || (from != null && now.versionCode > from));
        if (updated) {
          _rememberInstalledTag(id, newer);
          _newer.remove(id);
          final file = _updateFiles.remove(id);
          if (file != null) await platform.deleteFile(file);
        }
        state = {
          ...state,
          id: updated ? AppStatus.installed : AppStatus.updateAvailable,
        };
        logEvent('apps', 'install_result', {'id': id, 'installed': updated, 'held_ms': heldMs, 'update': true});
        if (updated) toast.show('${app.name} updated');
        continue;
      }
      state = {
        ...state,
        id: installed
            ? AppStatus.installed
            : _downloaded.containsKey(id)
            ? AppStatus.ready
            : AppStatus.notInstalled,
      };
      logEvent('apps', 'install_result', {'id': id, 'installed': installed, 'held_ms': heldMs});
      if (installed) {
        final file = _downloaded.remove(id);
        if (file != null) await platform.deleteFile(file);
        toast.show('${app.name} installed');
      } else {
        // Cancelled, or Android's installer gave up: either way the tile
        // offers the same file again. It used to say nothing.
        toast.show("${app.name} wasn't installed. Try again from Apps");
        _recheck?.cancel();
        _recheck = Timer(const Duration(seconds: 20), () {
          if (ref.mounted) unawaited(_refreshAll());
        });
      }
    }
  }

  /// OpenDash is no longer the resumed activity but not yet stopped. When
  /// it launched what is now in front, the rider is with that, not gone:
  /// Android stops OpenDash only once the new app settles (seconds later
  /// for some), and a dialog over it never does.
  void onInactive() {
    if (_outside != null) ref.read(presenceHoldProvider.notifier).set('launched', true);
  }

  /// The dashboard is back in front: from the permission screen, the system
  /// installer, or anything else. Picks up where an install left off and
  /// re-reads what is installed, so the button doesn't stay on "Install"
  /// until the Apps screen is reopened.
  Future<void> onResume() async {
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    ref.read(presenceHoldProvider.notifier).set('launched', false);
    _backFromUninstall.addAll(_armed.keys);
    final outside = _outside;
    if (outside != null) {
      _outside = null;
      logEvent('apps', 'returned', {'id': outside.id});
      // On return from the stock dashboard, force-
      // stop HHMIC and re-attach HHMIS at once. Otherwise HHMIC keeps
      // the callback slot and the first 3 s of our own data goes to it;
      // the rider sees a frozen cluster while OpenDash reconnects.
      if (outside.id == CatalogApp.stockDashboardId) {
        unawaited(recoveryService.forceStopStockDashboard());
        ref.read(vehicleProvider.notifier).reattachNow();
      }
    }
    final musicWait = _awaitingMusicAccess;
    if (musicWait != null) {
      _awaitingMusicAccess = null;
      logEvent('apps', 'music_access', {
        'stage': 'answered',
        'granted': platform.hasNotificationAccess(),
      });
      await _openWithWayBack(musicWait.$1, musicWait.$2);
      return;
    }
    final overlayWait = _awaitingOverlay;
    if (overlayWait != null) {
      _awaitingOverlay = null;
      if (platform.canDrawOverlays()) {
        await _openWithWayBack(overlayWait.$1, overlayWait.$2);
        return;
      }
      toast.show(
        'Not opening ${overlayWait.$1.name}: no way back yet',
        type: ToastType.warning,
      );
    }
    final waiting = _awaitingPermission;
    if (waiting != null) {
      _awaitingPermission = null;
      if (platform.canInstallApks()) {
        await _installFrom(waiting.$1, waiting.$2);
        return;
      }
      toast.show(
        "OpenDash isn't allowed to install apps",
        type: ToastType.warning,
      );
    }
    await _settleInstallers();
    unawaited(ref.read(stockMissingProvider.notifier).check());
    await _refreshAll();
    await _offerNext();
  }

  /// One of Android's own pages (hotspot, notification access), behind the
  /// passcode like Android Settings and only at a standstill. It opens in
  /// our own task: its back arrow returns here, and the island's
  /// "‹ OpenDash" is over it where Android lets it show.
  void openSystemPage(String page, String name) {
    final platform = ref.read(platformServiceProvider);
    final (method, open) = switch (page) {
      'hotspot' => ('openHotspotSettings', platform.openHotspotSettings),
      'usage_access' => ('openUsageAccessSettings', platform.openUsageAccessSettings),
      _ => ('openNotificationAccessSettings', platform.openNotificationAccessSettings),
    };
    _openGated(page, name, method, open);
  }

  /// Android's App info page for [app], where a rider removes an app the
  /// catalogue has withdrawn. Behind the passcode like Android Settings:
  /// the same page can also clear the app's data or switch it off.
  void openAppInfo(CatalogApp app) {
    final platform = ref.read(platformServiceProvider);
    _openGated('app_info', 'App info for ${app.name}', 'openAppInfo', () => platform.openAppInfo(app.package));
  }

  /// [openAppInfo] for an app the catalogue does not list.
  void openAppInfoFor(String package, String label) {
    final platform = ref.read(platformServiceProvider);
    _openGated('app_info', 'App info for $label', 'openAppInfo', () => platform.openAppInfo(package));
  }

  void _openGated(String page, String name, String method, Future<bool> Function() open) {
    if (refuseUnlessStopped(
      ref,
      ref.read(vehicleProvider),
      'system_page',
      'Stop to open $name',
    )) {
      return;
    }
    if (!ref.read(appsPasscodeProvider)) {
      // The rider turned the passcode off for opening apps and pages.
      unawaited(() async {
        final ok = await tracedPlatformCall(method, open);
        logEvent('apps', 'system_page', {'page': page, 'opened': ok, 'passcode': false});
        if (!ok) ref.read(toastProvider.notifier).show('Could not open $name', type: ToastType.error);
      }());
      return;
    }
    ref
        .read(passcodeGateProvider.notifier)
        .request(
          purpose: 'Enter passcode to open $name',
          onSuccess: () async {
            final ok = await tracedPlatformCall(method, open);
            logEvent('apps', 'system_page', {'page': page, 'opened': ok});
            if (!ok) {
              ref
                  .read(toastProvider.notifier)
                  .show('Could not open $name', type: ToastType.error);
              return;
            }
            _outside = _systemFlow('system-$page', name);
          },
        );
  }

  /// Android's Wi-Fi panel, from the status bar's Wi-Fi icon, the quick
  /// shade or Settings → Connectivity. No passcode: it offers the network list.
  /// From Android 12 (Gen 3's Android 13) the panel is a title with Settings
  /// and Done and no networks (a rider's log, 2026-12-07): Android moved the
  /// list to its own Internet dialog. There the Wi-Fi settings page opens,
  /// behind the passcode like Android Settings, since it is a page of
  /// Android's settings (owner, 2026-12-07).
  Future<void> openWifiPanel(String from) async {
    if (refuseUnlessStopped(
      ref,
      ref.read(vehicleProvider),
      'wifi_panel',
      'Stop to choose a Wi-Fi network',
    )) {
      return;
    }
    final fullPage = wifiPanelEmpty(ref.read(androidSdkProvider));
    Future<void> open() async {
      final ok = await tracedPlatformCall(
        'openWifiPanel',
        () => ref.read(platformServiceProvider).openWifiPanel(fullPage: fullPage),
      );
      if (!ref.mounted) return;
      logEvent('apps', 'system_page', {
        'page': fullPage ? 'wifi_settings' : 'wifi_panel',
        'from': from,
        'opened': ok,
      });
      if (!ok) {
        ref.read(toastProvider.notifier).show('Could not open Wi-Fi', type: ToastType.error);
        return;
      }
      _outside = _systemFlow('system-wifi', 'Wi-Fi');
    }

    if (!fullPage || !ref.read(appsPasscodeProvider)) return open();
    ref.read(passcodeGateProvider.notifier).request(purpose: 'Enter passcode to open Wi-Fi', onSuccess: open);
  }

  /// Android's own Bluetooth page, for a phone that will not pair on
  /// OpenDash's. Behind the passcode, as a page of Android's settings.
  void openBluetoothSettings() {
    if (refuseUnlessStopped(ref, ref.read(vehicleProvider), 'bt_android', 'Stop to pair a phone')) return;
    Future<void> open() async {
      final ok = await tracedPlatformCall('openBluetoothSettings', ref.read(platformServiceProvider).openBluetoothSettings);
      if (!ref.mounted) return;
      logEvent('apps', 'system_page', {'page': 'bluetooth', 'opened': ok});
      if (!ok) {
        ref.read(toastProvider.notifier).show("Couldn't open Android's Bluetooth", type: ToastType.error);
        return;
      }
      _outside = _systemFlow('system-bluetooth', 'Bluetooth');
    }

    if (!ref.read(appsPasscodeProvider)) {
      unawaited(open());
      return;
    }
    ref.read(passcodeGateProvider.notifier).request(purpose: "Enter passcode to open Android's Bluetooth", onSuccess: open);
  }

  /// One of Android's permission pages, opened from the access prompt: in
  /// front like any system page, with the island's way back over it.
  Future<bool> openAccessPage(
    String id,
    String name,
    Future<bool> Function() open,
  ) async {
    final ok = await tracedPlatformCall('openAccessPage', open);
    logEvent('apps', 'system_page', {'page': 'access_$id', 'opened': ok});
    if (ok) _outside = _systemFlow('system-access-$id', name);
    return ok;
  }

  /// How often Android is asked which app is in front while OpenDash's own
  /// screen is covered.
  static const frontEvery = Duration(seconds: 1);
  Timer? _frontTimer;

  /// How long the vehicle has to stay locked before an app in front is
  /// taken off the screen for the lock screen.
  static const lockSettle = Duration(milliseconds: 800);
  Timer? _lockHold;
  String? _frontSeen;
  bool _returnedFromLockedProjection = false;

  /// Android's own screens, the stock dashboard (which has its own
  /// handling) and OpenDash's helper: never taken for the rider's app.
  /// The app in front a lock last brought the dashboard back over.
  String? _lockReturnFront;

  /// What in front of a locked scooter leaves the rider without the lock
  /// screen: anything but OpenDash, the stock dashboard (it locks by
  /// itself), Android's shade and the installer (an update the rider
  /// confirmed).
  bool _strandsWhenLocked(String front) =>
      front != DashIsland.ownPackage &&
      front != '${DashIsland.ownPackage}.helper' &&
      front != 'android' &&
      front != 'com.android.systemui' &&
      !isStockPackage(front) &&
      !DashIsland.androidDialogPackages.contains(front);

  /// Android Settings keeps the way back it has when opened from here.
  static const _neverAdopted = {
    DashIsland.ownPackage,
    '${DashIsland.ownPackage}.helper',
    'android',
    'com.android.systemui',
    'com.android.settings',
    'com.android.packageinstaller',
    'com.google.android.packageinstaller',
    'com.android.permissioncontroller',
    'com.google.android.permissioncontroller',
    'com.android.intentresolver',
    stockDashboardPackage,
  };

  void _watchFront(bool covered) {
    // Back in front, the next app over a locked scooter is returned from too.
    if (!covered) _lockReturnFront = null;
    _frontTimer?.cancel();
    _frontTimer = null;
    _frontSeen = null;
    _returnedFromLockedProjection = false;
    if (!covered) return;
    // Android's list of apps, for what is in front to be known by.
    ref.read(outsideAppsProvider);
    _frontTimer = Timer.periodic(frontEvery, (_) => _readFront());
  }

  /// An app OpenDash did not open can come to the front by itself (a
  /// notification, Android's app info, another app): without this it ran
  /// on the move with no island, no speed and no way back (2026-12-07).
  /// Read twice alike before it is taken, so a screen passing through on
  /// the way to another is not. Without usage access nothing is known and
  /// nothing changes.
  void _readFront() {
    if (ref.read(ownScreenVisibleProvider)) return;
    String? front;
    try {
      front = ref.read(platformServiceProvider).foregroundPackage();
    } catch (_) {
      return;
    }
    final seen = _frontSeen;
    _frontSeen = front;
    if (!androidAutoPackages.contains(front)) _returnedFromLockedProjection = false;
    if (front == null || front.isEmpty || front != seen) return;
    // An installer opened over an app has gone: what it did is read now, as
    // the dashboard never came forward to read it, and the island is the
    // app's again.
    final over = _installerOver;
    if (over != null && _awaitingInstaller.isNotEmpty && !DashIsland.androidDialogPackages.contains(front)) {
      logEvent('apps', 'installer_left', {'back_in_app': front == over.package});
      if (front == over.package) _outside = over;
      unawaited(_settleInstallers());
      if (front == over.package) return;
    }
    final current = _outside;
    // The stock dashboard holds the scooter's feed and is force-stopped on
    // the way back: what it opens is its own.
    if (current?.id == CatalogApp.stockDashboardId) return;
    // A phone on the same Wi-Fi can start Android Auto after the lock
    // transition, when there was no outside app for _lockReturn to see.
    if (ref.read(vehicleProvider).locked) {
      if (_lockHold != null) return;
      if (androidAutoPackages.contains(front) && !_returnedFromLockedProjection) {
        _returnedFromLockedProjection = true;
        logEvent('apps', 'lock_return', {'id': 'android-auto'});
        _bringBack();
      } else if (!androidAutoPackages.contains(front) && _strandsWhenLocked(front) && front != _lockReturnFront) {
        // Any app in front of a locked scooter: the lock screen is
        // OpenDash's, and the helper and island show nothing while locked,
        // so a rider who woke the scooter found the app with no way back
        // (rider report, 2026-12-12). Read while the screen is lit, so the
        // wake after standby is caught too. Once per covering, so a return
        // Android refuses is not retried every second.
        _lockReturnFront = front;
        logEvent('apps', 'lock_return', {'id': _adoptable(front)?.id ?? 'other', 'via': 'front'});
        _bringBack();
      }
      return;
    }
    if (current?.package == front) return;
    final app = _adoptable(front);
    if (app == null) return;
    _outside = app;
    logEvent('apps', 'adopted', {
      'id': app.id,
      'auto_return': !app.usableWhileRiding,
      if (current != null) 'replaced': current.id,
    });
    _returnIfMoving(ref.read(ridingLockoutProvider));
  }

  /// [package] as Apps would have opened it: a flagged app as the warning
  /// opens it, an app without a tile of its own (or a copy its developer
  /// did not sign) as `other`, a catalogue app as itself. Null for what
  /// is never the rider's app ([_neverAdopted], the scooter's software)
  /// and for anything Android does not list as launchable.
  CatalogApp? _adoptable(String package) {
    if (_neverAdopted.contains(package) || isStockPackage(package)) return null;
    final outside = ref.read(outsideAppsProvider);
    CatalogApp untiled(String id, String name) => CatalogApp(
      id: id,
      name: name,
      package: package,
      description: '',
      releaseUrl: '',
      license: '',
      systemApp: true,
    );
    for (final w in outside.warned) {
      if (w.app.package == package) return untiled('flagged-${w.id}', w.app.label);
    }
    for (final a in outside.other) {
      if (a.package == package) return untiled('other', a.label);
    }
    final listed = ref.read(outsideAppsProvider.notifier);
    final entry = appCatalog.where((a) => a.package == package && !a.comingSoon).firstOrNull;
    // An outside entry is the catalogue's only once Android has said whose
    // key signed it.
    if (entry != null && (!entry.outside || listed.listed)) return entry;
    final installed = listed.installed.where((a) => a.package == package).firstOrNull;
    return installed == null ? null : untiled('other', installed.label);
  }

  /// The app opened from Apps that is in front right now.
  CatalogApp? get _outside => ref.read(outsideAppProvider);
  set _outside(CatalogApp? app) {
    _lockReturned = false;
    ref.read(outsideAppProvider.notifier).set(app);
  }

  /// The lock already asked for the dashboard; an alarm raised by the same
  /// lock does not ask again.
  bool _lockReturned = false;

  /// One of Android's own screens in front (installer, a permission page,
  /// hotspot): no catalog entry, and the island over it is only the way back.
  static CatalogApp _systemFlow(String id, String name) => CatalogApp(
    id: id,
    name: name,
    package: '',
    description: '',
    releaseUrl: '',
    license: '',
    systemApp: true,
  );

  /// Waiting on the notification-access page before opening this one.
  (CatalogApp, Future<bool> Function())? _awaitingMusicAccess;
  bool _musicAsked = false;

  /// The access prompt has asked about projection music: the page is not
  /// opened by itself at the next projection launch as well.
  void musicAccessPutToRider() => _musicAsked = true;

  /// Waiting on "Display over other apps" before opening this one.
  (CatalogApp, Future<bool> Function())? _awaitingOverlay;

  /// [app] asks for the passcode before it opens.
  bool needsPasscode(CatalogApp app) => app.passcode && ref.read(appsPasscodeProvider);

  Future<void> launch(CatalogApp app) async {
    if (app.comingSoon) {
      ref.read(toastProvider.notifier).show('Coming soon');
      return;
    }
    // Whatever asked (the shortcut key, the island, a way back), a withdrawn
    // app is not opened: its tile on Apps says why and how to remove it.
    if (_refuseRevoked(app)) {
      if (!refuseUnlessStopped(
        ref,
        ref.read(vehicleProvider),
        'app_revoked',
        '${app.name} is no longer safe to keep. Remove it from Apps when stopped',
      )) {
        ref.read(appLauncherOpenProvider.notifier).open(focus: app.id);
      }
      return;
    }
    // Known before the tap where it can be: a launch that cannot work is
    // not tried (a Maps the rider had uninstalled said "Couldn't launch").
    if (app.downloadable && !_installedNow(app)) {
      offerInstall(app, from: 'launch');
      return;
    }
    final platform = ref.read(platformServiceProvider);
    Future<bool> start() async {
      if (platform is MockPlatformService) {
        ref.read(mockAppProvider.notifier).show(app);
        ref.read(appLauncherOpenProvider.notifier).close();
        return true;
      }
      return tracedPlatformCall(
        'launchApp',
        () => platform.launchApp(app.package),
        args: app.package,
      );
    }

    if (needsPasscode(app)) {
      ref
          .read(passcodeGateProvider.notifier)
          .request(
            purpose: 'Enter passcode to open ${app.name}',
            onSuccess: () => _openWithWayBack(app, start),
          );
      return;
    }
    await _openWithWayBack(app, start);
  }

  /// An app Apps has no tile for (`lib/state/outside_apps.dart`), opened
  /// as an app for a stop, with the island only as the way back: pulled
  /// back on the move, never on the island's list or the shortcut key.
  /// [id] is what the log names it by; its package and name are not
  /// logged, nor put in a toast that is.
  /// An app the catalogue flags opens only once [WarnedOpenNotifier] has
  /// cleared it ([warned]): every other way in is refused and logged.
  Future<void> launchOutside(InstalledApp app, {required String id, bool warned = false}) async {
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    if (!warned && ref.read(outsideAppsProvider).warned.any((w) => w.app.package == app.package)) {
      logEvent('apps', 'flagged_launch_refused', {'via': id});
      return;
    }
    if (refuseUnlessStopped(ref, ref.read(vehicleProvider), 'app_launch', 'Stop to open apps')) return;
    if (!platform.canDrawOverlays()) {
      toast.show('Allow display over apps, for a way back');
      await tracedPlatformCall('openOverlayPermissionSettings', platform.openOverlayPermissionSettings);
      return;
    }
    final entry = CatalogApp(
      id: id,
      name: app.label,
      package: app.package,
      description: '',
      releaseUrl: '',
      license: '',
      systemApp: true,
    );
    final bool started;
    if (platform is MockPlatformService) {
      ref.read(mockAppProvider.notifier).show(entry);
      started = true;
    } else {
      started = await tracedPlatformCall('launchApp', () => platform.launchApp(app.package));
    }
    if (!ref.mounted) return;
    if (!started) {
      toast.show("Couldn't open ${app.label}", type: ToastType.error, logAs: "Couldn't open $id");
      return;
    }
    _outside = entry;
    logEvent('apps', 'opened', {'id': id, 'auto_return': true});
    ref.read(appLauncherOpenProvider.notifier).close();
  }

  /// Android's own "Uninstall?" dialog for [package], at a stop: no silent
  /// removal. True when it opened.
  Future<bool> requestRemoval(String package) async {
    if (refuseUnlessStopped(ref, ref.read(vehicleProvider), 'app_remove', 'Stop to remove apps')) return false;
    final platform = ref.read(platformServiceProvider);
    final opened = await tracedPlatformCall('requestUninstall', () => platform.requestUninstall(package));
    if (!ref.mounted) return false;
    if (!opened) {
      ref.read(toastProvider.notifier).show("Couldn't open Android's uninstall", type: ToastType.error);
      return false;
    }
    _outside = _systemFlow('system-uninstall', 'Uninstall');
    return true;
  }

  /// The stock dashboard opens through the recovery shell, not a launch
  /// intent. [restart] force-stops it first (Recovery panel).
  Future<void> openStock(CatalogApp stock, {bool restart = false}) async {
    if (await stockRefused(ref, restart ? 'restart' : 'open')) return;
    await _openWithWayBack(
      stock,
      restart
          ? recoveryService.restartStockDashboard
          : recoveryService.launchStockDashboard,
    );
  }

  /// Recovery / service-mode launches do their own
  /// `platform.launchApp` so the install check / toast stays uniform;
  /// after a successful launch they call these helpers to register
  /// `_outside` and raise the return pill.
  Future<void> trackOutsideStock() async {
    final stock = appCatalog.firstWhere(
      (a) => a.id == CatalogApp.stockDashboardId,
    );
    _outside = stock;
    logEvent('apps', 'opened', {
      'id': stock.id,
      'auto_return': !stock.usableWhileRiding,
      'via': 'recovery',
    });
  }

  Future<void> trackOutsidePackage(
    String id,
    String name,
    String package,
  ) async {
    _outside = CatalogApp(
      id: id,
      name: name,
      package: package,
      description: '',
      releaseUrl: '',
      license: '',
      systemApp: true,
    );
    logEvent('apps', 'opened', {
      'id': id,
      'auto_return': true,
      'via': 'service_mode',
    });
  }

  /// An app OpenDash opens its own way ([start]), with the way back and
  /// the checks every app gets (the scooter's navigation app,
  /// `stock_navigation.dart`).
  Future<void> openWithWayBack(CatalogApp app, Future<bool> Function() start) => _openWithWayBack(app, start);

  /// The head unit has no Back or Home button: without the island over it,
  /// an app opened from here can only be left by a restart. So the
  /// permission comes first, then the app; the island follows by itself.
  Future<void> _openWithWayBack(
    CatalogApp app,
    Future<bool> Function() start,
  ) async {
    final platform = ref.read(platformServiceProvider);
    final toast = ref.read(toastProvider.notifier);
    // Only an app for the ride opens on the move (resumeProjection: Apps
    // itself is closed then).
    if (!app.usableWhileRiding &&
        refuseUnlessStopped(
          ref,
          ref.read(vehicleProvider),
          'app_launch',
          'Stop to open ${app.name}',
        )) {
      return;
    }
    if (!await tracedPlatformCall(
      'canDrawOverlays',
      platform.canDrawOverlays,
      ok: (_) => true,
    )) {
      _awaitingOverlay = (app, start);
      toast.show(
        'Allow display over apps to return from ${app.name}',
      );
      await tracedPlatformCall(
        'openOverlayPermissionSettings',
        platform.openOverlayPermissionSettings,
      );
      return;
    }
    // Once, the first time a projection app is opened at a standstill: the
    // access that lets the dashboard show what the phone is playing. A
    // button in Settings alone is easy never to find. The app opens on the
    // way back whatever the rider chose.
    if (app.projection &&
        !_musicAsked &&
        !PrefsService.getBool(PrefsKeys.projectionMusicAsked, false) &&
        ref.read(vehicleProvider).provenStopped &&
        !platform.hasNotificationAccess()) {
      _musicAsked = true;
      PrefsService.setBool(PrefsKeys.projectionMusicAsked, true);
      if (await tracedPlatformCall(
        'openNotificationAccessSettings',
        platform.openNotificationAccessSettings,
      )) {
        _awaitingMusicAccess = (app, start);
        _outside = _systemFlow('system-notification_access', 'Music access');
        logEvent('apps', 'music_access', {'stage': 'asked', 'id': app.id});
        toast.show(
          'Allow OpenDash music access for ${app.name}',
        );
        return;
      }
    }
    if (!await start()) {
      toast.show('Could not launch ${app.name}', type: ToastType.error);
      return;
    }
    _outside = app;
    _noteRecent(app);
    ref.read(projectionResumeProvider.notifier).clear();
    logEvent('apps', 'opened', {
      'id': app.id,
      'auto_return': !app.usableWhileRiding,
    });
    // Coming back lands on the dashboard, not on the Apps screen the rider
    // left from.
    ref.read(appLauncherOpenProvider.notifier).close();
  }

  /// Accident and tamper have their own screens, which bring the dashboard
  /// back themselves.
  static Set<String> _criticalKinds(VehicleData v) => {
    for (final a in v.alerts)
      if (a.priority == AlertPriority.critical &&
          a.kind != AlertKind.accidentDetected &&
          a.kind != AlertKind.tamper)
        a.kind.name,
  };

  /// Android Auto, CarPlay and Maps stay up while riding
  /// ([CatalogApp.usableWhileRiding]), but a red alert (side stand down,
  /// fault, cutoff, overheating, critical battery) shows only on the
  /// dashboard. Once per newly raised alert, so a lasting fault does not
  /// keep pulling the rider out of navigation; the dashboard then offers
  /// the way back to the app.
  ///
  /// An emergency [screen] (accident, fall, alarm) takes the display from
  /// any app, not only those, and from one this dashboard did not open
  /// (the system installer, a permission page).
  ///
  /// With the island up, a critical alert is shown there instead, and this
  /// runs only if the island does not confirm it drew it (thermal runaway
  /// always comes here).
  void _emergencyReturn(
    Set<String> kinds, {
    bool screen = false,
    bool islandFailed = false,
  }) {
    final app = _outside;
    if (!screen && (app == null || !app.usableWhileRiding)) return;
    if (!screen &&
        !islandFailed &&
        ref
            .read(dashIslandProvider.notifier)
            .hostCritical(
              kinds,
              (_) => _emergencyReturn(kinds, islandFailed: true),
            )) {
      return;
    }
    logEvent('apps', 'emergency_return', {
      'id': app?.id,
      'alerts': kinds.toList(),
      'screen': screen,
    });
    _offerWayBack(app);
    if (!_lockReturned) _bringBack();
  }

  /// A MoveOS 5 low-battery deration: the scooter will not start again
  /// until the rider answers it. The island hosts it over an app for the
  /// ride once it is confirmed on screen; otherwise the dashboard comes
  /// back for it, once per notice, so a rider who goes back to the app is
  /// not pulled out again (the island carries it there).
  static int? _awaitingAnswer(VehicleData v) =>
      v.notice?.action == AlertAction.ackLowBattery ? v.notice!.command : null;
  int? _answerReturnedFor;

  void _answerReturn() {
    final id = _awaitingAnswer(ref.read(vehicleProvider));
    if (id == null) {
      _answerReturnedFor = null;
      return;
    }
    if (_outside == null || _answerReturnedFor == id || ref.read(promptSurfaceVisibleProvider)) return;
    _answerReturnedFor = id;
    returnForPrompt('deration_ack');
  }

  /// A prompt the rider has to answer (the auto-park countdown) takes the
  /// screen from whatever is in front, phone projection and Maps included.
  void returnForPrompt(String prompt) {
    final app = _outside;
    logEvent('apps', 'prompt_return', {'id': app?.id, 'prompt': prompt});
    _offerWayBack(app);
    _bringBack();
  }

  /// [app] asked for a page of OpenDash's: the dashboard comes forward to
  /// show it, with the way back to the app.
  void returnForPage(CatalogApp? app) {
    _offerWayBack(app);
    _bringBack();
  }

  /// The scooter locked with another app in front. The lock screen is
  /// OpenDash's own, so that app would otherwise stay usable on a locked
  /// scooter (seen behind CarPlay).
  void _lockReturn() {
    final app = _outside;
    // An alarm screen has already asked.
    if (app == null || ref.read(safetyScreenProvider).screen != null) return;
    logEvent('apps', 'lock_return', {'id': app.id});
    _lockReturned = true;
    _returnedFromLockedProjection = androidAutoPackages.contains(app.package);
    _bringBack();
  }

  /// "‹ OpenDash" on the island. Leaving an app this way keeps the
  /// "Back to …" button on the dashboard, as an emergency return does.
  void returnFromIsland() {
    final app = _outside;
    _offerWayBack(app);
    _bringBack();
  }

  /// Leaves the dashboard's "← name" button for [app], the way back to it.
  /// It began as the way back to Android Auto and CarPlay after an alert;
  /// now any app opened from Apps gets one (the browser or maps left for a
  /// moment should be as easy to return to). Android's
  /// own pages and the stock dashboard do not: they are not places to
  /// return to.
  void _offerWayBack(CatalogApp? app) {
    if (app == null ||
        app.id == CatalogApp.stockDashboardId ||
        !appCatalog.any((a) => a.id == app.id)) {
      return;
    }
    ref.read(projectionResumeProvider.notifier).offer(app);
  }

  void _bringBack() {
    final platform = ref.read(platformServiceProvider);
    tracedPlatformCall(
      'bringToFront',
      platform.bringToFront,
    ).catchError((Object _) => false);
    // The mock has no real app in front, only the mock-app sheet.
    if (platform is MockPlatformService) {
      ref.read(mockAppProvider.notifier).close();
    }
  }

  /// The dashboard's "Back to …" button: an app for the ride
  /// ([CatalogApp.usableWhileRiding]) may reopen while riding (Apps itself
  /// is closed then).
  Future<void> resumeProjection() async {
    final app = ref.read(projectionResumeProvider);
    if (app == null) return;
    ref.read(projectionResumeProvider.notifier).clear();
    uiTap('resume-projection', {'id': app.id});
    await launch(app);
  }

  /// Moving off (or losing a trustworthy speed) with anything but an app
  /// for the ride ([CatalogApp.usableWhileRiding]) in front brings the
  /// dashboard back: the speedometer and warnings must be visible on the
  /// move. Once per lockout: it follows the lockout engaging, and nothing
  /// else can be opened again while it is on.
  ///
  /// The stock dashboard is the exception when the speed is only unknown.
  /// It takes HHMIS's one callback slot, so our data freezes the moment it
  /// opens and stays frozen; it is a dashboard itself, and pulling it back
  /// would undo what the rider just asked for.
  void _returnIfMoving(bool moving) {
    final app = _outside;
    if (!moving || app == null || app.usableWhileRiding) return;
    final reason = ref.read(vehicleProvider).speed > 0 ? 'moving' : 'unknown';
    if (reason == 'unknown' && app.id == CatalogApp.stockDashboardId) {
      logEvent('apps', 'auto_return_skipped', {
        'id': app.id,
        'reason': 'stock_holds_feed',
      });
      return;
    }
    logEvent('apps', 'auto_return', {'id': app.id, 'reason': reason});
    _offerWayBack(app);
    _bringBack();
    // Without a word the app seemed to vanish. An outside app's name is
    // not logged.
    ref.read(toastProvider.notifier).show("${app.name} closed: it isn't for riding", logAs: "App closed: it isn't for riding");
  }
}

final outsideAppProvider = NotifierProvider<OutsideApp, CatalogApp?>(
  OutsideApp.new,
);

/// The app opened from Apps that is in front, for the island.
class OutsideApp extends Notifier<CatalogApp?> {
  @override
  CatalogApp? build() => null;

  /// When an app was last named (monotonic), and what Android said was in
  /// front just then: its word on what is in front lags a launch by a
  /// second or two, and names the page that was there before.
  int setAtMicros = 0;
  String? frontAtSet;

  void set(CatalogApp? app) {
    if (app != null) {
      setAtMicros = AnalyticsLogger.instance.monoMicros;
      try {
        frontAtSet = ref.read(platformServiceProvider).foregroundPackage();
      } catch (_) {
        frontAtSet = null;
      }
    }
    state = app;
  }
}

final projectionResumeProvider =
    NotifierProvider<ProjectionResume, CatalogApp?>(ProjectionResume.new);

/// The app the rider was taken out of, or left by the island's
/// "‹ OpenDash", until they go back to it, swipe the button away, or the
/// scooter is locked. For phone projection, which is for the ride, parking
/// ends it too; any other app is used parked, so parking leaves it (Maps
/// as well: a destination is set parked).
class ProjectionResume extends Notifier<CatalogApp?> {
  @override
  CatalogApp? build() {
    ref.listen(
      vehicleProvider.select(
        (v) => (v.locked, v.vehicleState == VehicleState.parked),
      ),
      (_, now) {
        if (now.$1 || (now.$2 && state?.projection == true)) clear();
      },
    );
    return null;
  }

  void offer(CatalogApp app) => state = app;
  void clear() => state = null;
}

final mockAppProvider = NotifierProvider<MockAppNotifier, CatalogApp?>(
  MockAppNotifier.new,
);

class MockAppNotifier extends Notifier<CatalogApp?> {
  @override
  CatalogApp? build() {
    ref.listen(
      vehicleProvider.select((v) => (v.isCharging, v.locked)),
      (_, _) => close(),
    );
    ref.listen(sessionProvider, (_, _) => close());
    return null;
  }

  void show(CatalogApp app) => state = app;
  void close() => state = null;
}

/// The head unit's Android API level, read once; null where it is not known
/// (Chrome, a platform that does not say).
final androidSdkProvider = Provider<int?>((ref) {
  try {
    return int.tryParse(ref.read(platformServiceProvider).deviceInfo()['sdk'] ?? '');
  } catch (_) {
    return null;
  }
});

/// Android 12 and later show the Wi-Fi panel without its network list.
bool wifiPanelEmpty(int? sdk) => sdk != null && sdk >= 31;
