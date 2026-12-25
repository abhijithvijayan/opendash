import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/app_catalog.dart';
import 'analytics_logger.dart';

/// Why [PlatformService.appReleases] or [PlatformService.downloadFile]
/// failed, where Android could say: `offline`, `rate_limited`, `not_found`,
/// `timeout`, `no_space`, `http_<code>` or `other` (`downloadFailureText`).
class FetchFailure implements Exception {
  const FetchFailure(this.reason);
  final String reason;

  @override
  String toString() => 'FetchFailure($reason)';
}

/// A package's name, version and the SHA-256 of its signing certificate
/// (null when Android would not say).
class ApkInfo {
  const ApkInfo({
    required this.package,
    required this.versionCode,
    required this.versionName,
    required this.signer,
    this.signers = const [],
  });
  final String package;
  final int versionCode;
  final String versionName;
  final String? signer;

  /// Every certificate it is signed with and those it rotated from (a
  /// Google app on Android 13 reports its rotated key as [signer]).
  final List<String> signers;

  static ApkInfo? fromMap(Map<Object?, Object?>? m) => m == null
      ? null
      : ApkInfo(
          package: m['package'] as String? ?? '',
          versionCode: (m['versionCode'] as num?)?.toInt() ?? 0,
          versionName: m['versionName'] as String? ?? '',
          signer: m['signer'] as String?,
          signers: [...?(m['signers'] as List?)?.whereType<String>()],
        );
}

/// An app came ('added'), changed ('replaced') or went ('removed').
class PackageChange {
  const PackageChange(this.package, this.action);
  final String package;
  final String action;
}

/// An app brought to the front, and when (Android's wall clock, ms): only
/// compared with other such times, never shown or used to decide by time.
class RecentApp {
  const RecentApp(this.package, this.at, {this.launchable = true});
  final String package;
  final int at;

  /// It has a launcher entry: Android's own pages (the permission
  /// controller) do not.
  final bool launchable;
}

/// What `recentApps` read: the apps brought to the front since boot, the
/// default keyboard and the home app.
class RecentRead {
  const RecentRead({
    required this.apps,
    this.ime,
    this.launcher,
    this.homes = const {},
    this.boot,
  });
  final List<RecentApp> apps;
  final String? ime;
  final String? launcher;

  /// Every app with a home screen, the default one or not.
  final Set<String> homes;

  /// Android's boot count: what was closed in another boot is forgotten.
  final int? boot;

  static RecentRead? fromMap(Object? m) {
    if (m is! Map) return null;
    return RecentRead(
      apps: [
        for (final a in (m['apps'] as List?) ?? const [])
          if (a is Map && a['package'] is String && a['at'] is int)
            RecentApp(
              a['package'] as String,
              a['at'] as int,
              launchable: a['launchable'] != false,
            ),
      ],
      ime: m['ime'] as String?,
      launcher: m['launcher'] as String?,
      homes: {
        for (final h in (m['homes'] as List?) ?? const [])
          if (h is String) h,
      },
      boot: m['boot'] as int?,
    );
  }
}

/// An app on the head unit with a launcher (or home screen) entry, as
/// Android lists it: what Apps sorts into the catalogue's, the ones it warns
/// about and the others (`lib/state/outside_apps.dart`).
class InstalledApp {
  const InstalledApp({
    required this.package,
    required this.label,
    this.system = false,
    this.signers = const [],
    this.audio = false,
  });

  final String package;
  final String label;

  /// Part of the system image, or an update to one.
  final bool system;

  /// Android files it under audio (`ApplicationInfo.CATEGORY_AUDIO`): a
  /// music player, for the Apps sheet's Music group.
  final bool audio;

  /// SHA-256 of each signing certificate, lowercase hex; empty when Android
  /// would not say.
  final List<String> signers;

  static InstalledApp? fromMap(Object? m) {
    if (m is! Map) return null;
    final package = m['package'];
    if (package is! String || package.isEmpty) return null;
    final label = m['label'];
    return InstalledApp(
      package: package,
      label: label is String && label.trim().isNotEmpty
          ? label.trim()
          : package,
      system: m['system'] == true,
      audio: m['audio'] == true,
      signers: [
        for (final c in (m['signers'] as List?) ?? const [])
          if (c is String) c.toLowerCase(),
      ],
    );
  }
}

abstract class PlatformService {
  // The reads Android answers at once are plain calls, not Futures: on
  // the scooter they go to Kotlin directly (pigeons/platform_reads.dart).
  bool isInstalled(String packageName);

  /// Whether [packageName] can be opened: `ok`, or why not: `uninstalled`
  /// (for this user too), `disabled` (`pm disable-user`, Android Settings)
  /// or `no_launcher` (nothing in it to start). A package that is disabled
  /// still answers [isInstalled].
  Future<String> appState(String packageName);
  Future<bool> launchApp(String packageName);

  /// The system "default home app" chooser, so switching launchers is an
  /// explicit, reversible choice the user makes in Android's own UI.
  Future<bool> openHomeSettings();

  /// Whether OpenDash is the current HOME launcher.
  /// Boot-time force-stops skip when this is false so a user who switched
  /// launchers isn't fought with.
  bool isDefaultHome();
  Future<bool> installApk(String filePath);

  /// Android's per-app "Install unknown apps" permission for OpenDash.
  bool canInstallApks();
  Future<bool> openInstallPermissionSettings();

  /// "Display over other apps": the island, which is the way back to
  /// OpenDash from an app opened in Apps (the head unit has no Back / Home
  /// buttons).
  bool canDrawOverlays();
  Future<bool> openOverlayPermissionSettings();

  /// Android's hotspot page and its notification-access page, opened on top
  /// of the dashboard in our own task so their back arrow returns here.
  Future<bool> openHotspotSettings();

  /// Switches the scooter's own hotspot on or off (`Hotspot.kt`). Whether it
  /// is on is the vehicle's `hotspotOn`, from Android's broadcast.
  Future<HotspotSwitch> setHotspot(bool on);

  /// "Modify system settings", which [setHotspot] needs, and its page.
  bool canWriteSettings();
  Future<bool> openWriteSettings();

  /// Android's App info page for [packageName], with its Uninstall button.
  Future<bool> openAppInfo(String packageName);

  /// Android's own "Uninstall this app?" dialog for [packageName]. True when
  /// it opened; whether the rider confirmed is seen only in the package
  /// being gone.
  Future<bool> requestUninstall(String packageName);

  /// Every app with a launcher or home screen entry but OpenDash and its
  /// helper; null when Android would not say.
  Future<List<InstalledApp>?> launchableApps();

  /// [package]'s launcher icon as a PNG at the Apps sheet's icon size on
  /// this panel, drawn off the main thread; null where it has none.
  Future<Uint8List?> appIconSized(String package);

  /// Apps installed, replaced or removed while OpenDash runs.
  Stream<PackageChange> get packageChanges;

  /// Apps brought to the front since boot (usage events, read off the main
  /// thread); null without usage access.
  Future<RecentRead?> recentApps();

  /// Lends the engine to an overlay window over the app in front, for the
  /// Apps sheet (`AppsOverlay.kt`): null once it is up, else why it could
  /// not (`activity_visible`, `own_page`: Android's page in OpenDash's own
  /// task, ...).
  Future<String?> openAppsOverlay();

  /// Hands the engine back to the dashboard and takes the window down.
  Future<void> closeAppsOverlay();

  /// Whether the overlay window takes key input (the search field's
  /// keyboard).
  Future<void> appsOverlayFocusable(bool on);

  /// Closes an app the rider asked to close: force-stopped through the
  /// diagnostics service (an app's running service kept its memory under
  /// Android's polite close), or `ActivityManager.killBackgroundProcesses`
  /// where that service has no shell (Gen 2). Which apps may be closed is
  /// the caller's ([neverClose] in `recent_apps.dart`).
  Future<bool> closeApp(String package);

  /// `persist.ola.security.scootermode`: `cust` as delivered, `serv` or `mfg`
  /// once something switched it; empty when unreadable. Read only.
  Future<String> scooterMode();

  /// `tech_pack_config.json` where the stock dashboard finds it: the path
  /// used, its text when this app may read it, `denied` when it exists and
  /// may not, `missing` when neither path exists.
  Future<({String? path, String? text, bool denied, bool missing})>
  readTechPackConfig();

  /// The same for another stock config file, the first of [paths] that
  /// exists (only known stock config paths are looked at).
  Future<({String? path, String? text, bool denied, bool missing})>
  readStockConfig(List<String> paths);

  /// Android's Wi-Fi panel (Android 10+): the network list and its password
  /// prompt, without the rest of Android Settings.
  /// Android's Wi-Fi panel, or with [fullPage] its Wi-Fi settings page.
  Future<bool> openWifiPanel({bool fullPage = false});
  Future<bool> openBluetoothSettings();
  Future<bool> openNotificationAccessSettings();

  /// Android's "Usage access" page, where the rider lets OpenDash see which
  /// app is in front.
  Future<bool> openUsageAccessSettings();

  bool hasUsageAccess();

  /// The package in front: null without usage access, empty when the
  /// display is off or Android has not reported a foreground package.
  String? foregroundPackage();

  /// Notification access is what lets the media bridge see the music a
  /// phone-projection app is playing.
  bool hasNotificationAccess();

  /// OpenDash's accessibility service is connected: the island can press
  /// Android's Back, which the head unit has no button for.
  bool hasIslandBack();
  Future<bool> openAccessibilitySettings();

  /// Android's Back, for the app in front. False when the service is off.
  Future<bool> islandBack();

  /// Asks Android to install the bundled helper. Resolves with Android's
  /// answer, or [HelperInstall.waiting] when its confirmation was left
  /// without one. Asked again while that session stands, it brings the same
  /// confirmation back.
  Future<HelperInstall> installHelper();
  Future<bool> bringToFront();

  /// Tells Android's keyboard whether the dash is dark, as stock does on
  /// every theme change (`com.android.inputmethod.latin.DARKMODE_ENABLED`).
  Future<bool> sendKeyboardTheme({required bool dark});

  /// Downloads an APK to the app's cache. For a GitHub releases page,
  /// [version] picks the release; without one it is the newest.
  /// [asset] is a pattern for the one APK to take where a release carries
  /// several. Throws [FetchFailure] where Android says why it failed.
  /// [base] (with [cert] when pinned) is the mirror the release was found
  /// at ([appReleases]), asked again if Android no longer has its answer.
  Future<String?> downloadFile(
    String url,
    String filename, {
    String version = '',
    String asset = '',
    String? base,
    String? cert,
  });

  /// The newest [count] releases of a project, newest first, with the APK
  /// in each that [downloadFile] would fetch for [asset]; null when GitHub
  /// cannot be reached, or [FetchFailure] thrown where Android says why.
  /// Which one is offered is the catalog's to say (`CatalogApp.offered`).
  /// Downloads nothing. [base] asks a mirror that speaks GitHub's API
  /// instead of the project's own host (a GitHub project only), trusted by
  /// [cert] alone when given; its files are then fetched from it.
  Future<List<Release>?> appReleases(
    String url, {
    String asset = '',
    int count = 15,
    String? base,
    String? cert,
  });

  /// Bytes free where [downloadFile] writes; null where it cannot be read.
  Future<int?> apkSpace();

  /// What a downloaded APK, or an installed app, is: the facts an update is
  /// checked on. Null when the file is not an APK or the app is not there.
  /// Stops the download being written to [filename], if there is one.
  Future<void> cancelDownload(String filename);
  Future<ApkInfo?> apkInfo(String filePath);
  Future<ApkInfo?> installedInfo(String packageName);

  /// The package's external files dir (`Android/data/<pkg>/files`), readable
  /// by `adb pull` without root; null where there is none.
  String? externalFilesDir();

  /// The app's own files folder (`/data/user/0/<pkg>/files`): there from
  /// the moment the app starts, and not one adb or another app can write.
  /// Installed theme packs, riders' own pictures and the kept gallery index
  /// live here; null where there is none (tests, the web).
  String? internalFilesDir();

  /// What each network the head unit is on can reach of GitHub: one map per
  /// network (`transport`, `default`, `validated`, `dns`, `private_dns`) with
  /// a `hosts` list (`host`, `stage`, and the time each stage took).
  Future<List<Map<String, Object?>>> networkCheck();

  /// `{model, release}` from `android.os.Build`.
  Map<String, String> deviceInfo();

  // ---- OpenDash updating itself (`lib/state/ota_state.dart`) ----

  /// Asks [base] (GitHub's API, or a source that answers as it does) for
  /// the newest full release of [repo], or with [beta] for its newest
  /// releases, pre-releases included. `status` is the HTTP status, or 0 for
  /// no answer; a 200 carries the release, or with [beta] `releases`, a list
  /// of them (see `SelfUpdate.check` in the Android code). [cert]: the
  /// SHA-256 of the one certificate trusted at [base] (a pinned source).
  Future<Map<String, Object?>> selfUpdateCheck(
    String repo, {
    String? etag,
    bool beta = false,
    required String base,
    String? cert,
    String? file,
  });

  /// The release file of OpenDash Link's releases, for [selfUpdateCheck]'s
  /// `file`; without one the question is about OpenDash's own.
  static const linkReleaseFile = 'link-release.json';

  /// Downloads the APK of one of OpenDash's parts ([id], `CatalogPart.id`)
  /// to that part's own file ([partFile]), as [selfUpdateDownload] does
  /// OpenDash's.
  Future<String?> partDownload(String url, {required String id, String? cert});
  static String partFile(String id) => 'opendash-part-$id.apk';
  static const linkUpdateFile = 'opendash-part-link.apk';

  /// The build of the part [package] on this scooter, or -1 when there is
  /// none signed like OpenDash.
  Future<int> partInstalledVersion(String package);

  /// The installed part's version as its build names it ("0.1.8",
  /// "0.1.8+full"); '' when it is not installed.
  Future<String> partInstalledName(String package);

  /// Hands a downloaded, checked part to Android's installer and its
  /// confirmation screen. `installed`, `cancelled`, `failed`, `waiting`
  /// (Android never answered) or `busy`.
  Future<String> partInstall(String filePath, String package);

  /// POSTs [body] (JSON) to the link's control plane at [url]. `status` is
  /// the HTTP status, or 0 for no answer; `body` is there on a 200.
  Future<({int status, String? body})> linkConfigPost(String url, String body);

  /// Whether the engine holds Android's VPN consent, as it last said; null
  /// while it has not said.
  Future<bool?> linkConsent();

  /// Asks the engine to raise Android's VPN consent dialog. False when the
  /// link is not wanted or the engine could not be reached.
  Future<bool> linkAskConsent();

  /// GETs the text at [url], with `If-None-Match: etag` when given. `status`
  /// is the HTTP status, or 0 for no answer or a body over 1 MB; `body` is
  /// there on a 200. [cert]: [url]'s host is an update source pinned to the
  /// certificate with that SHA-256, trusted alone.
  Future<({int status, String? etag, String? body})> fetchText(
    String url, {
    String? etag,
    String? cert,
    Map<String, String> headers = const {},
  });

  /// GETs the bytes at [url] (https only), at most [max] (`PackCore.maxBytes` at most): a
  /// theme pack or its preview. `status` is the HTTP status, or 0 for no
  /// answer or a body over [max]; `body` is there on a 200.
  Future<({int status, Uint8List? body})> fetchBytes(
    String url, {
    required int max,
    String? cert,
  });

  /// Posts the anonymous usage ping [ping] to [url], wrapped with a proof
  /// of work solved here (`{"ping": ping, "n": proof}`); the HTTP status,
  /// or 0 for no answer.
  Future<int> usagePing(String url, String ping);

  /// Posts [body] to [url] exactly as it is: a whole request the companion
  /// built, proof included. Never wrapped or solved again, or the server
  /// would see a different request. The HTTP status, or 0 for no answer.
  Future<int> usagePingStaged(String url, String body);

  /// Downloads OpenDash's own update from [url]; the file's path, or null.
  /// [cert]: as for [selfUpdateCheck], for a release a pinned source gave.
  /// [cancelDownload] with [selfUpdateFile] stops it.
  Future<String?> selfUpdateDownload(String url, {String? cert});
  static const selfUpdateFile = 'opendash-update.apk';

  /// Bytes written so far by the download of [filename].
  int downloadProgress(String filename);
  Future<String?> fileSha256(String filePath);
  Future<bool> deleteFile(String filePath);

  /// Hands the checked file to Android's installer as build [build]. Null
  /// when Android took it (its own confirmation follows), else why not.
  /// [withHelper]: the newer OpenDash Helper the file carries may go in the
  /// same confirmation (Android 11 and later only).
  Future<String?> selfUpdateInstall(
    String filePath,
    int build, {
    bool withHelper = false,
    Map<String, String> parts = const {},
  });

  /// The update handed to the installer and not yet seen to run: `from`,
  /// `to`, `starts`, `installed`, and the installer's `status` / `message`
  /// when it has answered. `to` is 0 when nothing is pending.
  Map<String, Object?> updateRecord();

  /// Android's levels for the streams HHMIS sets: `chime` / `chime_max`
  /// (notification stream), `motor` / `motor_max` (alarm stream). Empty
  /// when there is no answer.
  Map<String, int> soundStreams();

  /// Sets the notification stream (the chimes) to [level] of its own max,
  /// with no UI and no sound. A head-unit setting, not a vehicle command.
  /// `ok` is false when Android refused (Do Not Disturb); `level` is the
  /// stream read back afterwards, null when there was no answer.
  Future<({bool ok, int? level})> setChimeStream(int level);
  Future<void> updateRecordClear({bool resultOnly = false});

  /// The UI answers, with [theme] on screen: sent every second for the
  /// Android watchdog (`UiWatchdog.kt`), which notes a dash frozen for 5 s.
  void uiAlive(String theme);

  /// The theme on screen when the last process froze and never came back,
  /// once; null when none did.
  Future<String?> uiHangTake();

  /// Ends OpenDash's process so it starts again with fresh memory; Android
  /// brings the home app back. Only `MemoryGuard` decides when.
  Future<bool> restartSelf(int rssMb);

  /// The memory (MiB) the last process had when it restarted itself, and
  /// how many seconds ago each recent restart was; once, null when it did
  /// not restart itself.
  Future<({int rssMb, List<int> agoS})?> memoryRestartTake();

  // ---- updates the companion phone app sends (`companion/` in the external files dir) ----

  /// Writes OpenDash's answer for the companion app (`companion/accepts.json`).
  Future<void> companionPublish(String json);

  /// The release file the companion left; null while it or the APK it
  /// names is missing. Cheap, read on every look.
  Future<String?> companionIncomingRelease();

  /// Copies the APK the release file names into OpenDash's private cache,
  /// one file per [build] (what is checked and installed); its path, or null.
  Future<String?> companionIncomingCopy(int build);

  /// Removes what the companion left.
  Future<void> companionIncomingClear();

  // ---- a phone offering an update on the local network (`LanUpdate.kt`) ----

  /// Looks for `_opendash-update._tcp` on the local network while [on];
  /// announces nothing.
  Future<void> lanUpdateBrowse(bool on);

  /// What each phone found while browsing says it holds: `host`, `port`
  /// and its TXT record's `v`, `build`, `sha`, `size`. Empty when none.
  Future<List<Map<String, Object?>>> lanUpdateOffers();

  /// Fetches the release file and the APK [host]:[port] serves into the
  /// place builds from the phone are copied to (at most [maxBytes]); the
  /// APK's path and the release file's text, or null.
  Future<({String path, String release})?> lanUpdateFetch(
    String host,
    int port,
    int build,
    int maxBytes,
  );

  /// A proof-bearing usage ping the companion staged before sending it.
  Future<String?> companionUsagePending();

  /// Removes a usage ping after either app has received an accepted response.
  Future<void> companionUsagePendingClear();

  /// The theme the rider picked in the companion app, as it left it.
  Future<String?> companionThemePending();

  Future<void> companionThemePendingClear();

  /// The update channel the rider picked in the companion app, as it left it.
  Future<String?> companionChannelPending();

  Future<void> companionChannelPendingClear();

  /// The terms the rider accepted in the companion app, as it left them.
  Future<String?> companionTermsPending();

  /// The notice ids the companion handled on the phone
  /// (`companion/notices-pending.json`); read once, then cleared.
  Future<String?> companionNoticesPending();

  Future<void> companionNoticesPendingClear();

  /// Writes the handled notice ids the companion reads
  /// (`companion/notices-handled.json`), only when they differ from the file.
  Future<void> companionNoticesHandledPublish(String json);

  Future<void> companionTermsPendingClear();

  /// Which inbox files the phone said, on the start intent, it writes just
  /// after this start (`terms,channel,theme`); once, null when it said none.
  Future<String?> companionHandoffTake();

  /// The over-the-air update link config the companion left
  /// (`link-pending.json`), as it wrote it; read once, then cleared.
  Future<String?> companionLinkPending();

  Future<void> companionLinkPendingClear();

  /// Asks the separate link engine app to bring the update link up with
  /// [configJson] (the `config` shape of `link-pending.json`), or to take it
  /// down. Dart owns every rule about when; the engine only moves packets and
  /// never holds a policy of its own. A failure is swallowed by the channel
  /// (returns null), like every other `_invoke`.
  Future<void> linkStart(String configJson);

  Future<void> linkStop();

  /// Whether the separate link engine app (OpenDash Link) is installed and
  /// signed like OpenDash, so it can be asked to carry the link at all.
  Future<bool> linkEngineInstalled();

  /// Whether the engine says the link is up right now: what OpenDash sends
  /// goes through it, so what only Wi-Fi could fetch can be fetched.
  Future<bool> linkCarrying();

  /// The engine's state as it last said (`state`: off / connecting / up /
  /// backoff), how long it has held (`for_ms`), its last "up" or "down"
  /// (`event`) with what it said (`detail`), and `consent`.
  Future<Map<String, Object?>> linkStatus();

  /// How far the link has got since [linkReachClear] (`LinkReach.kt`): '',
  /// 'wifi', 'm-fail', 'm-up', 'm-udp', 'm-port' or 'm-tcp'. For the weekly
  /// count; nothing of the scooter's is in it.
  Future<String> linkReach();

  Future<void> linkReachClear();

  /// Measures how much of a download gets through on mobile data alone
  /// before it stalls (`FlowProbe.kt`): the first [cap] bytes of each of
  /// [urls], named [names] in the log. One map per source it measured
  /// (`src`, `end`, `status`, `bytes`, `ms`, ...), or null when the scooter is
  /// not on mobile data alone (Wi-Fi, no SIM, the link up) and off a scooter.
  Future<List<Map<String, Object?>>?> flowProbe(List<String> names, List<String> urls, int cap);

  /// The body of a GET of [url] when it answers 200 with no more than [cap]
  /// bytes, else null (`FlowProbe.small`). For the mirror's few-byte "newest
  /// release": all that gets through on a scooter's mobile data.
  Future<String?> smallGet(String url, int cap);
}

/// Runs a platform call and logs `platform.call` with its outcome. The
/// arguments are reduced to a short hash so URLs and file paths stay out
/// of the log while repeated calls still group together. A boolean answer
/// is logged as `result`: for a query (`canDrawOverlays`, `isInstalled`)
/// `success` only says the call went through.
Future<T> tracedPlatformCall<T>(
  String method,
  FutureOr<T> Function() call, {
  Object? args,
  bool Function(T result)? ok,
}) async {
  final started = AnalyticsLogger.instance.monoMicros;
  int tookMs() => (AnalyticsLogger.instance.monoMicros - started) ~/ 1000;
  final hash = args == null ? null : argsHash(args);
  try {
    final result = await call();
    final success = ok == null ? result != false && result != null : ok(result);
    logEvent('platform', 'call', {
      'method': method,
      'args_hash': hash,
      'success': success,
      if (result is bool) 'result': result,
      'took_ms': tookMs(),
    });
    return result;
  } catch (e) {
    logEvent('platform', 'call', {
      'method': method,
      'args_hash': hash,
      'success': false,
      'took_ms': tookMs(),
      'error': e.toString(),
    });
    rethrow;
  }
}

/// FNV-1a over the argument text, eight hex chars.
@visibleForTesting
String argsHash(Object args) {
  var h = 0x811c9dc5;
  for (final unit in args.toString().codeUnits) {
    h ^= unit;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// What [PlatformService.setHotspot] got from Android.
enum HotspotSwitch {
  /// Switched, or asked to start: the broadcast says when it is up.
  ok,

  /// "Modify system settings" is off for OpenDash.
  noAccess,

  /// Refused for another reason, or not possible on this build: Android's
  /// own hotspot page is the way.
  failed;

  static HotspotSwitch fromNative(String? r) => switch (r) {
    'ok' => ok,
    'no_access' => noAccess,
    _ => failed,
  };
}

/// What came of handing the bundled helper to Android (`HelperInstallFlow`
/// in HelperBridge.kt names the same answers).
enum HelperInstall {
  installed,

  /// The rider said no at Android's confirmation.
  cancelled,

  /// Android would not install it.
  refused,

  /// The confirmation was closed or hidden without an answer.
  waiting,

  /// Nothing could be handed to Android.
  failed;

  static HelperInstall of(Object? answer) => answer is String
      ? HelperInstall.values.firstWhere(
          (h) => h.name == answer,
          orElse: () => failed,
        )
      : failed;
}
