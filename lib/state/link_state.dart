import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/mock_platform_service.dart';
import '../services/platform_provider.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
import '../services/trusted_clock.dart';
import 'companion_setup.dart';
import 'link_offer.dart';

/// Whether the separate engine app (OpenDash Link, from Apps) is on the
/// scooter. Without it a start is asked of nobody: the toggle can be on and
/// set up with nothing carrying the link, so the card says so. Asked each time
/// the card is opened, since the rider may have just added or removed it.
final linkEngineInstalledProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.read(platformServiceProvider).linkEngineInstalled(),
);

/// Whether the engine holds Android's VPN consent, as it last told OpenDash;
/// null while it has not (it says so once the link is started).
final linkConsentProvider = FutureProvider.autoDispose<bool?>(
  (ref) => ref.read(platformServiceProvider).linkConsent(),
);

/// What the dashboard has decided about the over-the-air update link.
class LinkState {
  const LinkState({
    required this.enabled,
    required this.up,
    required this.hasConfig,
  });

  /// The rider's on/off (Settings → Updates). On by default.
  final bool enabled;

  /// The last thing asked of the engine: true after a `linkStart`, false after
  /// a `linkStop`. Not the live tunnel state — that lives in the engine's
  /// `LinkController` and is not read back here.
  final bool up;

  /// A usable config is in hand, so the link can be brought up.
  final bool hasConfig;

  LinkState copyWith({bool? enabled, bool? up, bool? hasConfig}) => LinkState(
        enabled: enabled ?? this.enabled,
        up: up ?? this.up,
        hasConfig: hasConfig ?? this.hasConfig,
      );
}

/// Owns every rule about the over-the-air update link; the separate engine app
/// only moves packets (`linkStart` / `linkStop` over the platform channel).
///
/// The link carries only OpenDash's own update and catalogue traffic to an
/// endpoint the project runs, so a scooter on its own data can still fetch an
/// update when the normal path cannot reach it. It is the rider's: on by
/// default, turned off (and on again) in Settings → Updates behind the
/// passcode, and the companion relays the rider's phone-side choice on a first
/// install. The scooter's own toggle wins once the rider has used it, so a
/// later handoff never silently turns it back on.
///
/// Fail-safe: the engine is asked to start only with a usable config and the
/// toggle on; an empty endpoint list from the control plane (the kill switch)
/// clears the cached config and takes the link down for good until a new one
/// arrives.
final linkStateProvider =
    NotifierProvider<LinkNotifier, LinkState>(LinkNotifier.new);

class LinkNotifier extends Notifier<LinkState> {
  static const lookEvery = Duration(seconds: 5);
  static const lookFor = Duration(minutes: 3);

  // ---- the config, fetched by the dashboard itself ------------------------
  //
  // The link's config (the edge to dial, the tunnel's routes) lives on the
  // link's control plane. The companion fetches it on the phone and hands it
  // over with an install; a scooter updated by itself never got one, and sat
  // at "waiting for its setup" with the engine installed (a rider's log,
  // 2026-12-18). So the dashboard asks for it too: only while the rider has
  // the link on, only in a build that carries the control plane's address and
  // key, and only where an answer can come (Wi-Fi, or the link itself).

  /// A while after start, so it does not compete with the first frames.
  static const fetchAfterStart = Duration(seconds: 20);

  /// How often the timer looks at whether a fetch is due.
  static const fetchLookEvery = Duration(minutes: 15);

  /// A config in hand is asked for again this often: how a new rotation, new
  /// routes or the kill switch reach a scooter that never meets the phone.
  static const refreshEvery = Duration(hours: 12);

  /// After an attempt that got no usable answer, not again before this.
  static const fetchRetryAfter = Duration(minutes: 10);

  /// The control plane's address and key; tests set it.
  static ({String base, String key})? debugControl;

  static ({String base, String key})? get _control {
    final d = debugControl;
    if (d != null) return d;
    if (linkControlBase.isEmpty || linkControlKey.isEmpty) return null;
    return (base: linkControlBase, key: linkControlKey);
  }

  /// This build can ask the control plane itself.
  static bool get canFetch => _control != null;

  Timer? _fetchTimer;
  bool _fetching = false;
  DateTime? _lastAttempt;

  Timer? _timer;
  bool _busy = false;

  /// The last usable config in hand (cached across reboots), or null.
  LinkConfig? _config;

  /// Whether the rider has set the toggle on the scooter; once true, a
  /// companion handoff no longer changes [LinkState.enabled].
  bool _riderSet = false;

  @override
  LinkState build() {
    final enabled = PrefsService.getBool(PrefsKeys.linkEnabled, true);
    _riderSet = PrefsService.getBool(PrefsKeys.linkRiderSet, false);
    _config = _loadConfig();

    if (PrefsService.ready) {
      ref.onDispose(() {
        _timer?.cancel();
        _fetchTimer?.cancel();
      });
      if (canFetch) {
        _fetchTimer = Timer(fetchAfterStart, () {
          unawaited(fetchConfig(because: 'start'));
          _fetchTimer = Timer.periodic(fetchLookEvery, (_) => unawaited(fetchConfig(because: 'timer')));
        });
        // Wi-Fi joined: the moment an answer can come.
        ref.listen(vehicleProvider.select((v) => v.wifiConnected), (was, wifi) {
          if (wifi && was == false) unawaited(fetchConfig(because: 'wifi'));
        });
      }
      // The phone writes its file just before or just after it starts
      // OpenDash, like the terms and the theme: looked for a while.
      _timer = Timer.periodic(lookEvery, (t) {
        if (t.tick * lookEvery.inSeconds > lookFor.inSeconds) return t.cancel();
        unawaited(look());
      });
      // The private engine build's link is held on Wi-Fi: looked at again
      // when Wi-Fi comes or goes, which also finds an engine put there by
      // hand.
      ref.listen(vehicleProvider.select((v) => v.wifiConnected && v.wifiValidated), (_, _) => unawaited(_readEngine()));
      // Bring a cached link up on boot without waiting for a fresh handoff.
      Future.microtask(_readEngine);
    }

    return LinkState(
      enabled: enabled,
      up: false,
      hasConfig: _config?.usable ?? false,
    );
  }

  LinkConfig? _loadConfig() {
    final raw = PrefsService.getString(PrefsKeys.linkConfig, '');
    if (raw.isEmpty) return null;
    try {
      return LinkConfig.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Whether a fetch is due: none in hand, or the one in hand is older than
  /// [refreshEvery] (by a clock that can be trusted; under one that cannot,
  /// a config in hand is kept as it is).
  bool _due() {
    if (!(_config?.usable ?? false)) return true;
    if (!TrustedClock.trusted) return false;
    final at = PrefsService.getInt(PrefsKeys.linkConfigAt, 0);
    final age = TrustedClock.now().millisecondsSinceEpoch - at;
    return at <= 0 || age < 0 || age >= refreshEvery.inMilliseconds;
  }

  String _deviceId() {
    var id = PrefsService.getString(PrefsKeys.linkDeviceId, '');
    if (id.isEmpty) {
      final r = Random.secure();
      id = [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      PrefsService.setString(PrefsKeys.linkDeviceId, id);
    }
    return id;
  }

  /// The request the control plane answers: a random id of this install, a
  /// nonce and the time, signed with the build's key (HMAC-SHA256, lowercase
  /// hex, over `v1\n<id>\n<nonce>\n<ts>`, as the companion signs its own).
  /// Nothing about the rider or the scooter is in it.
  static String sessionRequest({required String deviceId, required String key, required String nonce, required int ts}) {
    final mac = Hmac(sha256, utf8.encode(key)).convert(utf8.encode('v1\n$deviceId\n$nonce\n$ts')).toString();
    return jsonEncode({'v': 1, 'deviceId': deviceId, 'nonce': nonce, 'ts': ts, 'mac': mac});
  }

  /// Asks the control plane for the config, when the link is on, this build
  /// can ask, one is due and an answer can come. [force]: the rider asked
  /// (the Updates card), so only "on" and "can ask" hold it back.
  ///
  /// A usable answer is kept and the link brought up with it; an answer with
  /// no endpoints is the kill switch, as from the companion: the config is
  /// dropped and the link taken down. Anything else changes nothing.
  Future<void> fetchConfig({required String because, bool force = false}) async {
    final control = _control;
    if (control == null || !ref.mounted || _fetching || !state.enabled) return;
    if (!force) {
      if (!_due()) return;
      // Where nothing answers (mobile data without the link), do not ask.
      if (!ref.read(vehicleProvider).wifiConnected && !state.up) return;
    }
    // The control plane refuses a request whose time is far from its own.
    if (!TrustedClock.trusted) {
      logEvent('link', 'config_fetch', {'because': because, 'held': 'clock'});
      return;
    }
    final now = TrustedClock.now();
    final last = _lastAttempt;
    if (!force && last != null && !now.isBefore(last) && now.difference(last) < fetchRetryAfter) return;
    _fetching = true;
    _lastAttempt = now;
    try {
      final r = Random.secure();
      final nonce = [for (var i = 0; i < 12; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      final body = sessionRequest(
        deviceId: _deviceId(),
        key: control.key,
        nonce: nonce,
        ts: TrustedClock.now().millisecondsSinceEpoch,
      );
      final base = control.base.endsWith('/') ? control.base.substring(0, control.base.length - 1) : control.base;
      ({int status, String? body}) answer;
      try {
        answer = await ref.read(platformServiceProvider).linkConfigPost('$base/v1/session', body);
      } catch (_) {
        answer = (status: 0, body: null);
      }
      if (!ref.mounted) return;
      LinkConfig? config;
      if (answer.status == 200 && answer.body != null) {
        try {
          config = LinkConfig.fromJson(jsonDecode(answer.body!));
        } on FormatException {
          config = null;
        }
      }
      if (config == null) {
        logEvent('link', 'config_fetch', {'because': because, 'ok': false, 'status': answer.status});
        return;
      }
      PrefsService.setInt(PrefsKeys.linkConfigAt, TrustedClock.now().millisecondsSinceEpoch);
      // The rider turned it off while the answer came.
      if (!state.enabled) return;
      if (config.usable) {
        final changed = config.rotationId != _config?.rotationId;
        _storeConfig(config);
        logEvent('link', 'config_fetch', {
          'because': because,
          'ok': true,
          'rotation': config.rotationId,
          'endpoints': config.endpoints.length,
          'changed': changed,
        });
        // A new rotation while the link is up: the engine is given it.
        if (changed && state.up) state = state.copyWith(up: false);
      } else {
        _clearConfig();
        logEvent('link', 'config_fetch', {'because': because, 'ok': true, 'kill': true});
      }
      _apply();
    } finally {
      _fetching = false;
    }
  }

  /// Read the companion's `link-pending.json` from the inbox, if any.
  Future<void> look() async {
    if (!ref.mounted || _busy) return;
    _busy = true;
    try {
      final platform = ref.read(platformServiceProvider);
      final raw = await platform.companionLinkPending();
      if (raw == null || !ref.mounted) return;
      await platform.companionLinkPendingClear();
      if (!ref.mounted) return;
      _take(raw);
      ref.read(companionSetupProvider.notifier).took('link');
    } catch (_) {
      // Left for the next look, or the next start.
    } finally {
      _busy = false;
    }
  }

  void _take(String raw) {
    final offer = companionLinkOffer(raw);
    if (offer == null) {
      logEvent('link', 'handoff', {'taken': false, 'reason': 'unreadable'});
      return;
    }
    // The handoff sets the initial on/off; the scooter's own toggle wins once
    // the rider has used it.
    if (!_riderSet && offer.enabled != state.enabled) {
      PrefsService.setBool(PrefsKeys.linkEnabled, offer.enabled);
      state = state.copyWith(enabled: offer.enabled);
    }
    final config = offer.config;
    if (offer.enabled && config != null && config.usable) {
      _storeConfig(config);
      logEvent('link', 'handoff', {
        'taken': true,
        'enabled': offer.enabled,
        'rotation': config.rotationId,
        'endpoints': config.endpoints.length,
      });
    } else if (config != null && !config.usable) {
      // The control plane's kill switch: no endpoints. Drop the cached config
      // so the link stays down across reboots until a new one arrives.
      _clearConfig();
      logEvent('link', 'handoff',
          {'taken': true, 'enabled': offer.enabled, 'reason': 'kill_switch'});
    } else {
      logEvent('link', 'handoff', {'taken': true, 'enabled': offer.enabled});
    }
    _apply();
  }

  void _storeConfig(LinkConfig config) {
    final encoded = jsonEncode(config.toJson());
    if (encoded == PrefsService.getString(PrefsKeys.linkConfig, '')) return;
    PrefsService.setString(PrefsKeys.linkConfig, encoded);
    _config = config;
    state = state.copyWith(hasConfig: config.usable);
  }

  void _clearConfig() {
    if (_config == null &&
        PrefsService.getString(PrefsKeys.linkConfig, '').isEmpty) {
      return;
    }
    PrefsService.remove(PrefsKeys.linkConfig);
    _config = null;
    state = state.copyWith(hasConfig: false);
  }

  /// The rider's Settings → Updates toggle. [on] false takes the link down.
  void setEnabled(bool on) {
    _riderSet = true;
    PrefsService.setBool(PrefsKeys.linkRiderSet, true);
    PrefsService.setBool(PrefsKeys.linkEnabled, on);
    state = state.copyWith(enabled: on);
    logEvent('link', 'toggle', {'enabled': on});
    _apply();
    if (on) unawaited(fetchConfig(because: 'toggle', force: !(_config?.usable ?? false)));
  }

  /// A private engine build (its build number starts here, above every
  /// public release) takes every app's traffic to every address. That is
  /// for the scooter's mobile data, where apps do not get through; on a
  /// Wi-Fi that works nothing needs carrying, and all of it would ride the
  /// link for no gain (owner, 2026-12-21). The public build carries only
  /// OpenDash's own requests and runs on either.
  static const fullEngineFrom = 1000000;
  bool _full = false;

  /// Reads which engine is installed, then applies the rules.
  Future<void> _readEngine() async {
    try {
      _full = await ref.read(platformServiceProvider).partInstalledVersion(linkEnginePackage) >= fullEngineFrom;
    } catch (_) {}
    if (ref.mounted) _apply();
  }

  /// Ask the engine for the state the rules now call for, but only when it
  /// differs from what was last asked, so a repeated handoff does not churn
  /// the engine.
  void _apply() {
    final v = ref.read(vehicleProvider);
    final held = _full && v.wifiConnected && v.wifiValidated;
    final want = state.enabled && (_config?.usable ?? false) && !held;
    if (want == state.up) return;
    final platform = ref.read(platformServiceProvider);
    if (want) {
      final config = _config!;
      logEvent('link', 'start', {'rotation': config.rotationId});
      unawaited(_start(config));
    } else {
      platform.linkStop();
      logEvent('link', 'stop', {if (held) 'held': 'wifi'});
    }
    state = state.copyWith(up: want);
  }

  /// The engine cannot open its tunnel without Android's VPN consent. The
  /// rider gave theirs by having the link on (the Updates card says a VPN is
  /// set up), so it is switched on for the engine the way OpenDash's other
  /// accesses are, through the scooter's own service, before the start is
  /// sent. Where that cannot be done (no engine, a service that does not
  /// run commands) the engine raises Android's own dialog instead.
  Future<void> _start(LinkConfig config) async {
    final platform = ref.read(platformServiceProvider);
    var installed = false;
    try {
      installed = await platform.linkEngineInstalled();
    } catch (_) {}
    if (installed) {
      final sent = platform is MockPlatformService
          ? platform.grant('vpn')
          : recoveryService.executeAbsent
          ? false
          : await recoveryService.grantAccess('vpn');
      logEvent('link', 'consent_grant', {'sent': sent});
    } else {
      // Nobody to start: the update card and the bell ask for the engine.
      logEvent('link', 'no_engine', {});
    }
    // Turned off, or another config, while that ran.
    if (!ref.mounted || !state.up || _config?.rotationId != config.rotationId) return;
    await platform.linkStart(jsonEncode(config.toJson()));
  }

  /// The rider's "Try now" while the engine waits between tries: it is
  /// stopped and started, which is the one way to ask it for a try at
  /// once (a start it already has is nothing to it). Its waits grow to
  /// many minutes where there was no signal, and it cannot know the
  /// signal is back.
  void retryNow() {
    if (!state.up) return;
    logEvent('link', 'retry_now', {});
    ref.read(platformServiceProvider).linkStop();
    state = state.copyWith(up: false);
    _apply();
  }

  /// OpenDash Link was just installed or updated: Android stopped the old
  /// one, so the start is sent again to the one that is there now.
  void engineChanged() {
    logEvent('link', 'engine_changed', {});
    state = state.copyWith(up: false);
    unawaited(_readEngine());
  }

  /// The rider's "Allow" on the Updates card, for a scooter where the
  /// consent could not be switched on for them: Android's own dialog.
  Future<void> askConsent() async {
    final asked = await ref.read(platformServiceProvider).linkAskConsent();
    logEvent('link', 'consent_dialog', {'asked': asked});
  }
}

/// Whether the update link is up now, as the engine last said: asked while
/// something watches, when a network comes or goes and every [every].
/// OpenDash's own traffic goes through the link while it is up, so what
/// stalls on bare mobile data (the theme gallery) can be fetched.
final linkCarryingProvider = NotifierProvider.autoDispose<LinkCarrying, bool>(LinkCarrying.new);

class LinkCarrying extends Notifier<bool> {
  static const every = Duration(seconds: 10);

  @override
  bool build() {
    final timer = Timer.periodic(every, (_) => _read());
    ref.onDispose(timer.cancel);
    ref.listen(vehicleProvider.select((v) => (v.wifiValidated, v.mobileValidated)), (_, _) => _read());
    _read();
    return false;
  }

  Future<void> _read() async {
    bool up;
    try {
      up = await ref.read(platformServiceProvider).linkCarrying();
    } catch (_) {
      up = false;
    }
    if (ref.mounted && up != state) state = up;
  }
}
