import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/ota/link_card.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/link_state.dart';
import 'package:opendash/state/update_offer.dart';
import 'package:opendash/widgets/overlays/update_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// The dashboard asking the link's control plane for the link's config by
/// itself, so a scooter that was never set up from the phone still gets one.
void main() {
  final noon = DateTime(2026, 12, 18, 12);
  const control = (base: 'https://control.example', key: 'test-key');

  String answer({String rotation = 'cfg-2', List<String> endpoints = const ['162.159.198.1:443']}) => jsonEncode({
    'v': 1,
    'serverTime': 0,
    'ttlSec': 3600,
    'rotationId': rotation,
    'transport': 'masque',
    'endpoints': endpoints,
    'params': {
      'allowedIps': ['104.16.0.0/13'],
    },
  });

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    TrustedClock.resetForTest();
    LinkNotifier.debugControl = control;
  });
  tearDown(() {
    PrefsService.resetForTest();
    TrustedClock.resetForTest();
    LinkNotifier.debugControl = null;
  });

  List<Map<String, Object?>> log(String evt) => [
    for (final e in AnalyticsLogger.instance.recent('link', evt)) (e['data'] as Map).cast<String, Object?>(),
  ];

  void run(
    void Function(FakeAsync async, ProviderContainer c, MockPlatformService p, VehicleNotifier v) body, {
    bool wifi = true,
    void Function(MockPlatformService p)? before,
  }) {
    fakeAsync((async) {
      TrustedClock.wall = () => noon.add(async.elapsed);
      final p = MockPlatformService()..linkConfigAnswer = (status: 200, body: answer());
      before?.call(p);
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
      final v = c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked)
        ..setLocked(false)
        ..setWifi(wifi);
      c.listen(linkStateProvider, (_, _) {});
      async.flushMicrotasks();
      body(async, c, p, v);
      async.flushMicrotasks();
      c.dispose();
    });
  }

  final afterStart = LinkNotifier.fetchAfterStart + const Duration(seconds: 2);

  test('on Wi-Fi with the link on and no config, it asks, keeps the answer and starts the link', () {
    run((async, c, p, v) {
      expect(c.read(linkStateProvider).hasConfig, isFalse);
      async.elapse(afterStart);
      expect(p.linkConfigPosts.single.url, 'https://control.example/v1/session');
      expect(c.read(linkStateProvider).hasConfig, isTrue);
      expect(c.read(linkStateProvider).up, isTrue);
      final sent = jsonDecode(p.linkStarts.single) as Map;
      expect(sent['rotationId'], 'cfg-2');
      expect((sent['params'] as Map)['allowedIps'], ['104.16.0.0/13']);
      expect(log('config_fetch').single, {'because': 'start', 'ok': true, 'rotation': 'cfg-2', 'endpoints': 1, 'changed': true});
      // Kept for the next start.
      expect(PrefsService.getString(PrefsKeys.linkConfig, ''), contains('cfg-2'));
    });
  });

  test('the request is signed as the control plane checks it, and says nothing of the rider or the scooter', () {
    run((async, c, p, v) {
      async.elapse(afterStart);
      final body = jsonDecode(p.linkConfigPosts.single.body) as Map;
      expect(body.keys.toSet(), {'v', 'deviceId', 'nonce', 'ts', 'mac'});
      expect(body['v'], 1);
      expect(body['deviceId'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(body['nonce'], matches(RegExp(r'^[0-9a-f]{24}$')));
      final canonical = 'v1\n${body['deviceId']}\n${body['nonce']}\n${body['ts']}';
      expect(body['mac'], Hmac(sha256, utf8.encode(control.key)).convert(utf8.encode(canonical)).toString());
      // The key itself is never sent.
      expect(p.linkConfigPosts.single.body, isNot(contains(control.key)));
      // The id is this install's, made once.
      c.read(linkStateProvider.notifier).fetchConfig(because: 'test', force: true);
      async.flushMicrotasks();
      expect((jsonDecode(p.linkConfigPosts.last.body) as Map)['deviceId'], body['deviceId']);
      expect((jsonDecode(p.linkConfigPosts.last.body) as Map)['nonce'], isNot(body['nonce']));
    });
  });

  test('a build without the control plane address and key asks nobody', () {
    LinkNotifier.debugControl = null;
    run((async, c, p, v) {
      async.elapse(const Duration(hours: 1));
      expect(p.linkConfigPosts, isEmpty);
      expect(LinkNotifier.canFetch, isFalse);
      expect(LinkCard.line(c.read(linkStateProvider), engine: true), contains('companion'));
    });
  });

  test('with the link off it does not ask; turned on, it asks at once', () {
    run((async, c, p, v) {
      c.read(linkStateProvider.notifier).setEnabled(false);
      async.elapse(const Duration(hours: 1));
      expect(p.linkConfigPosts, isEmpty);
      c.read(linkStateProvider.notifier).setEnabled(true);
      async.flushMicrotasks();
      expect(p.linkConfigPosts, hasLength(1));
      expect(log('config_fetch').single['because'], 'toggle');
      expect(c.read(linkStateProvider).up, isTrue);
    });
  });

  test('off Wi-Fi with the link down nothing would answer, so it waits for Wi-Fi', () {
    run((async, c, p, v) {
      async.elapse(const Duration(hours: 1));
      expect(p.linkConfigPosts, isEmpty);
      expect(LinkCard.line(c.read(linkStateProvider), engine: true), contains('Wi-Fi'));
      v.setWifi(true);
      async.flushMicrotasks();
      expect(p.linkConfigPosts, hasLength(1));
      expect(log('config_fetch').single['because'], 'wifi');
    }, wifi: false);
  });

  for (final status in [401, 0, 500]) {
    test('refused or unanswered ($status): nothing changes, and it is not asked again for a while', () {
      run((async, c, p, v) {
        async.elapse(afterStart);
        expect(p.linkConfigPosts, hasLength(1));
        expect(c.read(linkStateProvider).hasConfig, isFalse);
        expect(p.linkStarts, isEmpty);
        expect(log('config_fetch').last, {'because': 'start', 'ok': false, 'status': status});
        async.elapse(LinkNotifier.fetchRetryAfter - const Duration(minutes: 1));
        expect(p.linkConfigPosts, hasLength(1));
        // Then the timer tries again, and this time it answers.
        p.linkConfigAnswer = (status: 200, body: answer());
        async.elapse(LinkNotifier.fetchLookEvery);
        expect(p.linkConfigPosts.length, greaterThan(1));
        expect(c.read(linkStateProvider).hasConfig, isTrue);
      }, before: (p) => p.linkConfigAnswer = (status: status, body: null));
    });
  }

  test('an answer that is not a config changes nothing', () {
    run((async, c, p, v) {
      async.elapse(afterStart);
      expect(c.read(linkStateProvider).hasConfig, isFalse);
      expect(log('config_fetch').single['ok'], isFalse);
    }, before: (p) => p.linkConfigAnswer = (status: 200, body: '<html>captive portal</html>'));
  });

  test('a config in hand is asked for again only after a long while; a new rotation is given to the engine', () {
    run((async, c, p, v) {
      async.elapse(afterStart);
      expect(p.linkConfigPosts, hasLength(1));
      async.elapse(LinkNotifier.refreshEvery - const Duration(hours: 1));
      expect(p.linkConfigPosts, hasLength(1));
      p.linkConfigAnswer = (status: 200, body: answer(rotation: 'cfg-3'));
      async.elapse(const Duration(hours: 2));
      expect(p.linkConfigPosts, hasLength(2));
      expect(jsonDecode(p.linkStarts.last)['rotationId'], 'cfg-3');
      expect(log('config_fetch').last['changed'], isTrue);
    });
  });

  test('the kill switch reaches a scooter that never meets the phone', () {
    run((async, c, p, v) {
      async.elapse(afterStart);
      expect(c.read(linkStateProvider).up, isTrue);
      p.linkConfigAnswer = (status: 200, body: answer(rotation: 'off', endpoints: const []));
      async.elapse(LinkNotifier.refreshEvery + const Duration(hours: 1));
      expect(c.read(linkStateProvider).hasConfig, isFalse);
      expect(c.read(linkStateProvider).up, isFalse);
      expect(p.linkStops, greaterThan(0));
      expect(log('config_fetch').last, {'because': 'timer', 'ok': true, 'kill': true});
      expect(PrefsService.getString(PrefsKeys.linkConfig, ''), isEmpty);
    });
  });

  group('the card that asks for Wi-Fi so it can be set up', () {
    bool needs({bool enabled = true, bool canFetch = true, bool wifi = false, bool up = false, bool hasConfig = false, bool engineMissing = false, bool engineReady = false}) =>
        linkSetupNeedsWifi(enabled: enabled, canFetch: canFetch, wifi: wifi, up: up, hasConfig: hasConfig, engineMissing: engineMissing, engineReady: engineReady);

    test('on mobile data with no config, or no engine app, it asks', () {
      expect(needs(), isTrue);
      expect(needs(hasConfig: true, engineMissing: true), isTrue);
    });

    test('not on Wi-Fi (it sets itself up there), not with the link up, not with it off', () {
      expect(needs(wifi: true), isFalse);
      expect(needs(up: true), isFalse);
      expect(needs(enabled: false), isFalse);
    });

    test('not when nothing is missing, nor when the engine is downloaded and its own card asks', () {
      expect(needs(hasConfig: true), isFalse);
      expect(needs(hasConfig: true, engineMissing: true, engineReady: true), isFalse);
    });

    test('not in a build that cannot ask for the config: the companion sets that one up', () {
      expect(needs(canFetch: false), isFalse);
    });

    test('its words fit the card', () {
      expect(UpdateNudgeCard.linkTitle.length, lessThanOrEqualTo(UpdateNudgeCard.title(10).length + 8));
      expect(UpdateNudgeCard.linkBody, contains('Wi-Fi'));
    });
  });

  test('without a clock that can be right it does not ask: the control plane would refuse the time', () {
    fakeAsync((async) {
      // The head unit's clock at its firmware date, long before the last
      // time the network set it.
      TrustedClock.debugSetLastGood(noon);
      TrustedClock.wall = () => DateTime(2020, 1, 1).add(async.elapsed);
      final p = MockPlatformService()..linkConfigAnswer = (status: 200, body: answer());
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setWifi(true);
      c.listen(linkStateProvider, (_, _) {});
      async.elapse(afterStart);
      expect(p.linkConfigPosts, isEmpty);
      expect(log('config_fetch').single, {'because': 'start', 'held': 'clock'});
      c.dispose();
    });
  });
}
