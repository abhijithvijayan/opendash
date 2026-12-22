import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/catalog_format.dart';
import '../models/release_notes.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'access_state.dart';
import 'active_theme.dart';
import 'apps_state.dart';
import 'catalog_state.dart';
import 'companion_setup.dart';
import 'firmware_state.dart';
import 'helper_status.dart';
import 'link_state.dart';
import 'link_update.dart';
import 'passcode_gate.dart';
import 'presence_hold.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';
import 'scooter_capabilities.dart';
import 'notices_state.dart';
import 'settings_state.dart';
import 'toast_state.dart';
import 'usage_ping.dart';
import 'pack_inbox.dart' show localPackVersions, packStoreProvider;
import 'theme_ratings.dart' show RaterIds;
import 'theme_states.dart' show installedThemesProvider;

/// Where OpenDash's own update stands.
enum OtaStatus { upToDate, available, downloading, ready, installing, failed }

/// A release of OpenDash, as its `opendash-release.json` and the GitHub
/// release it came with describe it.
class OtaRelease {
  const OtaRelease({
    required this.version,
    required this.build,
    required this.sha256,
    required this.apkUrl,
    this.minBuild = 0,
    this.size = 0,
    this.notes = '',
    this.url = '',
    this.published = '',
    this.prerelease = false,
    this.cert,
  });

  final String version;
  final int build;
  final String sha256;
  final String apkUrl;
  final int minBuild;
  final int size;

  /// What the update screen shows of the release's text: see [riderNotes].
  final String notes;
  final String url;
  final String published;

  /// Marked a pre-release on GitHub: offered on the beta channel only.
  final bool prerelease;

  /// The certificate pin of the source that gave this release, which its
  /// download must use too; null for an ordinary https source.
  final String? cert;

  Map<String, Object?> toJson() => {
    'version': version,
    'build': build,
    'sha256': sha256,
    'apk_url': apkUrl,
    'min_build': minBuild,
    'size': size,
    'notes': notes,
    'url': url,
    'published': published,
    'prerelease': prerelease,
    'cert': ?cert,
  };

  static OtaRelease? fromJson(Object? m) {
    if (m is! Map) return null;
    final build = m['build'];
    final sha = m['sha256'];
    final apk = m['apk_url'];
    if (build is! int ||
        sha is! String ||
        sha.length < 6 ||
        apk is! String ||
        apk.isEmpty) {
      return null;
    }
    return OtaRelease(
      version: m['version'] is String ? m['version'] as String : '',
      build: build,
      sha256: sha.toLowerCase(),
      apkUrl: apk,
      minBuild: m['min_build'] is int ? m['min_build'] as int : 0,
      size: m['size'] is int ? m['size'] as int : 0,
      notes: m['notes'] is String ? m['notes'] as String : '',
      url: m['url'] is String ? m['url'] as String : '',
      published: m['published'] is String ? m['published'] as String : '',
      prerelease: m['prerelease'] == true,
      cert: m['cert'] is String ? m['cert'] as String : null,
    );
  }

  /// From the platform's answer to the release question.
  static OtaRelease? fromCheck(Map<String, Object?> answer, {String? cert}) {
    Object? facts;
    try {
      facts = jsonDecode('${answer['release']}');
    } on FormatException {
      return null;
    }
    if (facts is! Map) return null;
    return fromJson({
      ...facts,
      'apk_url': answer['apk_url'],
      'size': answer['apk_size'],
      'notes': riderNotes(
        answer['notes'] is String ? answer['notes'] as String : '',
      ),
      'url': answer['url'],
      'published': answer['published'],
      'prerelease': answer['prerelease'],
      'cert': cert,
    });
  }
}

const riderNotesCap = 1500;
final _riderNotes = RegExp(
  r'^(?:.*?<!--\s*app\s*-->)?(.*?)<!--\s*/app\s*-->',
  dotAll: true,
);
final _comment = RegExp(r'<!--.*?-->', dotAll: true);

/// The part of a release's text written for the scooter's update screen:
/// what is before `<!-- /app -->` (from `<!-- app -->` where there is one),
/// markers GitHub does not show, so the release page reads as one text.
/// A release without them has nothing for riders: GitHub's generated notes
/// are pull requests and links, shown as raw markdown on 2026-12-01. The
/// screen draws plain text, so headings, bullets, emphasis and links are
/// turned into it. Builds before 0.4.0 show the first [riderNotesCap]
/// letters as they are, so the part goes first, with no opening marker.
String riderNotes(String body) {
  final text = body.replaceAll('\r\n', '\n');
  final marked = _riderNotes.firstMatch(text)?.group(1);
  if (marked == null) return '';
  final notes = _plain(marked.replaceAll(_comment, '')).trim();
  return notes.length > riderNotesCap
      ? notes.substring(0, riderNotesCap)
      : notes;
}

String _plain(String md) => md
    .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m[2]!)
    .replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m[1]!)
    .replaceAll(RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true), '')
    .replaceAll(RegExp(r'^[ \t]*[-*+][ \t]+', multiLine: true), '• ')
    .replaceAll(
      RegExp(r'^[ \t]*(?:-{3,}|\*{3,}|_{3,})[ \t]*$', multiLine: true),
      '',
    )
    .replaceAll(RegExp(r'\n{3,}'), '\n\n');

class OtaData {
  const OtaData({
    this.status = OtaStatus.upToDate,
    this.release,
    this.progress = 0,
    this.error = '',
    this.auto = true,
    this.checking = false,
    this.checkedAtMs,
    this.seenBuild = 0,
    this.skippedBuild = 0,
    this.pendingBuild = 0,
    this.unreachable = false,
    this.beta = false,
    this.fromPhone = false,
    this.background = false,
  });

  final OtaStatus status;

  /// The newer release, from "available" on.
  final OtaRelease? release;

  /// Download progress, 0 to 100.
  final int progress;

  /// Why it failed, in the rider's words.
  final String error;

  /// Check by itself once a day, or only when asked.
  final bool auto;
  final bool checking;

  /// When GitHub last answered a check.
  final int? checkedAtMs;
  final int seenBuild;
  final int skippedBuild;

  /// The build an install was started for and that has not yet been seen
  /// running stably; 0 when none.
  final int pendingBuild;

  /// The last check, automatic or asked for, did not reach GitHub. Not
  /// "up to date": nothing is known. Cleared by the next one that does.
  final bool unreachable;

  /// The beta channel: pre-releases are offered too. Off by default.
  final bool beta;

  /// The release is one the companion phone app sent (`incoming/`), not
  /// one this dashboard found and downloaded.
  final bool fromPhone;

  /// The download under way, or the one that made it ready, was started by
  /// OpenDash itself on Wi-Fi ([OtaNotifier.autoDownloadHeld]), not by a tap.
  final bool background;

  String get versionName => release?.version ?? '';

  /// The bell and the Updates dot remain until this release is installed or
  /// skipped; opening Updates acknowledges it but does not dismiss the alert.
  bool get bell =>
      (status == OtaStatus.available || status == OtaStatus.ready) &&
      release != null &&
      release!.build != skippedBuild;

  /// Shown as an update, i.e. not one the rider skipped.
  bool get offered => release != null && release!.build != skippedBuild;

  OtaData copyWith({
    OtaStatus? status,
    OtaRelease? Function()? release,
    int? progress,
    String? error,
    bool? auto,
    bool? checking,
    int? Function()? checkedAtMs,
    int? seenBuild,
    int? skippedBuild,
    int? pendingBuild,
    bool? unreachable,
    bool? beta,
    bool? fromPhone,
    bool? background,
  }) => OtaData(
    status: status ?? this.status,
    release: release != null ? release() : this.release,
    progress: progress ?? this.progress,
    error: error ?? this.error,
    auto: auto ?? this.auto,
    checking: checking ?? this.checking,
    checkedAtMs: checkedAtMs != null ? checkedAtMs() : this.checkedAtMs,
    seenBuild: seenBuild ?? this.seenBuild,
    skippedBuild: skippedBuild ?? this.skippedBuild,
    pendingBuild: pendingBuild ?? this.pendingBuild,
    unreachable: unreachable ?? this.unreachable,
    beta: beta ?? this.beta,
    fromPhone: fromPhone ?? this.fromPhone,
    background: background ?? this.background,
  );
}

final otaProvider = NotifierProvider<OtaNotifier, OtaData>(OtaNotifier.new);

/// The rider's channel, live: what Apps and the shortcut key are filtered by.
final betaChannelProvider = Provider<bool>(
  (ref) => ref.watch(otaProvider.select((o) => o.beta)),
);

/// OpenDash updating itself from its GitHub releases.
///
/// It finds a release (one anonymous request, at most once a day, to each
/// update source in turn until one answers), downloads it on the rider's
/// tap or by itself on Wi-Fi, takes one a phone offers through the inbox
/// or on the local network, checks it against the release's checksum and
/// OpenDash's own signing certificate, and hands it to Android's
/// installer, whose confirmation screen is the last word. It
/// never installs silently, never uninstalls, and never touches scooter
/// firmware (`firmware_state.dart`).
// TODO(self-update): never run end to end on the scooter.
// Run the self-update device test once a release is public.
class OtaNotifier extends Notifier<OtaData> {
  /// The automatic check waits this long after start, and for a clock that
  /// can be trusted: HTTPS fails on a clock that sits in 2024.
  static const bootDelay = Duration(minutes: 10);

  /// And is not repeated until this long after the last answered one.
  /// GitHub allows 60 unauthenticated requests an hour per address, shared
  /// with the Apps screen.
  static const checkEvery = Duration(hours: 20);

  /// How often a running dashboard looks again, so one that runs for days
  /// still finds a release (2026-11-25: 0.2.1 went unseen because the
  /// check ran once per start). [checkEvery], by the trusted clock, decides
  /// whether a look sends anything; a timer alone would not, since it stops
  /// while the head unit sleeps. A failed check is tried again at the next.
  static const autoEvery = Duration(hours: 1);

  /// While an update waits, the looks are this far apart at least: the
  /// hourly one asks, a Wi-Fi that drops and joins again does not.
  static const waitingEvery = Duration(minutes: 50);

  /// After Wi-Fi joins, the next look comes this soon: on mobile data GitHub
  /// mostly never answers (2026-11-24: eleven timeouts in a day), so a short
  /// stop on Wi-Fi can be the only chance. Long enough for the link to settle.
  static const wifiSettle = Duration(seconds: 30);
  static const progressEvery = Duration(milliseconds: 500);

  /// After this long running, a newly installed build counts as started.
  static const confirmAfter = Duration(seconds: 10);
  static const answerEvery = Duration(seconds: 2);

  /// `PackageInstaller.STATUS_FAILURE_ABORTED`: the rider said no on
  /// Android's confirmation screen.
  static const installerAborted = 3;

  /// How often the folder the companion phone app writes to is looked at.
  static const incomingEvery = Duration(seconds: 30);

  Timer? _autoTimer;
  Timer? _progressTimer;
  Timer? _confirmTimer;
  Timer? _answerTimer;
  Timer? _incomingTimer;
  bool _incomingBusy = false;
  Future<void>? _channelLook;

  /// The rider changed the channel on the scooter during this run: a pick
  /// from the companion app is older, and is not applied.
  bool _riderChoseChannel = false;
  String? _path;
  int _installed = 0;
  String? _lastHeld;

  PlatformService get _platform => ref.read(platformServiceProvider);

  @override
  OtaData build() {
    final platform = _platform;
    ref.onDispose(() {
      _autoTimer?.cancel();
      _progressTimer?.cancel();
      _confirmTimer?.cancel();
      _answerTimer?.cancel();
      _incomingTimer?.cancel();
      for (final t in _lanTried.values) {
        t.cancel();
      }
      if (_lanBrowsing) platform.lanUpdateBrowse(false).catchError((_) {});
    });
    // Android's confirmation is over the dashboard: the rider reading it
    // is present for the idle lock.
    listenSelf(
      (_, next) => ref
          .read(presenceHoldProvider.notifier)
          .set('self_update', next.status == OtaStatus.installing),
    );
    _installed = BuildInfo.number ?? 0;
    final auto = PrefsService.getBool(PrefsKeys.updateAuto, true);
    final beta = PrefsService.getBool(PrefsKeys.updateBeta, false);
    final checked = PrefsService.getInt(PrefsKeys.updateCheckedAt, 0);
    OtaRelease? found;
    try {
      found = OtaRelease.fromJson(
        jsonDecode(PrefsService.getString(PrefsKeys.updateFound, 'null')),
      );
    } on FormatException {
      found = null;
    }
    if (found != null && found.prerelease && !beta) {
      PrefsService.remove(PrefsKeys.updateFound);
      found = null;
    }
    if (auto) _autoTimer = Timer(bootDelay, () => check(auto: true));
    ref.listen(vehicleProvider.select((v) => v.wifiConnected), (was, now) {
      if (was == false && now && state.auto) {
        _autoTimer?.cancel();
        _autoTimer = Timer(wifiSettle, () => check(auto: true));
      }
      // A download by itself never goes on over mobile data: it starts
      // again on the next Wi-Fi.
      if (was == true &&
          !now &&
          state.status == OtaStatus.downloading &&
          state.background) {
        logEvent('selfupdate', 'auto_download', {
          'build': state.release?.build,
          'stopped': 'wifi',
        });
        _stopDownload();
        _autoTriedAtMs = null;
      }
    });
    // The link coming up is this scooter's Wi-Fi join away from Wi-Fi.
    ref.listen(linkStateProvider.select((l) => l.up), (was, up) {
      if (was == false && up && state.auto) {
        _autoTimer?.cancel();
        _autoTimer = Timer(wifiSettle, () => check(auto: true));
      }
    });
    ref.listen(
      vehicleProvider.select(
        (v) => (
          v.locked,
          v.provenStopped,
          v.vehicleState,
          v.isCharging,
          v.wifiConnected,
          v.hotspotOn,
        ),
      ),
      (_, _) => _lanFollow(),
    );
    ref.listen(ridingLockoutProvider, (_, _) => _lanFollow());
    ref.listen(usagePingProvider, (_, _) => _publish());
    // The companion sends the install's first ping only while this says
    // it has not been counted: said again the moment it has.
    ref.listen(usageCountedProvider, (_, _) => _publish());
    // The theme in use, which the companion shows as chosen.
    ref.listen(storedThemeIdProvider, (_, _) => _publish());
    // The versions of the rider's own themes, which the companion sends above.
    ref.listen(installedThemesProvider, (_, _) => _publish());
    ref.listen(
      vehicleProvider.select(
        (v) => (v.vehicleType, v.moveOsVersion, v.hhmisBacked),
      ),
      (_, _) => _publish(),
    );
    ref.listen(
      scooterCapabilitiesProvider.select((s) => s.software?.version),
      (_, _) => _publish(),
    );
    // Back from Android's installer with the old build still running: it
    // was cancelled there, or it failed.
    ref.listen(ownScreenVisibleProvider, (_, shown) {
      if (shown && state.status == OtaStatus.installing) _installerAnswer();
      if (shown) checkIncoming();
    });
    Future.microtask(_afterStart);
    Future.microtask(() {
      if (!ref.mounted) return;
      _publish();
      _lanFollow();
      checkIncoming();
    });
    _incomingTimer = Timer.periodic(incomingEvery, (_) => checkIncoming());
    return OtaData(
      auto: auto,
      beta: beta,
      checkedAtMs: checked == 0 ? null : checked,
      seenBuild: PrefsService.getInt(PrefsKeys.updateSeen, 0),
      skippedBuild: PrefsService.getInt(PrefsKeys.updateSkipped, 0),
      release: found,
      status: found == null ? OtaStatus.upToDate : OtaStatus.available,
    );
  }

  void _toast(String message, {bool warning = false}) => ref
      .read(toastProvider.notifier)
      .show(message, type: warning ? ToastType.warning : ToastType.info);

  /// Whether [r] is an update for the build that is installed.
  bool _newer(OtaRelease r) => r.build > _installed && r.minBuild <= _installed;

  /// The release to offer from [all]: on the stable channel only full
  /// releases, on the beta channel any. The highest build above [installed]
  /// that may install over it, so a beta rider still gets a stable that is
  /// newer, and nobody is ever offered a build at or below the one running.
  static OtaRelease? newest(
    Iterable<OtaRelease> all, {
    required bool beta,
    required int installed,
  }) {
    OtaRelease? best;
    for (final r in all) {
      if (r.prerelease && !beta) continue;
      if (r.build <= installed || r.minBuild > installed) continue;
      if (best == null || r.build > best.build) best = r;
    }
    return best;
  }

  // ---- at start: an update that was handed to the installer --------------

  Future<void> _afterStart() async {
    if (!ref.mounted) return;
    Map<String, Object?> record;
    try {
      record = _platform.updateRecord();
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    final installed = record['installed'];
    if (installed is int && installed > 0) _installed = installed;
    // A release found earlier that this build already is, or has passed.
    final found = state.release;
    if (found != null &&
        !_newer(found) &&
        state.status == OtaStatus.available) {
      _forget();
    }
    final to = record['to'];
    if (to is! int || to == 0) return;
    final from = record['from'];
    final starts = record['starts'];
    if (record['fallback_log'] is String) {
      logEvent('selfupdate', 'fallback_stock', {'starts': starts});
    }
    if (_installed == to) {
      if (starts is int && starts > 1) {
        logEvent('selfupdate', 'unconfirmed', {'starts': starts});
      }
      state = state.copyWith(pendingBuild: to);
      _confirmTimer = Timer(confirmAfter, () async {
        logEvent('selfupdate', 'confirmed', {
          'from': from,
          'to': to,
          'starts': starts,
        });
        await _platform.updateRecordClear();
        if (!ref.mounted) return;
        state = state.copyWith(pendingBuild: 0);
        _forget();
        _toast('Updated to OpenDash $appVersion');
      });
    } else {
      logEvent('selfupdate', 'install_result', {
        'status': record['status'] ?? 'not_replaced',
        'message': record['message'],
      });
      await _platform.updateRecordClear();
    }
  }

  void _forget() {
    PrefsService.remove(PrefsKeys.updateFound);
    state = state.copyWith(
      status: OtaStatus.upToDate,
      release: () => null,
      progress: 0,
      error: '',
      fromPhone: false,
    );
  }

  // ---- finding a release -------------------------------------------------

  void setAuto(bool on) {
    if (on == state.auto) return;
    state = state.copyWith(auto: on);
    PrefsService.setBool(PrefsKeys.updateAuto, on);
    _publish();
    _lanFollow();
    _autoTimer?.cancel();
    if (on) _autoTimer = Timer(bootDelay, () => check(auto: true));
  }

  /// The beta channel, from Settings or ([from] `companion`) the phone.
  /// Switched off, a beta that was offered is offered no more, and nothing
  /// is undone: the build that runs stays until a full release passes it.
  void setBeta(bool on, {String from = 'settings'}) {
    if (on == state.beta) return;
    if (from == 'settings') _riderChoseChannel = true;
    state = state.copyWith(beta: on);
    PrefsService.setBool(PrefsKeys.updateBeta, on);
    // The ETags belong to the other channel's answers.
    PrefsService.remove(PrefsKeys.updateEtags);
    logEvent('selfupdate', 'channel', {'beta': on, 'from': from});
    final found = state.release;
    if (!on &&
        found != null &&
        found.prerelease &&
        (state.status == OtaStatus.available ||
            state.status == OtaStatus.ready ||
            state.status == OtaStatus.failed)) {
      _path = null;
      _forget();
    }
    _publish();
  }

  /// Not being ridden: locked, or proven stopped in Park or on the charger,
  /// and no riding lockout. What the check and a download by itself wait for.
  bool _notRiding(VehicleData v) {
    // A locked scooter is not being ridden, though its data has gone quiet
    // and reads as "may be moving" (once logged as held: riding, locked).
    final parked =
        v.locked ||
        (v.provenStopped &&
            (v.vehicleState == VehicleState.parked || v.isCharging));
    return parked && (v.locked || !ref.read(ridingLockoutProvider));
  }

  /// Whether a request now goes out over the scooter's mobile data with
  /// nothing carrying it: off Wi-Fi and the update link not up. Under the
  /// link named hosts answer, and the bare-IP source is the slow one.
  static Future<bool> onBareMobile(PlatformService platform, bool wifi) async {
    if (wifi) return false;
    try {
      return !await platform.linkCarrying();
    } catch (_) {
      return true;
    }
  }

  /// The order a check asks [sources] in: [last], the one that answered
  /// last time, first while it is still in the list, then the rest as
  /// listed. Off Wi-Fi ([preferPinned]) the pinned bare-IP sources lead:
  /// named hosts stall on the scooter's mobile data and only a pinned IP
  /// answers, so leading with GitHub there would cost a timeout each check.
  /// [last] then leads only when it is itself pinned, so a last-good named
  /// host from a Wi-Fi session is not floated ahead of the IP on mobile data.
  static List<UpdateSource> sourceOrder(
    List<UpdateSource> sources,
    String? last, {
    bool preferPinned = false,
  }) {
    final leadPinned = preferPinned && sources.any((s) => s.certSha256 != null);
    final ordered = leadPinned
        ? [
            ...sources.where((s) => s.certSha256 != null),
            ...sources.where((s) => s.certSha256 == null),
          ]
        : sources;
    final lead = ordered.where(
      (s) => s.url == last && (!leadPinned || s.certSha256 != null),
    );
    return lead.isEmpty
        ? ordered
        : [lead.first, ...ordered.where((s) => s.url != lead.first.url)];
  }

  static String _listKey(List<UpdateSource> sources) =>
      [for (final s in sources) '${s.url} ${s.certSha256 ?? ''}'].join('\n');

  /// The source that answered last, forgotten when the list changed.
  static String? _lastSource(List<UpdateSource> sources) {
    try {
      final m = jsonDecode(
        PrefsService.getString(PrefsKeys.updateSource, '{}'),
      );
      if (m is! Map || m['last'] is! String || m['list'] is! String) {
        return null;
      }
      return m['list'] == _listKey(sources) ? m['last'] as String : null;
    } on FormatException {
      return null;
    }
  }

  static Map<String, String> _etags() {
    try {
      final m = jsonDecode(PrefsService.getString(PrefsKeys.updateEtags, '{}'));
      return m is Map
          ? {
              for (final e in m.entries)
                if (e.value is String) '${e.key}': e.value as String,
            }
          : {};
    } on FormatException {
      return {};
    }
  }

  static void _keepEtag(String source, String etag) => PrefsService.setString(
    PrefsKeys.updateEtags,
    jsonEncode({..._etags(), source: etag}),
  );

  /// One look. [auto]: the automatic check, which keeps to the twenty-hour
  /// rule, says nothing and looks again every [autoEvery]; otherwise the
  /// rider's "Check now". Either way a release found here may then start
  /// downloading by itself ([autoDownloadHeld]).
  Future<void> check({bool auto = false}) async {
    await _ask(auto: auto);
    if (!ref.mounted) return;
    // Asked here, not in the look: a look held back by its own clock must
    // not leave an old answer standing.
    _linkCarried = !await onBareMobile(_platform, ref.read(vehicleProvider).wifiConnected);
    if (ref.mounted) _autoDownload();
  }

  Future<void> _ask({required bool auto}) async {
    if (auto) {
      _autoTimer?.cancel();
      _autoTimer = Timer(autoEvery, () => check(auto: true));
    }
    if (state.checking) return;
    if (state.status == OtaStatus.downloading ||
        state.status == OtaStatus.installing) {
      return;
    }
    if (TrustedClock.trusted &&
        !PrefsService.has(PrefsKeys.updateFirstTrusted)) {
      PrefsService.setInt(
        PrefsKeys.updateFirstTrusted,
        TrustedClock.now().millisecondsSinceEpoch,
      );
    }
    final v = ref.read(vehicleProvider);
    String? held;
    if (!TrustedClock.trusted) {
      held = 'clock';
    } else if (!_notRiding(v)) {
      // A ride, the stop at a traffic light included (the automatic check
      // once went out ten minutes after start, in the middle of
      // a ride, while the scooter stood still for a moment).
      held = 'riding';
    } else if (auto) {
      // The twenty-hour rule is for a build that looked and found nothing.
      // A build installed since looks anew, and while an update waits each
      // look asks (with the ETag: a "not modified" costs GitHub nothing), so
      // the rider never installs a release that a newer one has passed.
      final last = state.checkedAtMs;
      final now = TrustedClock.now().millisecondsSinceEpoch;
      final sameBuild =
          PrefsService.getInt(PrefsKeys.updateCheckedBuild, 0) == _installed;
      final every = state.status == OtaStatus.upToDate
          ? checkEvery
          : waitingEvery;
      if (sameBuild &&
          last != null &&
          now >= last &&
          now - last < every.inMilliseconds) {
        held = 'recent';
      }
    }
    if (auto) {
      // Held for a ride or the clock: asked again sooner than the hour.
      if (held == 'riding' || held == 'clock') {
        _autoTimer?.cancel();
        _autoTimer = Timer(bootDelay, () => check(auto: true));
      }
      if (held != null && held == _lastHeld) return;
      _lastHeld = held;
    }
    if (held != null) {
      logEvent('selfupdate', 'check', {
        'ok': false,
        'status': null,
        'newer': false,
        'auto': auto,
        'held': held,
        'beta': state.beta,
      });
      if (!auto) {
        _toast(
          held == 'clock'
              ? 'The clock is not set yet. Try again in a minute'
              : 'Stop before checking for updates',
          warning: true,
        );
      }
      return;
    }
    final beta = state.beta;
    state = state.copyWith(checking: true);
    // Each source in turn until one answers: GitHub does not answer on
    // some networks (the scooter's mobile data, 2026-11-24), the mirror may
    // be down. What a source sends is checked as GitHub's is: the
    // signing-certificate pin is what makes any source safe.
    final sources = ref.read(updateSourcesProvider);
    // An answer read by another build says nothing to this one: a release
    // held back by its minimum build stayed hidden behind "not modified"
    // after the rider reached that build another way.
    final readBy = PrefsService.getInt(PrefsKeys.updateCheckedBuild, 0);
    if (readBy != 0 && readBy != _installed) PrefsService.remove(PrefsKeys.updateEtags);
    final etags = _etags();
    Map<String, Object?> answer = const {'status': 0};
    UpdateSource? answeredBy;
    final bare = await onBareMobile(_platform, ref.read(vehicleProvider).wifiConnected);
    if (!ref.mounted) return;
    for (final source in sourceOrder(
      sources.list,
      _lastSource(sources.list),
      preferPinned: bare,
    )) {
      try {
        answer = await _platform.selfUpdateCheck(
          releasesRepo,
          etag: etags[source.url] ?? '',
          beta: beta,
          base: source.url,
          cert: source.certSha256,
        );
      } catch (_) {
        answer = const {'status': 0};
      }
      if (!ref.mounted) return;
      // Each source, answered or not: on mobile data only the last outcome
      // was said, so a log could not tell what stopped the mirror.
      logEvent('selfupdate', 'source', {
        'source': updSourceIn(source.url, ref.read(builtInUpdateSourcesProvider)),
        'status': answer['status'],
        'wifi': ref.read(vehicleProvider).wifiConnected,
        if (answer['error'] is String) 'error': answer['error'],
        if (answer['trace'] case final Map<Object?, Object?> t)
          for (final k in const ['stage', 'bytes', 'took_ms']) k: t[k],
      });
      if (state.beta != beta) break;
      if (answer['status'] == 200 || answer['status'] == 304) {
        answeredBy = source;
        break;
      }
    }
    // The channel changed while GitHub answered: the answer is the other's.
    if (state.beta != beta) {
      state = state.copyWith(checking: false);
      return;
    }
    if (answeredBy != null) {
      PrefsService.setString(
        PrefsKeys.updateSource,
        jsonEncode({'list': _listKey(sources.list), 'last': answeredBy.url}),
      );
    }
    final status = answer['status'] is int ? answer['status'] as int : 0;
    final answered = answeredBy != null;
    var newer = state.status != OtaStatus.upToDate;
    String? unread;
    if (status == 200) {
      final list = answer['releases'];
      final entries = list is List
          ? [
              for (final m in list)
                if (m is Map) {for (final e in m.entries) '${e.key}': e.value},
            ]
          : [answer];
      final release = newest(
        [
          for (final m in entries)
            ?OtaRelease.fromCheck(m, cert: answeredBy!.certSha256),
        ],
        beta: beta,
        installed: _installed,
      );
      // A release GitHub lists whose facts could not be fetched (a timeout
      // on the scooter's network) and that is newer than anything read:
      // the answer is not the whole truth. Nothing older is offered in its
      // place, and the ETag is not kept, so the next check reads it all
      // again. Seen 2026-12-01: beta.2 offered while beta.3 was out, and a
      // "not modified" kept it.
      for (final m in entries) {
        if (m['release_failed'] != true || (!beta && m['prerelease'] == true)) {
          continue;
        }
        final v = '${m['tag']}'.replaceFirst(RegExp('^v'), '');
        if (compareVersions(v, release?.version ?? appVersion) > 0 &&
            (unread == null || compareVersions(v, unread) > 0)) {
          unread = v;
        }
      }
      if (unread != null) {
        logEvent('selfupdate', 'incomplete', {'unread': unread, 'beta': beta});
      } else {
        newer = release != null;
        if (answer['etag'] is String) {
          _keepEtag(answeredBy!.url, answer['etag'] as String);
        }
      }
      // An offer already waiting moves up to the newest that was read: a
      // rider is never left on an older one while the newest cannot be read.
      final waiting = state.status == OtaStatus.upToDate ? null : state.release;
      final lift =
          release != null &&
          waiting != null &&
          release.build > waiting.build;
      if (unread != null && !lift) {
        // Leave what was offered before as it was.
      } else if (release != null) {
        PrefsService.setString(
          PrefsKeys.updateFound,
          jsonEncode(release.toJson()),
        );
        final offered = state.release;
        if (offered != null &&
            offered.build == release.build &&
            (offered.apkUrl != release.apkUrl || offered.cert != release.cert) &&
            state.status == OtaStatus.available) {
          // The same build from another source: its file is fetched from
          // there. An offer found on a source that has since gone kept that
          // source's address until the app restarted.
          logEvent('selfupdate', 'moved', {'build': release.build});
          state = state.copyWith(release: () => release);
        }
        if (state.release?.build != release.build) {
          logEvent('selfupdate', 'available', {
            'version': release.version,
            'build': release.build,
          });
      // Its other part comes with it: see LinkUpdateNotifier.check.
      unawaited(ref.read(linkUpdateProvider.notifier).check(auto: true, because: 'opendash-update'));
          _path = null;
          state = state.copyWith(
            status: OtaStatus.available,
            release: () => release,
            progress: 0,
            error: '',
            fromPhone: false,
            background: false,
          );
        }
      } else if (state.status == OtaStatus.available) {
        _forget();
      }
    }
    logEvent('selfupdate', 'check', {
      'ok': answered,
      'status': status,
      'newer': newer,
      'auto': auto,
      'beta': beta,
      // Which source, by its place in the list: never its address.
      'source': answered ? sources.list.indexOf(answeredBy) : null,
      'sources': sources.catalog ? 'catalog' : 'builtin',
    });
    int? at = state.checkedAtMs;
    // An incomplete answer is not a check: the next look asks again.
    if (answered && unread == null) {
      at = TrustedClock.now().millisecondsSinceEpoch;
      PrefsService.setInt(PrefsKeys.updateCheckedAt, at);
      PrefsService.setInt(PrefsKeys.updateCheckedBuild, _installed);
    }
    state = state.copyWith(
      checking: false,
      checkedAtMs: () => at,
      unreachable: !answered,
    );
    if (!auto) {
      // A release the rider skipped is not announced again: a "not
      // modified" after a skip used to say it was available.
      final skippedOnly = state.status == OtaStatus.available && !state.offered;
      _toast(
        !answered
            ? 'Could not check for updates'
            : unread != null
            ? "Couldn't read OpenDash $unread. Try again soon"
            : state.offered
            ? 'OpenDash ${state.versionName} is available'
            : skippedOnly
            ? 'Nothing newer than the skipped ${state.versionName}'
            : 'OpenDash is up to date',
        warning: !answered || unread != null,
      );
    }
  }

  // ---- downloading by itself ---------------------------------------------

  /// A download by itself is tried at most this often: a failed one waits
  /// for an automatic look at least this long after it.
  static const autoDownloadEvery = Duration(hours: 1);

  /// Whether the last check went out on Wi-Fi or over the update link:
  /// read from the engine at each check, never the switch's own state.
  bool _linkCarried = false;

  /// When the last download by itself started, by the trusted clock.
  int? _autoTriedAtMs;

  /// The last download or check of the file failed in a way another
  /// download may mend (not an installer's refusal).
  bool _downloadFailed = false;

  /// The build the rider cancelled a download of in this run: not started
  /// again by itself.
  int _cancelledBuild = 0;

  /// Why the release this dashboard found may not start downloading by
  /// itself now, or null. With automatic checks on: a release offered (not
  /// skipped, not one the phone sent) waiting to download, or whose last
  /// download failed; on Wi-Fi or over the update link, never bare mobile
  /// data; not being ridden, as the
  /// check; a trusted clock; at most once per [autoDownloadEvery]; and not
  /// a build whose download the rider cancelled in this run.
  String? autoDownloadHeld() {
    final release = state.release;
    if (!state.auto) return 'manual';
    if (release == null || !state.offered || state.fromPhone) return 'none';
    final retry = state.status == OtaStatus.failed && _downloadFailed;
    if (state.status != OtaStatus.available && !retry) return 'status';
    if (release.build == _cancelledBuild) return 'cancelled';
    if (!TrustedClock.trusted) return 'clock';
    final v = ref.read(vehicleProvider);
    // Over the update link too: bringing updates to a scooter on its SIM
    // is what the link is for, and that SIM carries nothing else of the
    // rider's (owner, 2026-12-22).
    if (!v.wifiConnected && !_linkCarried) return 'no_wifi';
    if (!_notRiding(v)) return 'riding';
    final last = _autoTriedAtMs;
    final now = TrustedClock.now().millisecondsSinceEpoch;
    if (last != null &&
        now >= last &&
        now - last < autoDownloadEvery.inMilliseconds) {
      return 'recent';
    }
    return null;
  }

  // TODO(self-update): never run end to end on the scooter, nor the mirror
  // or a pinned source.
  void _autoDownload() {
    if (autoDownloadHeld() != null) return;
    final release = state.release!;
    final retry = state.status == OtaStatus.failed;
    _autoTriedAtMs = TrustedClock.now().millisecondsSinceEpoch;
    logEvent('selfupdate', 'auto_download', {
      'build': release.build,
      'retry': retry,
    });
    if (retry) {
      state = state.copyWith(
        status: OtaStatus.available,
        error: '',
        progress: 0,
      );
    }
    unawaited(startDownload(background: true));
  }

  /// The Updates screen showed this release. The pending bell remains until
  /// it is installed or skipped.
  void markSeen() {
    final build = state.release?.build;
    if (build == null || build == state.seenBuild) return;
    state = state.copyWith(seenBuild: build);
    PrefsService.setInt(PrefsKeys.updateSeen, build);
  }

  /// "Skip this version": hidden until a newer one.
  void skip() {
    final build = state.release?.build;
    if (build == null || state.status != OtaStatus.available) return;
    state = state.copyWith(skippedBuild: build);
    PrefsService.setInt(PrefsKeys.updateSkipped, build);
    _publish();
  }

  /// "Show it again": a skip taken back. Until 2026-12-22 a skipped
  /// version could not be had again from the scooter.
  void unskip() {
    if (state.skippedBuild == 0) return;
    logEvent('selfupdate', 'unskip', {'build': state.skippedBuild});
    state = state.copyWith(skippedBuild: 0);
    PrefsService.setInt(PrefsKeys.updateSkipped, 0);
    _publish();
  }

  // ---- updates the companion phone app sends ------------------------------

  /// OpenDash's answer for the companion app: send updates by itself only
  /// when OpenDash checks by itself. Never read back here.
  void _publish() {
    final json = jsonEncode({
      'v': 1,
      'auto': state.auto,
      'installed': _installed,
      'skipped': state.skippedBuild,
      'beta': state.beta,
      'themeReceipts': 1,
      // 2: pairing takes the id of this scooter and the phone, which the
      // phone derives from its own secret and [RaterIds.pairKey].
      'themeRatings': 2,
      'ratingKey': RaterIds.pairKey(),
      'localPacks': localPackVersions(ref.read(packStoreProvider)),
      'usage': ref.read(usagePingProvider.notifier).companionConfig(),
    });
    _platform.companionPublish(json).catchError((_) {});
  }

  /// Looks at what the companion app left: on start, on coming back to the
  /// front, and every [incomingEvery]. Trusts nothing it is handed: the same
  /// checks as a download of its own, on a private copy.
  Future<void> checkIncoming() async {
    if (!ref.mounted) return;
    unawaited(takeChannel());
    unawaited(ref.read(noticesProvider.notifier).takeCompanion());
    if (_incomingBusy || state.checking) return;
    if (state.status == OtaStatus.downloading ||
        state.status == OtaStatus.installing) {
      return;
    }
    _incomingBusy = true;
    try {
      await _takeIncoming();
      if (ref.mounted) await _lookLan();
    } finally {
      _incomingBusy = false;
    }
  }

  /// The channel the rider picked in the companion phone app:
  /// `companion/channel-pending.json`, `{"v":1,"beta":<bool>,"from":"companion"}`.
  /// Read once and removed. The phone writes it as it starts OpenDash, so a
  /// switch the rider changed here during this run came after, and wins.
  /// Times are not compared: the head unit's clock boots at the firmware date.
  ///
  /// The theme handoff awaits this first: the phone sends a beta theme with
  /// the beta channel, and the theme must be judged on the channel it came
  /// with. A look already under way is waited for, then one more is made,
  /// since it may have looked before the file was there.
  Future<void> takeChannel() async {
    final running = _channelLook;
    if (running != null) await running;
    if (!ref.mounted) return;
    if (_channelLook != null) return _channelLook;
    final look = _channelLook = _takeChannel();
    try {
      await look;
    } finally {
      if (identical(_channelLook, look)) _channelLook = null;
    }
  }

  Future<void> _takeChannel() async {
    try {
      final raw = await _platform.companionChannelPending();
      if (raw == null || !ref.mounted) return;
      await _platform.companionChannelPendingClear();
      if (!ref.mounted) return;
      ref.read(companionSetupProvider.notifier).took('channel');
      final beta = companionChannelBeta(raw);
      void log(bool applied, String reason) => logEvent(
        'selfupdate',
        'channel_handoff',
        {'beta': beta, 'applied': applied, 'reason': reason},
      );
      if (beta == null) return log(false, 'unreadable');
      if (_riderChoseChannel) return log(false, 'rider_chose');
      final was = state.beta;
      setBeta(beta, from: 'companion');
      log(true, 'kept');
      // Said on the dashboard: anything with adb can leave this file, and
      // beta builds are the ones a rider would want to know they are on.
      if (beta && !was) _toast('Your phone turned on beta updates');
    } catch (_) {
      // Left for the next look.
    }
  }

  /// The release the companion left, and whether the rider sent it by hand
  /// (`manual`) rather than the phone by itself.
  @visibleForTesting
  static ({OtaRelease release, bool manual})? incomingRelease(String json) {
    try {
      final m = jsonDecode(json);
      if (m is! Map) return null;
      final build = m['build'];
      final sha = m['sha256'];
      final apk = m['apk'];
      if (build is! int ||
          sha is! String ||
          sha.length < 6 ||
          apk is! String ||
          apk.isEmpty) {
        return null;
      }
      String text(String k) => m[k] is String ? m[k] as String : '';
      final notes = text('notes');
      return (
        release: OtaRelease(
          version: text('version').isEmpty ? '$build' : text('version'),
          build: build,
          sha256: sha.toLowerCase(),
          apkUrl: '',
          notes: riderNotes(notes),
          published: text('published'),
        ),
        manual: m['manual'] == true,
      );
    } on FormatException {
      return null;
    }
  }

  bool get _busy =>
      state.status == OtaStatus.downloading ||
      state.status == OtaStatus.installing;

  Future<void> _takeIncoming() async {
    String? json;
    try {
      json = await _platform.companionIncomingRelease();
    } catch (_) {
      return;
    }
    if (json == null || !ref.mounted) return;
    final sent = incomingRelease(json);
    final release = sent?.release;
    Future<void> drop(String result) async {
      logEvent('selfupdate', 'incoming', {
        'result': result,
        'build': release?.build,
      });
      await _platform.companionIncomingClear();
    }

    if (sent == null || release == null) return drop('unreadable');
    if (release.build <= _installed) return drop('obsolete');
    // The phone sends a skipped build by itself only when it read OpenDash's
    // answer before the skip; the rider's skip stands.
    if (!sent.manual && release.build == state.skippedBuild) {
      return drop('skipped');
    }
    final current = state.release;
    // Already offered, or a newer one found here: nothing to copy.
    if (state.status == OtaStatus.ready &&
        (current?.build ?? 0) >= release.build) {
      return;
    }
    if ((state.status == OtaStatus.available ||
            state.status == OtaStatus.failed) &&
        current != null &&
        current.build > release.build) {
      return drop('older');
    }
    // Android refused this one in this run: copying it in again won't change that.
    if (state.status == OtaStatus.failed && current?.build == release.build) {
      return;
    }
    final path = await _platform.companionIncomingCopy(release.build);
    if (path == null || !ref.mounted) return;
    final taken = await _takePhoneBuild(release, path);
    if (!ref.mounted || taken.result == 'busy') return;
    if (taken.result == 'rejected') {
      logEvent('selfupdate', 'incoming', {
        'result': 'rejected',
        'build': release.build,
        ...?taken.checks,
      });
      await _platform.companionIncomingClear();
      return;
    }
    // Announced by its card (`update_offer.dart`) at a stop in Park.
    logEvent('selfupdate', 'incoming', {
      'result': 'ready',
      'build': release.build,
    });
  }

  /// The same checks for every build the phone sends, through the inbox or
  /// over the local network, on OpenDash's private copy at [path]: on
  /// success it is ready, from the phone. `busy` (an install or a download
  /// started meanwhile), `rejected` with the checks, or `ready`. The file
  /// is deleted unless it is ready.
  Future<({String result, Map<String, bool>? checks})> _takePhoneBuild(
    OtaRelease release,
    String path,
  ) async {
    if (_busy) {
      await _platform.deleteFile(path);
      return (result: 'busy', checks: null);
    }
    final error = await _check(release, path);
    if (!ref.mounted) return (result: 'busy', checks: null);
    // An install may have started while the file was checked.
    if (_busy) {
      await _platform.deleteFile(path);
      return (result: 'busy', checks: null);
    }
    if (error != null) {
      await _platform.deleteFile(path);
      return (result: 'rejected', checks: error.checks);
    }
    final replaced = _path;
    _path = path;
    final unskip = state.skippedBuild == release.build;
    if (unskip) PrefsService.setInt(PrefsKeys.updateSkipped, 0);
    state = state.copyWith(
      status: OtaStatus.ready,
      release: () => release,
      progress: 100,
      error: '',
      skippedBuild: unskip ? 0 : null,
      fromPhone: true,
      background: false,
    );
    if (unskip) _publish();
    // An earlier build from the phone that this one replaces.
    if (replaced != null &&
        replaced != path &&
        replaced.contains('opendash-incoming')) {
      await _platform.deleteFile(replaced);
    }
    return (result: 'ready', checks: null);
  }

  // ---- a phone offering an update on the local network -------------------

  /// The largest build a phone on the local network may hand over.
  static const lanMaxBytes = 200 * 1024 * 1024;

  /// A build fetched from a phone, whatever came of it, is not fetched
  /// again for this long.
  static const lanRetryAfter = Duration(hours: 1);

  /// Builds fetched lately, each until its timer clears it: a timer, not
  /// the clock, which may be untrusted with no internet.
  final _lanTried = <int, Timer>{};
  bool _lanBrowsing = false;

  /// Looks for a phone offering an update (`_opendash-update._tcp`) only
  /// while automatic updates are on, the scooter is not being ridden, and
  /// it is on Wi-Fi or its hotspot is on. OpenDash opens no port and
  /// announces nothing.
  // TODO(self-update): never run end to end on the scooter. Does NSD stay
  // alive on a locked head unit overnight, on Gen 1/2 and Gen 3?
  void _lanFollow() {
    if (!ref.mounted) return;
    final v = ref.read(vehicleProvider);
    final want =
        state.auto && _notRiding(v) && (v.wifiConnected || v.hotspotOn);
    if (want == _lanBrowsing) return;
    _lanBrowsing = want;
    logEvent('selfupdate', 'lan_browse', {'on': want});
    _platform.lanUpdateBrowse(want).catchError((_) {});
  }

  /// Why the build a phone on the local network offers ([offer]: `host`,
  /// `port`, `v`, `build`, `sha`, `size`) is not fetched, or null: it must
  /// be readable, newer than this build, not skipped, of a sane size, not
  /// already ready here at that build or above, nor older than the one
  /// found here, and not tried in the last [lanRetryAfter].
  String? lanFetchHeld(Map<String, Object?> offer) {
    final build = offer['build'], size = offer['size'];
    if (offer['v'] != 1 ||
        build is! int ||
        size is! int ||
        offer['host'] is! String ||
        offer['port'] is! int ||
        offer['sha'] is! String) {
      return 'unreadable';
    }
    if (build <= _installed) return 'obsolete';
    if (build == state.skippedBuild) return 'skipped';
    if (size <= 0 || size > lanMaxBytes) return 'size';
    if (_busy) return 'busy';
    final current = state.release;
    if (state.status == OtaStatus.ready && (current?.build ?? 0) >= build) {
      return 'have';
    }
    if ((state.status == OtaStatus.available ||
            state.status == OtaStatus.failed) &&
        current != null &&
        current.build > build) {
      return 'older';
    }
    // Android refused this one in this run: fetching it again won't change that.
    if (state.status == OtaStatus.failed &&
        current?.build == build &&
        !_downloadFailed) {
      return 'refused';
    }
    if (_lanTried.containsKey(build)) return 'recent';
    return null;
  }

  Future<void> _lookLan() async {
    if (!_lanBrowsing || state.checking) return;
    List<Map<String, Object?>> offers;
    try {
      offers = await _platform.lanUpdateOffers();
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    Map<String, Object?>? best;
    for (final o in offers) {
      if (lanFetchHeld(o) != null) continue;
      if (best == null || (o['build'] as int) > (best['build'] as int)) {
        best = o;
      }
    }
    if (best != null) await _takeLan(best);
  }

  // TODO(self-update): never run end to end on the scooter, nor against the
  // companion's LAN offer.
  Future<void> _takeLan(Map<String, Object?> offer) async {
    final build = offer['build'] as int;
    _lanTried[build]?.cancel();
    _lanTried[build] = Timer(lanRetryAfter, () => _lanTried.remove(build));
    // The host is handed on, never logged.
    void log(String result, [Map<String, bool>? checks]) => logEvent(
      'selfupdate',
      'lan',
      {'result': result, 'build': build, ...?checks},
    );
    ({String path, String release})? fetched;
    try {
      fetched = await _platform.lanUpdateFetch(
        offer['host'] as String,
        offer['port'] as int,
        build,
        offer['size'] as int,
      );
    } catch (_) {
      fetched = null;
    }
    if (!ref.mounted) return;
    if (fetched == null) return log('failed');
    final release = incomingRelease(fetched.release)?.release;
    if (release == null ||
        release.build != build ||
        release.sha256 != (offer['sha'] as String).toLowerCase()) {
      await _platform.deleteFile(fetched.path);
      return log('mismatch');
    }
    final taken = await _takePhoneBuild(release, fetched.path);
    if (!ref.mounted || taken.result == 'busy') return;
    log(taken.result, taken.checks);
  }

  // ---- download and verify ----------------------------------------------

  /// On the rider's tap, on whatever link the head unit has: nothing here
  /// is Wi-Fi only (why the scooter's mobile data
  /// does not reach GitHub is a separate question). [background]: started
  /// by itself on Wi-Fi ([autoDownloadHeld]), and stopped if Wi-Fi goes.
  /// No resume: a cancelled or failed download starts again from nothing.
  /// A ride starting stops neither.
  Future<void> startDownload({bool background = false}) async {
    final release = state.release;
    if (release == null ||
        (state.status != OtaStatus.available &&
            state.status != OtaStatus.failed)) {
      return;
    }
    _downloadFailed = false;
    state = state.copyWith(
      status: OtaStatus.downloading,
      progress: 0,
      error: '',
      background: background,
    );
    final started = AnalyticsLogger.instance.monoMicros;
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(progressEvery, (_) {
      if (state.status != OtaStatus.downloading || release.size <= 0) return;
      final bytes = _platform.downloadProgress(PlatformService.selfUpdateFile);
      state = state.copyWith(
        progress: (bytes * 100 ~/ release.size).clamp(0, 99),
      );
    });
    String? path;
    try {
      path = await ref
          .read(appManagerProvider.notifier)
          .inTurn(
            () => _platform.selfUpdateDownload(
              release.apkUrl,
              cert: release.cert,
            ),
          );
    } catch (_) {
      path = null;
    }
    _progressTimer?.cancel();
    if (!ref.mounted) return;
    final ms = (AnalyticsLogger.instance.monoMicros - started) ~/ 1000;
    // Cancelled while it ran: the screen is already back at "available".
    if (state.status != OtaStatus.downloading) {
      if (path != null) await _platform.deleteFile(path);
      return;
    }
    if (path == null) {
      logEvent('selfupdate', 'download', {
        'ok': false,
        'bytes': 0,
        'ms': ms,
        'error': 'download',
        'auto': background,
      });
      _downloadFailed = true;
      state = state.copyWith(
        status: OtaStatus.failed,
        error: 'The download did not finish',
      );
      return;
    }
    logEvent('selfupdate', 'download', {
      'ok': true,
      'bytes': release.size,
      'ms': ms,
      'error': null,
      'auto': background,
    });
    await _verify(release, path);
  }

  /// The rider's Cancel: a download by itself is not started again for
  /// this build in this run; "Download" still is.
  void cancelDownload() {
    if (state.status != OtaStatus.downloading) return;
    _cancelledBuild = state.release?.build ?? 0;
    _stopDownload();
  }

  void _stopDownload() {
    if (state.status != OtaStatus.downloading) return;
    _progressTimer?.cancel();
    _platform.cancelDownload(PlatformService.selfUpdateFile);
    state = state.copyWith(status: OtaStatus.available, progress: 0);
  }

  /// The checksum the release gives, then what Android reads from the file:
  /// OpenDash's own package, the release's build (which must be newer than
  /// this one), and the certificate this build is signed with. One failure
  /// deletes the file.
  /// The checks every update file goes through, wherever it came from; null
  /// when it passes.
  Future<({String text, Map<String, bool> checks})?> _check(
    OtaRelease release,
    String path,
  ) async {
    final sum = await _platform.fileSha256(path);
    final info = await _platform.apkInfo(path);
    final own = await _platform.installedInfo(ownPackage);
    final sha = sum != null && sum.toLowerCase() == release.sha256;
    final pkg = info?.package == ownPackage;
    final build =
        info != null &&
        info.versionCode == release.build &&
        info.versionCode > _installed;
    final sig =
        info?.signer != null &&
        own?.signer != null &&
        info!.signer == own!.signer;
    final checks = {'sha': sha, 'pkg': pkg, 'build': build, 'sig': sig};
    if (sha && pkg && build && sig) return null;
    return (
      checks: checks,
      text: !sha
          ? 'The download does not match the release'
          : !pkg
          ? 'The file is not OpenDash'
          : !build
          ? 'The file is not the version the release names'
          : 'The file is not signed by OpenDash\'s key',
    );
  }

  Future<void> _verify(OtaRelease release, String path) async {
    final error = await _check(release, path);
    if (!ref.mounted) return;
    logEvent(
      'selfupdate',
      'verify',
      error?.checks ??
          const {'sha': true, 'pkg': true, 'build': true, 'sig': true},
    );
    if (error == null) {
      _path = path;
      state = state.copyWith(
        status: OtaStatus.ready,
        progress: 100,
        fromPhone: false,
      );
      return;
    }
    // A file that came through damaged may come through whole next time;
    // one signed by another key or of another package will not.
    _downloadFailed = error.checks['sha'] == false;
    await _platform.deleteFile(path);
    if (!ref.mounted) return;
    _path = null;
    state = state.copyWith(
      status: OtaStatus.failed,
      progress: 0,
      error: error.text,
    );
  }

  // ---- install -----------------------------------------------------------

  /// Why "Install" may not go ahead now, or null: unlocked, in Park, proven
  /// stopped, no hyper or boost charge, no call, OpenDash's own screen in
  /// front.
  String? installRefusal() {
    final v = ref.read(vehicleProvider);
    if (v.locked) return 'locked';
    if (ref.read(ridingLockoutProvider)) return 'riding';
    if (!v.provenStopped) {
      return v.speed > 0 ? 'moving' : (v.speedUntrustedReason ?? 'untrusted');
    }
    if (v.vehicleState != VehicleState.parked) return 'not_parked';
    if (v.hyperCharging) return 'fast_charging';
    if (v.callActive) return 'call';
    if (!ref.read(ownScreenVisibleProvider)) return noPromptSurfaceReason;
    return null;
  }

  static String refusalText(String reason) => switch (reason) {
    'locked' => 'Unlock the scooter first',
    'not_parked' => 'Put the scooter in Park first',
    'moving' || 'riding' => 'Stop and park before installing',
    'fast_charging' => 'Wait for the fast charge to finish',
    'call' => 'Finish the call first',
    _ => 'Can\'t confirm the scooter is stopped',
  };

  /// "Install": the conditions, the passcode, the "Install apps" access,
  /// then Android's installer.
  void startInstall() {
    final release = state.release;
    final path = _path;
    if (state.status != OtaStatus.ready || release == null || path == null) {
      return;
    }
    final refusal = installRefusal();
    if (refusal != null) {
      logEvent('selfupdate', 'refused', {'reason': refusal});
      _toast(refusalText(refusal), warning: true);
      return;
    }
    ref
        .read(passcodeGateProvider.notifier)
        .request(
          purpose: 'Enter passcode to install the update',
          onSuccess: () => ref
              .read(accessProvider.notifier)
              .ask(
                title: 'Before OpenDash is updated',
                scope: 'opendash',
                accesses: const [Access.install],
                required: const {Access.install},
                then: () => _handOver(release, path),
              ),
        );
  }

  Future<void> _handOver(OtaRelease release, String path) async {
    // The scooter may have set off while the passcode was typed.
    final refusal = installRefusal();
    if (refusal != null) {
      logEvent('selfupdate', 'refused', {'reason': refusal});
      _toast(refusalText(refusal), warning: true);
      return;
    }
    // Only a helper the rider already has, and has not switched off for
    // good, is updated along with OpenDash. One they never added or turned
    // down is offered by itself after the update, never brought along.
    final helper = ref.read(helperStatusProvider);
    final withHelper =
        helper.installed >= 0 &&
        !PrefsService.getBool(PrefsKeys.helperRefused, false);
    // OpenDash Link is a part of OpenDash too: one that is downloaded and
    // checked (`link_update.dart`) goes in the same confirmation, where
    // Android can install the two together; otherwise its own card follows.
    final parts = readyParts(ref);
    logEvent('selfupdate', 'install_start', {
      'from': _installed,
      'to': release.build,
      'helper': withHelper,
      'link': parts.containsKey(linkEnginePackage),
      if (parts.keys.any((p) => p != linkEnginePackage)) 'parts': parts.length,
    });
    await AnalyticsLogger.instance.flush();
    state = state.copyWith(
      status: OtaStatus.installing,
      pendingBuild: release.build,
    );
    final error = await _platform.selfUpdateInstall(
      path,
      release.build,
      withHelper: withHelper,
      parts: parts,
    );
    if (!ref.mounted) return;
    if (error == null) {
      // Android's confirmation normally takes the screen, and coming back
      // from it is what reads the answer. If it never came up (the
      // installer failed first), nothing would: so the answer is also
      // looked for while this screen stays in front.
      _answerTimer?.cancel();
      _answerTimer = Timer.periodic(answerEvery, (_) {
        if (state.status != OtaStatus.installing) {
          _answerTimer?.cancel();
        } else if (ref.read(ownScreenVisibleProvider)) {
          _installerAnswer();
        }
      });
      return;
    }
    logEvent('selfupdate', 'install_result', {
      'status': 'refused',
      'message': error,
    });
    await _platform.updateRecordClear();
    if (!ref.mounted) return;
    state = state.copyWith(
      status: OtaStatus.failed,
      pendingBuild: 0,
      error: 'Android did not take the update',
    );
  }

  /// The installer has answered and this build is still the one running.
  Future<void> _installerAnswer() async {
    final record = _platform.updateRecord();
    if (!ref.mounted || state.status != OtaStatus.installing) return;
    final status = record['status'];
    if (status == null) return;
    _answerTimer?.cancel();
    logEvent('selfupdate', 'install_result', {
      'status': status,
      'message': record['message'],
    });
    await _platform.updateRecordClear();
    if (!ref.mounted) return;
    final cancelled = status == installerAborted;
    state = state.copyWith(
      status: cancelled ? OtaStatus.ready : OtaStatus.failed,
      pendingBuild: 0,
      error: cancelled ? '' : 'Android could not install the update',
    );
    if (cancelled) _toast('Update not installed');
  }

  /// "Try again" after a failure: back to the release as it was found.
  void retry() {
    if (state.status != OtaStatus.failed) return;
    state = state.copyWith(status: OtaStatus.available, error: '', progress: 0);
  }
}

final otaScreenOpenProvider = NotifierProvider<OtaScreenOpen, bool>(
  OtaScreenOpen.new,
);

/// Same overlay rules as settings, except nothing closes the screen while
/// the update is with Android's installer.
class OtaScreenOpen extends Notifier<bool> {
  @override
  bool build() {
    autoCloseOverlay(ref, close);
    return false;
  }

  bool get _installing => ref.read(otaProvider).status == OtaStatus.installing;

  bool _helperFirst = false;
  bool get helperFirst => _helperFirst;

  bool _firmwareFirst = false;
  bool get firmwareFirst => _firmwareFirst;

  void open({bool helperFirst = false, bool firmwareFirst = false}) {
    final v = ref.read(vehicleProvider);
    if (ref.read(ridingLockoutProvider) || v.locked) return;
    closeAllOverlays(ref, self: otaScreenOpenProvider, keepSettings: true);
    _helperFirst = helperFirst;
    _firmwareFirst = firmwareFirst;
    state = true;
    ref.read(firmwareProvider.notifier).screenOpened();
    ref.read(otaProvider.notifier).markSeen();
  }

  void close() {
    if (_installing) return;
    if (state) ref.read(firmwareProvider.notifier).screenClosed();
    state = false;
  }
}

/// The channel in the companion's `channel-pending.json`
/// (`{"v":1,"beta":<bool>}`), or null for anything else.
bool? companionChannelBeta(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  return json is Map && json['v'] == 1 && json['beta'] is bool
      ? json['beta'] as bool
      : null;
}
