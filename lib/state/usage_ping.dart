import 'dart:async';
import 'cell_firewall_state.dart';
import 'firmware_block_state.dart';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'active_theme.dart';

import '../constants.dart';
import '../models/catalog_format.dart' show UpdateSource;
import '../models/scooter_model.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../services/prefs_service.dart';
import '../services/storage_wear.dart';
import '../services/trusted_clock.dart';
import 'catalog_state.dart' show builtInUpdateSourcesProvider;
import 'gallery_state.dart' show galleryPackSpace;
import 'pack_inbox.dart' show packStoreProvider;
import 'pack_store.dart';
import 'qr_card.dart';
import 'scooter_capabilities.dart';
import 'storage_wear_state.dart';
import 'drive_lte_state.dart';

final usagePingProvider = NotifierProvider<UsagePing, bool>(UsagePing.new);

/// Settings → Updates → "Count this install". At most once a week, one
/// request saying that an OpenDash ran that week, which version, and on
/// which scooter model and software ([usagePayload]). It carries no
/// identifier: weekly users are the rows of a week, installs the rows
/// marked `new`. On until the rider turns it off.
///
/// Each week's first ping carries a random code made for that week only
/// ([makeCode]): when OpenDash or the scooter's software changes later in
/// the week ([correctionKeys]), a correction with the same code and `new`
/// false brings the week's row up to date instead of waiting a week, at
/// most [maxCorrections] times. The code says nothing beyond "the same
/// install, this week", and is replaced when the week ends.
class UsagePing extends Notifier<bool> {
  /// The first try waits for the scooter to have said what it is. It was
  /// ten minutes, and starts again with every start of OpenDash: a rider
  /// whose rides are shorter was never counted.
  static const firstAfter = Duration(minutes: 1);

  /// Looked at again this often until the stock service has answered and
  /// the clock is set: nothing is sent while waiting, so it costs nothing.
  static const waitAfter = Duration(minutes: 1);

  /// How many [waitAfter]s a ping waits for the vehicle type.
  static const typeWaits = 5;
  int _typeWaits = 0;

  /// After a send that failed.
  static const retryAfter = Duration(minutes: 30);

  /// A head unit can stay up for days: the week is looked at again.
  static const lookAgainAfter = Duration(hours: 6);

  /// How long the companion is given between saying it is about to stage
  /// a ping and staging it, before the scooter sends its own.
  static const preparingFor = Duration(minutes: 10);

  /// The server takes as many (`server/usage`, `MAX_CORRECTIONS`).
  static const maxCorrections = 3;

  /// A fresh week code: 16 random bytes from the platform's secure source,
  /// as hex. Never from anything about the scooter or the rider.
  @visibleForTesting
  static String Function() makeCode = secureCode;

  static String secureCode() {
    final r = Random.secure();
    return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Only from a real scooter, and only once the server exists.
  @visibleForTesting
  static bool Function() sendsHere = sendsOnRelease;

  /// On a head unit, in a build that was given the address.
  static bool sendsOnRelease() => useAidlVehicle && usagePingUrl.isNotEmpty;

  Timer? _timer;
  bool _sending = false;

  PlatformService get _platform => ref.read(platformServiceProvider);

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    final on = PrefsService.getBool(PrefsKeys.usagePing, true);
    if (on) _schedule(firstAfter);
    return on;
  }

  void set(bool on) {
    if (on == state) return;
    logSettingsChange('usage_ping', state, on);
    state = on;
    PrefsService.setBool(PrefsKeys.usagePing, on);
    _timer?.cancel();
    if (on) {
      _schedule(firstAfter);
    } else {
      PrefsService.remove(PrefsKeys.usagePingWeekCode);
      unawaited(_platform.companionUsagePendingClear());
    }
  }

  /// The consent and anonymous scooter facts the companion needs to submit
  /// the first ping from the phone's network after an install.
  /// With this week's code once the clock is trusted, and the week it is
  /// for (`wcode_week`): a companion sends it only for that week.
  Map<String, Object?> companionConfig() {
    final device = ref.read(platformServiceProvider).deviceInfo();
    final week = TrustedClock.trusted ? isoWeek(TrustedClock.now()) : null;
    return {
      'wcode_week': ?week,
      'enabled': state,
      'counted': ref.read(usageCountedProvider),
      'url': usagePingUrl,
      'payload': usagePayload(
        week: '',
        isNew: true,
        v: ref.read(vehicleProvider),
        software: ref.read(scooterCapabilitiesProvider).software,
        android: device['release'] ?? '',
        theme: pingTheme(ref.read(storedThemeIdProvider), installed: ref.read(packStoreProvider)?.index() ?? const []),
        device: device,
        storage: ref.read(storageWearProvider),
        wcode: week == null ? '' : _codeFor(week),
        protection: _protection(),
      ),
    };
  }

  /// This week's code and what the server has for it: `sent`, the
  /// [correctionKeys] of the ping it counted with this code (absent until
  /// then, and for a week counted without it), and `fixes`, the corrections
  /// it has taken.
  Map<String, Object?>? _weekCode() {
    try {
      final v = jsonDecode(PrefsService.getString(PrefsKeys.usagePingWeekCode, ''));
      if (v is Map<String, Object?> && v['week'] is String && v['code'] is String) return v;
    } on FormatException {
      // Nothing stored, or damaged: a new code.
    }
    return null;
  }

  void _saveWeekCode(Map<String, Object?> v) => PrefsService.setString(PrefsKeys.usagePingWeekCode, jsonEncode(v));

  String _codeFor(String week) {
    final v = _weekCode();
    if (v != null && v['week'] == week) return v['code'] as String;
    final code = makeCode();
    _saveWeekCode({'week': week, 'code': code, 'fixes': 0});
    return code;
  }

  void _schedule(Duration after) {
    if (!sendsHere()) return;
    _timer?.cancel();
    _timer = Timer(after, () => unawaited(sendIfDue()));
  }

  /// Sends this week's ping unless it has gone; then looks again later.
  @visibleForTesting
  Future<void> sendIfDue() async {
    if (!state || _sending || !sendsHere()) return;
    // Counted only once the scooter's own service has answered: an emulator,
    // a test build or a dashboard that never reached the service is not an
    // install riding a scooter.
    // `hhmisBacked` alone is not enough: it is true from the start on any
    // Android device, a phone included. The stock service's version is read
    // from its installed package, which only a head unit has.
    final stockKnown =
        ref.read(scooterCapabilitiesProvider).software?.version.isNotEmpty ??
        false;
    if (!TrustedClock.trusted ||
        !ref.read(vehicleProvider).hhmisBacked ||
        !stockKnown) {
      _schedule(waitAfter);
      return;
    }
    // The vehicle type arrives some time after the service answers; a ping
    // sent first went without its model (53 of 461 installs to
    // 2026-11-29). Waited for, a few minutes at most: a scooter that never
    // says is still counted.
    if (ref.read(vehicleProvider).vehicleType == null && _typeWaits < typeWaits) {
      _typeWaits++;
      _schedule(waitAfter);
      return;
    }
    final week = isoWeek(TrustedClock.now());
    if (_weekCode() case final v? when v['week'] != week) {
      PrefsService.remove(PrefsKeys.usagePingWeekCode);
      // How far the link got is a week's fact too: the new week starts over.
      await _platform.linkReachClear();
      await PrefsService.remove(PrefsKeys.driveLteWeek);
      if (!ref.mounted) return;
    }
    _sending = true;
    if (PrefsService.getString(PrefsKeys.usagePingWeek, '') == week) {
      try {
        await _correctIfDue(week);
      } finally {
        _sending = false;
      }
      return;
    }
    try {
      // Turned off while the handoff was on its way: nothing of ours goes.
      if (await _takeHandoff() || !state) return;
      await _sendOwn(week);
    } finally {
      _sending = false;
    }
  }

  /// What the companion left in the inbox. True when there is nothing more
  /// to send now: the handoff settled the week, a later look is scheduled,
  /// or this notifier is gone.
  Future<bool> _takeHandoff() async {
    final pending = await _platform.companionUsagePending();
    if (!ref.mounted) return true;
    Object? value;
    try {
      value = pending == null ? null : jsonDecode(pending);
    } on FormatException {
      value = null;
    }
    if (value is Map &&
        value['preparing'] == true &&
        _preparingFresh(value['created'])) {
      _schedule(retryAfter);
      return true;
    }
    PrefsService.remove(PrefsKeys.usagePingPreparingSeen);
    if (pending == null) return false;
    final staged = stagedUsagePing(value);
    if (staged == null) {
      // Damaged, or a marker that outlived its wait: ours goes instead.
      await _platform.companionUsagePendingClear();
      return !ref.mounted;
    }
    // The staged body already carries its proof, and the server takes each
    // proof once: it goes exactly as the phone built it, so a send the
    // phone lost the answer to comes back 409 and not as a second install.
    final status = staged.accepted
        ? 204
        : await _platform.usagePingStaged(usagePingUrl, staged.body);
    if (!ref.mounted) return true;
    final ok = (status >= 200 && status < 300) || status == 409;
    logEvent('usage', 'companion_handoff', {
      'ok': ok,
      'status': status,
      'posted': !staged.accepted,
      'week': staged.week,
    });
    if (ok) {
      _countedStaged(staged);
      PrefsService.setString(PrefsKeys.usagePingWeek, staged.week);
      ref.read(usageCountedProvider.notifier).mark();
      await _platform.companionUsagePendingClear();
      if (ref.mounted) _schedule(lookAgainAfter);
      return true;
    }
    // No answer, the server's own trouble, or too many from this address:
    // the same body may still be taken later. Any other 4xx (a week the
    // server no longer takes, a body it refuses) will never be: it is
    // dropped and ours goes instead, so the marker cannot be retried for
    // ever.
    final refused =
        status >= 400 && status < 500 && status != 408 && status != 429;
    if (!refused) {
      _schedule(retryAfter);
      return true;
    }
    await _platform.companionUsagePendingClear();
    return !ref.mounted;
  }

  /// Whether a `preparing` marker still holds our own ping back: for
  /// [preparingFor] from its `created`. That is the phone's clock; when it
  /// is ahead of ours the wait is counted from our first sight of the
  /// marker instead (kept across a restart), so a phone with a fast clock
  /// is waited for as long as any other and never longer.
  bool _preparingFresh(Object? created) {
    final now = TrustedClock.now().millisecondsSinceEpoch;
    var since = created is int ? created : 0;
    if (since > now) {
      since = PrefsService.getInt(PrefsKeys.usagePingPreparingSeen, 0);
      if (since == 0) {
        since = now;
        PrefsService.setInt(PrefsKeys.usagePingPreparingSeen, now);
      }
    }
    final age = now - since;
    return age >= 0 && age < preparingFor.inMilliseconds;
  }

  /// A staged ping that carried our code for its week lets that week be
  /// corrected; our code staged for another week is dropped, never used
  /// for two.
  void _countedStaged(({String body, String week, bool accepted}) staged) {
    final v = _weekCode();
    if (v == null) return;
    Object? inner;
    try {
      inner = jsonDecode((jsonDecode(staged.body) as Map)['ping'] as String);
    } on FormatException {
      inner = null;
    }
    if (inner is! Map || inner['wcode'] != v['code']) return;
    if (v['week'] != staged.week) {
      PrefsService.remove(PrefsKeys.usagePingWeekCode);
      return;
    }
    _saveWeekCode({...v, 'sent': _facts(inner), 'fixes': 0});
  }

  Future<Map<String, Object?>?> _payload(String week, {required bool isNew, required String wcode}) async {
    final device = _platform.deviceInfo();
    // Sent before the first scheduled read: read it now.
    final storage = ref.read(storageWearProvider) ?? await StorageWearNotifier.read().catchError((_) => const StorageWear());
    if (!ref.mounted) return null;
    return usagePayload(
      week: week,
      isNew: isNew,
      v: ref.read(vehicleProvider),
      software: ref.read(scooterCapabilitiesProvider).software,
      android: device['release'] ?? '',
      theme: pingTheme(ref.read(storedThemeIdProvider), installed: ref.read(packStoreProvider)?.index() ?? const []),
      device: device,
      storage: storage,
      wcode: wcode,
      protection: _protection(),
      updSource: _updSource(),
      link: linkReachLabel(await _platform.linkReach(), enabled: PrefsService.getBool(PrefsKeys.linkEnabled, true)),
      lte: driveLteLabel(ref.read(driveLteProvider), week: PrefsService.getString(PrefsKeys.driveLteWeek, '')),
    );
  }

  /// The label for the source that last answered a check (updSourceLabel),
  /// read from the same preference the check writes.
  String _updSource() {
    String? last;
    try {
      final m = jsonDecode(PrefsService.getString(PrefsKeys.updateSource, '{}'));
      if (m is Map && m['last'] is String) last = m['last'] as String;
    } on FormatException {
      last = null;
    }
    return updSourceIn(last, ref.read(builtInUpdateSourcesProvider));
  }

  /// Only where they run (the head unit): reading them elsewhere would
  /// start nothing, but says nothing either.
  Map<String, String> _protection() =>
      protectionRead?.call() ??
      (FirmwareBlockNotifier.watching
          ? protectionFacts(ref.read(firmwareBlockProvider), ref.read(cellFirewallProvider))
          : protectionFacts(null, null));

  /// Tests: the protections as the head unit would say them.
  @visibleForTesting
  static Map<String, String> Function()? protectionRead;

  /// After this week's ping: a correction when a [correctionKeys] field has
  /// changed since, and none of them has gone blank (a model not yet
  /// reported again after a restart is waited for, never sent as '').
  Future<void> _correctIfDue(String week) async {
    final v = _weekCode();
    final sent = v?['sent'];
    final fixes = v?['fixes'] is int ? v!['fixes'] as int : maxCorrections;
    if (v == null || v['week'] != week || sent is! Map || fixes >= maxCorrections) {
      _schedule(lookAgainAfter);
      return;
    }
    final payload = await _payload(week, isNew: false, wcode: v['code'] as String);
    if (payload == null) return;
    final changed = [
      for (final k in correctionKeys)
        if (payload[k] != sent[k]) k,
    ];
    // Never to blank, nor a protection back to unknown (a restart's first
    // moments): what the first ping said stands until it is known again.
    if (changed.isEmpty || changed.any((k) => payload[k] == '' || payload[k] == 0 || payload[k] == 'unknown')) {
      _schedule(lookAgainAfter);
      return;
    }
    final status = await _platform.usagePing(usagePingUrl, jsonEncode(payload));
    if (!ref.mounted) return;
    final ok = (status >= 200 && status < 300) || status == 409;
    logEvent('usage', 'ping', {
      'ok': ok,
      'status': status,
      'week': week,
      'new': false,
      'correction': true,
      'changed': changed,
    });
    // 403: the server has taken its corrections for the week; any other
    // refusal will not change either.
    final refused = status >= 400 && status < 500 && status != 408 && status != 429;
    if (!ok && !refused) {
      _schedule(retryAfter);
      return;
    }
    _saveWeekCode({...v, 'sent': ok ? _facts(payload) : sent, 'fixes': ok ? fixes + 1 : maxCorrections});
    _schedule(lookAgainAfter);
  }

  Future<void> _sendOwn(String week) async {
    final counted = ref.read(usageCountedProvider);
    final wcode = _codeFor(week);
    final payload = await _payload(week, isNew: !counted, wcode: wcode);
    if (payload == null) return;
    final status = await _platform.usagePing(usagePingUrl, jsonEncode(payload));
    if (!ref.mounted) return;
    // 409: the server already has this proof, from a send whose answer was lost.
    final ok = (status >= 200 && status < 300) || status == 409;
    logEvent('usage', 'ping', {
      'ok': ok,
      'status': status,
      'week': week,
      'new': !counted,
    });
    if (!ok) {
      _schedule(retryAfter);
      return;
    }
    PrefsService.setString(PrefsKeys.usagePingWeek, week);
    _saveWeekCode({'week': week, 'code': wcode, 'sent': _facts(payload), 'fixes': 0});
    ref.read(usageCountedProvider.notifier).mark();
    _schedule(lookAgainAfter);
  }
}

/// What a correction is sent for: an OpenDash update, a firmware update
/// (stock service, MoveOS, Android, firmware build, security patch), or
/// the model and generation once known. Not the theme or the eMMC: they
/// change more often than releases and would use up the corrections; a
/// correction carries their current values all the same.
// The protections too: a first ping sent before the block's first check
// says unknown, and the week's row is put right once it settles.
// And how far over-the-air updates got: it only moves forward in a week
// (Wi-Fi, then mobile data failing or working), a few steps at most, and the
// step onto mobile data is the one the count is for.
// And Ola's drive-mode switch-off of mobile data: read a moment after start,
// and found on at most once or twice in a week.
const correctionKeys = ['app', 'build', 'gen', 'model', 'moveos', 'stock', 'android', 'fw', 'patch', 'fw_block', 'cell_fw', 'link', 'lte'];

/// The ping's `lte`: whether Ola's software was switching mobile data off
/// for rides on this scooter (`drive_lte_state.dart`), in one word. 'off':
/// the rider turned "Keep mobile data while riding" off. 'none': could not
/// be read. 'fixed': found on this week and turned back off. 'stuck': found
/// on and still on. 'held': not on, and set so a 12 V dip cannot turn it
/// on. 'clear': not on.
String driveLteLabel(DriveLteView v, {required String week}) {
  if (!v.on) return 'off';
  if (v.status == DriveLteStatus.unknown || v.status == DriveLteStatus.unavailable) return 'none';
  if (week == 'fixed') return 'fixed';
  if (week == 'stuck' || v.status != DriveLteStatus.clear) return 'stuck';
  return v.held ? 'held' : 'clear';
}

/// The ping's `link`: what the link reached this week when it reached
/// anything (`LinkReach.kt`: 'wifi', 'm-fail', 'm-up', 'm-udp', 'm-port',
/// 'm-tcp'), else whether it is switched on at all ('none') or not ('off').
/// Anything else from the platform is not sent.
String linkReachLabel(String reached, {required bool enabled}) {
  const known = {'wifi', 'm-fail', 'm-up', 'm-udp', 'm-port', 'm-tcp'};
  if (known.contains(reached)) return reached;
  return enabled ? 'none' : 'off';
}

Map<String, Object?> _facts(Map payload) => {for (final k in correctionKeys) k: payload[k]};

/// Whether this install has been counted once. A provider because
/// `accepts.json` repeats it to the companion, which must hear when it
/// changes (`OtaNotifier._publish`).
final usageCountedProvider = NotifierProvider<UsageCounted, bool>(
  UsageCounted.new,
);

class UsageCounted extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.usagePingCounted, false);

  void mark() {
    PrefsService.setBool(PrefsKeys.usagePingCounted, true);
    state = true;
  }
}

/// The most the server reads of one request (`server/usage`, 413 above).
const usagePingMaxBytes = 1024;

final _weekShape = RegExp(r'^\d{4}-W\d{2}$');

/// The ping the companion staged in `usage-pending.json`, or null for
/// anything that is not one. The inbox is writable from an adb shell, so
/// nothing is posted, logged or stored from it unread: `week` has the ISO
/// week's shape, and `body` is a whole request as the server takes it, no
/// longer than it reads and exactly `{"ping": <string>, "n": <integer>}`.
@visibleForTesting
({String body, String week, bool accepted})? stagedUsagePing(Object? value) {
  if (value is! Map) return null;
  final body = value['body'], week = value['week'];
  if (body is! String || week is! String) return null;
  if (!_weekShape.hasMatch(week)) return null;
  if (utf8.encode(body).length > usagePingMaxBytes) return null;
  Object? request;
  try {
    request = jsonDecode(body);
  } on FormatException {
    return null;
  }
  if (request is! Map || request.length != 2) return null;
  final n = request['n'];
  if (request['ping'] is! String || n is! int || n < 0) return null;
  return (body: body, week: week, accepted: value['accepted'] == true);
}

/// Everything the ping says. Nothing that tells one rider or scooter from
/// another: no VIN, serial, name, address, place or lasting ID of any kind.
Map<String, Object?> usagePayload({
  required String week,
  required bool isNew,
  required VehicleData v,
  StockIdentity? software,
  required String android,
  String theme = 'classic',
  Map<String, String> device = const {},
  StorageWear? storage,
  String wcode = '',
  Map<String, String> protection = const {},
  String updSource = 'none',
  String link = '',
  String lte = '',
}) {
  final known = v.hhmisBacked;
  return {
    'v': 2,
    'week': week,
    'new': isNew,
    // Which source last answered an update check (updSourceLabel): a short
    // label, never an address, to see which path reaches a release over the
    // scooter's mobile data.
    'upd_src': updSource,
    // How far over-the-air updates got this week (linkReachLabel): whether
    // they connect on the scooter's own mobile data and by which way, in one
    // word. Never an address or a network's name.
    if (link.isNotEmpty) 'link': link,
    // Whether Ola's software was switching mobile data off for rides, and
    // whether OpenDash undid it (driveLteLabel): one word.
    if (lte.isNotEmpty) 'lte': lte,
    // This install's random code for this week only (UsagePing.makeCode).
    if (wcode.isNotEmpty) 'wcode': wcode,
    'app': appVersion,
    'build': BuildInfo.number ?? 0,
    'gen': generationFor(software, android: android, screen: hardwareFacts(device)['screen'] ?? '', vehicleType: known ? v.vehicleType : null),
    'model': !known || v.vehicleType == null
        ? ''
        : ScooterModel.nameFor(v.vehicleType) ?? 'type ${v.vehicleType}',
    'moveos': known ? v.moveOsVersion : '',
    'stock': software?.version ?? '',
    'android': android,
    // The kept theme's id from the app's own list, not one on trial, never
    // its palette or accents.
    'theme': theme,
    ...hardwareFacts(device),
    ...storageFacts(storage),
    ...protection,
  };
}

/// The fields [protectionFacts] adds to the ping.
const protectionKeys = ['fw_block', 'cell_fw'];

/// A short label for the update source that last answered a check, for the
/// ping's `upd_src`: 'gh' (GitHub, the single origin), 'mirror1'/'mirror2'…
/// (the Nth Worker mirror) and 'ip1'/'ip2'… (the Nth pinned bare-IP mirror a
/// build carries — its position in the build's list, never the address),
/// 'cat' (a source the signed catalogue added), or 'none' (nothing has
/// answered yet). The same on every scooter that reaches the same source:
/// nothing tells one apart.
String updSourceLabel(String? lastUrl, {List<String> mirrorUrls = const [], List<String> ipUrls = const []}) {
  if (lastUrl == null || lastUrl.isEmpty) return 'none';
  if (lastUrl == kGitHubApi) return 'gh';
  final m = mirrorUrls.indexOf(lastUrl);
  if (m >= 0) return 'mirror${m + 1}';
  final i = ipUrls.indexOf(lastUrl);
  return i >= 0 ? 'ip${i + 1}' : 'cat';
}

/// [updSourceLabel] of [url] among the sources this build carries.
String updSourceIn(String? url, List<UpdateSource> built) => updSourceLabel(
      url,
      mirrorUrls: [for (final s in built) if (s.certSha256 == null && s.url != kGitHubApi) s.url],
      ipUrls: [for (final s in built) if (s.certSha256 != null) s.url],
    );

/// Whether the protections OpenDash keeps on hold, one word each, to see
/// that they do across generations (the owner, 2026-12-15): the firmware
/// block (locked; unlocked where the head unit cannot lock; or why not)
/// and the block on incoming mobile-data connections. '' where neither
/// runs. The same on every scooter in the same state: nothing tells one
/// apart.
Map<String, String> protectionFacts(FirmwareBlockView? fw, CellFirewallView? cell) => {
      'fw_block': fw == null
          ? ''
          : switch (fw.status) {
              FirmwareBlockStatus.blocked => fw.locked ? 'locked' : 'unlocked',
              final s => s.name,
            },
      'cell_fw': cell == null
          ? ''
          : switch (cell.status) {
              CellFirewallStatus.applied => 'on',
              CellFirewallStatus.off => 'off',
              CellFirewallStatus.unavailable || CellFirewallStatus.unreachable => 'unavailable',
              CellFirewallStatus.failed => 'failed',
              CellFirewallStatus.applying || CellFirewallStatus.unknown => 'unknown',
            },
    };

/// The fields [storageFacts] adds to the ping.
const storageKeys = ['emmc_chip', 'emmc_year', 'emmc_life', 'emmc_eol'];

/// The head unit's eMMC, as coarse as says whether scooters of one age wear
/// out alike: the chip's model (the same on every unit that has it), the
/// year it was made, its worse life estimate (1-10 tenths of the rated
/// life, 11 past it) and its spare-block level (1-3). No serial, no
/// month, nothing written since boot. '' for what is not known.
Map<String, String> storageFacts(StorageWear? w) {
  String num(int? v, int max) => v == null || v < 1 || v > max ? '' : '$v';
  final chip = w?.chip ?? '';
  final year = RegExp(r'(\d{4})$').firstMatch(w?.made ?? '')?.group(1) ?? '';
  return {
    'emmc_chip': RegExp(r'^[A-Za-z0-9]{1,12}$').hasMatch(chip) ? chip : '',
    'emmc_year': year,
    'emmc_life': num(w?.life, 11),
    'emmc_eol': num(w?.preEol, 3),
  };
}

/// The scooter's generation, as a digit, from what the head unit is; the
/// recorded build only when the head unit cannot say. A recording's name
/// is where it was recorded: one service build runs on more than one
/// generation (to 2026-11-30, 69 installs on 4.6.14 or 5.0.4 reported the
/// generation of the recording, not of the scooter). Until 2026-11-29 a
/// build nobody had recorded sent '' (53 of 461 installs: every Gen 3 on
/// 7.1.88 or 7.1.90, and the MoveOS 4.7 and 4.6.12 scooters). Gen 3 is
/// known from its own software: the Gen 3 decompile (Session 49) has all
/// its services at 7.1.x and vehicle types 24, 25 and 26, two Gen 3 rider
/// logs reported 24 and 25, and only Gen 3 runs Android 13. On Android 10
/// the panel tells Gen 1 (1280x768) from Gen 2 (800x480), as in the install
/// reports.
String generationFor(StockIdentity? software, {required String android, required String screen, int? vehicleType}) {
  final version = software?.version ?? '';
  if (version.isEmpty) return '';
  if (const {24, 25, 26}.contains(vehicleType) || version.startsWith('7.') || android == '13') return '3';
  final panel = switch (screen) {
    '1280x768' => '1',
    '800x480' => '2',
    _ => '',
  };
  return panel.isNotEmpty ? panel : generationOf(software?.name ?? '').replaceFirst('Gen ', '');
}

/// The fields [hardwareFacts] adds to the ping.
const hardwareKeys = [
  'screen',
  'density',
  'density_default',
  'maker',
  'device',
  'board',
  'soc',
  'abi',
  'ram_gb',
  'fw',
  'patch',
];

/// The head unit's hardware and firmware, as the Android build reports it:
/// the same on every unit of one model and firmware, so a different panel,
/// board or firmware can be told apart and nothing else. No serial, MAC or
/// any other per-unit value is read. Each is kept to what the server takes
/// (letters, digits, space and `_ . ( ) + -`, at most 40, the firmware
/// build 80), so an odd build name can't get the whole ping refused.
/// Unknown is ''.
Map<String, String> hardwareFacts(Map<String, String> device) {
  String clean(String? v, [int max = 40]) {
    final s = (v ?? '').replaceAll(RegExp(r'[^\w .()+-]'), '_');
    return s.length > max ? s.substring(0, max) : s;
  }

  // The panel, long side first: Android reports it the way up it is held.
  String screen(String? v) {
    final m = RegExp(r'^(\d+)x(\d+)$').firstMatch(v ?? '');
    if (m == null) return clean(v);
    final a = int.parse(m[1]!), b = int.parse(m[2]!);
    return a >= b ? '${a}x$b' : '${b}x$a';
  }

  final ramMb = int.tryParse(device['ram_mb'] ?? '');
  return {
    'screen': screen(device['screen_px']),
    'density': clean(device['density']),
    'density_default': clean(device['density_default']),
    'maker': clean(device['manufacturer']),
    'device': clean(device['model']),
    'board': clean(device['board']),
    'soc': clean(device['hardware']),
    'abi': clean((device['abis'] ?? '').split(',').first),
    // Rounded: the exact figure differs a little from unit to unit.
    'ram_gb': ramMb == null ? '' : '${(ramMb / 1024).round()}',
    // Firmware names run long, and the end is the most specific part.
    'fw': clean(device['build_id'], 80),
    'patch': clean(device['security_patch']),
  };
}

/// The ISO 8601 week of [t]'s date, as `2026-W48`.
String isoWeek(DateTime t) {
  final day = DateTime.utc(t.year, t.month, t.day);
  final thursday = day.add(Duration(days: DateTime.thursday - day.weekday));
  final week = thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
}

/// A pack's id is the rider's business: the ping says only that it is one,
/// unless it is the gallery's, proven when it was installed (its hash was in
/// a gallery index OpenDash verified, `StoredPack.gallery`): then its plain
/// id, which is public. Never a source or a rider's own id.
String pingTheme(String id, {Iterable<StoredPack> installed = const []}) {
  if (!id.startsWith('pack:')) return id;
  final p = installed.where((p) => p.storedId == id).firstOrNull;
  if (p == null || !p.gallery || !id.startsWith('pack:$galleryPackSpace/')) return 'pack';
  final plain = id.substring(id.indexOf('/') + 1);
  return RegExp(r'^[a-z][a-z0-9-]{0,23}$').hasMatch(plain) ? plain : 'pack';
}
