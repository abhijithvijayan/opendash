import 'dart:async';

import 'package:flutter/services.dart';

import 'analytics_logger.dart';
import 'platform_reads.g.dart';
import '../models/app_catalog.dart';
import 'platform_service.dart';
import 'recovery_service.dart';
import '../state/app_surface.dart' as app_surface;

class DevicePlatformService implements PlatformService {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.platform');

  /// A call the Android side could not carry out answers null, which every
  /// caller already reads as "no" or "nothing". Thrown, it would surface
  /// seconds later in whatever was waiting on it, an install or an update
  /// started by a tap, as an unhandled error: OpenDash's error screen over
  /// the dashboard (seen on a scooter, from a late answer of another
  /// kind).
  static Future<T?> _invoke<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      logEvent('platform', 'error', {'method': method, 'error': e.toString()});
      return null;
    }
  }

  static PlatformReadsApiForNativeInterop? _reads;
  static const directSlowMicros = 4000;

  /// A read Kotlin answers directly, with no channel and no Future. Looked
  /// up on first use, not at start: before `main()` the direct link is not
  /// up. A failure answers [otherwise] and is logged, as `_invoke` does.
  static T _read<T>(
    String method,
    T Function(PlatformReadsApiForNativeInterop reads) call,
    T otherwise,
  ) {
    try {
      final first = _reads == null;
      final started = AnalyticsLogger.instance.monoMicros;
      final result = call(
        _reads ??= PlatformReadsApiForNativeInterop.getInstance()!,
      );
      if (first) logEvent('platform', 'direct_ok', {'method': method});
      // A direct read holds the thread that builds frames: one that takes
      // this long does not belong among them.
      final took = AnalyticsLogger.instance.monoMicros - started;
      if (took >= directSlowMicros) {
        logEvent('platform', 'direct_slow', {
          'method': method,
          'took_ms': took ~/ 1000,
        });
      }
      return result;
    } catch (e) {
      logEvent('platform', 'error', {
        'method': method,
        'direct': true,
        'error': e.toString(),
      });
      return otherwise;
    }
  }

  @override
  bool isInstalled(String packageName) =>
      _read('isInstalled', (r) => r.isInstalled(packageName), false);

  /// No answer is taken as `ok`: a way out is not hidden on a guess.
  @override
  Future<String> appState(String packageName) async =>
      await _invoke<String>('appState', packageName) ?? 'ok';

  @override
  Future<bool> launchApp(String packageName) async {
    final result = await _invoke<bool>('launchApp', packageName);
    return result ?? false;
  }

  @override
  Future<bool> openHomeSettings() async {
    final result = await _invoke<bool>('openHomeSettings');
    return result ?? false;
  }

  @override
  bool isDefaultHome() =>
      _read('isDefaultHome', (r) => r.isDefaultHome(), false);

  @override
  Future<bool> installApk(String filePath) async {
    final result = await _invoke<bool>('installApk', filePath);
    return result ?? false;
  }

  @override
  bool canInstallApks() =>
      _read('canInstallApks', (r) => r.canInstallApks(), false);

  @override
  Future<bool> openInstallPermissionSettings() async =>
      await _invoke<bool>('openInstallPermissionSettings') ?? false;

  @override
  bool canDrawOverlays() =>
      _read('canDrawOverlays', (r) => r.canDrawOverlays(), false);

  @override
  Future<bool> openOverlayPermissionSettings() async =>
      await _invoke<bool>('openOverlayPermissionSettings') ?? false;

  @override
  Future<bool> openHotspotSettings() async =>
      await _invoke<bool>('openHotspotSettings') ?? false;

  @override
  Future<HotspotSwitch> setHotspot(bool on) async =>
      HotspotSwitch.fromNative(await _invoke<String>('setHotspot', on));

  @override
  bool canWriteSettings() =>
      _read('canWriteSettings', (r) => r.canWriteSettings(), false);

  @override
  Future<bool> openWriteSettings() async =>
      await _invoke<bool>('openWriteSettings') ?? false;

  @override
  Future<bool> openAppInfo(String packageName) async =>
      await _invoke<bool>('openAppInfo', packageName) ?? false;

  @override
  Future<bool> requestUninstall(String packageName) async =>
      await _invoke<bool>('requestUninstall', packageName) ?? false;

  @override
  Future<List<InstalledApp>?> launchableApps() async {
    final list = await _invoke<List<Object?>>('launchableApps');
    return list == null
        ? null
        : [for (final m in list) ?InstalledApp.fromMap(m)];
  }

  @override
  Future<Uint8List?> appIconSized(String package) =>
      _invoke<Uint8List>('appIconSized', package);

  static const _packages = MethodChannel(
    'in.abhijithvijayan.opendash.packages',
  );
  static StreamController<PackageChange>? _changes;

  @override
  Stream<PackageChange> get packageChanges {
    final existing = _changes;
    if (existing != null) return existing.stream;
    final changes = StreamController<PackageChange>.broadcast();
    _changes = changes;
    _packages.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (call.method == 'packageChanged' &&
          args is Map &&
          args['package'] is String &&
          args['action'] is String) {
        changes.add(
          PackageChange(args['package'] as String, args['action'] as String),
        );
      }
      return null;
    });
    return changes.stream;
  }

  @override
  Future<RecentRead?> recentApps() async =>
      RecentRead.fromMap(await _invoke<Map<Object?, Object?>>('recentApps'));

  @override
  Future<String?> openAppsOverlay() => app_surface.openAppsOverlay();

  @override
  Future<void> closeAppsOverlay() async => app_surface.closeAppsOverlay();

  @override
  Future<void> appsOverlayFocusable(bool on) =>
      app_surface.appsOverlayFocusable(on);

  @override
  Future<bool> closeApp(String package) async {
    if (await recoveryService.forceStopApp(package)) return true;
    return await _invoke<bool>('closeApp', package) ?? false;
  }

  @override
  Future<String> scooterMode() async =>
      await _invoke<String>('scooterMode') ?? '';

  @override
  Future<({String? path, String? text, bool denied, bool missing})>
  readTechPackConfig() => _readConfig(null);

  @override
  Future<({String? path, String? text, bool denied, bool missing})>
  readStockConfig(List<String> paths) => _readConfig(paths);

  Future<({String? path, String? text, bool denied, bool missing})> _readConfig(
    List<String>? paths,
  ) async {
    final m =
        await _invoke<Map<Object?, Object?>>('readTechPackConfig', paths) ??
        const {};
    return (
      path: m['path'] as String?,
      text: m['text'] as String?,
      denied: m['denied'] == true,
      missing: m['path'] == null,
    );
  }

  @override
  Future<bool> openBluetoothSettings() async => await _invoke<bool>('openBluetoothSettings') ?? false;

  @override
  Future<bool> openWifiPanel({bool fullPage = false}) async =>
      await _invoke<bool>('openWifiPanel', {'fullPage': fullPage}) ?? false;

  @override
  Future<bool> openNotificationAccessSettings() async =>
      await _invoke<bool>('openNotificationAccessSettings') ?? false;

  @override
  Future<bool> openUsageAccessSettings() async =>
      await _invoke<bool>('openUsageAccessSettings') ?? false;

  @override
  String? foregroundPackage() =>
      _read('foregroundPackage', (r) => r.foregroundPackage(), null);

  @override
  bool hasUsageAccess() => foregroundPackage() != null;

  @override
  bool hasNotificationAccess() =>
      _read('hasNotificationAccess', (r) => r.hasNotificationAccess(), false);

  @override
  bool hasIslandBack() =>
      _read('hasIslandBack', (r) => r.hasIslandBack(), false);

  @override
  Future<bool> openAccessibilitySettings() async =>
      await _invoke<bool>('openAccessibilitySettings') ?? false;

  @override
  Future<bool> islandBack() async => await _invoke<bool>('islandBack') ?? false;

  @override
  Future<HelperInstall> installHelper() async =>
      HelperInstall.of(await _invoke<Object>('installHelper'));

  @override
  Future<bool> bringToFront() async =>
      await _invoke<bool>('bringToFront') ?? false;

  @override
  Future<bool> sendKeyboardTheme({required bool dark}) async =>
      await _invoke<bool>('keyboardTheme', dark) ?? false;

  @override
  Future<String?> downloadFile(
    String url,
    String filename, {
    String version = '',
    String asset = '',
    String? base,
    String? cert,
  }) async {
    return _fetching<String>('downloadFile', {
      'url': url,
      'filename': filename,
      'version': version,
      'asset': asset,
      'base': ?base,
      'cert': ?cert,
    });
  }

  /// [_invoke] for the two calls that reach GitHub, whose failure Kotlin
  /// names in the error code: that is thrown as [FetchFailure], for the
  /// rider to be told which it was. Their callers catch it.
  static Future<T?> _fetching<T>(String method, Object args) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      if (_fetchReasons.hasMatch(e.code)) throw FetchFailure(e.code);
      logEvent('platform', 'error', {'method': method, 'error': e.toString()});
      return null;
    } catch (e) {
      logEvent('platform', 'error', {'method': method, 'error': e.toString()});
      return null;
    }
  }

  static final _fetchReasons = RegExp(
    r'^(offline|rate_limited|not_found|timeout|no_space|other|http_\d{3})$',
  );

  @override
  Future<int?> apkSpace() async => (await _invoke<num>('apkSpace'))?.toInt();

  @override
  Future<void> cancelDownload(String filename) =>
      _invoke<bool>('cancelDownload', filename);

  @override
  Future<List<Release>?> appReleases(
    String url, {
    String asset = '',
    int count = 15,
    String? base,
    String? cert,
  }) async {
    final list = await _fetching<List<Object?>>('appReleases', {
      'url': url,
      'asset': asset,
      'count': count,
      'base': ?base,
      'cert': ?cert,
    });
    return list == null
        ? null
        : [
            for (final r in list.cast<Map<Object?, Object?>>())
              Release(
                version: r['version'] as String? ?? '',
                title: r['title'] as String? ?? '',
                prerelease: r['prerelease'] == true,
                asset: r['asset'] as String?,
                size: (r['size'] as num?)?.toInt(),
              ),
          ];
  }

  @override
  Future<ApkInfo?> apkInfo(String filePath) async => ApkInfo.fromMap(
    await _invoke<Map<Object?, Object?>>('apkInfo', filePath),
  );

  @override
  Future<ApkInfo?> installedInfo(String packageName) async => ApkInfo.fromMap(
    await _invoke<Map<Object?, Object?>>('installedInfo', packageName),
  );

  @override
  String? externalFilesDir() =>
      _read('externalFilesDir', (r) => r.externalFilesDir(), null);

  @override
  String? internalFilesDir() =>
      _read('internalFilesDir', (r) => r.internalFilesDir(), null);

  @override
  Future<List<Map<String, Object?>>> networkCheck() async {
    final result = await _invoke<List<Object?>>('networkCheck');
    Map<String, Object?> typed(Object? m) => {
      for (final e in (m as Map).entries) '${e.key}': e.value,
    };
    return [
      for (final n in result ?? const [])
        {
          ...typed(n),
          if ((n as Map)['cloudflare'] != null)
            'cloudflare': typed(n['cloudflare']),
          'hosts': [for (final h in n['hosts'] as List? ?? const []) typed(h)],
          if (n['direct'] != null) 'direct': typed(n['direct']),
          if (n['resolvers'] != null)
            'resolvers': [for (final r in n['resolvers'] as List) typed(r)],
          if (n['volume'] != null)
            'volume': [for (final v in n['volume'] as List) typed(v)],
        },
    ];
  }

  static Map<String, Object?> _typed(Map<Object?, Object?>? m) => {
    for (final e in (m ?? const {}).entries) '${e.key}': e.value,
  };

  @override
  Future<Map<String, Object?>> selfUpdateCheck(
    String repo, {
    String? etag,
    bool beta = false,
    required String base,
    String? cert,
    String? file,
  }) async => _typed(
    await _invoke<Map<Object?, Object?>>('selfUpdateCheck', {
      'repo': repo,
      'etag': etag,
      'beta': beta,
      'base': base,
      'cert': cert,
      'file': file,
    }),
  );

  @override
  Future<String?> partDownload(String url, {required String id, String? cert}) =>
      _invoke<String>('partDownload', {'url': url, 'id': id, 'cert': cert});

  @override
  Future<int> partInstalledVersion(String package) async =>
      await _invoke<int>('partInstalledVersion', package) ?? -1;

  @override
  Future<String> partInstalledName(String package) async => await _invoke<String>('partInstalledName', package) ?? '';

  @override
  Future<String> partInstall(String filePath, String package) async =>
      await _invoke<String>('partInstall', {'path': filePath, 'package': package}) ?? 'failed';

  @override
  Future<({int status, String? body})> linkConfigPost(String url, String body) async {
    final answer = await _invoke<Map<Object?, Object?>>('linkConfigPost', {'url': url, 'body': body});
    final status = answer?['status'];
    final text = answer?['body'];
    return (status: status is int ? status : 0, body: text is String ? text : null);
  }

  @override
  Future<bool?> linkConsent() => _invoke<bool>('linkConsent');

  @override
  Future<bool> linkAskConsent() async =>
      await _invoke<bool>('linkAskConsent') ?? false;

  @override
  Future<({int status, String? etag, String? body})> fetchText(
    String url, {
    String? etag,
    String? cert,
    Map<String, String> headers = const {},
  }) async {
    final m = _typed(
      await _invoke<Map<Object?, Object?>>('fetchText', {
        'url': url,
        'etag': etag,
        'cert': cert,
        'headers': headers,
      }),
    );
    return (
      status: m['status'] as int? ?? 0,
      etag: m['etag'] as String?,
      body: m['body'] as String?,
    );
  }

  @override
  Future<({int status, Uint8List? body})> fetchBytes(
    String url, {
    required int max,
    String? cert,
  }) async {
    final m = _typed(
      await _invoke<Map<Object?, Object?>>('fetchBytes', {
        'url': url,
        'max': max,
        'cert': cert,
      }),
    );
    final body = m['body'];
    return (
      status: m['status'] as int? ?? 0,
      body: body is Uint8List ? body : null,
    );
  }

  @override
  Future<int> usagePing(String url, String ping) async =>
      await _invoke<int>('usagePing', {'url': url, 'body': ping}) ?? 0;

  @override
  Future<int> usagePingStaged(String url, String body) async =>
      await _invoke<int>('usagePingStaged', {'url': url, 'body': body}) ?? 0;

  @override
  Future<String?> selfUpdateDownload(String url, {String? cert}) =>
      _invoke<String>('selfUpdateDownload', {'url': url, 'cert': cert});

  @override
  int downloadProgress(String filename) =>
      _read('downloadProgress', (r) => r.downloadProgress(filename), 0);

  @override
  Future<String?> fileSha256(String filePath) =>
      _invoke<String>('fileSha256', filePath);

  @override
  Future<bool> deleteFile(String filePath) async =>
      await _invoke<bool>('deleteFile', filePath) ?? false;

  @override
  Future<String?> selfUpdateInstall(
    String filePath,
    int build, {
    bool withHelper = false,
    Map<String, String> parts = const {},
  }) => _invoke<String>('selfUpdateInstall', {
    'path': filePath,
    'build': build,
    'helper': withHelper,
    'parts': parts,
  });

  @override
  Map<String, Object?> updateRecord() =>
      _read('updateRecord', (r) => r.updateRecord(), const {});

  @override
  Map<String, int> soundStreams() =>
      _read('soundStreams', (r) => r.soundStreams(), const {});

  @override
  Future<({bool ok, int? level})> setChimeStream(int level) async {
    final m = await _invoke<Map<Object?, Object?>>('setChimeStream', level);
    final read = m?['level'];
    return (ok: m?['ok'] == true, level: read is int ? read : null);
  }

  @override
  Future<void> updateRecordClear({bool resultOnly = false}) =>
      _invoke<bool>('updateRecordClear', resultOnly ? 'result' : 'all');

  @override
  void uiAlive(String theme) => _invoke<void>('uiAlive', theme);

  @override
  Future<String?> uiHangTake() => _invoke<String>('uiHangTake');

  @override
  Future<bool> restartSelf(int rssMb) async =>
      await _invoke<bool>('restartSelf', rssMb) ?? false;

  @override
  Future<({int rssMb, List<int> agoS})?> memoryRestartTake() async {
    final m = await _invoke<Map<Object?, Object?>>('memoryRestartTake');
    final mb = m?['rss_mb'];
    if (mb is! int) return null;
    return (
      rssMb: mb,
      agoS: [
        for (final a in (m?['ago_s'] as List?) ?? const [])
          if (a is int) a,
      ],
    );
  }

  @override
  Future<void> companionPublish(String json) =>
      _invoke<bool>('companionPublish', json);

  @override
  Future<String?> companionIncomingRelease() =>
      _invoke<String>('companionIncomingRelease');

  @override
  Future<String?> companionIncomingCopy(int build) =>
      _invoke<String>('companionIncomingCopy', build);

  @override
  Future<void> companionIncomingClear() =>
      _invoke<bool>('companionIncomingClear');

  @override
  Future<void> lanUpdateBrowse(bool on) => _invoke<bool>('lanUpdateBrowse', on);

  @override
  Future<List<Map<String, Object?>>> lanUpdateOffers() async => [
    for (final m
        in (await _invoke<List<Object?>>('lanUpdateOffers')) ?? const [])
      if (m is Map) _typed(m),
  ];

  @override
  Future<({String path, String release})?> lanUpdateFetch(
    String host,
    int port,
    int build,
    int maxBytes,
  ) async {
    final m = _typed(
      await _invoke<Map<Object?, Object?>>('lanUpdateFetch', {
        'host': host,
        'port': port,
        'build': build,
        'max': maxBytes,
      }),
    );
    final path = m['path'], release = m['release'];
    return path is String && release is String
        ? (path: path, release: release)
        : null;
  }

  @override
  Future<String?> companionUsagePending() =>
      _invoke<String>('companionUsagePending');

  @override
  Future<void> companionUsagePendingClear() =>
      _invoke<bool>('companionUsagePendingClear');

  @override
  Future<String?> companionThemePending() =>
      _invoke<String>('companionThemePending');

  @override
  Future<void> companionThemePendingClear() =>
      _invoke<bool>('companionThemePendingClear');

  @override
  Future<String?> companionTermsPending() =>
      _invoke<String>('companionTermsPending');

  @override
  Future<String?> companionNoticesPending() =>
      _invoke<String>('companionNoticesPending');

  @override
  Future<void> companionNoticesPendingClear() =>
      _invoke<bool>('companionNoticesPendingClear');

  @override
  Future<void> companionNoticesHandledPublish(String json) =>
      _invoke<bool>('companionNoticesHandledPublish', json);

  @override
  Future<void> companionTermsPendingClear() =>
      _invoke<bool>('companionTermsPendingClear');

  @override
  Future<String?> companionHandoffTake() =>
      _invoke<String>('companionHandoffTake');

  @override
  Future<String?> companionLinkPending() =>
      _invoke<String>('companionLinkPending');

  @override
  Future<void> companionLinkPendingClear() =>
      _invoke<bool>('companionLinkPendingClear');

  @override
  Future<void> linkStart(String configJson) =>
      _invoke<bool>('linkStart', configJson);

  @override
  Future<void> linkStop() => _invoke<bool>('linkStop');

  @override
  Future<bool> linkEngineInstalled() async =>
      await _invoke<bool>('linkEngineInstalled') ?? false;

  @override
  Future<bool> linkCarrying() async => await _invoke<bool>('linkCarrying') ?? false;

  @override
  Future<Map<String, Object?>> linkStatus() async =>
      (await _invoke<Map<Object?, Object?>>('linkStatus'))?.map((k, v) => MapEntry('$k', v)) ?? const {};

  @override
  Future<String> linkReach() async => await _invoke<String>('linkReach') ?? '';

  @override
  Future<void> linkReachClear() => _invoke<bool>('linkReachClear');

  @override
  Future<String?> smallGet(String url, int cap) => _invoke<String>('smallGet', {'url': url, 'cap': cap});

  @override
  Future<List<Map<String, Object?>>?> flowProbe(List<String> names, List<String> urls, int cap) async {
    final r = await _invoke<List<Object?>>('flowProbe', {'names': names, 'urls': urls, 'cap': cap});
    if (r == null) return null;
    return [
      for (final m in r)
        if (m is Map) m.cast<String, Object?>(),
    ];
  }

  @override
  Future<String?> companionChannelPending() =>
      _invoke<String>('companionChannelPending');

  @override
  Future<void> companionChannelPendingClear() =>
      _invoke<bool>('companionChannelPendingClear');

  @override
  Map<String, String> deviceInfo() {
    final known = _device;
    if (known != null) return known;
    final read = _read(
      'deviceInfo',
      (r) => r.deviceInfo(),
      const <String, String>{},
    );
    if (read.isNotEmpty) _device = read;
    return read;
  }

  /// Read once a run: it takes about 40 ms on the head unit (measured
  /// twice: at start and again from the Apps list as the scooter unlocked).
  /// Nothing in it changes but the uptime, which only start-up reads.
  static Map<String, String>? _device;
}
