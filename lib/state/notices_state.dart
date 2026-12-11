import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../models/app_catalog.dart' show AppSection;
import '../models/catalog_format.dart';
import '../models/release_notes.dart' show compareVersions;
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'apps_state.dart';
import 'catalog_state.dart';
import 'flagged_prompt.dart' show flaggedPromptAnsweredProvider, flaggedPromptPendingProvider;
import 'ota_state.dart';
import 'outside_apps.dart';
import 'prompt_turn.dart';
import 'qr_card.dart';
import 'remove_apps.dart';
import 'scooter_capabilities.dart';
import 'screen_state.dart';
import 'usage_ping.dart' show generationFor, hardwareFacts;
import 'whats_new.dart' show homeCalmProvider;

/// Whether [n] is for this OpenDash ([version], [beta] channel), this
/// scooter ([generation] '1'..'3' or '' unknown, [moveOs] or null unknown)
/// and this moment ([now], null while the clock cannot be trusted). A
/// notice aimed at a generation or a MoveOS is not shown until the scooter
/// is known, and one with dates not until the clock is.
bool noticeApplies(
  CatalogNotice n, {
  required String version,
  required bool beta,
  required String generation,
  required int? moveOs,
  required DateTime? now,
}) {
  if (n.minVersion != null && compareVersions(version, n.minVersion!) < 0) return false;
  if (n.maxVersion != null && compareVersions(version, n.maxVersion!) > 0) return false;
  if (n.fixedIn != null && compareVersions(version, n.fixedIn!) >= 0) return false;
  if (n.channels != null && !n.channels!.contains(beta ? 'beta' : 'stable')) return false;
  if (n.generations != null && !n.generations!.contains(int.tryParse(generation))) return false;
  if (n.moveos != null && (moveOs == null || !n.moveos!.contains(moveOs))) return false;
  if (n.from != null || n.until != null) {
    if (now == null) return false;
    if (n.from != null && now.isBefore(n.from!)) return false;
    if (n.until != null && !now.isBefore(n.until!)) return false;
  }
  return true;
}

/// The notices to show, in turn: those that [applies], not answered for
/// good ([seen], `once`) nor during this stop ([away]); highest kind first
/// (`kNoticeKinds`), then the newest (later in the file).
List<CatalogNotice> noticeQueue(
  Iterable<CatalogNotice> all, {
  required bool Function(CatalogNotice) applies,
  Set<String> seen = const {},
  Set<String> away = const {},
}) =>
    [
      for (final n in all)
        if (!(n.once && seen.contains(n.id)) && !away.contains(n.id) && applies(n)) n,
    ]..sort((a, b) => a.rank != b.rank ? a.rank.compareTo(b.rank) : b.order.compareTo(a.order));

/// The OpenDash version notices are judged against. Tests override it.
final noticeVersionProvider = Provider<String>((_) => appVersion);

/// The time for a notice's dates, to the minute; null while
/// [TrustedClock.trusted] is false. Looked at every [every].
final noticeNowProvider = NotifierProvider<NoticeNow, DateTime?>(NoticeNow.new);

class NoticeNow extends Notifier<DateTime?> {
  static const every = Duration(seconds: 30);

  @override
  DateTime? build() {
    final timer = Timer.periodic(every, (_) {
      final next = _now();
      if (next != state) state = next;
    });
    ref.onDispose(timer.cancel);
    return _now();
  }

  static DateTime? _now() {
    if (!TrustedClock.trusted) return null;
    final t = TrustedClock.now();
    return DateTime(t.year, t.month, t.day, t.hour, t.minute);
  }
}

/// The scooter as notices aim at it: its generation as the usage ping
/// tells it ('' unknown), and its MoveOS by the stock profile (null unknown).
final noticeScooterProvider = Provider<({String generation, int? moveOs})>((ref) {
  final software = ref.watch(scooterCapabilitiesProvider.select((c) => c.software));
  final type = ref.watch(vehicleProvider.select((v) => v.vehicleType));
  if (software == null) return (generation: '', moveOs: null);
  final device = ref.read(platformServiceProvider).deviceInfo();
  return (
    generation: generationFor(software, android: device['release'] ?? '', screen: hardwareFacts(device)['screen'] ?? '', vehicleType: type),
    moveOs: StockProfile.of(software).moveOs,
  );
});

/// The `flagged` ids of the apps on the head unit an `ifFlagged` notice may
/// be about: every warned app the rider has not chosen to keep. Null until
/// Android has listed the apps once, when no such notice applies.
final noticeFlaggedProvider = Provider<Set<String>?>((ref) {
  // As one sorted line, so a read of the same apps notifies nobody.
  final ids = ref.watch(_flaggedIdsProvider);
  return ids == null ? null : {...ids.split(',').where((id) => id.isNotEmpty)};
});

final _flaggedIdsProvider = Provider<String?>((ref) {
  final outside = ref.watch(outsideAppsProvider);
  ref.watch(keptAppsProvider);
  if (!ref.read(outsideAppsProvider.notifier).listed) return null;
  final kept = ref.read(keptAppsProvider.notifier);
  return ({for (final w in outside.warned) if (!kept.kept(w)) w.id}.toList()..sort()).join(',');
});

/// Whether `ifFlagged` notice [n] is for this head unit now: the app it
/// names is here ([flagged], null while unknown) and no prompt of the
/// app's own ("Remove this app?", `flagged_prompt.dart`) is pending or was
/// answered for it, Keep it included.
bool flaggedNoticeApplies(CatalogNotice n, Set<String>? flagged, {Set<String> pending = const {}, Set<String> answered = const {}}) {
  final id = n.ifFlagged;
  if (id == null) return true;
  return flagged != null && flagged.contains(id) && !pending.contains(id) && !answered.contains(id);
}

/// The handled ids worth telling the companion: `once` notices [seen] that
/// are shown on both surfaces, sorted, so the file is rewritten only when
/// the set changes.
List<String> handledForPhone(Iterable<CatalogNotice> all, Set<String> seen) =>
    [for (final n in all) if (n.once && n.onDash && n.onPhone && seen.contains(n.id)) n.id]..sort();

/// The ids in the companion's `notices-pending.json`
/// (`{"v":1,"handled":["id",...]}`); empty for anything else. The inbox is
/// writable from an adb shell, so nothing but well-formed ids is read, and
/// at most [NoticesNotifier.keep].
List<String> companionHandledIds(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  if (json is! Map || json['v'] != 1 || json['handled'] is! List) return const [];
  final id = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
  return [
    for (final v in (json['handled'] as List).take(NoticesNotifier.keep))
      if (v is String && id.hasMatch(v)) v,
  ];
}

class NoticesState {
  const NoticesState({this.seen = const {}, this.away = const {}, this.answered = false});

  /// `once` notices answered, kept on the head unit ([PrefsKeys.noticesSeen]).
  final Set<String> seen;

  /// `untilVersion` notices answered during this stop.
  final Set<String> away;

  /// One notice was answered during this stop: the rest wait for the next.
  final bool answered;
}

final noticesProvider = NotifierProvider<NoticesNotifier, NoticesState>(NoticesNotifier.new);

class NoticesNotifier extends Notifier<NoticesState> {
  /// Answered ids kept; the oldest go first past this.
  static const keep = 200;

  @override
  NoticesState build() {
    ref.listen(vehicleProvider.select((v) => !v.locked && v.vehicleState == VehicleState.parked), (_, parked) {
      if (!parked && (state.away.isNotEmpty || state.answered)) state = NoticesState(seen: state.seen, away: const {});
    });
    // Changed after the providers have settled, never while they rebuild.
    ref.listen(noticeFlaggedProvider, (_, flagged) => Future.microtask(() => _forgetGone(flagged)));
    ref.listen(flaggedPromptAnsweredProvider, (_, ids) => Future.microtask(() => _handledByPrompt(ids)), fireImmediately: true);
    ref.listen(catalogNoticesProvider, (_, _) => _publish());
    Future.microtask(_publish);
    return NoticesState(seen: _stored());
  }

  /// What was last written for the companion, so an unchanged set is never
  /// written again (the head unit's eMMC wears by what is written).
  String? _published;

  void _publish() {
    if (!ref.mounted) return;
    final json = jsonEncode({'v': 1, 'handled': handledForPhone(ref.read(catalogNoticesProvider), state.seen)});
    if (json == _published) return;
    _published = json;
    // Kotlin compares with the file too, so a start writes nothing new.
    ref.read(platformServiceProvider).companionNoticesHandledPublish(json).catchError((_) {});
  }

  void _keep(List<String> seen, {Set<String>? away, bool? answered}) {
    final kept = seen.length > keep ? seen.sublist(seen.length - keep) : seen;
    PrefsService.setString(PrefsKeys.noticesSeen, jsonEncode(kept));
    state = NoticesState(seen: kept.toSet(), away: away ?? state.away, answered: answered ?? state.answered);
    _publish();
  }

  /// An `ifFlagged` notice is handled only while its app is here: once
  /// Android lists the head unit without it, it is forgotten, so the app
  /// coming back brings the notice once more.
  void _forgetGone(Set<String>? flagged) {
    if (flagged == null || !ref.mounted) return;
    final gone = {
      for (final n in ref.read(catalogNoticesProvider))
        if (n.ifFlagged != null && !flagged.contains(n.ifFlagged) && state.seen.contains(n.id)) n.id,
    };
    if (gone.isEmpty) return;
    for (final id in gone) {
      logEvent('notices', 'forgotten', {'id': id, 'surface': 'dash', 'why': 'app_gone'});
    }
    _keep([...state.seen.where((s) => !gone.contains(s))]);
  }

  /// The rider answered the app's own prompt: its `ifFlagged` notices are handled.
  void _handledByPrompt(Set<String> flaggedIds) {
    if (!ref.mounted) return;
    final ids = [
      for (final n in ref.read(catalogNoticesProvider))
        if (n.once && n.onDash && n.ifFlagged != null && flaggedIds.contains(n.ifFlagged) && !state.seen.contains(n.id)) n.id,
    ];
    if (ids.isEmpty) return;
    for (final id in ids) {
      logEvent('notices', 'handled', {'id': id, 'surface': 'dash', 'via': 'flagged_prompt'});
    }
    _keep([...state.seen, ...ids]);
  }

  /// The ids the companion left as handled on the phone: taken as answered
  /// here, so the rider is not asked twice. Looked at with the rest of the
  /// inbox (`OtaNotifier.checkIncoming`).
  Future<void> takeCompanion() async {
    if (_taking) return;
    _taking = true;
    try {
      final platform = ref.read(platformServiceProvider);
      final raw = await platform.companionNoticesPending();
      if (raw == null || !ref.mounted) return;
      await platform.companionNoticesPendingClear();
      if (!ref.mounted) return;
      // The inbox is writable from any adb shell: a critical notice is
      // answered on the dashboard itself, even when the phone showed it too.
      final critical = {
        for (final n in ref.read(catalogNoticesProvider))
          if (n.kind == 'critical') n.id,
      };
      final handed = companionHandledIds(raw).where((id) => !state.seen.contains(id));
      final ids = handed.where((id) => !critical.contains(id)).toList();
      logEvent('notices', 'imported', {
        'surface': 'phone',
        'count': ids.length,
        if (ids.length < handed.length) 'kept_critical': handed.length - ids.length,
      });
      if (ids.isNotEmpty) _keep([...state.seen, ...ids]);
    } catch (_) {
      // Left for the next look.
    } finally {
      _taking = false;
    }
  }

  bool _taking = false;

  static Set<String> _stored() {
    try {
      final v = jsonDecode(PrefsService.getString(PrefsKeys.noticesSeen, '[]'));
      return {if (v is List) ...v.whereType<String>()};
    } on FormatException {
      return {};
    }
  }

  void _answered(CatalogNotice n) {
    if (n.once) {
      _keep([...state.seen.where((s) => s != n.id), n.id], answered: true);
    } else {
      state = NoticesState(seen: state.seen, away: {...state.away, n.id}, answered: true);
    }
  }

  void dismiss(CatalogNotice n) {
    logEvent('notices', 'dismissed', {'id': n.id, 'surface': 'dash'});
    _answered(n);
  }

  /// The notice's button: Updates (checked now unless an update is already
  /// found), or the address as a QR code.
  void act(CatalogNotice n) {
    final a = n.action;
    if (a == null) return;
    logEvent('notices', 'action', {'id': n.id, 'type': a.type, 'surface': 'dash'});
    _answered(n);
    switch (a.type) {
      case 'update':
        ref.read(otaScreenOpenProvider.notifier).open();
        if (ref.read(otaProvider).release == null) ref.read(otaProvider.notifier).check();
      case 'review':
        _review(n.ifFlagged!);
      case 'link':
        final url = a.url!;
        final u = Uri.parse(url);
        ref.read(qrCardProvider.notifier).show(
              QrCard(
                id: 'notice',
                title: n.title,
                caption: 'Scan with your phone to open this link. It is from the OpenDash project, in the notice you just read.',
                url: url,
                shown: '${u.host}${u.path == '/' ? '' : u.path}',
              ),
              from: 'notice',
            );
    }
  }

  /// Apps, on its warned apps, with Review and remove open and the app the
  /// notice is about ticked. Removing still goes through Android's own
  /// "Uninstall?", one app at a time.
  void _review(String flaggedId) {
    ref.read(appLauncherOpenProvider.notifier).open();
    if (!ref.read(appLauncherOpenProvider)) return;
    ref.read(appsSectionProvider.notifier).set(AppSection.warned);
    ref.read(removeAppsProvider.notifier).openReview(focus: flaggedId);
  }
}

/// The notice that would come up now: the first of the queue, at a stop in
/// Park on our own calm home screen (`homeCalmProvider`: unlocked, proven
/// stopped, no alert, safety screen, trial, passcode or page in the way),
/// and none answered yet during this stop.
final noticeWantedProvider = Provider<CatalogNotice?>((ref) {
  if (ref.watch(screenStateProvider) != ScreenState.parked || !ref.watch(homeCalmProvider)) return null;
  final state = ref.watch(noticesProvider);
  if (state.answered) return null;
  final all = ref.watch(catalogNoticesProvider);
  if (all.isEmpty) return null;
  final version = ref.watch(noticeVersionProvider);
  final beta = ref.watch(betaChannelProvider);
  final scooter = ref.watch(noticeScooterProvider);
  final now = ref.watch(noticeNowProvider);
  final flagged = ref.watch(noticeFlaggedProvider);
  final pending = ref.watch(flaggedPromptPendingProvider);
  final answered = ref.watch(flaggedPromptAnsweredProvider);
  final queue = noticeQueue(
    all,
    seen: state.seen,
    away: state.away,
    applies: (n) =>
        n.onDash &&
        flaggedNoticeApplies(n, flagged, pending: pending, answered: answered) &&
        noticeApplies(n, version: version, beta: beta, generation: scooter.generation, moveOs: scooter.moveOs, now: now),
  );
  return queue.firstOrNull;
});

/// [noticeWantedProvider] on its turn (`promptTurnProvider`).
final noticeShownProvider = Provider<CatalogNotice?>((ref) {
  if (ref.watch(promptTurnProvider) != DashPrompt.notice) return null;
  return ref.watch(noticeWantedProvider);
});
