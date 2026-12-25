import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../constants.dart';
import '../models/app_catalog.dart';
import 'platform_service.dart';

class MockPlatformService implements PlatformService {
  final Set<String> _installed = {};
  final launched = <String>[];

  /// The Apps sheet's overlay window opened ('open') and closed ('close').
  final overlayCalls = <String>[];

  /// The calls whose order matters, by name, as they came.
  final callOrder = <String>[];
  int homeSettingsOpened = 0;

  Set<String> get installedPackages => _installed;

  void setInstalled(String packageName, {bool installed = true}) {
    if (installed) {
      _installed.add(packageName);
    } else {
      _installed.remove(packageName);
    }
  }

  @override
  bool isInstalled(String packageName) => _installed.contains(packageName);

  /// What [appState] answers for a package, over what [isInstalled] says.
  /// The stock dashboard is there unless a test takes it away, as it is on
  /// every scooter that has not had it removed.
  final appStates = <String, String>{};

  @override
  Future<String> appState(String packageName) async =>
      appStates[packageName] ??
      (packageName == stockDashboardPackage || _installed.contains(packageName)
          ? 'ok'
          : 'uninstalled');

  @override
  Future<bool> launchApp(String packageName) async {
    callOrder.add('launchApp');
    launched.add(packageName);
    return _installed.contains(packageName);
  }

  @override
  Future<bool> openHomeSettings() async {
    homeSettingsOpened++;
    return true;
  }

  bool defaultHome = true;
  @override
  bool isDefaultHome() => defaultHome;

  /// Tests flip this to exercise the "Install unknown apps" detour.
  bool installAllowed = true;
  int permissionScreens = 0;

  @override
  bool canInstallApks() => installAllowed;

  @override
  Future<bool> openInstallPermissionSettings() async {
    permissionScreens++;
    return true;
  }

  bool overlayAllowed = true;
  int overlayScreens = 0;
  int broughtToFront = 0;

  @override
  bool canDrawOverlays() => overlayAllowed;

  @override
  Future<bool> openOverlayPermissionSettings() async {
    overlayScreens++;
    return true;
  }

  final systemPages = <String>[];
  bool notificationAccess = true;

  @override
  Future<bool> openWifiPanel({bool fullPage = false}) async {
    systemPages.add(fullPage ? 'wifi_settings' : 'wifi');
    return true;
  }

  @override
  Future<bool> openBluetoothSettings() async {
    systemPages.add('bluetooth');
    return true;
  }

  @override
  Future<bool> openHotspotSettings() async {
    systemPages.add('hotspot');
    return true;
  }

  /// "Modify system settings". On, as the other accesses here are.
  bool writeSettings = true;

  /// What [setHotspot] answers while [writeSettings] is on.
  HotspotSwitch hotspotResult = HotspotSwitch.ok;
  final hotspotSwitches = <bool>[];

  @override
  Future<HotspotSwitch> setHotspot(bool on) async {
    hotspotSwitches.add(on);
    return writeSettings ? hotspotResult : HotspotSwitch.noAccess;
  }

  @override
  bool canWriteSettings() => writeSettings;

  @override
  Future<bool> openWriteSettings() async {
    systemPages.add('write_settings');
    return true;
  }

  final openedAppInfo = <String>[];

  @override
  Future<bool> openAppInfo(String packageName) async {
    openedAppInfo.add(packageName);
    return true;
  }

  /// The uninstall dialogs opened, by package. The rider confirms each
  /// unless [uninstallConfirms] says otherwise, and the package goes after
  /// [uninstallTakes]; a [uninstallHangs] dialog never removes it.
  final uninstallRequests = <String>[];
  bool uninstallConfirms = true;
  bool uninstallHangs = false;
  Duration uninstallTakes = const Duration(milliseconds: 300);

  @override
  Future<bool> requestUninstall(String packageName) async {
    uninstallRequests.add(packageName);
    if (uninstallConfirms && !uninstallHangs) {
      unawaited(
        Future<void>.delayed(uninstallTakes, () {
          _installed.remove(packageName);
          installedInfos.remove(packageName);
        }),
      );
    }
    return true;
  }

  /// What [launchableApps] lists besides the catalogue's installed apps;
  /// a package removed by [requestUninstall] goes from here too.
  final launchable = <InstalledApp>[];

  void addLaunchable(InstalledApp app) {
    launchable.add(app);
    _installed.add(app.package);
  }

  /// Null: Android would not say.
  bool launchableFails = false;

  @override
  Future<List<InstalledApp>?> launchableApps() async {
    if (launchableFails) return null;
    launchable.removeWhere((a) => !_installed.contains(a.package));
    final listed = {for (final a in launchable) a.package};
    return [
      ...launchable,
      for (final p in _installed)
        if (!listed.contains(p))
          InstalledApp(
            package: p,
            label: p,
            signers: [?installedInfos[p]?.signer],
          ),
    ];
  }

  final iconCalls = <String>[];
  Duration iconDelay = Duration.zero;

  /// A 1x1 PNG.
  static final iconPng = Uint8List.fromList(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    ),
  );

  @override
  Future<Uint8List?> appIconSized(String package) async {
    iconCalls.add(package);
    if (iconDelay > Duration.zero) await Future<void>.delayed(iconDelay);
    return iconPng;
  }

  final _packageChanges = StreamController<PackageChange>.broadcast();
  @override
  Stream<PackageChange> get packageChanges => _packageChanges.stream;
  void emitPackage(String package, String action) =>
      _packageChanges.add(PackageChange(package, action));

  String scooterModeValue = 'cust';

  @override
  Future<String> scooterMode() async => scooterModeValue;

  ({String? path, String? text, bool denied, bool missing}) techPackConfig = (
    path: null,
    text: null,
    denied: false,
    missing: true,
  );

  @override
  Future<({String? path, String? text, bool denied, bool missing})>
  readTechPackConfig() async => techPackConfig;

  final stockConfigs = <String, String>{};

  @override
  Future<({String? path, String? text, bool denied, bool missing})>
  readStockConfig(List<String> paths) async {
    for (final p in paths) {
      final text = stockConfigs[p];
      if (text != null) {
        return (path: p, text: text, denied: false, missing: false);
      }
    }
    return (path: null, text: null, denied: false, missing: true);
  }

  @override
  Future<bool> openNotificationAccessSettings() async {
    systemPages.add('notification_access');
    return true;
  }

  @override
  bool hasNotificationAccess() => notificationAccess;

  @override
  Future<bool> openUsageAccessSettings() async {
    systemPages.add('usage_access');
    return true;
  }

  /// Whether the overlay window would open (false: a system page that
  /// hides app overlays).
  bool overlayOpens = true;

  /// Kotlin's reason when it does not.
  String overlayRefusal = 'activity_visible';
  final overlayFocusable = <bool>[];

  @override
  Future<String?> openAppsOverlay() async {
    callOrder.add('openAppsOverlay');
    if (!overlayOpens) return overlayRefusal;
    overlayCalls.add('open');
    return null;
  }

  @override
  Future<void> closeAppsOverlay() async {
    callOrder.add('closeAppsOverlay');
    overlayCalls.add('close');
  }

  @override
  Future<void> appsOverlayFocusable(bool on) async => overlayFocusable.add(on);

  RecentRead? recent;
  final closed = <String>[];

  int recentReads = 0;

  @override
  Future<RecentRead?> recentApps() async {
    recentReads++;
    return recent;
  }

  @override
  Future<bool> closeApp(String package) async {
    callOrder.add('closeApp');
    closed.add(package);
    return true;
  }

  /// What Android would say is in front; null plays "no usage access".
  String? frontPackage;

  @override
  String? foregroundPackage() => frontPackage;

  bool usageAccess = true;

  @override
  bool hasUsageAccess() => usageAccess;

  bool islandBackOn = true;
  int backs = 0;

  @override
  bool hasIslandBack() => islandBackOn;

  @override
  Future<bool> openAccessibilitySettings() async {
    systemPages.add('accessibility');
    return true;
  }

  int helperInstalls = 0;

  /// Android's answer; [neverAnswer] plays the confirmation hidden behind
  /// the dashboard (seen on a scooter 2026-12-05), whose call only Dart's
  /// own limit ends.
  Future<HelperInstall> Function()? onInstallHelper;
  bool neverAnswer = false;

  @override
  Future<HelperInstall> installHelper() async {
    helperInstalls++;
    if (neverAnswer) return Completer<HelperInstall>().future;
    return onInstallHelper != null
        ? await onInstallHelper!()
        : HelperInstall.installed;
  }

  @override
  Future<bool> islandBack() async {
    callOrder.add('islandBack');
    if (!islandBackOn) return false;
    backs++;
    return true;
  }

  /// Plays the head unit's command service refusing every grant, so a test
  /// reaches Android's own pages.
  bool grantsRefused = false;

  /// Each access switched on through [grant], in order.
  final granted = <String>[];

  /// What `Access.grant` would do on the head unit, by access name.
  bool grant(String access) {
    if (grantsRefused) return false;
    switch (access) {
      case 'overlay':
        overlayAllowed = true;
      case 'install':
        installAllowed = true;
      case 'music':
        notificationAccess = true;
      case 'front':
        usageAccess = true;
      case 'home':
        defaultHome = true;
      case 'back':
        islandBackOn = true;
      case 'hotspot':
        writeSettings = true;
      case 'vpn':
        linkConsentNow = true;
    }
    granted.add(access);
    return true;
  }

  @override
  Future<bool> bringToFront() async {
    callOrder.add('bringToFront');
    broughtToFront++;
    return true;
  }

  final keyboardThemes = <bool>[];

  @override
  Future<bool> sendKeyboardTheme({required bool dark}) async {
    keyboardThemes.add(dark);
    return true;
  }

  /// Test counters.
  int downloads = 0;
  int installs = 0;

  @override
  Future<bool> installApk(String filePath) async {
    installs++;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return true;
  }

  @override
  Future<String?> downloadFile(
    String url,
    String filename, {
    String version = '',
    String asset = '',
    String? base,
    String? cert,
  }) async {
    downloads++;
    downloadedVersions.add(version);
    downloadedAssets.add(asset);
    downloadedVia.add(base);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (cancelledDownloads.remove(filename)) return null;
    if (downloadFailure case final reason? when base == null || !answeringMirrors.contains(base)) throw FetchFailure(reason);
    return '/mock/cache/apks/$filename';
  }

  /// Why the next downloads fail, as Android would say; null, they work.
  String? downloadFailure;

  /// Why release lookups fail, as Android would say; null, they work.
  String? releasesFailure;

  /// Mirrors (by base) that answer release lookups even while
  /// [releasesFailure] or [releasesUnreachable] holds for the rest.
  final answeringMirrors = <String>{};

  /// The mirror each release lookup and download went to, in order (null:
  /// the project's own host).
  final releasesVia = <String?>[];
  final downloadedVia = <String?>[];

  /// Bytes free for downloads.
  int? freeBytes = 8000000000;

  @override
  Future<int?> apkSpace() async => freeBytes;

  final cancelledDownloads = <String>{};

  @override
  Future<void> cancelDownload(String filename) async =>
      cancelledDownloads.add(filename);

  /// What GitHub would answer, by release URL; nothing is "newer" until a
  /// test or the dev panel says so.
  final latest = <String, ({String version, String asset})>{};

  /// Installed apps and downloaded files, by package and by path.
  final installedInfos = <String, ApkInfo>{};
  final apkInfos = <String, ApkInfo>{};

  /// GitHub cannot be reached.
  bool releasesUnreachable = false;

  /// A project's whole release list, newest first, where a test needs more
  /// than one release (a beta above the stable one); wins over [latest].
  final releaseLists = <String, List<Release>>{};

  /// Called at each question to GitHub, for a test that counts them.
  void Function()? onReleases;

  /// The release lists asked for, in order.
  final releasesAsked = <String>[];

  /// Unless a test says otherwise, the newest release is the one that is
  /// installed (or "mock" when nothing is), so nothing looks out of date.
  @override
  Future<List<Release>?> appReleases(
    String url, {
    String asset = '',
    int count = 15,
    String? base,
    String? cert,
  }) async {
    onReleases?.call();
    releasesAsked.add(url);
    releasesVia.add(base);
    final answering = base != null && answeringMirrors.contains(base);
    if (releasesUnreachable && !answering) return null;
    if (releasesFailure case final reason? when !answering) throw FetchFailure(reason);
    final list = releaseLists[url];
    if (list != null) return list.take(count).toList();
    final set = latest[url];
    final app = appCatalog.where((a) => a.releaseUrl == url).firstOrNull;
    final version =
        set?.version ?? installedInfos[app?.package]?.versionName ?? 'mock';
    return [
      Release(
        version: version,
        title: version,
        prerelease: app?.previews ?? false,
        asset: set?.asset ?? 'mock.apk',
      ),
    ];
  }

  /// Unless a test says otherwise, a catalog app's download is that app,
  /// signed with the catalog's certificate, so mock installs go through.
  @override
  Future<ApkInfo?> apkInfo(String filePath) async {
    if (apkUnreadable) return null;
    if (filePath == updatePath) {
      final build =
          downloadedBuild ??
          (RegExp(r'"build": (\d+)')
              .firstMatch('${release?['release']}')
              ?.group(1));
      return ApkInfo(
        package: downloadedPackage,
        versionCode: int.tryParse('$build') ?? 0,
        versionName: 'mock',
        signer: downloadedSigner,
      );
    }
    final set = apkInfos[filePath];
    if (set != null) return set;
    final name = filePath.split('/').last;
    for (final app in appCatalog) {
      if (name == '${app.id}.apk' || name == '${app.id}-update.apk') {
        return ApkInfo(
          package: app.package,
          versionCode: 1,
          versionName: 'mock',
          signer: signerOverride ?? app.signer,
        );
      }
    }
    return null;
  }

  @override
  Future<ApkInfo?> installedInfo(String packageName) async =>
      packageName == ownPackage
      ? ApkInfo(
          package: ownPackage,
          versionCode: installedBuild,
          versionName: 'mock',
          signer: ownSigner,
        )
      : installedInfos[packageName];

  /// The version asked for by each download, in order.
  final downloadedVersions = <String>[];
  final downloadedAssets = <String>[];

  /// Plays a download that is not an APK at all.
  bool apkUnreadable = false;

  /// Plays a download signed by someone else.
  String? signerOverride;

  @override
  String? externalFilesDir() => null;

  @override
  String? internalFilesDir() => null;

  List<Map<String, Object?>> networks = [
    {
      'transport': 'wifi',
      'default': true,
      'internet': true,
      'validated': true,
      'dns': ['192.168.1.1'],
      'private_dns': 'off',
      'ipv4': true,
      'ipv6': false,
      'mtu': 1500,
      'cloudflare': {'ok': true, 'addresses': 2, 'took_ms': 120, 'dot': true},
      'resolvers': [
        {'name': 'cloudflare', 'ok': true, 'addresses': 1, 'took_ms': 95},
        {
          'name': 'google',
          'ok': false,
          'error': 'SocketTimeoutException: timeout',
          'took_ms': 4001,
        },
      ],
      'direct': {
        'host': 'api.github.com',
        'stage': 'done',
        'dns_ms': 90,
        'status': 200,
        'https_ms': 280,
      },
      'volume': [
        {
          'what': 'github_by_address',
          'status': 200,
          'headers_ms': 300,
          'bytes': 52340,
          'done': true,
          'ms': 640,
        },
        {
          'what': 'mirror',
          'status': 200,
          'headers_ms': 280,
          'bytes': 52900,
          'done': true,
          'ms': 700,
        },
      ],
      'hosts': [
        {
          'host': 'api.github.com',
          'stage': 'done',
          'dns_ms': 41,
          'addresses': 1,
          'v6': 0,
          'connect_ms': 38,
          'status': 200,
          'https_ms': 310,
        },
        {
          'host': 'github.com',
          'stage': 'https',
          'dns_ms': 12,
          'addresses': 1,
          'v6': 0,
          'connect_ms': 35,
          'error': 'SocketTimeoutException: timeout',
          'failed_ms': 8003,
        },
        {
          'host': 'release-assets.githubusercontent.com',
          'stage': 'dns',
          'error': 'UnknownHostException',
          'failed_ms': 5020,
        },
        {
          'host': 'opendash-releases.abhijithvijayan.workers.dev',
          'stage': 'done',
          'dns_ms': 30,
          'addresses': 2,
          'v6': 0,
          'connect_ms': 22,
          'status': 404,
          'https_ms': 180,
        },
      ],
    },
  ];

  @override
  Future<List<Map<String, Object?>>> networkCheck() async => networks;

  @override
  Map<String, String> deviceInfo() => {
    'model': 'mock',
    'release': 'mock',
    'abis': abis,
    'sdk': sdk,
  };

  /// Android 10, as on Gen 1 and Gen 2.
  String sdk = '29';

  /// Empty, like a platform that does not say.
  String abis = '';

  // ---- OpenDash updating itself: a fake release source ----

  static const ownPackage = 'in.abhijithvijayan.opendash';
  static const ownSigner = 'aa11';
  static const updatePath = '/cache/apks/opendash-update.apk';

  /// The build that is "installed", and what GitHub "answers".
  int installedBuild = 100;
  int checkStatus = 200;
  Map<String, Object?>? release = fakeRelease();

  /// What the beta channel's list answers; null: [release] alone.
  List<Map<String, Object?>>? releases;
  final checks = <String?>[];
  final checkBeta = <bool>[];

  /// The source each check asked, in order, and what a source answers
  /// instead of [checkStatus] (0: no answer).
  final checkBases = <String>[];
  final checkCerts = <String?>[];
  final downloadCerts = <String?>[];
  final baseStatus = <String, int>{};

  /// What the downloaded file turns out to be.
  bool downloadFails = false;
  String downloadedSha = 'c0ffee';
  String downloadedPackage = ownPackage;
  int? downloadedBuild;
  String downloadedSigner = ownSigner;
  final deleted = <String>[];

  /// The installer: null takes the file, a string refuses it.
  String? installError;
  final selfInstalls = <(String, int)>[];
  final selfInstallsWithHelper = <bool>[];
  Map<String, Object?> record = {'from': 0, 'to': 0, 'starts': 0};

  static Map<String, Object?> fakeRelease({
    int build = 120,
    String version = '0.2.0',
    int minBuild = 0,
    String sha = 'c0ffee',
    bool prerelease = false,
  }) => {
    'tag': 'v$version',
    'prerelease': prerelease,
    'notes': '<!-- app -->\nA simulated release.\nNothing real is downloaded.\n<!-- /app -->\n## What\'s Changed',
    'url': 'https://github.com/owner/repo/releases/tag/v$version',
    'published': '2026-11-16T10:00:00Z',
    'release':
        '{"version": "$version", "build": $build, "apk": "opendash-$version.apk", "sha256": "$sha", "git_sha": "abc1234", "min_build": $minBuild}',
    'apk_url': 'https://example.invalid/opendash-$version.apk',
    'apk_size': 24000000,
  };

  /// The pings handed to [usagePing], and every request body as it went to
  /// the server: as on the device, [usagePing] wraps its ping with a proof
  /// and [usagePingStaged] posts what it is given untouched.
  final usagePings = <String>[];
  final usageRequests = <String>[];
  int usagePingStatus = 204;

  @override
  Future<int> usagePing(String url, String ping) async {
    usagePings.add(ping);
    usageRequests.add(jsonEncode({'ping': ping, 'n': 0}));
    return usagePingStatus;
  }

  @override
  Future<int> usagePingStaged(String url, String body) async {
    usageRequests.add(body);
    return usagePingStatus;
  }

  /// What [fetchText] answers, by URL; a URL not in it has no answer. A
  /// request carrying the ETag of a 200 answer gets a 304, as from a server.
  final fetchAnswers = <String, ({int status, String? etag, String? body})>{};
  final fetched = <String>[];
  final fetchedCerts = <String?>[];

  @override
  Future<({int status, String? etag, String? body})> fetchText(
    String url, {
    String? etag,
    String? cert,
    Map<String, String> headers = const {},
  }) async {
    fetched.add(url);
    fetchedCerts.add(cert);
    final a = fetchAnswers[url];
    if (a == null) return (status: 0, etag: null, body: null);
    if (a.status == 200 && etag != null && etag == a.etag) {
      return (status: 304, etag: etag, body: null);
    }
    return a;
  }

  /// What [fetchBytes] answers, by URL; a URL not in it has no answer.
  final byteAnswers = <String, ({int status, Uint8List? body})>{};
  final fetchedBytes = <String>[];

  @override
  Future<({int status, Uint8List? body})> fetchBytes(
    String url, {
    required int max,
    String? cert,
  }) async {
    fetchedBytes.add(url);
    final a = byteAnswers[url];
    if (a == null) return (status: 0, body: null);
    if (a.body != null && a.body!.length > max) return (status: 0, body: null);
    return a;
  }

  /// What a source that did not answer says of how far it got.
  Map<String, Object?>? checkFailure;

  @override
  Future<Map<String, Object?>> selfUpdateCheck(
    String repo, {
    String? etag,
    bool beta = false,
    required String base,
    String? cert,
    String? file,
  }) async {
    if (file == PlatformService.linkReleaseFile) {
      linkChecks.add(base);
      final status = linkCheckStatus[base] ?? (linkRelease == null ? 404 : 200);
      if (status != 200) return {'status': status};
      return {'status': 200, ...linkRelease!};
    }
    // Another part's release file: what a test set for it, by file name.
    if (file != null) {
      partChecks.add(file);
      final release = partReleases[file];
      return release == null ? {'status': 404} : {'status': 200, ...release};
    }
    checks.add(etag);
    checkBeta.add(beta);
    checkBases.add(base);
    checkCerts.add(cert);
    final checkStatus = baseStatus[base] ?? this.checkStatus;
    if (beta && checkStatus == 200) {
      return {
        'status': 200,
        'etag': 'W/"mock-list"',
        'releases': releases ?? [?release],
      };
    }
    if (checkStatus != 200 || release == null) {
      return {
        'status': release == null && checkStatus == 200 ? 404 : checkStatus,
        ...?checkFailure,
      };
    }
    return {'status': 200, 'etag': 'W/"mock"', ...release!};
  }

  @override
  Future<String?> selfUpdateDownload(String url, {String? cert}) async {
    downloadCerts.add(cert);
    await Future<void>.delayed(const Duration(seconds: 3));
    return downloadFails ? null : updatePath;
  }

  /// Bytes a download has written, by file name; 12 MB for any other.
  final downloadBytes = <String, int>{};

  @override
  int downloadProgress(String filename) => downloadBytes[filename] ?? 12000000;

  @override
  Future<String?> fileSha256(String filePath) async => downloadedSha;

  @override
  Future<bool> deleteFile(String filePath) async {
    deleted.add(filePath);
    return true;
  }

  @override
  Future<String?> selfUpdateInstall(
    String filePath,
    int build, {
    bool withHelper = false,
    Map<String, String> parts = const {},
  }) async {
    selfInstalls.add((filePath, build));
    selfInstallsWithHelper.add(withHelper);
    selfInstallsWithLink.add(parts[linkEnginePackage]);
    selfInstallsWithParts.add(parts);
    if (installError != null) return installError;
    record = {'from': installedBuild, 'to': build, 'starts': 0};
    return null;
  }

  /// What [soundStreams] answers; empty, as off Android.
  Map<String, int> streams = {};

  @override
  Map<String, int> soundStreams() => streams;

  /// Every [setChimeStream] level asked for.
  final chimeStreamSets = <int>[];

  /// Android refuses the stream change, as under Do Not Disturb.
  bool chimeStreamRefused = false;

  @override
  Future<({bool ok, int? level})> setChimeStream(int level) async {
    chimeStreamSets.add(level);
    if (!chimeStreamRefused && streams.containsKey('chime')) {
      streams = {...streams, 'chime': level};
    }
    return (ok: !chimeStreamRefused, level: streams['chime']);
  }

  @override
  Map<String, Object?> updateRecord() => {
    ...record,
    'installed': installedBuild,
  };

  @override
  Future<void> updateRecordClear({bool resultOnly = false}) async {
    record = resultOnly
        ? ({...record}
            ..remove('status')
            ..remove('message'))
        : {'from': 0, 'to': 0, 'starts': 0};
  }

  /// The themes `uiAlive` was sent with, the last hundred.
  final uiAlives = <String>[];
  String? uiHang;

  @override
  void uiAlive(String theme) {
    uiAlives.add(theme);
    if (uiAlives.length > 100) uiAlives.removeAt(0);
  }

  @override
  Future<String?> uiHangTake() async {
    final theme = uiHang;
    uiHang = null;
    return theme;
  }

  /// The memory each [restartSelf] was asked with, in order.
  final selfRestarts = <int>[];
  ({int rssMb, List<int> agoS})? memoryRestart;

  @override
  Future<bool> restartSelf(int rssMb) async {
    selfRestarts.add(rssMb);
    return true;
  }

  @override
  Future<({int rssMb, List<int> agoS})?> memoryRestartTake() async {
    final mb = memoryRestart;
    memoryRestart = null;
    return mb;
  }

  /// What OpenDash wrote for the companion app, in order.
  final published = <String>[];

  /// The release file the companion app left, and how often its APK was
  /// copied out.
  String? incoming;
  static String incomingCopyPathFor(int build) =>
      '/cache/apks/opendash-incoming-$build.apk';
  int incomingCopies = 0;
  int incomingCleared = 0;
  String? usagePending;
  int usagePendingCleared = 0;
  String? themePending;
  int themePendingCleared = 0;

  @override
  Future<void> companionPublish(String json) async => published.add(json);

  @override
  Future<String?> companionIncomingRelease() async => incoming;

  @override
  Future<String?> companionIncomingCopy(int build) async {
    if (incoming == null) return null;
    incomingCopies++;
    return incomingCopyPathFor(build);
  }

  @override
  Future<void> companionIncomingClear() async {
    incomingCleared++;
    incoming = null;
  }

  /// Every [lanUpdateBrowse] asked, the phones "found", and each fetch
  /// asked for (host, port, build); a fetch of an offer whose `release` is
  /// null fails.
  final lanBrowse = <bool>[];
  List<Map<String, Object?>> lanOffers = [];
  final lanFetches = <(String, int, int)>[];

  @override
  Future<void> lanUpdateBrowse(bool on) async => lanBrowse.add(on);

  @override
  Future<List<Map<String, Object?>>> lanUpdateOffers() async => lanOffers;

  @override
  Future<({String path, String release})?> lanUpdateFetch(
    String host,
    int port,
    int build,
    int maxBytes,
  ) async {
    lanFetches.add((host, port, build));
    for (final o in lanOffers) {
      if (o['host'] == host && o['port'] == port && o['release'] is String) {
        return (
          path: incomingCopyPathFor(build),
          release: o['release'] as String,
        );
      }
    }
    return null;
  }

  @override
  Future<String?> companionUsagePending() async => usagePending;

  @override
  Future<void> companionUsagePendingClear() async {
    usagePendingCleared++;
    usagePending = null;
  }

  @override
  Future<String?> companionThemePending() async => themePending;

  @override
  Future<void> companionThemePendingClear() async {
    themePendingCleared++;
    themePending = null;
  }

  String? channelPending;
  int channelPendingCleared = 0;

  String? noticesPending;
  final noticesHandled = <String>[];

  @override
  Future<String?> companionNoticesPending() async => noticesPending;

  @override
  Future<void> companionNoticesPendingClear() async => noticesPending = null;

  @override
  Future<void> companionNoticesHandledPublish(String json) async =>
      noticesHandled.add(json);

  String? termsPending;
  int termsPendingCleared = 0;

  /// The start intent's `opendash.handoff`, taken once.
  String? handoff;

  @override
  Future<String?> companionHandoffTake() async {
    final h = handoff;
    handoff = null;
    return h;
  }

  @override
  Future<String?> companionTermsPending() async => termsPending;

  @override
  Future<void> companionTermsPendingClear() async {
    termsPendingCleared++;
    termsPending = null;
  }

  @override
  Future<String?> companionChannelPending() async => channelPending;

  @override
  Future<void> companionChannelPendingClear() async {
    channelPendingCleared++;
    channelPending = null;
  }

  String? linkPending;
  int linkPendingCleared = 0;

  /// The config of each `linkStart`, in order, and a tally of `linkStop`s, so
  /// a test can see exactly what the notifier asked of the engine.
  final linkStarts = <String>[];
  int linkStops = 0;

  @override
  Future<String?> companionLinkPending() async => linkPending;

  @override
  Future<void> companionLinkPendingClear() async {
    linkPendingCleared++;
    linkPending = null;
  }

  @override
  Future<void> linkStart(String configJson) async => linkStarts.add(configJson);

  @override
  Future<void> linkStop() async => linkStops++;

  /// Whether the mock scooter has the link engine app.
  bool linkEngine = true;

  @override
  Future<bool> linkEngineInstalled() async => linkEngine;

  bool linkIsCarrying = false;

  @override
  Future<bool> linkCarrying() async => linkIsCarrying;

  Map<String, Object?> linkStatusNow = const {'state': 'off'};

  @override
  Future<Map<String, Object?>> linkStatus() async => linkStatusNow;

  /// What the mock scooter's link has reached, and how often it was cleared.
  String linkReached = '';
  int linkReachClears = 0;

  @override
  Future<String> linkReach() async => linkReached;

  /// What the mock scooter's flow probe answers (null: not on mobile data
  /// alone), and each call's names and cap.
  List<Map<String, Object?>>? flowProbeAnswer;
  final flowProbes = <(List<String>, List<String>, int)>[];

  /// What the mock scooter's small GET answers, and each address asked.
  String? smallGetAnswer;
  final smallGets = <String>[];

  @override
  Future<String?> smallGet(String url, int cap) async {
    smallGets.add(url);
    return smallGetAnswer;
  }

  @override
  Future<List<Map<String, Object?>>?> flowProbe(List<String> names, List<String> urls, int cap) async {
    flowProbes.add((names, urls, cap));
    return flowProbeAnswer;
  }

  @override
  Future<void> linkReachClear() async {
    linkReachClears++;
    linkReached = '';
  }

  // ---- OpenDash Link's own releases (lib/state/link_update.dart) ---------

  /// The engine's build on the mock scooter; -1 with [linkEngine] off.
  int linkBuild = 1;

  /// What the sources answer about OpenDash Link's newest release (the
  /// platform's answer map: `release` json text, `apk_url`, `apk_size`), or
  /// null for none; [linkCheckStatus] overrides the status per source.
  Map<String, Object?>? linkRelease;
  final linkCheckStatus = <String, int>{};
  final linkChecks = <String>[];

  /// The path a link download lands at, null for one that fails.
  String? linkDownloadPath = '/mock/apks/${PlatformService.linkUpdateFile}';
  final linkDownloads = <String>[];

  /// What Android's installer answers, and the files handed to it. An
  /// `installed` answer puts [linkInstallsTo] on the mock scooter.
  String linkInstallResult = 'installed';
  int linkInstallsTo = 0;
  final linkInstalls = <String>[];

  /// The link APK each OpenDash update took along, null for none.
  final selfInstallsWithLink = <String?>[];

  /// What the link's control plane answers, and each request made of it.
  ({int status, String? body}) linkConfigAnswer = (status: 0, body: null);
  final linkConfigPosts = <({String url, String body})>[];

  @override
  Future<({int status, String? body})> linkConfigPost(String url, String body) async {
    linkConfigPosts.add((url: url, body: body));
    return linkConfigAnswer;
  }

  bool? linkConsentNow;
  int linkConsentAsks = 0;

  static Map<String, Object?> fakeLinkRelease({required int build, String version = '9.9.9', String sha256 = 'c0ffee'}) => {
    'release': '{"version":"$version","build":$build,"apk":"opendash-link-$version.apk","sha256":"$sha256","min_build":0}',
    'apk_url': 'https://example.invalid/opendash-link-$version.apk',
    'apk_size': 1000,
  };

  /// The other parts of OpenDash (`CatalogPart`), by release file and by
  /// package: what the sources answer, the builds on the mock scooter, and
  /// what was downloaded and handed to Android.
  final partReleases = <String, Map<String, Object?>>{};
  final partChecks = <String>[];
  final partBuilds = <String, int>{};
  final partDownloads = <String>[];
  final partInstalls = <(String path, String package)>[];
  final selfInstallsWithParts = <Map<String, String>>[];

  @override
  Future<String?> partDownload(String url, {required String id, String? cert}) async {
    if (id == 'link') {
      linkDownloads.add(url);
      return linkDownloadPath;
    }
    partDownloads.add(id);
    return '/mock/apks/${PlatformService.partFile(id)}';
  }

  @override
  Future<int> partInstalledVersion(String package) async =>
      package == linkEnginePackage ? (linkEngine ? linkBuild : -1) : (partBuilds[package] ?? -1);

  String linkName = '0.1.8';

  @override
  Future<String> partInstalledName(String package) async => package == linkEnginePackage && linkEngine ? linkName : '';

  @override
  Future<String> partInstall(String filePath, String package) async {
    if (package != linkEnginePackage) {
      partInstalls.add((filePath, package));
      final info = apkInfos[filePath];
      if (info != null) partBuilds[package] = info.versionCode;
      return 'installed';
    }
    linkInstalls.add(filePath);
    if (linkInstallResult == 'installed') {
      linkEngine = true;
      linkBuild = linkInstallsTo;
    }
    return linkInstallResult;
  }

  @override
  Future<bool?> linkConsent() async => linkConsentNow;

  @override
  Future<bool> linkAskConsent() async {
    linkConsentAsks++;
    return true;
  }
}
