import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/battery_health.dart';
import '../models/scooter_model.dart';
import '../models/speed_over_read.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import 'battery_health_state.dart';
import 'projection_nav.dart';
import 'riding_lockout.dart';
import 'speed_over_read_state.dart';
import 'theme_state.dart';

/// The keys of `ProjectionContract.kt` (android/projection-contract), which
/// OpenDash Auto and OpenDash Play compile from their own copies. Kept equal
/// to it by hand: a change there is a change here.
abstract final class ProjectionKeys {
  static const batteryPct = 'battery_pct';
  static const rangeKm = 'range_km';
  static const lowBattery = 'low_battery';
  static const capacityWh = 'capacity_wh';
  static const whPerKm = 'wh_per_km';
  static const charging = 'charging';
  static const speedKmh = 'speed_kmh';
  static const riding = 'riding';
  static const gear = 'gear';
  static const night = 'night';
  static const make = 'make';
  static const model = 'model';

  static const gearPark = 'park';
  static const gearDrive = 'drive';
  static const gearReverse = 'reverse';
}

/// The usable pack energy the scooter's own figures imply: its Wh/km today
/// times its range, over the charge that range is for. Null until all three
/// are there, and below 20 % charge, where a percent is too coarse for it.
/// Never a model's number: a scooter that has not said is not known.
int? projectionCapacityWh(VehicleData v) {
  final whPerKm = v.rideEfficiency;
  final range = scooterRangeKm(v);
  if (!v.socKnown || !v.rangeKnown || whPerKm <= 0 || range <= 0 || v.batterySoc < 20) return null;
  final wh = whPerKm * range / (v.batterySoc / 100);
  return (wh / 100).round() * 100;
}

/// The vehicle as the phone is told it (`MSG_VEHICLE`). A key is left out
/// while OpenDash does not know it, never sent as 0.
///
/// The speed is true speed: the phone dead-reckons with it (CarPlay's
/// PASCD, Android Auto's speed sensor) beside its own GPS speed, so it
/// is the dash reading over this scooter's learned [overRead] once there
/// is one, and the dash reading until then. The dashboard is never told.
Map<String, Object> projectionSnapshot(
  VehicleData v, {
  required TrueRange range,
  required bool riding,
  required bool night,
  double overRead = 0,
}) {
  final live = v.hhmisKnown;
  final learned = v.socKnown && range.confidencePercent >= TrueRange.replacesStockAt && range.trueRangeKm > 0;
  final rangeKm = learned ? range.trueRangeKm : (v.rangeKnown ? scooterRangeKm(v) : null);
  final capacity = projectionCapacityWh(v);
  final gear = !live
      ? null
      : v.reverse
          ? ProjectionKeys.gearReverse
          : v.vehicleState.motorOn
              ? ProjectionKeys.gearDrive
              : v.vehicleState == VehicleState.parked || v.vehicleState == VehicleState.charging
                  ? ProjectionKeys.gearPark
                  : null;
  final model = ScooterModel.nameFor(v.vehicleType);
  return {
    if (v.socKnown) ProjectionKeys.batteryPct: v.batterySoc.clamp(0, 100),
    ProjectionKeys.rangeKm: ?rangeKm?.toDouble(),
    if (v.socKnown)
      ProjectionKeys.lowBattery: v.alerts.any((a) => a.kind == AlertKind.lowBattery || a.kind == AlertKind.criticalBattery),
    ProjectionKeys.capacityWh: ?capacity,
    if (v.rideEfficiency > 0) ProjectionKeys.whPerKm: v.rideEfficiency,
    if (live) ProjectionKeys.charging: v.isCharging,
    if (live && v.speedTrusted) ProjectionKeys.speedKmh: SpeedOverRead.trueKmh(v.speed, overRead),
    ProjectionKeys.riding: riding,
    ProjectionKeys.gear: ?gear,
    ProjectionKeys.night: night,
    ProjectionKeys.make: 'Ola',
    ProjectionKeys.model: ?model,
  };
}

final projectionSnapshotProvider = Provider.autoDispose<Map<String, Object>>(
  (ref) => projectionSnapshot(
    ref.watch(vehicleProvider),
    range: ref.watch(trueRangeProvider),
    riding: ref.watch(ridingLockoutProvider),
    // The style on screen, whatever chose it: never the ambient reading.
    night: !ref.watch(uiThemeProvider.select((t) => t.isLight)),
    overRead: ref.watch(speedOverReadProvider),
  ),
);

/// Decides when a snapshot goes: at once when anything but the speed
/// changed, the speed alone at most every [speedEvery].
class SnapshotGate {
  static const speedEvery = Duration(milliseconds: 500);

  Map<String, Object>? _sent;
  Duration? _sentAt;

  /// When [offer] held a speed back: offer the latest again after this.
  Duration? retryIn;

  /// What to send now, or null.
  Map<String, Object>? offer(Map<String, Object> next, Duration now) {
    retryIn = null;
    final sent = _sent;
    if (sent != null && mapEquals(sent, next)) return null;
    final speedOnly = sent != null &&
        sent.length == next.length &&
        next.keys.every((k) => k == ProjectionKeys.speedKmh || sent[k] == next[k]) &&
        sent.containsKey(ProjectionKeys.speedKmh) == next.containsKey(ProjectionKeys.speedKmh);
    final at = _sentAt;
    if (speedOnly && at != null && now - at < speedEvery) {
      retryIn = speedEvery - (now - at);
      return null;
    }
    _sent = next;
    _sentAt = now;
    return next;
  }

  /// A new app linked: the next offer goes whatever it holds.
  void reset() {
    _sent = null;
    _sentAt = null;
    retryIn = null;
  }
}

/// The Kotlin side (`ProjectionLinkService.kt`): a relay to the apps.
abstract class ProjectionBridge {
  set onEvent(void Function(String method, Map<Object?, Object?> args)? handler);
  void sendVehicle(Map<String, Object> snapshot);
  Future<List<Map<Object?, Object?>>> clients();
}

class ChannelProjectionBridge implements ProjectionBridge {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.projection');

  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? handler) {
    try {
      _channel.setMethodCallHandler(
        handler == null
            ? null
            : (call) async {
                handler(call.method, call.arguments as Map<Object?, Object?>? ?? const {});
                return null;
              },
      );
    } catch (_) {}
  }

  @override
  void sendVehicle(Map<String, Object> snapshot) {
    try {
      unawaited(_channel.invokeMethod<int>('vehicle', snapshot).catchError((_) => null));
    } catch (_) {}
  }

  @override
  Future<List<Map<Object?, Object?>>> clients() async {
    try {
      final list = await _channel.invokeListMethod<Object?>('clients') ?? const [];
      return [for (final c in list) if (c is Map) c];
    } catch (_) {
      return const [];
    }
  }
}

final projectionBridgeProvider = Provider<ProjectionBridge>((ref) => ChannelProjectionBridge());

class ProjectionClient {
  const ProjectionClient({required this.app, this.version = 0, this.build = 0, this.session});
  final String app;
  final int version;
  final int build;
  final ProjectionSession? session;

  ProjectionClient withSession(ProjectionSession s) => ProjectionClient(app: app, version: version, build: build, session: s);
}

/// OpenDash's side of the link to OpenDash Auto and OpenDash Play
/// (`ProjectionContract.kt`): which apps are linked and in what session,
/// their guidance into [projectionNavProvider], and the vehicle out to them
/// while any is linked. Every rule about what the phone is told is here.
final projectionLinkProvider = NotifierProvider<ProjectionLink, Map<String, ProjectionClient>>(ProjectionLink.new);

class ProjectionLink extends Notifier<Map<String, ProjectionClient>> {
  final _gate = SnapshotGate();
  final _clock = Stopwatch()..start();

  /// Test hook: fake time for the speed throttle.
  @visibleForTesting
  static Duration Function()? elapsed;
  ProviderSubscription<Map<String, Object>>? _snapshots;
  Timer? _retry;
  Map<String, Object>? _latest;

  @override
  Map<String, ProjectionClient> build() {
    final bridge = ref.watch(projectionBridgeProvider);
    bridge.onEvent = _onEvent;
    ref.onDispose(() {
      bridge.onEvent = null;
      _retry?.cancel();
      _snapshots?.close();
      _snapshots = null;
    });
    unawaited(_recover(bridge));
    return const {};
  }

  /// Apps that linked before this Dart started (a recreated activity).
  Future<void> _recover(ProjectionBridge bridge) async {
    final list = await bridge.clients();
    if (!ref.mounted || list.isEmpty) return;
    for (final c in list) {
      final app = c['app'];
      if (app is! String) continue;
      _hello(app, c['version'] as int? ?? 0, c['build'] as int? ?? 0, recovered: true);
      final s = ProjectionSession.parse(c['session']);
      if (s != null) _session(app, s);
    }
  }

  void _onEvent(String method, Map<Object?, Object?> a) {
    final app = a['app'];
    if (app is! String || app.isEmpty) return;
    switch (method) {
      case 'hello':
        _hello(app, a['version'] as int? ?? 0, a['build'] as int? ?? 0);
      case 'session':
        final s = ProjectionSession.parse(a['session']);
        if (s != null) _session(app, s);
      case 'nav':
        if (!state.containsKey(app)) return;
        ref.read(projectionNavProvider.notifier).update(ProjectionGuidance.fromArgs(app, a));
      case 'navEnd':
        ref.read(projectionNavProvider.notifier).end(app);
      case 'event':
        logEvent('projection', 'app_event', {'app': app, 'event': a['event'], 'detail': a['detail']});
      case 'gone':
        _gone(app, a['why'] as String? ?? '');
    }
  }

  void _hello(String app, int version, int build, {bool recovered = false}) {
    state = {...state, app: ProjectionClient(app: app, version: version, build: build, session: state[app]?.session)};
    logEvent('projection', 'hello', {'app': app, 'version': version, 'build': build, 'clients': state.length, if (recovered) 'recovered': true});
    _gate.reset();
    if (_snapshots == null) {
      _snapshots = ref.listen(projectionSnapshotProvider, (_, next) => _offer(next), fireImmediately: true);
    } else {
      _offer(_snapshots!.read());
    }
  }

  void _session(String app, ProjectionSession s) {
    final c = state[app];
    if (c == null || c.session == s) return;
    state = {...state, app: c.withSession(s)};
    logEvent('projection', 'session', {'app': app, 'session': s.name, 'from': c.session?.name});
    ref.read(projectionNavProvider.notifier).session(app, s);
  }

  void _gone(String app, String why) {
    if (!state.containsKey(app)) return;
    state = {...state}..remove(app);
    logEvent('projection', 'gone', {'app': app, 'why': why, 'clients': state.length});
    ref.read(projectionNavProvider.notifier).gone(app);
    if (state.isEmpty) {
      _retry?.cancel();
      _retry = null;
      _snapshots?.close();
      _snapshots = null;
      _latest = null;
    }
  }

  void _offer(Map<String, Object> next) {
    _latest = next;
    final send = _gate.offer(next, elapsed?.call() ?? _clock.elapsed);
    if (send != null) {
      _retry?.cancel();
      _retry = null;
      ref.read(projectionBridgeProvider).sendVehicle(send);
      return;
    }
    final wait = _gate.retryIn;
    if (wait != null && _retry == null) {
      _retry = Timer(wait, () {
        _retry = null;
        final latest = _latest;
        if (ref.mounted && latest != null && _snapshots != null) _offer(latest);
      });
    }
  }
}
