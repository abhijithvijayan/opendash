import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../widgets/overlays/nav_bar.dart' show TurnKind;
import 'format_settings.dart';
import 'nav_notifications.dart';
import 'stock_navigation.dart' show olaMapsGuidanceProvider;
import 'toast_state.dart';

/// A projection app's phone session (`ProjectionContract.SESSION_*`).
enum ProjectionSession {
  idle,
  connecting,
  projecting;

  static ProjectionSession? parse(Object? s) => switch (s) {
        'idle' => idle,
        'connecting' => connecting,
        'projecting' => projecting,
        _ => null,
      };
}

/// The phone's turn-by-turn, as a projection app sent it (`MSG_NAV`).
/// The instruction and the road are shown, never logged.
class ProjectionGuidance {
  const ProjectionGuidance({
    required this.app,
    this.maneuver = 'unknown',
    this.instruction = '',
    this.road = '',
    this.turnM,
    this.remainingM,
    this.remainingS,
  });

  factory ProjectionGuidance.fromArgs(String app, Map<Object?, Object?> a) => ProjectionGuidance(
        app: app,
        maneuver: a['maneuver'] as String? ?? 'unknown',
        instruction: (a['instruction'] as String? ?? '').trim(),
        road: (a['road'] as String? ?? '').trim(),
        turnM: _metres(a['turn_m']),
        remainingM: _metres(a['remaining_m']),
        remainingS: _metres(a['remaining_s']),
      );

  final String app;
  final String maneuver;
  final String instruction;
  final String road;
  final int? turnM;
  final int? remainingM;
  final int? remainingS;

  TurnKind get kind => turnKindForManeuver(maneuver);

  @override
  bool operator ==(Object other) =>
      other is ProjectionGuidance &&
      other.app == app &&
      other.maneuver == maneuver &&
      other.instruction == instruction &&
      other.road == road &&
      other.turnM == turnM &&
      other.remainingM == remainingM &&
      other.remainingS == remainingS;

  @override
  int get hashCode => Object.hash(app, maneuver, instruction, road, turnM, remainingM, remainingS);
}

int? _metres(Object? v) => v is num && v >= 0 ? v.toInt() : null;

/// The phone's structured maneuver (`ProjectionContract.MANEUVER_*`) as the
/// bar draws it: no keyword guessing for this source.
TurnKind turnKindForManeuver(String maneuver) => switch (maneuver) {
      'straight' || 'depart' || 'merge' => TurnKind.straight,
      'left' || 'sharp_left' => TurnKind.left,
      'right' || 'sharp_right' => TurnKind.right,
      'slight_left' || 'fork_left' => TurnKind.slightLeft,
      'slight_right' || 'fork_right' => TurnKind.slightRight,
      'u_turn' => TurnKind.uTurn,
      'arrive' => TurnKind.arrive,
      _ => TurnKind.unknown,
    };

String _maneuverWords(String maneuver) => switch (maneuver) {
      'straight' => 'Continue straight',
      'depart' => 'Head out',
      'merge' => 'Merge',
      'left' => 'Turn left',
      'sharp_left' => 'Sharp left',
      'right' => 'Turn right',
      'sharp_right' => 'Sharp right',
      'slight_left' => 'Slight left',
      'slight_right' => 'Slight right',
      'fork_left' => 'Keep left',
      'fork_right' => 'Keep right',
      'u_turn' => 'Make a U-turn',
      'roundabout' => 'At the roundabout',
      'arrive' => 'Arrive',
      _ => 'Continue',
    };

/// A distance to a turn or to the end, as the bar shows Ola Maps' ("400 m",
/// "7.6 km"), in the rider's unit.
String formatNavDistance(int metres, {required bool useMiles}) {
  if (useMiles) {
    final miles = metres / 1000 / kmPerMile;
    if (miles < 0.1) return '${((metres * 3.28084) / 50).round() * 50} ft';
    return miles < 10 ? '${miles.toStringAsFixed(1)} mi' : '${miles.round()} mi';
  }
  if (metres < 100) return '${(metres / 10).round() * 10} m';
  if (metres < 1000) return '${(metres / 50).round() * 50} m';
  final km = metres / 1000;
  return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
}

/// How long the rest of the route takes, as Ola Maps' "23 min".
String formatNavDuration(int seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 1) return '<1 min';
  if (minutes < 60) return '$minutes min';
  final m = minutes % 60;
  return m == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $m min';
}

class ProjectionNav {
  const ProjectionNav({this.sessions = const {}, this.guidance, this.dismissed = false, this.inGrace = false});

  /// Each linked projection app's session, by its `K_APP`.
  final Map<String, ProjectionSession> sessions;

  /// The phone's current guidance; null when there is none.
  final ProjectionGuidance? guidance;

  /// The rider closed the bar on it: hidden for this trip
  /// ([ProjectionNavNotifier.sameTrip]).
  final bool dismissed;

  /// The session left projecting a moment ago but the app is still linked.
  final bool inGrace;

  /// Whether the dashboard shows it: guidance from an app that is
  /// projecting, or was until [ProjectionNavNotifier.grace] ago.
  bool get shown {
    final g = guidance;
    if (g == null || dismissed) return false;
    return sessions[g.app] == ProjectionSession.projecting || inGrace;
  }

  ProjectionNav copyWith({
    Map<String, ProjectionSession>? sessions,
    ProjectionGuidance? guidance,
    bool clearGuidance = false,
    bool? dismissed,
    bool? inGrace,
  }) =>
      ProjectionNav(
        sessions: sessions ?? this.sessions,
        guidance: clearGuidance ? null : guidance ?? this.guidance,
        dismissed: dismissed ?? this.dismissed,
        inGrace: inGrace ?? this.inGrace,
      );
}

/// Turn-by-turn from OpenDash Auto and OpenDash Play, fed by the projection
/// link (`projection_link.dart`). Kept on the dashboard once the rider comes
/// back to it from the phone's screen, as a car's cluster does.
final projectionNavProvider = NotifierProvider<ProjectionNavNotifier, ProjectionNav>(ProjectionNavNotifier.new);

class ProjectionNavNotifier extends Notifier<ProjectionNav> {
  /// How long guidance stays after the session stops projecting while the
  /// app is still linked: a phone link that drops for a moment.
  static const grace = Duration(seconds: 30);

  /// Guidance that ends and starts again from the same app within this is
  /// the same trip: a bar the rider closed stays closed. CarPlay's glance
  /// ends and restarts mid-route (13:36:15 end, 13:36:21 start and end on
  /// the owner's ride of 2026-12-24), and the closed bar came back.
  static const sameTrip = Duration(minutes: 3);
  Timer? _grace;

  /// The app whose trip the rider closed the bar on, kept for [sameTrip]
  /// after its guidance ends, and dropped when its session ends.
  String? _closedTrip;
  Timer? _closedTripTimer;

  @override
  ProjectionNav build() {
    ref.onDispose(() {
      _grace?.cancel();
      _closedTripTimer?.cancel();
    });
    return const ProjectionNav();
  }

  void session(String app, ProjectionSession s) {
    final was = state.sessions[app];
    final sessions = {...state.sessions, app: s};
    if (s == ProjectionSession.idle) {
      state = state.copyWith(sessions: sessions);
      _endFor(app, 'idle');
      _forgetTrip(app);
      return;
    }
    final guidanceHere = state.guidance?.app == app;
    if (s == ProjectionSession.projecting) {
      if (guidanceHere) _stopGrace();
      state = state.copyWith(sessions: sessions, inGrace: guidanceHere ? false : null);
      return;
    }
    if (was == ProjectionSession.projecting && guidanceHere) {
      _grace?.cancel();
      _grace = Timer(grace, () {
        _grace = null;
        if (ref.mounted) state = state.copyWith(inGrace: false);
      });
      state = state.copyWith(sessions: sessions, inGrace: true);
      return;
    }
    state = state.copyWith(sessions: sessions);
  }

  void update(ProjectionGuidance g) {
    final had = state.guidance;
    if (had != null && had.app != g.app && state.shown) return;
    if (had == null || had.app != g.app) {
      final hidden = _closedTrip == g.app;
      logEvent('projection', 'nav_start', {
        'app': g.app,
        'projecting': state.sessions[g.app] == ProjectionSession.projecting,
        if (hidden) 'hidden': true,
      });
      if (hidden) {
        _closedTripTimer?.cancel();
        _closedTripTimer = null;
      }
      state = state.copyWith(guidance: g, dismissed: hidden);
      return;
    }
    state = state.copyWith(guidance: g);
  }

  void end(String app) => _endFor(app, 'phone');

  /// The app let go of the link.
  void gone(String app) {
    final sessions = {...state.sessions}..remove(app);
    state = state.copyWith(sessions: sessions);
    _endFor(app, 'gone');
    _forgetTrip(app);
  }

  /// The bar's close: hidden for the rest of this trip. Guidance that
  /// pauses and comes back within [sameTrip] stays hidden; a new trip
  /// after a longer pause, or a new phone session, shows again.
  void dismiss() {
    final g = state.guidance;
    if (g == null || state.dismissed) return;
    logEvent('projection', 'nav_dismiss', {'app': g.app});
    _closedTripTimer?.cancel();
    _closedTripTimer = null;
    _closedTrip = g.app;
    state = state.copyWith(dismissed: true);
    ref.read(toastProvider.notifier).show(hiddenForTripText, type: ToastType.info);
  }

  static const hiddenForTripText = 'Hidden for this trip';

  void _endFor(String app, String why) {
    if (state.guidance?.app != app) return;
    _stopGrace();
    logEvent('projection', 'nav_end', {'app': app, 'why': why});
    if (_closedTrip == app) {
      _closedTripTimer?.cancel();
      _closedTripTimer = Timer(sameTrip, () {
        _closedTripTimer = null;
        if (_closedTrip == app) _closedTrip = null;
      });
    }
    state = state.copyWith(clearGuidance: true, dismissed: false, inGrace: false);
  }

  void _forgetTrip(String app) {
    if (_closedTrip != app) return;
    _closedTrip = null;
    _closedTripTimer?.cancel();
    _closedTripTimer = null;
  }

  void _stopGrace() {
    _grace?.cancel();
    _grace = null;
  }
}

enum NavSource { none, olaMaps, projection, phoneApp }

/// What the dashboard's navigation bar shows: Ola Maps' own guidance, a
/// projection app's ([ProjectionNav.shown]) or a navigation app's on the
/// head unit, read from its notification ([PhoneNav.shown]).
class DashNav {
  const DashNav({
    required this.source,
    this.instruction = '',
    this.distance = '',
    this.time = '',
    this.total = '',
    this.kind,
    this.icon,
    this.iconMono = false,
  });

  static const none = DashNav(source: NavSource.none);

  final NavSource source;
  final String instruction;
  final String distance;
  final String time;
  final String total;

  /// The structured turn: the phone's, or Ola Maps' icon name where it is
  /// one known here; null when the instruction text is all there is.
  final TurnKind? kind;

  /// The app's own turn arrow (a PNG), drawn instead of [kind]; tinted to
  /// the theme when [iconMono].
  final Uint8List? icon;
  final bool iconMono;

  bool get active => source != NavSource.none;

  @override
  bool operator ==(Object other) =>
      other is DashNav &&
      other.source == source &&
      other.instruction == instruction &&
      other.distance == distance &&
      other.time == time &&
      other.total == total &&
      other.kind == kind &&
      identical(other.icon, icon) &&
      other.iconMono == iconMono;

  @override
  int get hashCode => Object.hash(source, instruction, distance, time, total, kind, icon, iconMono);
}

/// When each source's current guidance started, in order: the source whose
/// trip started last is the one the bar shows. Started, not updated: two
/// apps guiding at once would otherwise take turns on the bar every second.
final navStartsProvider = NotifierProvider<NavStarts, Map<NavSource, int>>(NavStarts.new);

class NavStarts extends Notifier<Map<NavSource, int>> {
  int _n = 0;

  @override
  Map<NavSource, int> build() {
    void mark(NavSource s) => state = {...state, s: ++_n};
    ref.listen(olaMapsGuidanceProvider.select((g) => g != null), (was, now) {
      if (now && was != true) mark(NavSource.olaMaps);
    });
    ref.listen(vehicleProvider.select((v) => v.navActive), (was, now) {
      if (now && was != true) mark(NavSource.olaMaps);
    });
    ref.listen(projectionNavProvider.select((p) => p.shown ? p.guidance?.app : null), (was, now) {
      if (now != null && now != was) mark(NavSource.projection);
    });
    ref.listen(phoneNavProvider.select((p) => p.shown ? p.guidance?.key : null), (was, now) {
      if (now != null && now != was) mark(NavSource.phoneApp);
    });
    return const {};
  }
}

final dashNavProvider = Provider<DashNav>((ref) {
  final starts = ref.watch(navStartsProvider);
  final candidates = <DashNav>[];
  // Ola Maps' own service, while OpenDash is bound to it
  // (`StockNavigation`): its strings as they came.
  final bound = ref.watch(olaMapsGuidanceProvider);
  final ola = ref.watch(
    vehicleProvider.select(
      (v) => (v.navActive, v.nextTurnDirection, v.distanceToTurn, v.navTotalTime, v.navTotalDistance),
    ),
  );
  if (bound != null) {
    candidates.add(DashNav(source: NavSource.olaMaps, instruction: bound.instruction, distance: bound.distance, time: bound.time, total: bound.total, kind: bound.kind));
  } else if (ola.$1) {
    candidates.add(DashNav(source: NavSource.olaMaps, instruction: ola.$2, distance: ola.$3, time: ola.$4, total: ola.$5));
  }
  final p = ref.watch(projectionNavProvider);
  final g = p.guidance;
  if (g != null && p.shown) {
    final useMiles = ref.watch(useMilesProvider);
    candidates.add(DashNav(
      source: NavSource.projection,
      instruction: g.instruction.isNotEmpty
          ? g.instruction
          : g.road.isNotEmpty && g.maneuver != 'arrive'
              ? '${_maneuverWords(g.maneuver)} onto ${g.road}'
              : _maneuverWords(g.maneuver),
      distance: g.turnM == null ? '' : formatNavDistance(g.turnM!, useMiles: useMiles),
      time: g.remainingS == null ? '' : formatNavDuration(g.remainingS!),
      total: g.remainingM == null ? '' : formatNavDistance(g.remainingM!, useMiles: useMiles),
      kind: g.kind,
    ));
  }
  final phone = ref.watch(phoneNavProvider);
  final pg = phone.guidance;
  // Ola Maps' notification while its own service is heard is the same
  // route, told less well.
  if (pg != null && phone.shown && !(pg.app == NavApp.olaMaps && candidates.any((c) => c.source == NavSource.olaMaps))) {
    candidates.add(DashNav(
      source: NavSource.phoneApp,
      instruction: pg.line,
      distance: pg.distance,
      time: pg.time,
      total: pg.total,
      kind: pg.icon == null ? pg.kind : null,
      icon: pg.icon,
      iconMono: pg.iconMono,
    ));
  }
  if (candidates.isEmpty) return DashNav.none;
  // Newest start wins; with no start seen, the order above.
  var best = candidates.first;
  for (final c in candidates.skip(1)) {
    if ((starts[c.source] ?? -1) > (starts[best.source] ?? -1)) best = c;
  }
  return best;
});

/// The bar's close, for whichever source it shows.
void dismissDashNav(WidgetRef ref) {
  switch (ref.read(dashNavProvider).source) {
    case NavSource.olaMaps:
      if (ref.read(olaMapsGuidanceProvider) != null) {
        ref.read(olaMapsGuidanceProvider.notifier).dismiss();
      } else {
        ref.read(vehicleProvider.notifier).dismissNav();
      }
    case NavSource.projection:
      ref.read(projectionNavProvider.notifier).dismiss();
    case NavSource.phoneApp:
      ref.read(phoneNavProvider.notifier).dismiss();
    case NavSource.none:
      break;
  }
}
