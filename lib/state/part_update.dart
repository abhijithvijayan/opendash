import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/catalog_format.dart';
import '../services/build_info.dart';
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
import 'prompt_surface.dart' show ownScreenVisibleProvider;
import 'update_later.dart';
import 'screen_state.dart';
import 'toast_state.dart';
import 'usage_ping.dart';
import 'whats_new.dart';

/// The parts of OpenDash that are apps of their own, beside OpenDash: found,
/// downloaded, checked and offered by the dashboard itself, the way it offers
/// its own updates, and never apps in Apps. OpenDash Link, the engine of
/// over-the-air updates, is one, and the one this build carries by itself
/// ([builtInParts]); the signed catalogue can name others, and restate this
/// one (`parts`, [CatalogPart]), so a part a dashboard needs reaches a scooter
/// whose companion has never heard of it.

/// The parts this build knows without any catalogue: the catalogue's entry
/// for the same id replaces one (its releases, its lowest OpenDash, its
/// withdrawal), and an unreachable or old catalogue leaves it as it is here.
const builtInParts = [
  CatalogPart(
    id: 'link',
    name: 'OpenDash Link',
    package: linkEnginePackage,
    releasesRepo: linkReleasesRepo,
    releaseFile: 'link-release.json',
    // Checked against the dashboard's own signer, as every part is.
    signer: '',
    needs: 'link',
    why: "It fetches OpenDash's own updates where the usual route is blocked, and nothing else.",
  ),
];

/// The features a part can belong to that this build knows ([CatalogPart.needs]).
const knownPartNeeds = {'link'};

/// The parts this dashboard looks after, from [builtIn] and the catalogue's
/// [listed]:
/// - a part is OpenDash's own: its package is under OpenDash's (`in.….opendash.x`);
///   anything else in the list is not a part and is left out;
/// - a listed entry replaces the built-in one of the same id, but cannot move
///   it to another package;
/// - one that asks for a newer OpenDash than [build], or belongs to a feature
///   this build does not know, is left for a dashboard that can handle it.
List<CatalogPart> partsFor({required List<CatalogPart> builtIn, required List<CatalogPart> listed, required int? build}) {
  final out = <CatalogPart>[];
  for (final b in builtIn) {
    final l = listed.where((p) => p.id == b.id).firstOrNull;
    // Of a part this build carries, the list may change where it comes from,
    // its lowest OpenDash and whether it is withdrawn; its signer stays the
    // dashboard's own, checked as it always was.
    out.add(
      l != null && l.package == b.package
          ? CatalogPart(
              id: l.id,
              name: l.name,
              package: l.package,
              releasesRepo: l.releasesRepo,
              releaseFile: l.releaseFile,
              signer: b.signer,
              minOpenDash: l.minOpenDash,
              needs: b.needs,
              why: l.why.isEmpty ? b.why : l.why,
              withdrawn: l.withdrawn,
            )
          : b,
    );
  }
  for (final l in listed) {
    if (out.any((p) => p.id == l.id || p.package == l.package)) continue;
    if (!l.package.startsWith('$ownPackage.')) continue;
    out.add(l);
  }
  return [
    for (final p in out)
      if ((build == null || p.minOpenDash <= build) && (p.needs == null || knownPartNeeds.contains(p.needs))) p,
  ];
}

final partsProvider = Provider<List<CatalogPart>>((ref) {
  ref.watch(catalogProvider);
  return partsFor(builtIn: builtInParts, listed: ref.read(catalogProvider.notifier).parts, build: BuildInfo.number);
});

/// One part by id, or null when this dashboard does not look after it.
final partProvider = Provider.family<CatalogPart?, String>(
  (ref, id) => ref.watch(partsProvider).where((p) => p.id == id).firstOrNull,
);

/// Whether a part is wanted now: not withdrawn, and the feature it belongs
/// to switched on by the rider (over-the-air updates, for OpenDash Link).
final partWantedProvider = Provider.family<bool, String>((ref, id) {
  final part = ref.watch(partProvider(id));
  if (part == null || part.withdrawn) return false;
  return switch (part.needs) {
    null => true,
    'link' => ref.watch(linkStateProvider.select((s) => s.enabled)),
    _ => false,
  };
});

enum PartUpdateStatus {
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

class PartUpdateData {
  const PartUpdateData({
    this.status = PartUpdateStatus.idle,
    this.release,
    this.installed = -1,
    this.progress = 0,
    this.error = '',
    this.checking = false,
  });

  final PartUpdateStatus status;

  /// The newest release found, in the shape of OpenDash's own
  /// (`link-release.json` has the fields of `opendash-release.json`).
  final OtaRelease? release;

  /// The engine's build on this scooter; -1 when it is not installed.
  final int installed;
  final int progress;
  final String error;
  final bool checking;

  /// The part is missing, as opposed to out of date.
  bool get fresh => installed < 0;

  /// There is a release this scooter does not have.
  bool get wanted => release != null && release!.build > installed;

  /// Lights the bell and the Updates dot, until it is installed: this is a
  /// part of OpenDash, so it is not something to skip.
  bool get bell => wanted && (status == PartUpdateStatus.available || status == PartUpdateStatus.ready);

  PartUpdateData copyWith({
    PartUpdateStatus? status,
    OtaRelease? Function()? release,
    int? installed,
    int? progress,
    String? error,
    bool? checking,
  }) => PartUpdateData(
    status: status ?? this.status,
    release: release != null ? release() : this.release,
    installed: installed ?? this.installed,
    progress: progress ?? this.progress,
    error: error ?? this.error,
    checking: checking ?? this.checking,
  );
}

final partUpdateProvider = NotifierProvider.family<PartUpdateNotifier, PartUpdateData, String>(PartUpdateNotifier.new);

/// Owns every rule about getting one part onto the scooter and keeping it
/// current. Kotlin only asks the question (`SelfUpdate.check`, by the part's
/// release file), downloads, and hands the file to Android's installer
/// (`PartInstall.kt`).
///
/// The rules, in short:
/// - only while the part is wanted ([partWantedProvider]): otherwise nothing
///   is checked, downloaded or offered;
/// - asked a while after start, then at [checkEvery], when Wi-Fi joins, and
///   when OpenDash finds an update of its own; through the same sources, in
///   the same order, as OpenDash's own updates;
/// - downloaded by itself on Wi-Fi while not riding, or by the rider's
///   "Download"; then checked: the release's sha256, the part's package, the
///   build the release names, and OpenDash's own signing key (and, for a part
///   the catalogue lists, that the list names that same key);
/// - installed only by the rider, through Android's installer and its
///   confirmation, under the same conditions as an OpenDash update; a ready
///   one also goes along with an OpenDash update (`OtaNotifier._handOver`);
/// - every step is logged under `link_update` for OpenDash Link (as before
///   parts had a name) and `part_update` for any other, with the part's id.
class PartUpdateNotifier extends Notifier<PartUpdateData> {
  PartUpdateNotifier(this.id);

  /// The part's id ([CatalogPart.id]).
  final String id;

  CatalogPart? get _part => ref.read(partProvider(id));

  void _log(String evt, Map<String, Object?> data) =>
      id == 'link' ? logEvent('link_update', evt, data) : logEvent('part_update', evt, {'part': id, ...data});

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
  String? get readyPath => state.status == PartUpdateStatus.ready ? _path : null;

  @override
  PartUpdateData build() {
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
    // Wanted (its feature turned on, or the catalogue naming it): look now.
    // No longer wanted: nothing is offered any more.
    ref.listen(partWantedProvider(id), (was, wanted) {
      if (wanted && was == false) {
        check(auto: true);
      } else if (!wanted) {
        state = state.copyWith(status: PartUpdateStatus.idle, release: () => null, error: '');
      }
    });
    // Back in front: the rider may have removed the part, or put one
    // there, in Android's own settings meanwhile.
    ref.listen(ownScreenVisibleProvider, (was, shown) {
      if (shown && was == false) unawaited(refreshInstalled());
    });
    Future.microtask(refreshInstalled);
    return const PartUpdateData();
  }

  bool get _enabled => ref.read(partWantedProvider(id));

  bool _notRiding() {
    final v = ref.read(vehicleProvider);
    return v.locked || (v.provenStopped && (v.vehicleState == VehicleState.parked || v.isCharging));
  }

  /// Reads the part's build from Android: after an install, an update of
  /// OpenDash that took it along, or the companion putting it there.
  Future<int> refreshInstalled() async {
    int installed;
    try {
      final part = _part;
      installed = part == null ? -1 : await _platform.partInstalledVersion(part.package);
    } catch (_) {
      installed = -1;
    }
    if (!ref.mounted) return installed;
    if (installed != state.installed) {
      // Removed by hand in Android's settings: until 2026-12-22 nothing
      // here noticed, so Updates went on as if it were installed and
      // offered nothing until the link was switched off and on (the
      // owner's log). Looked for at once, so the offer and the bell come.
      final gone = installed < 0 && state.installed >= 0;
      _log('installed', {'build': installed, if (gone) 'gone': true});
      final release = state.release;
      // What was waiting is on the scooter now.
      final done = release != null && installed >= release.build;
      state = state.copyWith(installed: installed, status: done ? PartUpdateStatus.idle : null);
      if (done) _drop();
      if (id == 'link') ref.invalidate(linkEngineInstalledProvider);
      if (gone && _enabled) unawaited(check(auto: true, because: 'gone'));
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
    if (because != null && state.status != PartUpdateStatus.idle) return;
    if (auto) {
      _timer?.cancel();
      _timer = Timer(checkEvery, () => check(auto: true));
    }
    if (!_enabled) {
      if (!auto) _log('check', {'held': 'off'});
      return;
    }
    if (state.checking || state.status == PartUpdateStatus.downloading || state.status == PartUpdateStatus.installing) return;
    // Off Wi-Fi, with the link itself not up, nothing answers on the networks
    // this is for (a rider's log of 2026-12-18: every source timed out on
    // mobile data, 45 seconds a look): a look by itself waits for Wi-Fi, or
    // for the link. The rider's "Look now" still tries.
    if (auto && !ref.read(vehicleProvider).wifiConnected && !ref.read(linkStateProvider).up) {
      _log('check', {'held': 'no-wifi'});
      return;
    }
    if (auto && !_notRiding()) {
      _log('check', {'held': 'riding'});
      _timer?.cancel();
      _timer = Timer(bootDelay, () => check(auto: true));
      return;
    }
    final part = _part;
    if (part == null) return;
    state = state.copyWith(checking: true);
    if (because != null) _log('check_start', {'because': because});
    final installed = await refreshInstalled();
    if (!ref.mounted) return;

    final sources = ref.read(updateSourcesProvider);
    Map<String, Object?> answer = const {'status': 0};
    UpdateSource? answeredBy;
    final bare = await OtaNotifier.onBareMobile(_platform, ref.read(vehicleProvider).wifiConnected);
    if (!ref.mounted) return;
    for (final source in OtaNotifier.sourceOrder(
      sources.list,
      null,
      preferPinned: bare,
    )) {
      try {
        answer = await _platform.selfUpdateCheck(
          part.releasesRepo,
          base: source.url,
          cert: source.certSha256,
          file: part.releaseFile,
        );
      } catch (_) {
        answer = const {'status': 0};
      }
      if (!ref.mounted) return;
      // Which source by its place in the list, never its address.
      _log('source', {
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
      _log('check', {'ok': false, 'installed': installed, 'auto': auto});
      state = state.copyWith(checking: false);
      return;
    }
    final release = OtaRelease.fromCheck(answer, cert: answeredBy.certSha256);
    if (release == null) {
      // A release without its file, or one that could not be read.
      _log('check', {'ok': false, 'installed': installed, 'auto': auto, 'error': 'release'});
      state = state.copyWith(checking: false);
      return;
    }
    final newer = release.build > installed;
    _log('check', {'ok': true, 'installed': installed, 'latest': release.build, 'newer': newer, 'auto': auto});
    if (!newer) {
      _drop();
      state = state.copyWith(checking: false, status: PartUpdateStatus.idle, release: () => release, error: '');
      return;
    }
    // The same release, already downloaded or failing: leave it where it is.
    final same = state.release?.build == release.build;
    if (same && (state.status == PartUpdateStatus.ready || state.status == PartUpdateStatus.failed)) {
      state = state.copyWith(checking: false);
    } else {
      _drop();
      _autoTried = false;
      state = state.copyWith(checking: false, status: PartUpdateStatus.available, release: () => release, error: '');
    }
    if (state.status == PartUpdateStatus.available && !_autoTried && ref.read(vehicleProvider).wifiConnected && _notRiding()) {
      _autoTried = true;
      unawaited(startDownload(background: true));
    }
  }

  /// The rider's "Download", or by itself on Wi-Fi ([background]).
  Future<void> startDownload({bool background = false}) async {
    final release = state.release;
    if (release == null || !state.wanted) return;
    if (state.status != PartUpdateStatus.available && state.status != PartUpdateStatus.failed) return;
    state = state.copyWith(status: PartUpdateStatus.downloading, progress: 0, error: '');
    final started = AnalyticsLogger.instance.monoMicros;
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(progressEvery, (_) {
      if (state.status != PartUpdateStatus.downloading || release.size <= 0) return;
      final bytes = _platform.downloadProgress(PlatformService.partFile(id));
      state = state.copyWith(progress: (bytes * 100 ~/ release.size).clamp(0, 99));
    });
    String? path;
    try {
      // One download at a time on the head unit, in turn with Apps'.
      path = await ref.read(appManagerProvider.notifier).inTurn(() => _platform.partDownload(release.apkUrl, id: id, cert: release.cert));
    } catch (_) {
      path = null;
    }
    _progressTimer?.cancel();
    if (!ref.mounted) return;
    final ms = (AnalyticsLogger.instance.monoMicros - started) ~/ 1000;
    if (state.status != PartUpdateStatus.downloading) {
      if (path != null) await _platform.deleteFile(path);
      return;
    }
    _log('download', {'ok': path != null, 'build': release.build, 'bytes': path == null ? 0 : release.size, 'ms': ms, 'auto': background});
    if (path == null) {
      state = state.copyWith(status: PartUpdateStatus.failed, error: 'The download did not finish');
      return;
    }
    await _verify(release, path);
  }

  /// What every downloaded file must pass: it is the file the release names,
  /// it is the part, it is that build and newer than what is here, and it is
  /// signed with OpenDash's own key (the only kind of part OpenDash installs).
  /// A part the catalogue lists must also be listed under that same key
  /// (`listed`): the list can add a part, never vouch for another signer.
  Future<void> _verify(OtaRelease release, String path) async {
    final part = _part;
    final sum = await _platform.fileSha256(path);
    final info = await _platform.apkInfo(path);
    final own = await _platform.installedInfo(ownPackage);
    if (!ref.mounted) return;
    final checks = {
      'sha': sum != null && sum.toLowerCase() == release.sha256,
      'pkg': part != null && info?.package == part.package,
      'build': info != null && info.versionCode == release.build && info.versionCode > state.installed,
      'sig': info?.signer != null && own?.signer != null && info!.signer == own!.signer,
      if (part != null && part.signer.isNotEmpty) 'listed': own?.signer != null && part.signer == own!.signer,
    };
    _log('verify', checks);
    if (checks.values.every((ok) => ok)) {
      _path = path;
      state = state.copyWith(status: PartUpdateStatus.ready, progress: 100, error: '');
      return;
    }
    await _platform.deleteFile(path);
    if (!ref.mounted) return;
    _path = null;
    state = state.copyWith(
      status: PartUpdateStatus.failed,
      progress: 0,
      error: checks['sha'] == false
          ? 'The download does not match the release'
          : checks['pkg'] == false
          ? 'The file is not ${_part?.name ?? 'the part'}'
          : checks['build'] == false
          ? 'The file is not the version the release names'
          : checks['sig'] == false
          ? 'The file is not signed by OpenDash\'s key'
          : 'The list of parts names another signing key',
    );
  }

  /// The rider's "Install": the conditions of an OpenDash update (in Park,
  /// stopped, unlocked), the passcode, the install access, then Android's
  /// installer and its confirmation.
  void startInstall() {
    final release = state.release;
    final path = _path;
    if (state.status != PartUpdateStatus.ready || release == null || path == null) return;
    final ota = ref.read(otaProvider.notifier);
    final refusal = ota.installRefusal();
    if (refusal != null) {
      _log('refused', {'reason': refusal});
      ref.read(toastProvider.notifier).show(OtaNotifier.refusalText(refusal), type: ToastType.warning);
      return;
    }
    ref
        .read(passcodeGateProvider.notifier)
        .request(
          purpose: 'Enter passcode to install ${_part?.name ?? 'the update'}',
          onSuccess: () => ref
              .read(accessProvider.notifier)
              .ask(
                title: 'Before ${_part?.name ?? 'it'} is installed',
                scope: 'opendash',
                accesses: const [Access.install],
                required: const {Access.install},
                then: () => _handOver(release, path),
              ),
        );
  }

  Future<void> _handOver(OtaRelease release, String path) async {
    if (state.status != PartUpdateStatus.ready) return;
    _log('install_start', {'from': state.installed, 'to': release.build});
    state = state.copyWith(status: PartUpdateStatus.installing);
    String result;
    try {
      final part = _part;
      result = part == null ? 'failed' : await _platform.partInstall(path, part.package).timeout(installWithin);
    } on TimeoutException {
      result = 'waiting';
    } catch (_) {
      result = 'failed';
    }
    if (!ref.mounted) return;
    final installed = await refreshInstalled();
    if (!ref.mounted) return;
    _log('install_result', {'result': result, 'installed': installed, 'to': release.build});
    if (installed >= release.build) {
      // refreshInstalled has put the state away and dropped the file.
      ref.read(toastProvider.notifier).show('${_part?.name ?? 'Part'} ${release.version} installed');
      // The engine is there now: bring the link up with it.
      if (id == 'link') ref.read(linkStateProvider.notifier).engineChanged();
      return;
    }
    if (result == 'cancelled' || result == 'waiting') {
      // The rider said no on Android's screen, or never answered: it waits.
      state = state.copyWith(status: PartUpdateStatus.ready);
      return;
    }
    state = state.copyWith(status: PartUpdateStatus.failed, error: 'Android did not install it');
  }

  /// "Try again" after a failure.
  void retry() {
    if (state.status != PartUpdateStatus.failed) return;
    _drop();
    state = state.copyWith(status: state.wanted ? PartUpdateStatus.available : PartUpdateStatus.idle, error: '', progress: 0);
  }
}

/// The part and build whose home-screen card was answered during this stop
/// in Park, or null: as `updateOfferProvider` for OpenDash's own update, the
/// "Not now" keeps the card away for [updateLaterQuiet].
final partUpdateOfferProvider = NotifierProvider<PartUpdateOffer, Set<String>>(PartUpdateOffer.new);

class PartUpdateOffer extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.listen(vehicleProvider.select((v) => !v.locked && v.vehicleState == VehicleState.parked), (_, parked) {
      if (!parked && state.isNotEmpty) state = const {};
    });
    return const {};
  }

  static String _key(String id, int build) => '$id@$build';

  bool answered(String id, int build) => state.contains(_key(id, build));

  void _log(String id, int build, String answer) =>
      id == 'link' ? logEvent('link_update', 'card', {'build': build, 'answer': answer}) : logEvent('part_update', 'card', {'part': id, 'build': build, 'answer': answer});

  void later(String id, int build) {
    _log(id, build, 'later');
    state = {...state, _key(id, build)};
    ref.read(updateLaterProvider.notifier).put(_key(id, build));
  }

  void install(String id, int build) {
    _log(id, build, 'install');
    state = {...state, _key(id, build)};
    ref.read(partUpdateProvider(id).notifier).startInstall();
  }
}

/// The first part checked and ready that the home-screen card would show
/// now: the same moments as OpenDash's own update card (parked, on our own
/// home screen, calm), not answered during this stop.
final partUpdateCardProvider = Provider<({CatalogPart part, PartUpdateData data})?>((ref) {
  if (ref.watch(screenStateProvider) != ScreenState.parked) return null;
  final answered = ref.watch(partUpdateOfferProvider);
  for (final part in ref.watch(partsProvider)) {
    final data = ref.watch(partUpdateProvider(part.id));
    final release = data.release;
    if (data.status != PartUpdateStatus.ready || release == null || !data.wanted) continue;
    if (answered.contains(PartUpdateOffer._key(part.id, release.build))) continue;
    if (updatePutOff(ref.watch(updateLaterProvider), PartUpdateOffer._key(part.id, release.build))) continue;
    return ref.watch(homeCalmProvider) ? (part: part, data: data) : null;
  }
  return null;
});

/// Whether any part has something for the rider: lights the bell.
final partsBellProvider = Provider<bool>((ref) {
  for (final part in ref.watch(partsProvider)) {
    if (ref.watch(partUpdateProvider(part.id).select((d) => d.bell))) return true;
  }
  return false;
});

/// The downloaded, checked parts an OpenDash update takes along, by package.
Map<String, String> readyParts(Ref ref) => {
  for (final part in ref.read(partsProvider))
    if (ref.read(partUpdateProvider(part.id).notifier).readyPath case final String path) part.package: path,
};

/// Keeps every part's own look-out running from start-up (`main.dart`), and
/// follows the catalogue when it names a new one.
final partsWatchProvider = Provider<int>((ref) {
  final parts = ref.watch(partsProvider);
  for (final part in parts) {
    ref.listen(partUpdateProvider(part.id), (_, _) {});
  }
  return parts.length;
});
