import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/link_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _config({
  String rotationId = 'cfg-7',
  List<String> endpoints = const ['vpn.example:51820'],
}) =>
    {
      'v': 1,
      'rotationId': rotationId,
      'ttlSec': 3600,
      'transport': 'wireguard',
      'endpoints': endpoints,
      'params': {'mtu': 1280},
    };

String _offer({required bool enabled, Map<String, Object?>? config}) =>
    jsonEncode({
      'v': 1,
      'from': 'companion',
      'enabled': enabled,
      if (config != null) 'config': config,
    });

void main() {
  late MockPlatformService platform;
  late ProviderContainer container;

  Future<void> boot({Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues(prefs);
    await PrefsService.init();
    platform = MockPlatformService();
    container = ProviderContainer(
      overrides: [platformServiceProvider.overrideWithValue(platform)],
    );
  }

  setUp(() => AnalyticsLogger.instance.resetForTest());
  tearDown(() => container.dispose());

  LinkNotifier notifier() => container.read(linkStateProvider.notifier);
  LinkState state() => container.read(linkStateProvider);

  group('handoff', () {
    test('an enabled offer with a usable config starts the engine', () async {
      await boot();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();

      await pumpEventQueue();
      expect(platform.linkStarts, hasLength(1));
      final sent = jsonDecode(platform.linkStarts.single) as Map;
      expect(sent['rotationId'], 'cfg-7');
      expect(sent['endpoints'], ['vpn.example:51820']);
      expect(state().up, isTrue);
      expect(state().hasConfig, isTrue);
      expect(platform.linkStops, 0);
    });

    test('the pending file is read once, then cleared', () async {
      await boot();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      expect(platform.linkPendingCleared, 1);
      expect(platform.linkPending, isNull);
    });

    test('marks the companion-setup file taken even on a bad offer', () async {
      await boot();
      platform.linkPending = 'not json';
      await notifier().look();
      // No crash, no start; the setup cover is told the file arrived.
      expect(platform.linkStarts, isEmpty);
      expect(platform.linkPendingCleared, 1);
    });

    test('a disabled offer never starts the engine', () async {
      await boot();
      platform.linkPending = _offer(enabled: false, config: _config());
      await notifier().look();
      expect(platform.linkStarts, isEmpty);
      expect(state().enabled, isFalse);
      expect(state().up, isFalse);
    });

    test('a repeated identical offer does not churn the engine', () async {
      await boot();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      await pumpEventQueue();
      expect(platform.linkStarts, hasLength(1));
      expect(platform.linkStops, 0);
    });
  });

  group('kill switch', () {
    test('an empty endpoint list takes a running link down', () async {
      await boot();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      expect(state().up, isTrue);

      platform.linkPending =
          _offer(enabled: true, config: _config(endpoints: const []));
      await notifier().look();
      expect(platform.linkStops, 1);
      expect(state().up, isFalse);
      expect(state().hasConfig, isFalse);
    });

    test('the kill switch is sticky across a reboot', () async {
      await boot();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      platform.linkPending =
          _offer(enabled: true, config: _config(endpoints: const []));
      await notifier().look();

      // Reboot: a fresh container on the same prefs must not bring it back up.
      container.dispose();
      container = ProviderContainer(
        overrides: [platformServiceProvider.overrideWithValue(platform)],
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(linkStateProvider).hasConfig, isFalse);
      expect(container.read(linkStateProvider).up, isFalse);
    });
  });

  group('rider toggle', () {
    test('turning it off takes a running link down and persists', () async {
      await boot();
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      expect(state().up, isTrue);

      notifier().setEnabled(false);
      expect(platform.linkStops, 1);
      expect(state().up, isFalse);
      expect(PrefsService.getBool(PrefsKeys.linkEnabled, true), isFalse);
      expect(PrefsService.getBool(PrefsKeys.linkRiderSet, false), isTrue);
    });

    test('once the rider has set it, a handoff does not override', () async {
      await boot();
      notifier().setEnabled(false);
      platform.linkPending = _offer(enabled: true, config: _config());
      await notifier().look();
      // Config is cached, but the rider's off wins: no start.
      expect(state().enabled, isFalse);
      expect(platform.linkStarts, isEmpty);
      expect(state().hasConfig, isTrue);

      // Turning it back on uses the cached config.
      notifier().setEnabled(true);
      await pumpEventQueue();
      expect(platform.linkStarts, hasLength(1));
      expect(state().up, isTrue);
    });
  });

  group('boot', () {
    test('a cached usable config comes up on boot with no handoff', () async {
      await boot(prefs: {
        'link.enabled': true,
        'link.config': jsonEncode(_config()),
      });
      // Reading the provider builds it; build() schedules the apply.
      container.read(linkStateProvider);
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
      expect(platform.linkStarts, hasLength(1));
      expect(state().up, isTrue);
    });

    test('no stored config means nothing is asked of the engine', () async {
      await boot();
      container.read(linkStateProvider);
      await Future<void>.delayed(Duration.zero);
      expect(platform.linkStarts, isEmpty);
      expect(platform.linkStops, 0);
      expect(state().up, isFalse);
    });
  });

  // Owner, 2026-12-21: the private engine build carries every app, which is
  // for mobile data; on Wi-Fi it is held.
  group('the private engine build', () {
    Future<void> bootWith({required int build, required bool wifi}) async {
      await boot(prefs: {PrefsKeys.linkConfig: jsonEncode(_config())});
      platform
        ..linkEngine = true
        ..linkBuild = build;
      container.read(vehicleProvider.notifier).setWifi(wifi);
      container.read(linkStateProvider);
      await pumpEventQueue();
    }

    test('is not started on Wi-Fi, starts when Wi-Fi goes, and is stopped when it comes back', () async {
      await bootWith(build: LinkNotifier.fullEngineFrom + 8, wifi: true);
      expect(platform.linkStarts, isEmpty);
      expect(state().up, isFalse);
      container.read(vehicleProvider.notifier).setWifi(false);
      await pumpEventQueue();
      expect(platform.linkStarts, hasLength(1));
      container.read(vehicleProvider.notifier).setWifi(true);
      await pumpEventQueue();
      expect(platform.linkStops, 1);
      expect(state().up, isFalse);
      expect(AnalyticsLogger.instance.recent('link', 'stop').last['data'], {'held': 'wifi'});
    });

    test('the public build runs on Wi-Fi as before', () async {
      await bootWith(build: 8, wifi: true);
      expect(platform.linkStarts, hasLength(1));
      expect(platform.linkStops, 0);
    });

    test('a private build installed over a public one on Wi-Fi takes the link down', () async {
      await bootWith(build: 8, wifi: true);
      platform.linkBuild = LinkNotifier.fullEngineFrom + 8;
      notifier().engineChanged();
      await pumpEventQueue();
      expect(state().up, isFalse);
      expect(platform.linkStarts, hasLength(1));
    });
  });

  // Owner, 2026-12-22: the engine's waits grow to many minutes where there
  // was no signal, and it cannot know the signal is back.
  test('Try now stops the engine and starts it again with the same setup; nothing while the link is not wanted', () async {
    await boot(prefs: {PrefsKeys.linkConfig: jsonEncode(_config())});
    platform.linkEngine = true;
    container.read(vehicleProvider.notifier).setWifi(false);
    container.read(linkStateProvider);
    await pumpEventQueue();
    expect(platform.linkStarts, hasLength(1));
    notifier().retryNow();
    await pumpEventQueue();
    expect(platform.linkStops, 1);
    expect(platform.linkStarts, hasLength(2));
    expect(platform.linkStarts.last, platform.linkStarts.first);
    expect(state().up, isTrue);
    expect(AnalyticsLogger.instance.recent('link', 'retry_now'), hasLength(1));
    notifier().setEnabled(false);
    await pumpEventQueue();
    final stops = platform.linkStops;
    notifier().retryNow();
    await pumpEventQueue();
    expect(platform.linkStops, stops);
    expect(platform.linkStarts, hasLength(2));
  });
}
