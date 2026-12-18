import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/catalog_format.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import 'access_state.dart';
import 'apps_state.dart';
import 'catalog_state.dart';
import 'link_state.dart';
import 'ota_state.dart';
import 'passcode_gate.dart';
import 'screen_state.dart';
import 'toast_state.dart';
import 'usage_ping.dart';
import 'whats_new.dart';

/// Where OpenDash Link stands: the engine app that carries the over-the-air
/// update link. It is a part of OpenDash, like OpenDash Helper, not an app
/// from Apps: OpenDash itself looks for its releases, downloads and checks
/// them, and puts them to the rider the way it puts its own updates.
enum LinkUpdateStatus {
  /// Nothing to do: installed and current, or nothing known yet.
  idle,

  /// A release newer than what is installed (or the first one, for a scooter
  /// that has no engine yet) is out and not downloaded.
  available,
  downloading,

  /// Downloaded and checked; waits for the rider's "Install".
  ready,
  installing,
  failed,
}

class LinkUpdateData {
  const LinkUpdateData({
    this.status = LinkUpdateStatus.idle,
    this.release,
    this.installed = -1,
    this.progress = 0,
    this.error = '',
    this.checking = false,
  });

  final LinkUpdateStatus status;

  /// The newest release found, in the shape of OpenDash's own
  /// (`link-release.json` has the fields of `opendash-release.json`).
  final OtaRelease? release;

  /// The engine's build on this scooter; -1 when it is not installed.
  final int installed;
  final int progress;
  final String error;
  final bool checking;

  /// The engine is missing, as opposed to out of date.
  bool get fresh => installed < 0;

  /// There is a release this scooter does not have.
  bool get wanted => release != null && release!.build > installed;

  /// Lights the bell and the Updates dot, until it is installed: this is a
  /// part of OpenDash, so it is not something to skip.
  bool get bell => wanted && (status == LinkUpdateStatus.available || status == LinkUpdateStatus.ready);

  LinkUpdateData copyWith({
    LinkUpdateStatus? status,
    OtaRelease? Function()? release,
    int? installed,
    int? progress,
    String? error,
    bool? checking,
  }) => LinkUpdateData(
    status: status ?? this.status,
    release: release != null ? release() : this.release,
    installed: installed ?? this.installed,
    progress: progress ?? this.progress,
    error: error ?? this.error,
    checking: checking ?? this.checking,
  );
}

final linkUpdateProvider = NotifierProvider<LinkUpdateNotifier, LinkUpdateData>(LinkUpdateNotifier.new);

/// Owns every rule about getting OpenDash Link onto the scooter and keeping
/// it current. Kotlin only asks the question (`SelfUpdate.check`, by the
/// release file `link-release.json`), downloads, and hands the file to
/// Android's installer (`LinkInstall.kt`).
///
/// The rules, in short:
/// - only while the rider has the over-the-air link on: with it off, nothing
///   is checked, downloaded or offered;
/// - asked a while after start, then at [checkEvery], and when Wi-Fi joins;
///   through the same sources, in the same order, as OpenDash's own updates;
/// - downloaded by itself on Wi-Fi while not riding, or by the rider's
///   "Download"; then checked: the release's sha256, the engine's package,
///   the build the release names, and OpenDash's own signing key;
/// - installed only by the rider, through Android's installer and its
///   confirmation, under the same conditions as an OpenDash update; a ready
///   one also goes along with an OpenDash update (`OtaNotifier._handOver`);
/// - every step is logged under `link_update`.
class LinkUpdateNotifier extends Notifier<LinkUpdateData> {
  /// Soon after start: a scooter that has just been updated should be offered
  /// its missing part at once, as it is the helper (which needs no download).
  /// A rider's log of 2026-12-18 showed the first look coming six minutes
  /// after the update, and only because Wi-Fi happened to rejoin.
  static const bootDelay = Duration(minutes: 1);
  static const checkEvery = Duration(hours: 20);
  static const wifiSettle = Duration(seconds: 45);
  static const progressEvery = Duration(milliseconds: 500);

  /// Android's confirmation can wait on the rider.
  static const installWithin = Duration(minutes: 6);

  PlatformService get _platform => ref.read(platformServiceProvider);

  Timer? _timer;
  Timer? _progressTimer;
  String? _path;
  bool _autoTried = false;

  /// The downloaded, checked file while one waits to be installed: what an
  /// OpenDash update takes along (`OtaNotifier._handOver`).
  String? get readyPath => state.status == LinkUpdateStatus.ready ? _path : null;

  @override
  LinkUpdateData build() {
    ref.onDispose(() {
      _timer?.cancel();
      _progressTimer?.cancel();
    });
    _timer = Timer(bootDelay, () => check(auto: true));
    ref.listen(vehicleProvider.select((v) => v.wifiConnected), (was, wifi) {
      if (wifi && was == false) {
        _timer?.cancel();
        _timer = Timer(wifiSettle, () => check(auto: true));
      }
    });
    // The link came up: now the sources answer on mobile data too.
    ref.listen(linkStateProvider.select((s) => s.up), (was, up) {
      if (up && was == false) check(auto: true);
    });
    // Turned on: look now. Turned off: nothing is offered any more.
    ref.listen(linkStateProvider.select((s) => s.enabled), (was, on) {
      if (on && was == false) {
        check(auto: true);
      } else if (!on) {
        state = state.copyWith(status: LinkUpdateStatus.idle, release: () => null, error: '');
      }
    });
    Future.microtask(refreshInstalled);
    return const LinkUpdateData();
  }

  bool get _enabled => ref.read(linkStateProvider).enabled;

  bool _notRiding() {
    final v = ref.read(vehicleProvider);
    return v.locked || (v.provenStopped && (v.vehicleState == VehicleState.parked || v.isCharging));
  }

  /// Reads the engine's build from Android: after an install, an update of
  /// OpenDash that took it along, or the companion putting it there.
  Future<int> refreshInstalled() async {
    int installed;
    try {
      installed = await _platform.linkInstalledVersion();
    } catch (_) {
      installed = -1;
    }
    if (!ref.mounted) return installed;
    if (installed != state.installed) {
      logEvent('link_update', 'installed', {'build': installed});
      final release = state.release;
      // What was waiting is on the scooter now.
      final done = release != null && installed >= release.build;
      state = state.copyWith(installed: installed, status: done ? LinkUpdateStatus.idle : null);
      if (done) _drop();
      ref.invalidate(linkEngineInstalledProvider);
    }
    return installed;
  }

  void _drop() {
    final path = _path;
    _path = null;
    if (path != null) unawaited(_platform.deleteFile(path));
  }

  /// Asks the sources for the newest release. [auto]: by a timer; held
  /// while riding, and it schedules the next one.
  ///
  /// [because]: asked by something else than the timer or the rider.
  /// `opendash-update`: OpenDash has just found an update of its own
  /// (`OtaNotifier`), so the scooter is on a network that answers: OpenDash
  /// Link is looked for then too, so the two are ready together and go to
  /// Android in one confirmation where it can install both.
  Future<void> check({bool auto = false, String? because}) async {
    if (because != null && state.status != LinkUpdateStatus.idle) return;
    if (auto) {
      _timer?.cancel();
      _timer = Timer(checkEvery, () => check(auto: true));
    }
    if (!_enabled) {
      if (!auto) logEvent('link_update', 'check', {'held': 'off'});
      return;
    }
    if (state.checking || state.status == LinkUpdateStatus.downloading || state.status == LinkUpdateStatus.installing) return;
    // Off Wi-Fi, with the link itself not up, nothing answers on the networks
    // this is for (a rider's log of 2026-12-18: every source timed out on
    // mobile data, 45 seconds a look): a look by itself waits for Wi-Fi, or
    // for the link. The rider's "Look now" still tries.
    if (auto && !ref.read(vehicleProvider).wifiConnected && !ref.read(linkStateProvider).up) {
      logEvent('link_update', 'check', {'held': 'no-wifi'});
      return;
    }
    if (auto && !_notRiding()) {
      logEvent('link_update', 'check', {'held': 'riding'});
      _timer?.cancel();
      _timer = Timer(bootDelay, () => check(auto: true));
      return;
    }
    state = state.copyWith(checking: true);
    if (because != null) logEvent('link_update', 'check_start', {'because': because});
    final installed = await refreshInstalled();
    if (!ref.mounted) return;

    final sources = ref.read(updateSourcesProvider);
    Map<String, Object?> answer = const {'status': 0};
    UpdateSource? answeredBy;
    for (final source in OtaNotifier.sourceOrder(
      sources.list,
      null,
      preferPinned: !ref.read(vehicleProvider).wifiConnected,
    )) {
      try {
        answer = await _platform.selfUpdateCheck(
          linkReleasesRepo,
          base: source.url,
          cert: source.certSha256,
          file: PlatformService.linkReleaseFile,
        );
      } catch (_) {
        answer = const {'status': 0};
      }
      if (!ref.mounted) return;
      // Which source by its place in the list, never its address.
      logEvent('link_update', 'source', {
        'source': updSourceIn(source.url, ref.read(builtInUpdateSourcesProvider)),
        'status': answer['status'],
        'wifi': ref.read(vehicleProvider).wifiConnected,
        if (answer['error'] is String) 'error': answer['error'],
      });
      if (answer['status'] == 200) {
        answeredBy = source;
        break;
      }
    }
    if (answeredBy == null) {
      logEvent('link_update', 'check', {'ok': false, 'installed': installed, 'auto': auto});
      state = state.copyWith(checking: false);
      return;
    }
    final release = OtaRelease.fromCheck(answer, cert: answeredBy.certSha256);
    if (release == null) {
      // A release without its file, or one that could not be read.
      logEvent('link_update', 'check', {'ok': false, 'installed': installed, 'auto': auto, 'error': 'release'});
      state = state.copyWith(checking: false);
      return;
    }
    final newer = release.build > installed;
    logEvent('link_update', 'check', {'ok': true, 'installed': installed, 'latest': release.build, 'newer': newer, 'auto': auto});
    if (!newer) {
      _drop();
      state = state.copyWith(checking: false, status: LinkUpdateStatus.idle, release: () => release, error: '');
      return;
    }
    // The same release, already downloaded or failing: leave it where it is.
    final same = state.release?.build == release.build;
    if (same && (state.status == LinkUpdateStatus.ready || state.status == LinkUpdateStatus.failed)) {
      state = state.copyWith(checking: false);
    } else {
      _drop();
      _autoTried = false;
      state = state.copyWith(checking: false, status: LinkUpdateStatus.available, release: () => release, error: '');
    }
    if (state.status == LinkUpdateStatus.available && !_autoTried && ref.read(vehicleProvider).wifiConnected && _notRiding()) {
      _autoTried = true;
      unawaited(startDownload(background: true));
    }
  }

  /// The rider's "Download", or by itself on Wi-Fi ([background]).
  Future<void> startDownload({bool background = false}) async {
    final release = state.release;
    if (release == null || !state.wanted) return;
    if (state.status != LinkUpdateStatus.available && state.status != LinkUpdateStatus.failed) return;
    state = state.copyWith(status: LinkUpdateStatus.downloading, progress: 0, error: '');
    final started = AnalyticsLogger.instance.monoMicros;
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(progressEvery, (_) {
      if (state.status != LinkUpdateStatus.downloading || release.size <= 0) return;
      final bytes = _platform.downloadProgress(PlatformService.linkUpdateFile);
      state = state.copyWith(progress: (bytes * 100 ~/ release.size).clamp(0, 99));
    });
    String? path;
    try {
      // One download at a time on the head unit, in turn with Apps'.
      path = await ref.read(appManagerProvider.notifier).inTurn(() => _platform.linkUpdateDownload(release.apkUrl, cert: release.cert));
    } catch (_) {
      path = null;
    }
    _progressTimer?.cancel();
    if (!ref.mounted) return;
    final ms = (AnalyticsLogger.instance.monoMicros - started) ~/ 1000;
    if (state.status != LinkUpdateStatus.downloading) {
      if (path != null) await _platform.deleteFile(path);
      return;
    }
    logEvent('link_update', 'download', {'ok': path != null, 'build': release.build, 'bytes': path == null ? 0 : release.size, 'ms': ms, 'auto': background});
    if (path == null) {
      state = state.copyWith(status: LinkUpdateStatus.failed, error: 'The download did not finish');
      return;
    }
    await _verify(release, path);
  }

  /// What every downloaded file must pass: it is the file the release names,
  /// it is the engine, it is that build and newer than what is here, and it
  /// is signed with OpenDash's own key (the only engine OpenDash can bind).
  Future<void> _verify(OtaRelease release, String path) async {
    final sum = await _platform.fileSha256(path);
    final info = await _platform.apkInfo(path);
    final own = await _platform.installedInfo(ownPackage);
    if (!ref.mounted) return;
    final checks = {
      'sha': sum != null && sum.toLowerCase() == release.sha256,
      'pkg': info?.package == linkEnginePackage,
      'build': info != null && info.versionCode == release.build && info.versionCode > state.installed,
      'sig': info?.signer != null && own?.signer != null && info!.signer == own!.signer,
    };
    logEvent('link_update', 'verify', checks);
    if (checks.values.every((ok) => ok)) {
      _path = path;
      state = state.copyWith(status: LinkUpdateStatus.ready, progress: 100, error: '');
      return;
    }
    await _platform.deleteFile(path);
    if (!ref.mounted) return;
    _path = null;
    state = state.copyWith(
      status: LinkUpdateStatus.failed,
      progress: 0,
      error: checks['sha'] == false
          ? 'The download does not match the release'
          : checks['pkg'] == false
          ? 'The file is not OpenDash Link'
          : checks['build'] == false
          ? 'The file is not the version the release names'
          : 'The file is not signed by OpenDash\'s key',
    );
  }

  /// The rider's "Install": the conditions of an OpenDash update (in Park,
  /// stopped, unlocked), the passcode, the install access, then Android's
  /// installer and its confirmation.
  void startInstall() {
    final release = state.release;
    final path = _path;
    if (state.status != LinkUpdateStatus.ready || release == null || path == null) return;
    final ota = ref.read(otaProvider.notifier);
    final refusal = ota.installRefusal();
    if (refusal != null) {
      logEvent('link_update', 'refused', {'reason': refusal});
      ref.read(toastProvider.notifier).show(OtaNotifier.refusalText(refusal), type: ToastType.warning);
      return;
    }
    ref
        .read(passcodeGateProvider.notifier)
        .request(
          purpose: 'Enter passcode to install OpenDash Link',
          onSuccess: () => ref
              .read(accessProvider.notifier)
              .ask(
                title: 'Before OpenDash Link is installed',
                scope: 'opendash',
                accesses: const [Access.install],
                required: const {Access.install},
                then: () => _handOver(release, path),
              ),
        );
  }

  Future<void> _handOver(OtaRelease release, String path) async {
    if (state.status != LinkUpdateStatus.ready) return;
    logEvent('link_update', 'install_start', {'from': state.installed, 'to': release.build});
    state = state.copyWith(status: LinkUpdateStatus.installing);
    String result;
    try {
      result = await _platform.linkInstall(path).timeout(installWithin);
    } on TimeoutException {
      result = 'waiting';
    } catch (_) {
      result = 'failed';
    }
    if (!ref.mounted) return;
    final installed = await refreshInstalled();
    if (!ref.mounted) return;
    logEvent('link_update', 'install_result', {'result': result, 'installed': installed, 'to': release.build});
    if (installed >= release.build) {
      // refreshInstalled has put the state away and dropped the file.
      ref.read(toastProvider.notifier).show('OpenDash Link ${release.version} installed');
      // The engine is there now: bring the link up with it.
      ref.read(linkStateProvider.notifier).engineChanged();
      return;
    }
    if (result == 'cancelled' || result == 'waiting') {
      // The rider said no on Android's screen, or never answered: it waits.
      state = state.copyWith(status: LinkUpdateStatus.ready);
      return;
    }
    state = state.copyWith(status: LinkUpdateStatus.failed, error: 'Android did not install it');
  }

  /// "Try again" after a failure.
  void retry() {
    if (state.status != LinkUpdateStatus.failed) return;
    _drop();
    state = state.copyWith(status: state.wanted ? LinkUpdateStatus.available : LinkUpdateStatus.idle, error: '', progress: 0);
  }
}

/// The build whose home-screen card was answered during this stop in Park,
/// or null: as `updateOfferProvider` for OpenDash's own update, the card
/// comes back at the next stop in Park until the engine is installed.
final linkUpdateOfferProvider = NotifierProvider<LinkUpdateOffer, int?>(LinkUpdateOffer.new);

class LinkUpdateOffer extends Notifier<int?> {
  @override
  int? build() {
    ref.listen(vehicleProvider.select((v) => !v.locked && v.vehicleState == VehicleState.parked), (_, parked) {
      if (!parked && state != null) state = null;
    });
    return null;
  }

  void later(int build) {
    logEvent('link_update', 'card', {'build': build, 'answer': 'later'});
    state = build;
  }

  void install(int build) {
    logEvent('link_update', 'card', {'build': build, 'answer': 'install'});
    state = build;
    ref.read(linkUpdateProvider.notifier).startInstall();
  }
}

/// An OpenDash Link checked and ready that the home-screen card would show
/// now: the same moments as OpenDash's own update card (parked, on our own
/// home screen, calm), not answered during this stop.
final linkUpdateCardProvider = Provider<LinkUpdateData?>((ref) {
  final link = ref.watch(linkUpdateProvider);
  final release = link.release;
  if (link.status != LinkUpdateStatus.ready || release == null || !link.wanted) return null;
  if (ref.watch(linkUpdateOfferProvider) == release.build) return null;
  if (ref.watch(screenStateProvider) != ScreenState.parked) return null;
  return ref.watch(homeCalmProvider) ? link : null;
});
