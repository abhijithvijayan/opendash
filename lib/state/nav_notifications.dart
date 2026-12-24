import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../widgets/overlays/nav_bar.dart' show TurnKind, turnKindFor;
import 'toast_state.dart';

/// A navigation app on the head unit whose turn-by-turn notification the
/// dash reads. [id] is what the log names it by.
enum NavApp {
  googleMaps('google_maps', 'Google Maps', ['com.google.android.apps.maps']),
  waze('waze', 'Waze', ['com.waze']),
  organicMaps('organic_maps', 'Organic Maps', ['app.organicmaps', 'app.organicmaps.web', 'app.organicmaps.debug', 'app.organicmaps.beta']),
  osmand('osmand', 'OsmAnd', ['net.osmand', 'net.osmand.plus', 'net.osmand.dev']),
  here('here', 'HERE WeGo', ['com.here.app.maps']),
  olaMaps('ola_maps', 'Ola Maps', ['com.olaelectric.olaevnavigation']),
  magicEarth('magic_earth', 'Magic Earth', ['com.generalmagic.magicearth']),
  sygic('sygic', 'Sygic', ['com.sygic.aura']),

  /// Any other app that marks its notification as navigation.
  other('other', '', []);

  const NavApp(this.id, this.label, this.packages);
  final String id;
  final String label;
  final List<String> packages;

  static NavApp of(String package) {
    for (final a in values) {
      if (a.packages.contains(package)) return a;
    }
    return other;
  }

  static List<String> get watched => [for (final a in values) ...a.packages];
}

/// `Notification.CATEGORY_NAVIGATION`.
const navCategory = 'navigation';

/// Ola Maps' notification (the Mapbox SDK's `MapboxNavigationNotification`
/// in 4.2.73 and 7.1.17) is a custom layout with no title or text, and
/// category `service`: these are its views.
abstract final class OlaMapsViews {
  static const instruction = 'notificationInstructionText';
  static const distance = 'notificationDistanceText';
  static const arrival = 'notificationArrivalText';
  static const arrow = 'maneuverImage';
}

/// Custom-layout views whose picture is the turn arrow.
const navImageViews = [OlaMapsViews.arrow];

/// OpenDash's own and its projection apps: their guidance comes over the
/// projection link (`projection_nav.dart`), never from a notification.
bool _ours(String package) => package.startsWith('in.abhijithvijayan.opendash');

/// One notification as `NavNotifications.kt` relays it: the fields that
/// were there, as they were.
class NavPost {
  const NavPost({
    required this.package,
    required this.key,
    this.category,
    this.ongoing = false,
    this.title = '',
    this.text = '',
    this.subText = '',
    this.bigText = '',
    this.infoText = '',
    this.icon,
    this.iconKept = false,
    this.iconMono = false,
    this.views = const {},
  });

  factory NavPost.fromMap(Map<Object?, Object?> m) {
    String s(String k) => m[k] is String ? (m[k] as String).trim() : '';
    final icon = m['icon'];
    return NavPost(
      package: s('package'),
      key: s('key'),
      category: m['category'] as String?,
      ongoing: m['ongoing'] == true,
      title: s('title'),
      text: s('text'),
      subText: s('subText'),
      bigText: s('bigText'),
      infoText: s('infoText'),
      icon: icon is Uint8List ? icon : (icon is List<int> ? Uint8List.fromList(icon) : null),
      iconKept: m['iconKept'] == true,
      iconMono: m['iconMono'] == true,
      views: {
        for (final MapEntry(:key, :value) in ((m['views'] as Map?) ?? const {}).entries)
          if (key is String && value is String && value.trim().isNotEmpty) key: value.trim(),
      },
    );
  }

  final String package;
  final String key;
  final String? category;
  final bool ongoing;
  final String title;
  final String text;
  final String subText;
  final String bigText;
  final String infoText;

  /// The large icon as a PNG, when it changed since the last post.
  final Uint8List? icon;

  /// The large icon is the one sent before.
  final bool iconKept;

  /// The icon is one colour on a clear ground: the bar tints it.
  final bool iconMono;

  /// The texts of a custom layout, by view resource name, sent only when
  /// the notification has no title or text (Ola Maps).
  final Map<String, String> views;

  NavApp get app => NavApp.of(package);

  /// Which fields were there, for the log (never what they said).
  List<String> get present => [
        if (title.isNotEmpty) 'title',
        if (text.isNotEmpty) 'text',
        if (subText.isNotEmpty) 'subText',
        if (bigText.isNotEmpty) 'bigText',
        if (infoText.isNotEmpty) 'infoText',
        for (final k in views.keys) 'view:$k',
      ];
}

/// The next turn as read from an app's notification. Its strings are shown
/// as the app wrote them, never logged.
class PhoneNavGuidance {
  const PhoneNavGuidance({
    required this.app,
    required this.key,
    this.instruction = '',
    this.road = '',
    this.distance = '',
    this.time = '',
    this.total = '',
    this.icon,
    this.iconMono = false,
  });

  final NavApp app;
  final String key;

  /// The maneuver ("Turn left onto MG Road").
  final String instruction;

  /// The road, where the app gave it apart from the maneuver.
  final String road;

  /// To the turn ("300 m").
  final String distance;

  /// What is left of the trip: its time ("23 min") or arrival ("ETA 14:05").
  final String time;

  /// Its distance ("7.6 km").
  final String total;

  /// The app's own turn arrow.
  final Uint8List? icon;
  final bool iconMono;

  /// What the bar's line says: the maneuver, with the road when the
  /// maneuver does not already name it.
  String get line {
    if (road.isEmpty || instruction.contains(road)) return instruction.isEmpty ? road : instruction;
    if (instruction.isEmpty) return road;
    final joins = RegExp(r'^(onto|on|to|toward|towards|into|via)\b', caseSensitive: false).hasMatch(road);
    return joins ? '$instruction $road' : '$instruction · $road';
  }

  /// The turn drawn from the words when the app sent no arrow.
  TurnKind get kind => turnKindFor(line);

  PhoneNavGuidance withIcon(Uint8List? icon, bool mono) => PhoneNavGuidance(
        app: app,
        key: key,
        instruction: instruction,
        road: road,
        distance: distance,
        time: time,
        total: total,
        icon: icon,
        iconMono: mono,
      );

  @override
  bool operator ==(Object other) =>
      other is PhoneNavGuidance &&
      other.app == app &&
      other.key == key &&
      other.instruction == instruction &&
      other.road == road &&
      other.distance == distance &&
      other.time == time &&
      other.total == total &&
      identical(other.icon, icon) &&
      other.iconMono == iconMono;

  @override
  int get hashCode => Object.hash(app, key, instruction, road, distance, time, total, icon, iconMono);
}

const _unit = r'(?:km|kms|m|mi|ft|yd|meters?|metres?|kilometers?|kilometres?|miles?|feet|yards?)';
final _wholeDistance = RegExp('^(?:in\\s+)?(\\d+(?:[.,]\\d+)?)\\s?$_unit\\.?\$', caseSensitive: false);
final _leadingDistance = RegExp('^(?:in\\s+)?(\\d+(?:[.,]\\d+)?\\s?$_unit)\\b\\.?[\\s,:·•|–—-]*(.+)\$', caseSensitive: false);
final _trailingDistance = RegExp('^(.+?)[\\s,:·•|–—-]+(?:in\\s+)?(\\d+(?:[.,]\\d+)?\\s?$_unit)\\.?\$', caseSensitive: false);
final _duration = RegExp(r'^\d+\s?(?:min|mins|minutes?|h|hr|hrs|hours?)(?:\s+\d+\s?(?:min|mins|minutes?))?$', caseSensitive: false);
final _clock = RegExp(r'\b\d{1,2}[:.]\d{2}\b(?:\s?[ap]\.?m\.?)?', caseSensitive: false);
final _arrival = RegExp(r'\b(?:eta|arrival|arrive|arriving)\b', caseSensitive: false);
final _turnWords = RegExp(
  r'\b(?:turn|keep|bear|slight|sharp|exit|take|roundabout|rotary|merge|head|continue|u-?turn|destination|arrive|ramp|fork|straight|left|right|north|south|east|west)\b',
  caseSensitive: false,
);
final _noise = RegExp(r'\b(?:tap|touch) to\b|\bis running\b|\brunning in (?:the )?background\b|\bis navigating\b', caseSensitive: false);

String _distance(String s) {
  final m = _wholeDistance.firstMatch(s);
  return m == null ? '' : s.replaceFirst(RegExp(r'^in\s+', caseSensitive: false), '');
}

/// A trip line ("23 min · 7.6 km · 14:05 ETA"): its time and distance, or
/// null when [s] is not one.
({String time, String total})? _trip(String s) {
  final parts = s.split(RegExp(r'\s*[·•|,]\s*')).where((p) => p.isNotEmpty).toList();
  var time = '', total = '', eta = '';
  var other = 0;
  for (final p in parts) {
    if (time.isEmpty && _duration.hasMatch(p)) {
      time = p;
    } else if (total.isEmpty && _wholeDistance.hasMatch(p)) {
      total = p;
    } else if (eta.isEmpty && (_clock.hasMatch(p) || _arrival.hasMatch(p)) && !_turnWords.hasMatch(p.replaceAll(_arrival, ''))) {
      eta = p;
    } else {
      other++;
    }
  }
  final found = [time, total, eta].where((x) => x.isNotEmpty).length;
  // One distance alone is a turn's, not a trip's.
  if (found == 0 || other > 0 || (found == 1 && total.isNotEmpty)) return null;
  return (time: time.isNotEmpty ? time : eta, total: total);
}

/// Reads [post] as guidance, or null when it is not (a "running in the
/// background" notice, a notification with nothing in it, one of OpenDash's
/// own). Each app's notification puts things in its own fields; what is not
/// known here is read field by field: a distance, a trip line, a maneuver,
/// a road.
PhoneNavGuidance? parseNavPost(NavPost post) {
  if (_ours(post.package)) return null;
  final app = post.app;
  if (app == NavApp.olaMaps && post.views.containsKey(OlaMapsViews.instruction)) {
    // "Turn left onto …", "300 m", "6:42 pm ETA": as the app shows them.
    final instruction = post.views[OlaMapsViews.instruction]!;
    final distance = post.views[OlaMapsViews.distance] ?? '';
    if (!post.ongoing) return null;
    return PhoneNavGuidance(
      app: app,
      key: post.key,
      instruction: instruction,
      distance: distance,
      time: post.views[OlaMapsViews.arrival] ?? '',
      icon: post.icon,
      iconMono: post.iconMono,
    );
  }
  final fields = switch (app) {
    // Title: the distance ("300 m") or, near the turn, the maneuver; text:
    // the maneuver or the road; sub text: "23 min · 7.6 km · 14:05 ETA".
    NavApp.googleMaps => [post.title, post.text, post.bigText, post.subText, post.infoText],
    // Title: the distance to the turn; text: the next street.
    NavApp.organicMaps => [post.title, post.text, post.subText, post.bigText],
    // Waze's text carries the maneuver, with the distance in it.
    NavApp.waze => [post.text, post.title, post.bigText, post.subText],
    _ => [post.title, post.text, post.bigText, post.subText, post.infoText, ...post.views.values],
  };
  var distance = '', instruction = '', road = '', time = '', total = '';
  final seen = <String>{};
  for (final raw in fields) {
    final s = raw.trim();
    if (s.isEmpty || !seen.add(s)) continue;
    if (s.toLowerCase() == app.label.toLowerCase() || _noise.hasMatch(s)) continue;
    // Big text usually repeats the text, with more after it.
    if (instruction.isNotEmpty && s.startsWith(instruction) && s != instruction) continue;
    if (distance.isEmpty && _distance(s).isNotEmpty) {
      distance = _distance(s);
      continue;
    }
    if (time.isEmpty && total.isEmpty) {
      final t = _trip(s);
      if (t != null) {
        time = t.time;
        total = t.total;
        continue;
      }
    }
    var rest = s;
    if (distance.isEmpty) {
      if (_leadingDistance.firstMatch(s) case final m?) {
        distance = m.group(1)!;
        rest = m.group(2)!.trim();
      } else if (_trailingDistance.firstMatch(s) case final m?) {
        distance = m.group(2)!;
        rest = m.group(1)!.trim();
      }
    }
    if (rest.isEmpty) continue;
    if (instruction.isEmpty && _turnWords.hasMatch(rest)) {
      instruction = rest;
    } else if (road.isEmpty && !instruction.contains(rest)) {
      road = rest;
    }
  }
  final navigation = post.category == navCategory;
  final looksLikeTurn = distance.isNotEmpty || _turnWords.hasMatch(instruction);
  if (instruction.isEmpty && road.isEmpty && distance.isEmpty) return null;
  if (!navigation && !(post.ongoing && looksLikeTurn)) return null;
  return PhoneNavGuidance(
    app: app,
    key: post.key,
    instruction: instruction,
    road: road,
    distance: distance,
    time: time,
    total: total,
    icon: post.icon,
    iconMono: post.iconMono,
  );
}

/// Android's side (`NavNotifications.kt`): a relay with no rules.
abstract class NavNotificationBridge {
  /// `posted` (a notification's map), `removed` (`package`, `key`),
  /// `connected`, `disconnected` (the notification access went).
  set onEvent(void Function(String what, Map<Object?, Object?> data)? handler);

  /// Hands over what to watch and answers what is posted now:
  /// `{connected, posts}`; null when it could not be asked.
  Future<Map<Object?, Object?>?> watch({
    required List<String> packages,
    required List<String> categories,
    required List<String> imageViews,
    required bool fresh,
  });
}

class ChannelNavNotificationBridge implements NavNotificationBridge {
  static const _channel = MethodChannel('in.abhijithvijayan.opendash.nav_notifications');

  @override
  set onEvent(void Function(String what, Map<Object?, Object?> data)? handler) {
    try {
      _channel.setMethodCallHandler(handler == null
          ? null
          : (call) async => handler(call.method, (call.arguments as Map?) ?? const {}));
    } catch (_) {}
  }

  @override
  Future<Map<Object?, Object?>?> watch({
    required List<String> packages,
    required List<String> categories,
    required List<String> imageViews,
    required bool fresh,
  }) async {
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>('watch', {
        'packages': packages,
        'categories': categories,
        'imageViews': imageViews,
        'fresh': fresh,
      });
    } catch (_) {
      return null;
    }
  }
}

final navNotificationBridgeProvider = Provider<NavNotificationBridge>((ref) => ChannelNavNotificationBridge());

class PhoneNav {
  const PhoneNav({this.guidance, this.dismissed = false});

  /// The newest trip's guidance; null when no app has one.
  final PhoneNavGuidance? guidance;

  /// The rider closed the bar on this app's trip.
  final bool dismissed;

  bool get shown => guidance != null && !dismissed;
}

class _Trip {
  _Trip(this.guidance, this.started);
  PhoneNavGuidance guidance;
  final int started;
  Timer? stale;
}

/// Turn-by-turn from navigation apps on the head unit, read from their
/// notifications. With several, the trip that started last is shown. A
/// trip ends when its notification goes, when it stops reading as guidance,
/// or when it has not changed for [stale] and Android no longer lists it.
final phoneNavProvider = NotifierProvider<PhoneNavNotifier, PhoneNav>(PhoneNavNotifier.new);

class PhoneNavNotifier extends Notifier<PhoneNav> {
  /// No update this long: Android is asked whether it is still posted (an
  /// app stopped at a light does not post again).
  static const stale = Duration(seconds: 60);

  /// As the projection's: a trip the rider closed, ending and starting
  /// again within this, stays closed.
  static const sameTrip = Duration(minutes: 3);

  final _trips = <String, _Trip>{};
  final _icons = <String, (Uint8List, bool)>{};
  int _starts = 0;

  NavApp? _closedApp;
  Timer? _closedTimer;

  NavNotificationBridge get _bridge => ref.read(navNotificationBridgeProvider);

  @override
  PhoneNav build() {
    final bridge = ref.read(navNotificationBridgeProvider);
    bridge.onEvent = _onEvent;
    ref.onDispose(() {
      bridge.onEvent = null;
      for (final t in _trips.values) {
        t.stale?.cancel();
      }
      _closedTimer?.cancel();
    });
    Future.microtask(() => _ask(fresh: true));
    return const PhoneNav();
  }

  Future<void> _ask({required bool fresh}) async {
    final answer = await _bridge.watch(
      packages: NavApp.watched,
      categories: const [navCategory],
      imageViews: navImageViews,
      fresh: fresh,
    );
    if (!ref.mounted) return;
    if (answer == null) {
      if (!fresh) _endAll('stale');
      return;
    }
    if (answer['connected'] != true) {
      _endAll('access');
      return;
    }
    final posts = (answer['posts'] as List?)?.whereType<Map<Object?, Object?>>() ?? const [];
    final keys = <String>{};
    for (final m in posts) {
      final p = NavPost.fromMap(m);
      keys.add(p.key);
      _posted(p);
    }
    for (final k in [..._trips.keys]) {
      if (!keys.contains(k)) _end(k, 'gone');
    }
  }

  void _onEvent(String what, Map<Object?, Object?> data) {
    if (!ref.mounted) return;
    switch (what) {
      case 'posted':
        _posted(NavPost.fromMap(data));
      case 'removed':
        if (data['key'] case final String key) {
          _icons.remove(key);
          _end(key, 'removed');
        }
      case 'connected':
        unawaited(_ask(fresh: true));
      case 'disconnected':
        _endAll('access');
    }
  }

  void _posted(NavPost p) {
    if (p.key.isEmpty) return;
    if (p.icon != null) {
      _icons[p.key] = (p.icon!, p.iconMono);
    } else if (!p.iconKept) {
      _icons.remove(p.key);
    }
    var g = parseNavPost(p);
    if (g == null) {
      _end(p.key, 'not_guidance');
      return;
    }
    final icon = _icons[p.key];
    g = g.withIcon(icon?.$1, icon?.$2 ?? false);
    final trip = _trips[p.key];
    if (trip == null) {
      final t = _Trip(g, ++_starts);
      _trips[p.key] = t;
      final hidden = _closedApp == g.app;
      if (hidden) {
        _closedTimer?.cancel();
        _closedTimer = null;
      }
      logEvent('nav', 'notification', {
        'event': 'start',
        'app': g.app.id,
        'fields': p.present,
        'has_icon': g.icon != null,
        if (hidden) 'hidden': true,
      });
      _watchStale(p.key, t);
    } else {
      trip.guidance = g;
      _watchStale(p.key, trip);
    }
    _publish();
  }

  void _watchStale(String key, _Trip t) {
    t.stale?.cancel();
    t.stale = Timer(stale, () {
      if (ref.mounted && _trips[key] == t) unawaited(_ask(fresh: false));
    });
  }

  void _end(String key, String why) {
    final t = _trips.remove(key);
    if (t == null) return;
    t.stale?.cancel();
    logEvent('nav', 'notification', {'event': 'end', 'app': t.guidance.app.id, 'why': why});
    final app = t.guidance.app;
    if (_closedApp == app && !_trips.values.any((o) => o.guidance.app == app)) {
      _closedTimer?.cancel();
      _closedTimer = Timer(sameTrip, () {
        _closedTimer = null;
        if (_closedApp == app) _closedApp = null;
      });
    }
    _publish();
  }

  void _endAll(String why) {
    for (final k in [..._trips.keys]) {
      _end(k, why);
    }
    _icons.clear();
  }

  void _publish() {
    _Trip? newest;
    for (final t in _trips.values) {
      if (newest == null || t.started > newest.started) newest = t;
    }
    final g = newest?.guidance;
    state = PhoneNav(guidance: g, dismissed: g != null && g.app == _closedApp);
  }

  /// The bar's close: this app's guidance is hidden for the trip.
  void dismiss() {
    final g = state.guidance;
    if (g == null || state.dismissed) return;
    logEvent('nav', 'notification_dismiss', {'app': g.app.id});
    _closedTimer?.cancel();
    _closedTimer = null;
    _closedApp = g.app;
    _publish();
    ref.read(toastProvider.notifier).show(hiddenForTripText, type: ToastType.info);
  }

  static const hiddenForTripText = 'Hidden for this trip';
}
