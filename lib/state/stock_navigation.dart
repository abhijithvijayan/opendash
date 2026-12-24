import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../widgets/overlays/nav_bar.dart' show TurnKind;
import 'apps_state.dart';
import 'riding_lockout.dart';
import 'theme_state.dart';

/// A screen of the scooter's navigation app OpenDash can open it on, with
/// the name the stock dashboard's `DestinationFragment` gives it (a name,
/// never a number: the number is read off the installed dashboard in
/// Kotlin, `StockNavContract.kt`). Only the screens this scooter's
/// software has are offered ([NavSupport.screens]).
enum NavScreen {
  search('Search', 'SEARCH'),
  saved('Saved', 'SAVED'),
  recents('Recents', 'RECENTS'),
  received('Received', 'RECEIVED'),
  chargers('Charging stations', 'HYPERCHARGER'),
  freeRide('Free ride', 'FREE_ROAM');

  const NavScreen(this.label, this.stockName);
  final String label;
  final String stockName;
}

const olaMapsName = 'Ola Maps';

/// What Kotlin found: whether the navigation app is installed, Android's
/// own name for it, and whether its screens can be opened through its
/// service (the stock dashboard's interface could be read). [why] is the
/// reason they cannot.
class NavSupport {
  const NavSupport({
    required this.installed,
    this.label = '',
    this.package = '',
    this.launchable = false,
    this.ok = false,
    this.why,
    this.screens = const [],
    this.buttons = const [],
    this.watches = const [],
  });

  const NavSupport.absent(String this.why)
      : installed = false,
        label = '',
        package = '',
        launchable = false,
        ok = false,
        screens = const [],
        buttons = const [],
        watches = const [];

  final bool installed;
  final String label;
  final String package;
  final bool launchable;
  final bool ok;
  final String? why;
  final List<NavScreen> screens;

  /// The app's buttons OpenDash hears: `exit`, and `home` where the
  /// software has it.
  final List<String> buttons;

  /// What OpenDash hears of a route while bound: `state` (started, ended)
  /// and `progress` (the next turn), where the software has them.
  final List<String> watches;

  /// What riders know it as (owner, 2026-12-24): Android's own name for it
  /// is "OlaEVNavigation". [label] is still read, for nothing shown.
  String get name => olaMapsName;

  /// It has a tile: it can be opened one way or the other.
  bool get openable => installed && package.isNotEmpty && (ok || launchable);

  /// The picker is offered: its screens can be asked for.
  bool get picks => installed && ok && screens.isNotEmpty;

  static NavSupport fromMap(Map<Object?, Object?> m) {
    final names = (m['screens'] as List?)?.whereType<String>().toSet() ?? const {};
    return NavSupport(
      installed: m['installed'] == true,
      label: m['label'] as String? ?? '',
      package: m['package'] as String? ?? '',
      launchable: m['launchable'] == true,
      ok: m['ok'] == true,
      why: m['why'] as String?,
      screens: [for (final s in NavScreen.values) if (names.contains(s.stockName)) s],
      buttons: (m['buttons'] as List?)?.whereType<String>().toList() ?? const [],
      watches: (m['watches'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

/// What a bind answered: [fresh] when OpenDash's callbacks were handed to
/// the service now (a service already holding them is not given them
/// again, `StockNavigation.kt`).
class NavBind {
  const NavBind(this.ok, {this.fresh = false});
  final bool ok;
  final bool fresh;

  static NavBind from(Object? answer) => switch (answer) {
        final Map<Object?, Object?> m => NavBind(m['ok'] == true, fresh: m['fresh'] == true),
        final bool b => NavBind(b),
        _ => const NavBind(false),
      };
}

/// Android's side (`StockNavigation.kt`): a relay with no rules of its own.
/// [onEvent] carries what the app said: a button (`exit`, `home`), the
/// route's `state` (`data['state']`, the stock name), its `progress`
/// (`distance`, `icon`, `instruction`, `time`, `total`: the app's own
/// strings), `arrival`, `progress_error`, `buttons_refused`, or why the
/// binding went.
abstract class StockNavigationBridge {
  set onEvent(void Function(String what, Map<Object?, Object?> data)? handler);
  Future<NavSupport> probe();

  /// Bound once the service is bound and the callbacks are handed over.
  Future<NavBind> bind();
  Future<bool> setTheme({required bool dark});

  /// True once the app says the screen opened, false when it says it did
  /// not or the call could not be made.
  Future<bool> open(String stockName);
  Future<void> unbind();
}

class ChannelStockNavigationBridge implements StockNavigationBridge {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.stock_navigation');

  @override
  set onEvent(void Function(String what, Map<Object?, Object?> data)? handler) {
    try {
      _channel.setMethodCallHandler(handler == null
          ? null
          : (call) async {
              if (call.method != 'event') return;
              final m = (call.arguments as Map?) ?? const {};
              handler((m['what'] as String?) ?? '', m);
            });
    } catch (_) {}
  }

  @override
  Future<NavSupport> probe() async {
    try {
      final m = await _channel.invokeMethod<Map<Object?, Object?>>('probe');
      return m == null ? const NavSupport.absent('no_answer') : NavSupport.fromMap(m);
    } on MissingPluginException {
      return const NavSupport.absent('no_channel');
    } catch (e) {
      return NavSupport.absent('error_${e.runtimeType}');
    }
  }

  Future<bool> _bool(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<NavBind> bind() async {
    try {
      return NavBind.from(await _channel.invokeMethod<Object>('bind'));
    } catch (_) {
      return const NavBind(false);
    }
  }

  @override
  Future<bool> setTheme({required bool dark}) => _bool('setTheme', dark);

  @override
  Future<bool> open(String stockName) => _bool('open', stockName);

  @override
  Future<void> unbind() async {
    try {
      await _channel.invokeMethod<void>('unbind');
    } catch (_) {}
  }
}

final stockNavigationBridgeProvider = Provider<StockNavigationBridge>((ref) => ChannelStockNavigationBridge());

final stockNavigationProvider = NotifierProvider<StockNavigation, NavSupport?>(StockNavigation.new);

/// Id of the navigation app's tile and of its entry while it is in front.
const stockNavigationId = 'stock-navigation';

/// The next turn as Ola Maps' service gave it, its strings as they came
/// (the meaning of each is the stock dashboard's: it shows them as they
/// are). Shown on the dash's bar, never logged.
class OlaMapsGuidance {
  const OlaMapsGuidance({this.instruction = '', this.distance = '', this.time = '', this.total = '', this.kind});
  final String instruction;
  final String distance;
  final String time;
  final String total;

  /// From the app's icon name; null for a name not known here, and the bar
  /// reads the instruction instead.
  final TurnKind? kind;

  bool get isEmpty => instruction.isEmpty && distance.isEmpty && time.isEmpty && total.isEmpty && kind == null;

  @override
  bool operator ==(Object other) =>
      other is OlaMapsGuidance &&
      other.instruction == instruction &&
      other.distance == distance &&
      other.time == time &&
      other.total == total &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(instruction, distance, time, total, kind);
}

/// The icon names the stock dashboard draws (`NavigationInfoManager
/// .handleIconUpdate`, 5.0.2), as the bar's turns.
TurnKind? olaTurnKind(String icon) => switch (icon) {
      'continue' || 'depart' => TurnKind.straight,
      'u-turn' => TurnKind.uTurn,
      'turn-right' || 'turn-sharp-right' => TurnKind.right,
      'turn-left' || 'turn-sharp-left' => TurnKind.left,
      'turn-slight-right' => TurnKind.slightRight,
      'turn-slight-left' => TurnKind.slightLeft,
      'arrive' || 'arriving' => TurnKind.arrive,
      _ => null,
    };

final olaMapsGuidanceProvider = NotifierProvider<OlaMapsGuidanceNotifier, OlaMapsGuidance?>(OlaMapsGuidanceNotifier.new);

/// What the dash's bar shows of Ola Maps: null with no route, or once the
/// rider closed the bar, until the next route.
class OlaMapsGuidanceNotifier extends Notifier<OlaMapsGuidance?> {
  bool _dismissed = false;

  @override
  OlaMapsGuidance? build() => null;

  void show(OlaMapsGuidance g) {
    if (!_dismissed && !g.isEmpty) state = g;
  }

  /// A route started: a bar closed on the last one shows again.
  void newRoute() => _dismissed = false;

  void clear() {
    _dismissed = false;
    state = null;
  }

  void dismiss() {
    if (state == null) return;
    logEvent('navigation', 'bar_dismiss');
    _dismissed = true;
    state = null;
  }
}

/// The scooter's own navigation app, Ola Maps, opened the way the stock
/// dashboard opens it: its service bound first (without that the app never
/// fetches its maps token, and its search hangs), its look set to the
/// dashboard's light or dark, then the screen the rider picked, or the app
/// where it was. The service stays bound while the rider uses it, and while
/// a route runs (its turns are on the dash's bar); it is let go when the
/// rider leaves with Exit or Home and no route runs, when the route ends
/// with the rider on the dash, when the binding dies or the scooter locks.
/// Where the stock dashboard's interface cannot be read, the app is
/// launched as any app.
///
/// State: what the last probe found; null until then.
class StockNavigation extends Notifier<NavSupport?> {
  /// How long a bind, and an open, may take before it counts as failed.
  static const bindWithin = Duration(seconds: 6);
  static const openWithin = Duration(seconds: 8);

  /// After a cold bind the first open can fail (the app is still starting);
  /// it is asked again once, after this.
  @visibleForTesting
  static Duration retryAfter = const Duration(milliseconds: 1200);

  /// A Home the app sends right after its Exit is the same press.
  static const homeAfterExit = Duration(seconds: 2);

  /// The app hands a new callback the last press it saw, at once: an Exit
  /// or Home while an open is under way, or this soon after a bind, is
  /// that, not the rider (owner's log, 2026-12-24).
  static const quietAfterBind = Duration(milliseconds: 1500);

  /// The app calls each callback it still holds for one press: the same
  /// button again this soon is the same press.
  static const samePress = Duration(milliseconds: 500);

  /// After a cold bind, how long a screen waits for the route's state the
  /// app hands over at once, so a running route is never replaced.
  static const stateSettle = Duration(milliseconds: 300);

  StockNavigationBridge get _bridge => ref.read(stockNavigationBridgeProvider);
  OlaMapsGuidanceNotifier get _guidance => ref.read(olaMapsGuidanceProvider.notifier);

  bool _bound = false;
  bool get bound => _bound;
  Future<NavSupport>? _probing;
  final _absentLogged = <String>{};

  bool _opening = false;
  Timer? _quiet;
  Timer? _afterExit;
  final _press = <String, Timer>{};

  /// A route runs in the app (`TBT_STARTED` until `TBT_ENDED`), as last
  /// heard while bound.
  bool _routeActive = false;
  bool _stateSeen = false;

  /// The rider opened the app and has not left it with its Exit or Home:
  /// it is where they left it.
  bool _inUse = false;
  int _updates = 0;
  String? _shape;

  bool get routeActive => _routeActive;

  /// The tile brings the app back where it was, with no picker: a route
  /// runs or the rider is in the middle of using it.
  bool get resumes => _routeActive || _inUse;

  @override
  NavSupport? build() {
    final bridge = ref.read(stockNavigationBridgeProvider);
    bridge.onEvent = _onEvent;
    ref.onDispose(() {
      bridge.onEvent = null;
      _quiet?.cancel();
      _afterExit?.cancel();
      for (final t in _press.values) {
        t.cancel();
      }
    });
    ref.listen(appLauncherOpenProvider, (_, open) {
      if (open) unawaited(probe());
    });
    ref.listen(activePaletteProvider.select((p) => !p.isLight), (_, dark) {
      if (_bound) unawaited(_bridge.setTheme(dark: dark));
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (!locked) return;
      _inUse = false;
      _stop('locked');
    });
    try {
      final changes = ref.read(platformServiceProvider).packageChanges.listen((_) => unawaited(probe()));
      ref.onDispose(changes.cancel);
    } catch (_) {}
    Future.microtask(probe);
    return null;
  }

  /// Asks Kotlin again: at start, when Apps opens and when an app changes.
  Future<NavSupport> probe() => _probing ??= () async {
        try {
          final s = await _bridge.probe();
          if (!ref.mounted) return s;
          state = s;
          if (s.installed && !s.ok) _absent(s.why ?? 'unknown');
          return s;
        } finally {
          _probing = null;
        }
      }();

  void _absent(String why) {
    if (_absentLogged.add(why)) logEvent('navigation', 'absent', {'why': why});
  }

  bool get _dark => !ref.read(activePaletteProvider).isLight;

  /// The tile's tap: [screen] when the rider picked one, null for the app
  /// where it was (the picker's Open, or a tap while [resumes]). A screen
  /// is never asked for over a running route: it would end it. Not opened
  /// anew on the move; brought back, it may be.
  Future<void> open(NavScreen? screen) async {
    final s = state ?? await probe();
    if (!ref.mounted || !s.openable) return;
    final resume = resumes;
    if (!resume &&
        ref.read(ridingLockoutProvider) &&
        refuseUnlessStopped(ref, ref.read(vehicleProvider), 'navigation_open', 'Stop to open ${s.name}')) {
      return;
    }
    final pick = !resume && s.picks && screen != null && s.screens.contains(screen) ? screen : null;
    final entry = CatalogApp(
      id: stockNavigationId,
      name: s.name,
      package: s.package,
      description: '',
      releaseUrl: '',
      license: '',
      systemApp: true,
      usableWhileRiding: true,
    );
    await ref.read(appManagerProvider.notifier).openWithWayBack(entry, () => _openApp(s, pick, resume: resume));
  }

  Future<bool> _openApp(NavSupport s, NavScreen? screen, {required bool resume}) async {
    _opening = true;
    try {
      final ok = s.ok ? await _openBound(s, screen, resume: resume) : await _launch(s);
      if (ok && ref.mounted) _inUse = true;
      return ok;
    } finally {
      _opening = false;
    }
  }

  Future<bool> _launch(NavSupport s) {
    if (!s.launchable) return Future.value(false);
    return tracedPlatformCall('launchApp', () => ref.read(platformServiceProvider).launchApp(s.package), args: stockNavigationId);
  }

  Future<bool> _openBound(NavSupport s, NavScreen? screen, {required bool resume}) async {
    final cold = !_bound;
    if (cold) {
      final took = Stopwatch()..start();
      _stateSeen = false;
      final b = await _bridge.bind().timeout(bindWithin, onTimeout: () => const NavBind(false));
      if (!ref.mounted) return false;
      logEvent('navigation', 'bind', {'ok': b.ok, 'ms': took.elapsedMilliseconds, 'fresh': b.fresh});
      if (!b.ok) {
        await _bridge.unbind();
        _absent('bind_failed');
        return _launch(s);
      }
      _bound = true;
      _quiet?.cancel();
      _quiet = Timer(quietAfterBind, () {});
    }
    await _bridge.setTheme(dark: _dark);
    if (screen != null && cold && !_stateSeen && s.watches.contains('state')) {
      await Future<void>.delayed(stateSettle);
      if (!ref.mounted) return false;
    }
    if (screen == null || _routeActive) {
      final ok = await _launch(s);
      if (!ref.mounted) return ok;
      logEvent('navigation', 'open', {
        'screen': resume ? 'resume' : (screen == null ? 'app' : 'route_kept'),
        'ok': ok,
        'cold': cold,
        'route': _routeActive,
      });
      return ok;
    }
    var ok = await _openOnce(screen);
    var retried = false;
    if (!ok && cold && _bound && ref.mounted) {
      retried = true;
      await Future<void>.delayed(retryAfter);
      if (_bound && ref.mounted) ok = await _openOnce(screen);
    }
    if (!ref.mounted) return ok;
    logEvent('navigation', 'open', {'screen': screen.name, 'ok': ok, 'cold': cold, 'retried': retried});
    // The service stays bound: launched as an app, its search still works.
    return ok || await _launch(s);
  }

  Future<bool> _openOnce(NavScreen screen) =>
      _bridge.open(screen.stockName).timeout(openWithin, onTimeout: () => false);

  void _onEvent(String what, Map<Object?, Object?> data) {
    if (!ref.mounted) return;
    switch (what) {
      case 'exit' || 'home':
        _button(what);
      case 'state':
        _state(data['state'] is String ? data['state'] as String : 'unknown');
      case 'progress':
        _progress(data);
      case 'arrival' || 'progress_error':
        logEvent('navigation', what);
      case 'buttons_refused':
        logEvent('navigation', 'buttons_refused');
      default:
        // The binding died or was dropped: Kotlin has let it go.
        if (_bound) logEvent('navigation', 'unbound', {'why': what.isEmpty ? 'unknown' : what});
        _bound = false;
        _inUse = false;
        _routeGone('unbound');
    }
  }

  void _button(String button) {
    // Every callback the app still holds is called for one press.
    if (_press[button]?.isActive ?? false) return;
    _press[button] = Timer(samePress, () {});
    if (_opening || (_quiet?.isActive ?? false)) {
      logEvent('navigation', 'exit_ignored', {'button': button, 'why': _opening ? 'opening' : 'after_bind'});
      return;
    }
    if (button == 'exit') {
      _afterExit?.cancel();
      _afterExit = Timer(homeAfterExit, () {});
      logEvent('navigation', 'exit', {'button': 'exit', 'route': _routeActive});
      _left('exit', toDash: true);
    } else {
      final same = _afterExit?.isActive ?? false;
      logEvent('navigation', 'exit', {'button': 'home', 'after_exit': same, 'route': _routeActive});
      _left('home', toDash: !same);
    }
  }

  /// The rider left the app: the dash comes forward, and the service is
  /// let go unless a route runs (its turns stay on the bar).
  void _left(String why, {required bool toDash}) {
    _inUse = false;
    if (toDash) _toDash();
    if (!_routeActive) _stop(why);
  }

  void _state(String name) {
    _stateSeen = true;
    logEvent('navigation', 'state', {'state': name});
    switch (name) {
      case 'TBT_STARTED':
        if (!_routeActive) _guidance.newRoute();
        _routeActive = true;
      case 'TBT_ENDED':
        _routeGone('ended');
        if (!_inUse && !_opening) _stop('route_end');
    }
  }

  void _routeGone(String why) {
    if (_routeActive || _updates > 0) logEvent('navigation', 'route_end', {'why': why, 'updates': _updates});
    _routeActive = false;
    _updates = 0;
    _shape = null;
    _guidance.clear();
  }

  /// The app's strings go to the bar as they are; the log has their shape
  /// only (which are empty, how long, whether the icon is one known here),
  /// once per change of shape, never their text.
  void _progress(Map<Object?, Object?> data) {
    String f(String k) => data[k] is String ? data[k] as String : '';
    final icon = f('icon');
    final kind = olaTurnKind(icon);
    final g = OlaMapsGuidance(instruction: f('instruction'), distance: f('distance'), time: f('time'), total: f('total'), kind: kind);
    _updates++;
    const fields = ['distance', 'icon', 'instruction', 'time', 'total'];
    final present = [for (final k in fields) if (f(k).isNotEmpty) k];
    final iconKind = icon.isEmpty ? 'none' : (kind?.name ?? 'unknown');
    final shape = '${present.join(',')}|$iconKind';
    if (shape != _shape) {
      _shape = shape;
      logEvent('navigation', 'progress', {
        'n': _updates,
        'present': present,
        'len': {for (final k in fields) k: f(k).length},
        'icon': iconKind,
        'route': _routeActive,
      });
    }
    _guidance.show(g);
  }

  void _toDash() {
    tracedPlatformCall('bringToFront', ref.read(platformServiceProvider).bringToFront).catchError((Object _) => false);
  }

  /// Lets the service go. A second call does nothing.
  void stop() => _stop('asked');

  void _stop(String why) {
    if (!_bound) return;
    _bound = false;
    logEvent('navigation', 'unbound', {'why': why});
    _routeGone(why);
    unawaited(_bridge.unbind());
  }
}
