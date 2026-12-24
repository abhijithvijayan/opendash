import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/nav_notifications.dart';
import 'package:opendash/state/projection_link.dart';
import 'package:opendash/state/projection_nav.dart';
import 'package:opendash/state/stock_navigation.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart' show TurnKind;

import 'projection_link_test.dart' show FakeProjectionBridge;

class FakeNavNotificationBridge implements NavNotificationBridge {
  void Function(String, Map<Object?, Object?>)? handler;
  Map<Object?, Object?>? answer = const {'connected': true, 'posts': []};
  final asks = <bool>[];
  List<String> packages = const [];
  List<String> imageViews = const [];

  void emit(String what, Map<Object?, Object?> data) => handler!(what, data);

  @override
  set onEvent(void Function(String what, Map<Object?, Object?> data)? h) => handler = h;

  @override
  Future<Map<Object?, Object?>?> watch({
    required List<String> packages,
    required List<String> categories,
    required List<String> imageViews,
    required bool fresh,
  }) async {
    asks.add(fresh);
    this.packages = packages;
    this.imageViews = imageViews;
    return answer;
  }
}

const _maps = 'com.google.android.apps.maps';

Map<String, Object?> googleMaps({String key = 'gm|1', String title = '300 m', String text = 'Turn left onto Secret Street', Uint8List? icon}) => {
      'package': _maps,
      'key': key,
      'category': 'navigation',
      'ongoing': true,
      'title': title,
      'text': text,
      'subText': '23 min · 7.6 km · 14:05 ETA',
      'icon': ?icon,
      if (icon != null) 'iconMono': true,
    };

NavPost post(Map<String, Object?> m) => NavPost.fromMap(m);

final _png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);

void main() {
  setUp(() => AnalyticsLogger.instance.resetForTest());

  group('parse', () {
    test('Google Maps: distance title, maneuver text, trip sub text', () {
      final g = parseNavPost(post(googleMaps()))!;
      expect(g.app, NavApp.googleMaps);
      expect(g.distance, '300 m');
      expect(g.instruction, 'Turn left onto Secret Street');
      expect(g.line, 'Turn left onto Secret Street');
      expect(g.time, '23 min');
      expect(g.total, '7.6 km');
      expect(g.kind, TurnKind.left);
    });

    test('Google Maps near the turn: maneuver title, road text', () {
      final g = parseNavPost(post(googleMaps(title: 'Turn right', text: 'onto MG Road')))!;
      expect(g.distance, '');
      expect(g.line, 'Turn right onto MG Road');
      expect(g.kind, TurnKind.right);
      final h = parseNavPost(post(googleMaps(title: 'Keep left', text: 'Outer Ring Road')))!;
      expect(h.line, 'Keep left · Outer Ring Road');
    });

    test('Google Maps in miles, arrival only', () {
      final g = parseNavPost(post({
        'package': _maps,
        'key': 'k',
        'category': 'navigation',
        'ongoing': true,
        'title': '0.3 mi',
        'text': 'Slight right toward I-280 S',
        'subText': 'Arrive 6:42 PM',
      }))!;
      expect(g.distance, '0.3 mi');
      expect(g.time, 'Arrive 6:42 PM');
      expect(g.kind, TurnKind.slightRight);
    });

    test('Waze: the distance inside the text', () {
      final g = parseNavPost(post({
        'package': 'com.waze',
        'key': 'w',
        'ongoing': true,
        'title': 'Waze',
        'text': 'In 400 m, turn right onto 5th Avenue',
      }))!;
      expect(g.app, NavApp.waze);
      expect(g.distance, '400 m');
      expect(g.instruction, 'turn right onto 5th Avenue');
      expect(g.kind, TurnKind.right);
    });

    test('Waze running in the background is not guidance', () {
      expect(
        parseNavPost(post({'package': 'com.waze', 'key': 'w', 'ongoing': true, 'title': 'Waze', 'text': 'Waze is running in the background'})),
        isNull,
      );
    });

    test('Organic Maps: distance title, street text, its own arrow', () {
      final g = parseNavPost(post({
        'package': 'app.organicmaps',
        'key': 'om',
        'category': 'navigation',
        'ongoing': true,
        'title': '1.2 km',
        'text': 'Church Street',
        'icon': _png,
        'iconMono': true,
      }))!;
      expect(g.app, NavApp.organicMaps);
      expect(g.distance, '1.2 km');
      expect(g.road, 'Church Street');
      expect(g.line, 'Church Street');
      expect(g.icon, same(_png));
      expect(g.iconMono, isTrue);
    });

    test('OsmAnd and unknown apps: field by field', () {
      final g = parseNavPost(post({
        'package': 'net.osmand.plus',
        'key': 'o',
        'category': 'navigation',
        'ongoing': true,
        'title': '250 m • Turn sharply left',
        'text': 'Brigade Road',
        'bigText': '250 m • Turn sharply left\nBrigade Road\n12:30 • 5.1 km',
      }))!;
      expect(g.distance, '250 m');
      expect(g.instruction, 'Turn sharply left');
      expect(g.road, 'Brigade Road');
      final other = parseNavPost(post({
        'package': 'com.example.nav',
        'key': 'x',
        'category': 'navigation',
        'title': 'Bannerghatta Road',
        'text': 'Take the exit',
      }))!;
      expect(other.app, NavApp.other);
      expect(other.line, 'Take the exit · Bannerghatta Road');
    });

    test('Ola Maps: its custom layout, read by view name', () {
      final g = parseNavPost(post({
        'package': 'com.olaelectric.olaevnavigation',
        'key': 'ola',
        'category': 'service',
        'ongoing': true,
        'views': {
          OlaMapsViews.instruction: 'Turn left onto Secret Street',
          OlaMapsViews.distance: '200 m',
          OlaMapsViews.arrival: '6:42 pm ETA',
          'endNavigationBtn': 'End Navigation',
        },
      }))!;
      expect(g.app, NavApp.olaMaps);
      expect(g.instruction, 'Turn left onto Secret Street');
      expect(g.distance, '200 m');
      expect(g.time, '6:42 pm ETA');
      expect(
        parseNavPost(post({
          'package': 'com.olaelectric.olaevnavigation',
          'key': 'ola',
          'category': 'service',
          'ongoing': true,
          'title': 'Ola Navigation Service',
          'text': 'Navigation is running',
        })),
        isNull,
      );
    });

    test('a watched app\'s notification that is not a turn, and OpenDash\'s own, are not guidance', () {
      expect(parseNavPost(post({'package': _maps, 'key': 'k', 'title': 'Traffic on your commute', 'text': 'Usual delays'})), isNull);
      expect(parseNavPost(post({'package': _maps, 'key': 'k', 'ongoing': true, 'title': 'Location sharing', 'text': 'Sharing with 1 person'})), isNull);
      expect(
        parseNavPost(post({'package': 'in.abhijithvijayan.opendash.auto', 'key': 'k', 'category': 'navigation', 'title': '300 m', 'text': 'Turn left'})),
        isNull,
      );
    });
  });

  group('source', () {
    late FakeNavNotificationBridge bridge;
    late FakeProjectionBridge projection;
    late ProviderContainer c;
    setUp(() {
      bridge = FakeNavNotificationBridge();
      projection = FakeProjectionBridge();
      c = ProviderContainer(overrides: [
        navNotificationBridgeProvider.overrideWithValue(bridge),
        projectionBridgeProvider.overrideWithValue(projection),
      ]);
      c.listen(projectionLinkProvider, (_, _) {});
      c.listen(dashNavProvider, (_, _) {});
    });
    tearDown(() => c.dispose());

    test('asks Android for the apps and the arrow view, and shows a Google Maps trip', () async {
      await Future<void>.delayed(Duration.zero);
      expect(bridge.asks, [true]);
      expect(bridge.packages, containsAll([_maps, 'com.waze', 'app.organicmaps', 'com.olaelectric.olaevnavigation']));
      expect(bridge.imageViews, [OlaMapsViews.arrow]);
      bridge.emit('posted', googleMaps(icon: _png));
      final n = c.read(dashNavProvider);
      expect(n.source, NavSource.phoneApp);
      expect(n.instruction, 'Turn left onto Secret Street');
      expect(n.distance, '300 m');
      expect(n.time, '23 min');
      expect(n.total, '7.6 km');
      expect(n.icon, same(_png));
      expect(n.iconMono, isTrue);
      expect(n.kind, isNull);
    });

    test('a kept arrow stays, a dropped one goes', () {
      bridge.emit('posted', googleMaps(icon: _png));
      bridge.emit('posted', {...googleMaps(title: '200 m'), 'iconKept': true});
      expect(c.read(dashNavProvider).icon, same(_png));
      expect(c.read(dashNavProvider).distance, '200 m');
      bridge.emit('posted', googleMaps(title: '100 m'));
      expect(c.read(dashNavProvider).icon, isNull);
      expect(c.read(dashNavProvider).kind, TurnKind.left);
    });

    test('cleared when the notification goes, or stops reading as a turn', () {
      bridge.emit('posted', googleMaps());
      bridge.emit('removed', {'package': _maps, 'key': 'gm|1'});
      expect(c.read(dashNavProvider).active, isFalse);
      bridge.emit('posted', googleMaps());
      bridge.emit('posted', {'package': _maps, 'key': 'gm|1', 'ongoing': true, 'title': 'Google Maps', 'text': 'Tap to return'});
      expect(c.read(dashNavProvider).active, isFalse);
      bridge.emit('posted', googleMaps());
      bridge.emit('disconnected', {});
      expect(c.read(dashNavProvider).active, isFalse);
    });

    test('no update for a minute: kept while Android still lists it, cleared once it does not', () {
      fakeAsync((async) {
        async.flushMicrotasks();
        bridge.emit('posted', googleMaps());
        bridge.answer = {
          'connected': true,
          'posts': [googleMaps()],
        };
        async.elapse(PhoneNavNotifier.stale + const Duration(seconds: 1));
        expect(c.read(dashNavProvider).active, isTrue, reason: 'stopped at a light');
        bridge.answer = const {'connected': true, 'posts': []};
        async.elapse(PhoneNavNotifier.stale + const Duration(seconds: 1));
        expect(c.read(dashNavProvider).active, isFalse);
        expect(AnalyticsLogger.instance.recent('nav', 'notification').last['data'], containsPair('why', 'gone'));
      });
    });

    test('no notification access: nothing shown', () async {
      bridge.answer = const {'connected': false, 'posts': []};
      c.read(phoneNavProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(dashNavProvider).active, isFalse);
    });

    test('closing hides the app\'s trip, through an end and restart within three minutes', () {
      fakeAsync((async) {
        bridge.emit('posted', googleMaps());
        dismissNav(c);
        expect(c.read(dashNavProvider).active, isFalse);
        expect(c.read(toastProvider)?.message, PhoneNavNotifier.hiddenForTripText);
        bridge.emit('removed', {'package': _maps, 'key': 'gm|1'});
        async.elapse(const Duration(seconds: 30));
        bridge.emit('posted', googleMaps(key: 'gm|2'));
        expect(c.read(dashNavProvider).active, isFalse, reason: 'the same trip');
        expect(AnalyticsLogger.instance.recent('nav', 'notification').last['data'], containsPair('hidden', true));
        bridge.emit('removed', {'package': _maps, 'key': 'gm|2'});
        async.elapse(PhoneNavNotifier.sameTrip + const Duration(seconds: 1));
        bridge.emit('posted', googleMaps(key: 'gm|3'));
        expect(c.read(dashNavProvider).active, isTrue);
      });
    });

    test('the trip that started last wins, across sources', () {
      bridge.emit('posted', googleMaps());
      projection.emit('hello', {'app': 'android_auto', 'version': 1, 'build': 1});
      projection.emit('session', {'app': 'android_auto', 'session': 'projecting'});
      projection.emit('nav', {'app': 'android_auto', 'maneuver': 'right', 'instruction': 'Turn right', 'turn_m': 100});
      expect(c.read(dashNavProvider).source, NavSource.projection);
      // Google Maps updating its trip does not take the bar back.
      bridge.emit('posted', googleMaps(title: '250 m'));
      expect(c.read(dashNavProvider).source, NavSource.projection);
      // Waze starting a trip does.
      bridge.emit('posted', {'package': 'com.waze', 'key': 'w', 'ongoing': true, 'text': 'In 400 m, turn right'});
      expect(c.read(dashNavProvider).source, NavSource.phoneApp);
      expect(c.read(dashNavProvider).distance, '400 m');
      projection.emit('navEnd', {'app': 'android_auto'});
      bridge.emit('removed', {'package': 'com.waze', 'key': 'w'});
      expect(c.read(dashNavProvider).source, NavSource.phoneApp);
      expect(c.read(dashNavProvider).distance, '250 m');
    });

    test('Ola Maps\' notification gives way to its own service', () {
      final ola = {
        'package': 'com.olaelectric.olaevnavigation',
        'key': 'ola',
        'category': 'service',
        'ongoing': true,
        'views': {OlaMapsViews.instruction: 'Turn left', OlaMapsViews.distance: '200 m'},
      };
      bridge.emit('posted', ola);
      expect(c.read(dashNavProvider).source, NavSource.phoneApp);
      c.read(olaMapsGuidanceProvider.notifier).show(const OlaMapsGuidance(instruction: 'Turn left', distance: '200 m'));
      expect(c.read(dashNavProvider).source, NavSource.olaMaps);
      c.read(olaMapsGuidanceProvider.notifier).clear();
      expect(c.read(dashNavProvider).source, NavSource.phoneApp);
    });

    test('logs the app and which fields, never what they say', () {
      bridge.emit('posted', googleMaps(icon: _png));
      bridge.emit('posted', googleMaps(title: '100 m'));
      bridge.emit('removed', {'package': _maps, 'key': 'gm|1'});
      final log = AnalyticsLogger.instance.recent('nav');
      expect(log, hasLength(2));
      expect(log.first['data'], {
        'event': 'start',
        'app': 'google_maps',
        'fields': ['title', 'text', 'subText'],
        'has_icon': true,
      });
      expect(log.last['data'], {'event': 'end', 'app': 'google_maps', 'why': 'removed'});
      final all = AnalyticsLogger.instance.recentDump().toString();
      for (final secret in ['Secret', '300 m', '14:05', '7.6 km']) {
        expect(all, isNot(contains(secret)));
      }
    });
  });
}

void dismissNav(ProviderContainer c) {
  switch (c.read(dashNavProvider).source) {
    case NavSource.phoneApp:
      c.read(phoneNavProvider.notifier).dismiss();
    default:
      fail('not a phone app');
  }
}
