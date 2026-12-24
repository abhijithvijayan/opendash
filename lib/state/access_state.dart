import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/mock_platform_service.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
import '../services/trusted_clock.dart';
import 'apps_state.dart';
import 'helper_status.dart';
import 'prompt_surface.dart';
import 'prompt_turn.dart';
import 'riding_lockout.dart';
import 'toast_state.dart';

/// What OpenDash asks Android for, beyond what an install gives it.
enum Access {
  overlay(
    'Show over other apps',
    'The bar OpenDash keeps over another app: speed, alerts and the way back. Apps cannot be opened without it.',
  ),
  install('Install apps', 'Lets Apps install and update the apps you choose.'),
  music(
    'Music and turns on the dashboard',
    'Shows what the phone is playing, and the next turn from Google Maps, Waze or another maps app on the scooter.',
  ),
  front('Which app is in front', 'Offers the way back when an app opens a page of its own, such as a settings screen.'),
  home('Home app', 'OpenDash comes up by itself when the scooter starts.'),
  back(
    'Back button on the island',
    'The head unit has no Back button: this puts one on the island, to go back a page inside another app. Android lists it under Accessibility.',
  ),
  hotspot(
    'Hotspot switch',
    "Lets the hotspot icon switch the scooter's hotspot on and off. Android lists it as Modify system settings.",
  ),
  helper(
    'Dashboard and Back over every app',
    'Reopens the dashboard if it stops. A small app that comes with OpenDash, under Accessibility.',
  );

  const Access(this.label, this.why);

  final String label;
  final String why;
}

/// A list of accesses put to the rider, and what waits on the answer.
class AccessRequest {
  const AccessRequest({
    required this.title,
    required this.accesses,
    required this.required,
    required this.scope,
    this.then,
    this.startOff = const {},
  });
  final String title;

  /// Whose prompt this is: the app's id, for one put up before an app.
  final String scope;
  final List<Access> accesses;

  /// Optional ones the rider switched off before, in a prompt like this
  /// one: shown, but off, so the choice is remembered and can be changed.
  final Set<Access> startOff;

  /// Without these, [then] does not run.
  final Set<Access> required;
  final void Function()? then;
}

class AccessView {
  const AccessView({this.granted = const {}, this.request, this.busy = false, this.failed = const {}, this.helperInstall});

  /// What came of the last install of the helper in the prompt that is up,
  /// for its caption.
  final HelperInstall? helperInstall;

  /// Asked for in this prompt and still off: the command service did not
  /// grant them, and each gets the link to Android's own page.
  final Set<Access> failed;

  /// What Android has said; an access it has not answered for is absent.
  final Map<Access, bool> granted;
  final AccessRequest? request;
  final bool busy;

  bool has(Access a) => granted[a] ?? false;

  /// Known to be off.
  List<Access> get missing => [for (final a in Access.values) if (granted[a] == false) a];

  AccessView copyWith({
    Map<Access, bool>? granted,
    AccessRequest? Function()? request,
    bool? busy,
    Set<Access>? failed,
    HelperInstall? Function()? helperInstall,
  }) =>
      AccessView(
        granted: granted ?? this.granted,
        request: request != null ? request() : this.request,
        busy: busy ?? this.busy,
        failed: failed ?? this.failed,
        helperInstall: helperInstall != null ? helperInstall() : request != null ? null : this.helperInstall,
      );
}

final accessProvider = NotifierProvider<AccessNotifier, AccessView>(AccessNotifier.new);

/// OpenDash's Android accesses in one place: what is granted, and one
/// prompt that lists what a flow needs before the flow starts, so the rider
/// is not sent back for a permission half way through setting up CarPlay.
/// It is put up once after an install (everything),
/// before an install or a launch from Apps (what that app needs), and from
/// Apps and Settings on request.
///
/// "Allow" first asks the head unit's command service to switch each one
/// on; what that does not grant gets a button to Android's own page. A
/// grant is believed only once Android reports it.
class AccessNotifier extends Notifier<AccessView> {
  /// Off for the test suite (`test/flutter_test_config.dart`): the platform
  /// reads answer "no" there, and every widget test would open on the
  /// set-up prompt. They used to stay unanswered, which hid it.
  static bool debugAskAfterUnlock = true;

  bool _welcomeAsked = false;
  bool _homeAsked = false;
  bool _backAsked = false;
  bool _helperAsked = false;
  final Set<Access> _repaired = {};
  final Set<Access> _repairing = {};

  /// Waits on the helper in progress ([_awaitHelper]), ended when this goes.
  final List<void Function()> _waits = [];
  static const repairSettles = Duration(seconds: 5);
  bool? _backWanted;
  static const backOffScope = 'back-off';

  /// The rider had the island's Back on. Kept, because Android switches the
  /// service off whenever OpenDash is force-stopped: the companion app does
  /// that to restart it, install, hand over a theme and pull a report.
  bool get backWanted => _backWanted ??= PrefsService.getBool(PrefsKeys.islandBackWanted, false);
  void _setBackWanted(bool on) {
    if (backWanted == on) return;
    _backWanted = on;
    on ? PrefsService.setBool(PrefsKeys.islandBackWanted, true) : PrefsService.remove(PrefsKeys.islandBackWanted);
    logEvent('access', 'back_wanted', {'on': on});
  }

  @override
  AccessView build() {
    ref.onDispose(() {
      for (final f in [..._waits]) {
        f();
      }
    });
    ref.listen(vehicleProvider.select((v) => (v.locked, v.vehicleState)), (_, _) => _afterUnlock());
    ref.listen(ridingLockoutProvider, (_, moving) {
      if (moving) {
        _close('riding');
      } else {
        _afterUnlock();
      }
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) _close('locked');
    });
    // Back from one of Android's pages: what was granted there counts.
    // Back on our own screen with nothing up: what waited for it is asked.
    ref.listen(ownScreenVisibleProvider, (_, shown) {
      if (!shown) return;
      if (state.request != null) {
        refresh().then((_) {
          if (ref.mounted && !state.busy) _finishIfDone();
        });
      } else {
        _afterUnlock();
      }
    });
    // Kotlin reports the helper after the first frame, after an update too:
    // it is offered then, not at the next unlock.
    ref.listen(helperStatusProvider, (_, _) {
      Future.microtask(() async {
        await refresh();
        if (!ref.mounted) return;
        if (state.request == null) {
          _afterUnlock();
        } else if (!state.busy) {
          _finishIfDone();
        }
      });
    });
    // Asked once the prompt ahead of it (the terms) is answered.
    ref.listen(promptHeldProvider(DashPrompt.access), (_, held) {
      if (!held) _afterUnlock();
    });
    Future.microtask(() async {
      await refresh();
      if (!ref.mounted) return;
      _afterUnlock();
    });
    return const AccessView();
  }

  PlatformService get _platform => ref.read(platformServiceProvider);

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final p = _platform;
    final next = <Access, bool>{};
    for (final (a, read) in <(Access, bool Function())>[
      (Access.overlay, p.canDrawOverlays),
      (Access.install, p.canInstallApks),
      (Access.music, p.hasNotificationAccess),
      (Access.front, p.hasUsageAccess),
      (Access.home, p.isDefaultHome),
      (Access.back, p.hasIslandBack),
      (Access.hotspot, p.canWriteSettings),
      (Access.helper, () => ref.read(helperStatusProvider).ready),
    ]) {
      try {
        next[a] = read();
      } catch (_) {}
    }
    // A build that carries the helper does not need the island's own Back
    // service: the helper's Back is that button. One accessibility service
    // for the rider to switch on, not two.
    if (ref.read(helperStatusProvider).carried) next[Access.back] = true;
    state = state.copyWith(granted: next);
    if (next[Access.back] == true && !ref.read(helperStatusProvider).carried) _setBackWanted(true);
    if (next[Access.helper] == true && ref.read(helperStatusProvider).carried && !PrefsService.getBool(PrefsKeys.helperWanted, false)) {
      PrefsService.setBool(PrefsKeys.helperWanted, true);
      _clearHelperDeclined();
    }
  }

  static void _clearHelperDeclined() {
    for (final k in [PrefsKeys.helperDeclinedVersion, PrefsKeys.helperDeclinedAt, PrefsKeys.helperRefused]) {
      PrefsService.remove(k);
    }
  }

  static String _declinedKey(Access a) => '${PrefsKeys.accessDeclined}.${a.name}';

  /// Switched off, with Continue, in a prompt put up before an app: the
  /// rider saw what it is for there and said no. It is not a reason for
  /// that prompt again, and it shows there switched off.
  ///
  /// Only that counts. Once the rider switched everything off in
  /// the set-up prompt, then backed out of CarPlay's with "Not now"; both
  /// used to count as "no" for good, so CarPlay then installed without a
  /// word about its music access. The set-up and review prompts list
  /// everything at once, out of context, and "Not now" decides nothing.
  final Set<Access> _declinedNow = {};
  bool _declined(Access a) => _declinedNow.contains(a) || PrefsService.getBool(_declinedKey(a), false);
  void _setDeclined(Access a, bool on) {
    on ? _declinedNow.add(a) : _declinedNow.remove(a);
    on ? PrefsService.setBool(_declinedKey(a), true) : PrefsService.remove(_declinedKey(a));
  }

  /// Left off with "Not now" where the app could go ahead without them:
  /// not asked for again before that app until OpenDash next starts.
  ///
  /// Per app, not for all of them. Once the rider said "Not now"
  /// to the music access before Android Auto, and CarPlay then opened
  /// without a word about it: "Not now" to one app had answered for every
  /// other. It decides nothing beyond the prompt it was said in.
  final Set<(String, Access)> _later = {};

  /// Puts [accesses] to the rider if any is off, then runs [then]. An
  /// optional one that was turned down before is not asked for again here
  /// ([all] asks regardless: the rider came to review them). With nothing
  /// to ask, [then] runs at once. [scope] names whose prompt it is (an
  /// app's id), so "Not now" there holds for that app only.
  Future<void> ask({
    required String title,
    required List<Access> accesses,
    Set<Access> required = const {},
    void Function()? then,
    bool all = false,
    String? scope,
  }) async {
    await refresh();
    if (!ref.mounted) return;
    // With the helper carried, the island's own Back service is not asked
    // for, nor listed: the helper's Back is the one. Without it (a build that
    // carries none), the helper is not listed either.
    final carried = ref.read(helperStatusProvider).carried;
    accesses = [
      for (final a in accesses)
        if (a != (carried ? Access.back : Access.helper)) a,
    ];
    final who = scope ?? title;
    final open = [
      for (final a in accesses)
        if (state.granted[a] == false && (all || required.contains(a) || !(_declined(a) || _later.contains((who, a))))) a,
    ];
    if (open.isEmpty || ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked) {
      if (required.every(state.has) || open.isEmpty) then?.call();
      return;
    }
    // A prompt ahead of this one is up (the terms, READY or parked): this
    // one would not be seen, so it is not put up, nor logged as asked.
    if (ref.read(promptHeldProvider(DashPrompt.access))) {
      logEvent('access', 'held', {'title': title, 'scope': who});
      return;
    }
    // The notification-access page used to open by itself at the first
    // projection launch; this prompt is that question now.
    if (open.contains(Access.music)) {
      PrefsService.setBool(PrefsKeys.projectionMusicAsked, true);
      ref.read(appManagerProvider.notifier).musicAccessPutToRider();
    }
    logEvent('access', 'ask', {
      'title': title,
      'scope': who,
      'open': [for (final a in open) a.name],
      'required': [for (final a in required) a.name],
    });
    _skipped = {};
    if (accesses.contains(Access.helper)) _helperAsked = true;
    state = state.copyWith(
      request: () => AccessRequest(
        title: title,
        accesses: accesses,
        required: required,
        scope: who,
        then: then,
        startOff: {for (final a in accesses) if (state.granted[a] == false && !required.contains(a) && _declined(a)) a},
      ),
      failed: {},
    );
  }

  /// What the rider switched off in the prompt that is up.
  Set<Access> _skipped = {};

  /// Everything that is off, from Apps or Settings.
  Future<void> review() => ask(title: 'OpenDash access', accesses: Access.values, all: true);

  /// Once after an install, and after that whenever OpenDash finds it is
  /// no longer the home app (someone may have chosen the stock dashboard on
  /// purpose, so it asks; "Not now" holds until the next start). Then the
  /// helper, whenever [_helperHeld] allows. Run at start, at every unlock or
  /// stop, back on our own screen, when the helper reports, and after each
  /// of these is answered, so one does not wait behind another for a day.
  void _afterUnlock() {
    if (!ref.mounted) return;
    final v = ref.read(vehicleProvider);
    if (!debugAskAfterUnlock) return;
    if (v.locked || state.granted.isEmpty) return;
    if (v.vehicleState != VehicleState.parked && v.vehicleState != VehicleState.charging) return;
    if (ref.read(ridingLockoutProvider)) return;
    // Before any prompt, and under one: it asks nothing. After a crash
    // Android may also have dropped the home app, and that prompt came first.
    if (backWanted && state.granted[Access.back] == false) _repairQuietly(Access.back);
    if (PrefsService.getBool(PrefsKeys.helperWanted, false) &&
        state.granted[Access.helper] == false &&
        !ref.read(helperStatusProvider).needsInstall) {
      _repairQuietly(Access.helper);
    }
    if (state.request != null || !ref.read(ownScreenVisibleProvider)) return;
    // Waits for the terms; asked when they are answered (see build).
    if (ref.read(promptHeldProvider(DashPrompt.access))) return;
    if (!_welcomeAsked && !PrefsService.getBool(PrefsKeys.accessWelcomed, false)) {
      _welcomeAsked = true;
      PrefsService.setBool(PrefsKeys.accessWelcomed, true);
      _homeAsked = true;
      ask(title: 'Set up OpenDash', accesses: Access.values, all: true);
    } else if (!_homeAsked && state.granted[Access.home] == false) {
      _homeAsked = true;
      ask(title: 'OpenDash is not the home app', accesses: const [Access.home], all: true);
    } else if (!_backAsked && backWanted && state.granted[Access.back] == false && !_repairing.contains(Access.back)) {
      // Android dropped it, most likely at a force-stop: one tap puts it
      // back. "Not now" holds until the next start, as for the home app.
      _backAsked = true;
      ask(title: "The island's Back button went off", accesses: const [Access.back], all: true, scope: backOffScope);
    } else if (!_helperAsked && _helperHeld() == null && !_repairing.contains(Access.helper)) {
      _offerHelper();
    }
  }

  /// A service the rider had on that is off now is put back once a start
  /// without a question: Android keeps one that crashed listed as "Not
  /// working" until it is switched off and on (a Gen 3 after a memory
  /// crash, 2026-12-14). Its own prompt waits while it runs and comes next
  /// time round if Android still says off.
  void _repairQuietly(Access a) {
    if (!_repaired.add(a)) return;
    final p = _platform;
    if (p is! MockPlatformService && recoveryService.executeAbsent) return;
    _repairing.add(a);
    () async {
      final sent = p is MockPlatformService ? p.grant(a.name) : await recoveryService.grantAccess(a.name);
      if (!ref.mounted) return;
      await refresh();
      if (!ref.mounted) return;
      logEvent('access', 'repair', {'access': a.name, 'sent': sent, 'on': state.has(a)});
      // A service Android binds again says so a moment later (the helper
      // through its own report): asking at once would ask about one that
      // is coming back.
      if (sent && !state.has(a) && a == Access.helper) {
        await _awaitHelper();
        if (!ref.mounted) return;
        await refresh();
        if (!ref.mounted) return;
        logEvent('access', 'repair_settled', {'access': a.name, 'on': state.has(a)});
      } else if (sent && !state.has(a)) {
        await Future<void>.delayed(repairSettles);
        if (!ref.mounted) return;
        await refresh();
        if (!ref.mounted) return;
      }
      _repairing.remove(a);
      _afterUnlock();
    }();
  }

  static const helperScope = 'helper';

  /// How long "Not now" to the helper's own prompt holds for the helper this
  /// build carries. The second "Not now" to the same one, or switching it
  /// off and Continue, holds until a newer helper comes with an update.
  /// Settings → Updates has it all along.
  static const helperNotNowHolds = Duration(days: 7);

  /// Why the helper is not offered by itself now; null when it may be. It
  /// is offered after every start while it was on and went off, and when
  /// the build carries a newer helper than the one turned down.
  String? _helperHeld() {
    final s = ref.read(helperStatusProvider);
    if (!s.carried || state.granted[Access.helper] != false) return 'ready';
    if (PrefsService.getBool(PrefsKeys.helperWanted, false)) return null;
    if (PrefsService.getInt(PrefsKeys.helperDeclinedVersion, -1) < s.bundled) return null;
    if (PrefsService.getBool(PrefsKeys.helperRefused, false)) return 'refused';
    // Nothing is decided by a clock that cannot be right; a "Not now" said
    // under one starts its days once the clock is set.
    if (!TrustedClock.trusted) return 'not-now';
    final now = TrustedClock.now().millisecondsSinceEpoch;
    final at = PrefsService.getInt(PrefsKeys.helperDeclinedAt, 0);
    if (at <= 0) {
      PrefsService.setInt(PrefsKeys.helperDeclinedAt, now);
      return 'not-now';
    }
    return now - at < helperNotNowHolds.inMilliseconds ? 'not-now' : null;
  }

  Future<void> _offerHelper() async {
    _helperAsked = true;
    final status = ref.read(helperStatusProvider);
    final declined = PrefsService.getInt(PrefsKeys.helperDeclinedVersion, -1);
    logEvent('access', 'helper_offer', {
      'installed': status.installed,
      'bundled': status.bundled,
      'why': PrefsService.getBool(PrefsKeys.helperWanted, false)
          ? 'went-off'
          : declined < 0
              ? 'first'
              : declined < status.bundled
                  ? 'newer'
                  : 'days',
    });
    await ask(
      title: status.installed < 0
          ? 'Add Dashboard and Back over every app'
          : status.needsInstall
              ? 'Update OpenDash Helper'
              : 'Dashboard and Back over apps went off',
      accesses: const [Access.helper],
      all: true,
      scope: helperScope,
    );
    // Not put up (held behind another prompt, locked or moving in the
    // meantime): offered at the next moment that allows it.
    if (ref.mounted && !(state.request?.accesses.contains(Access.helper) ?? false)) _helperAsked = false;
  }

  /// Left off in a prompt OpenDash put up by itself (its own, the set-up or
  /// the review), with "Not now" or switched off and Continue: not offered
  /// by itself again for the helper this build carries, for
  /// [helperNotNowHolds], or until a newer one comes the second time or
  /// when it was switched off.
  void _helperTurnedDown({required bool switchedOff}) {
    final s = ref.read(helperStatusProvider);
    if (!s.carried || state.has(Access.helper)) return;
    final again = PrefsService.getInt(PrefsKeys.helperDeclinedVersion, -1) == s.bundled;
    final refused = switchedOff || again;
    PrefsService.setInt(PrefsKeys.helperDeclinedVersion, s.bundled);
    PrefsService.setInt(PrefsKeys.helperDeclinedAt, TrustedClock.trusted ? TrustedClock.now().millisecondsSinceEpoch : 0);
    refused ? PrefsService.setBool(PrefsKeys.helperRefused, true) : PrefsService.remove(PrefsKeys.helperRefused);
    PrefsService.remove(PrefsKeys.helperWanted);
    logEvent('access', 'helper_declined', {
      'bundled': s.bundled,
      'installed': s.installed,
      'until': refused ? 'newer' : 'days',
    });
  }

  bool _helperBusy = false;

  /// Settings → Updates: installs or updates the helper (Android asks the
  /// rider to confirm) and switches its service on, as Continue does in its
  /// prompt; when the command service does not switch it on, Android's own
  /// page opens. False when it cannot be done now (locked or moving).
  /// [retry] is the card's button, named when Android's screen was closed.
  Future<bool> setUpHelper({String retry = 'Install'}) async {
    final status = ref.read(helperStatusProvider);
    if (_helperBusy || !status.carried || ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked) return false;
    _helperBusy = true;
    try {
      _clearHelperDeclined();
      logEvent('access', 'helper_settings', {'installed': status.installed, 'bundled': status.bundled, 'a11y': status.a11y});
      final sent = await _switchOn(Access.helper, toast: retry);
      if (!ref.mounted) return false;
      // Switched on, it says so a moment later; one that does not was not
      // switched on, whatever the command said (a Gen 3's Turn on did
      // nothing at all, 2026-12-15).
      if (sent) await _awaitHelper();
      if (!ref.mounted) return false;
      await refresh();
      if (!ref.mounted) return false;
      if (!state.has(Access.helper)) {
        if (ref.read(helperStatusProvider).needsInstall) return false;
        if (ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked) return false;
        await openPage(Access.helper);
      }
      return true;
    } finally {
      _helperBusy = false;
    }
  }

  /// Until the helper says it is on, at most [repairSettles].
  Future<void> _awaitHelper() async {
    if (ref.read(helperStatusProvider).ready) return;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final sub = ref.listen(helperStatusProvider, (_, s) {
      if (s.ready) finish();
    });
    final timer = Timer(repairSettles, finish);
    // Android's word comes as soon as it binds the service; asked for.
    final asking = Timer.periodic(const Duration(seconds: 1), (_) => HelperStatusNotifier.ask?.call());
    _waits.add(finish);
    await done.future;
    _waits.remove(finish);
    timer.cancel();
    asking.cancel();
    sub.close();
  }

  /// One access through the command service. The helper is an app of its
  /// own: installed first when it is missing or older (Android asks the
  /// rider to confirm). Its accessibility service can be enabled once the
  /// package exists. [toast]: what did not finish is told in a toast that
  /// names that button, not in the prompt's caption.
  Future<bool> _switchOn(Access a, {String? toast}) async {
    final p = _platform;
    if (a == Access.helper && ref.read(helperStatusProvider).needsInstall) {
      final result = await _installHelper(toast: toast);
      if (result != HelperInstall.installed || !ref.mounted || ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked) {
        return false;
      }
    }
    final ok = p is MockPlatformService
        ? p.grant(a.name)
        : recoveryService.executeAbsent
            ? false
            : await recoveryService.grantAccess(a.name);
    logEvent('access', 'grant', {'access': a.name, 'sent': ok});
    return ok;
  }

  /// Longer than Kotlin's own limit (`HelperInstallFlow.TIMEOUT_MS`, 5 min):
  /// only a call Kotlin never answers ends here.
  static Duration helperInstallWaits = const Duration(minutes: 6);

  bool _installing = false;

  /// Android's confirmation for the bundled helper. A second request while
  /// one is handed over is not sent (null): the first ends with Android's
  /// answer, or as [HelperInstall.waiting] once the dashboard is back without
  /// one, and the next tap then brings the same confirmation back.
  Future<HelperInstall?> _installHelper({String? toast}) async {
    if (_installing) {
      logEvent('access', 'helper_install', {'result': 'ignored'});
      return null;
    }
    _installing = true;
    final HelperInstall result;
    try {
      result = await _platform.installHelper().timeout(helperInstallWaits, onTimeout: () => HelperInstall.waiting);
    } finally {
      _installing = false;
    }
    logEvent('access', 'helper_install', {'installed': result == HelperInstall.installed, 'result': result.name});
    if (!ref.mounted) return result;
    if (state.request != null) state = state.copyWith(helperInstall: () => result);
    final say = toast == null ? null : helperInstallToast(result, toast);
    if (say != null) ref.read(toastProvider.notifier).show(say, type: result == HelperInstall.waiting ? ToastType.info : ToastType.warning);
    return result;
  }

  /// What the rider is told when the helper's install did not finish;
  /// null when there is nothing to say (installed, or they said no).
  static String? helperInstallToast(HelperInstall result, String retry) => switch (result) {
        HelperInstall.waiting => 'Install screen closed. Tap $retry to reopen',
        HelperInstall.refused => 'Helper not installed. Tap $retry to retry',
        HelperInstall.failed => "Helper install didn't start. Tap $retry",
        HelperInstall.installed || HelperInstall.cancelled => null,
      };

  /// "Continue": each access of the request that is off, and that the rider
  /// left switched on, is switched on through the command service, then
  /// read back. An optional one in [skip] is left off and not asked for
  /// again in a flow.
  Future<void> allow({Set<Access> skip = const {}}) async {
    final request = state.request;
    if (request == null || state.busy) return;
    _skipped = {for (final a in skip) if (!request.required.contains(a)) a};
    // Switched off where it was asked back: the rider does not want it.
    if (request.scope == backOffScope && _skipped.contains(Access.back)) _setBackWanted(false);
    if (request.then == null && _skipped.contains(Access.helper)) _helperTurnedDown(switchedOff: true);
    state = state.copyWith(busy: true);
    final asked = <Access>{};
    var helperSent = false;
    for (final a in request.accesses) {
      if (state.has(a) || _skipped.contains(a)) continue;
      asked.add(a);
      final sent = await _switchOn(a);
      if (a == Access.helper && sent) helperSent = true;
      if (!ref.mounted || !identical(request, state.request)) return;
    }
    if (helperSent) await _awaitHelper();
    if (!ref.mounted || !identical(request, state.request)) return;
    await refresh();
    if (!ref.mounted) return;
    state = state.copyWith(busy: false, failed: {for (final a in asked) if (!state.has(a)) a});
    logEvent('access', 'result', {
      for (final a in request.accesses) a.name: state.has(a),
      'skipped': [for (final a in _skipped) a.name],
    });
    _finishIfDone();
  }

  /// Android's own page for [a], for a grant the command service did not
  /// make. The island's "‹ OpenDash" is the way back.
  Future<void> openPage(Access a) async {
    final p = _platform;
    if (a == Access.helper && ref.read(helperStatusProvider).needsInstall) {
      if (state.busy) return;
      logEvent('access', 'page', {'access': a.name, 'install': true});
      final shown = state.request;
      if (shown != null) state = state.copyWith(busy: true);
      await _installHelper(toast: shown == null ? 'Install' : null);
      if (!ref.mounted) return;
      if (shown != null && identical(shown, state.request)) state = state.copyWith(busy: false);
      await refresh();
      if (ref.mounted) _finishIfDone();
      return;
    }
    final open = switch (a) {
      Access.overlay => p.openOverlayPermissionSettings,
      Access.install => p.openInstallPermissionSettings,
      Access.music => p.openNotificationAccessSettings,
      Access.front => p.openUsageAccessSettings,
      Access.home => p.openHomeSettings,
      Access.back => p.openAccessibilitySettings,
      Access.hotspot => p.openWriteSettings,
      Access.helper => p.openAccessibilitySettings,
    };
    logEvent('access', 'page', {'access': a.name});
    final ok = await ref.read(appManagerProvider.notifier).openAccessPage(a.name, a.label, open);
    if (!ok && ref.mounted) ref.read(toastProvider.notifier).show('Could not open that page', type: ToastType.error);
  }

  void _finishIfDone() {
    final request = state.request;
    if (request == null) return;
    if (request.accesses.every((a) => state.has(a) || _skipped.contains(a))) {
      for (final a in request.accesses) {
        if (state.has(a)) {
          _setDeclined(a, false);
        } else if (_skipped.contains(a) && request.then != null) {
          _setDeclined(a, true);
        }
      }
      state = state.copyWith(request: () => null, failed: {});
      // Nothing waited on it (the set-up or a review): say it went through.
      if (request.then == null) {
        ref.read(toastProvider.notifier).show(_skipped.isEmpty ? 'OpenDash has what it needs from Android' : 'Saved');
        _next();
      }
      request.then?.call();
    }
  }

  /// "Continue" / "Not now": what is still off and optional is not asked
  /// for again in a flow. What waited goes ahead if it can.
  void done() {
    final request = state.request;
    if (request == null) return;
    final ok = request.required.every(state.has);
    if (ok && request.then != null) {
      _later.addAll([for (final a in request.accesses) if (!state.has(a)) (request.scope, a)]);
    }
    logEvent('access', 'done', {'title': request.title, 'ok': ok, 'off': [for (final a in request.accesses) if (!state.has(a)) a.name]});
    if (request.then == null && request.accesses.contains(Access.helper)) _helperTurnedDown(switchedOff: false);
    state = state.copyWith(request: () => null, failed: {});
    if (request.then == null) _next();
    if (ok) {
      request.then?.call();
    } else {
      final first = request.required.firstWhere((a) => !state.has(a));
      ref.read(toastProvider.notifier).show('Not done: "${first.label}" is needed for that', type: ToastType.warning);
    }
  }

  /// A prompt OpenDash put up by itself was answered: the next one that
  /// waited this start (the helper after the home app) comes up now.
  void _next() => Future.microtask(() {
        if (ref.mounted) _afterUnlock();
      });

  void _close(String reason) {
    if (state.request == null) return;
    logEvent('access', 'closed', {'reason': reason});
    // Not an answer: offered again at the next moment that allows it.
    if (state.request!.accesses.contains(Access.helper)) _helperAsked = false;
    state = state.copyWith(request: () => null, busy: false);
  }
}
