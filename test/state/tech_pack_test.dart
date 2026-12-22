import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/stock_profile.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/recovery_service.dart';
import 'package:opendash/services/wifican_codec.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/tech_pack.dart';

import '../helpers/stock.dart';

const _v2 = StockProfile.techPackListV2, _v1 = StockProfile.techPackListV1;

String _file(String list, Map<String, String> features) => jsonEncode({
      list: [for (final e in features.entries) {'feature': e.key, 'featureStatus': e.value}],
      'trialTechPackId': 'never-logged',
    });

class _Shell implements RecoveryClient {
  _Shell(this.answer);
  final String answer;
  final executed = <String>[];

  @override
  Future<WifiCanResponse> execute(String command, Duration timeout) async {
    executed.add(command);
    return WifiCanResponse(1, answer);
  }

  @override
  Future<void> shutdown() async {}
}

class _Hpms extends BtBridge {
  final sent = <Object?>[];

  @override
  Stream<dynamic> events() => const Stream.empty();

  @override
  Future<Object?> invoke(String method, [Object? args]) async {
    if (method == 'hpmsTechPack') {
      final list = (args! as Map)['features'] as List;
      sent.add(list);
      return list.length;
    }
    return null;
  }
}

class _Scooter {
  _Scooter(String software, {required this.platform}) {
    container = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      btBridgeProvider.overrideWithValue(hpms),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: events.stream,
            invoke: (method, args) async {
              if (args is Map && args['cmd'] == 'REGEN_SETTINGS_UPDATE') calls.add('REGEN_SETTINGS_UPDATE=${args['value']}');
              if (args is Map && args['cmd'] == 'TPMS_TOGGLE') calls.add('TPMS_TOGGLE=${args['value']}');
              return true;
            },
          )),
    ]);
    container.listen(techPackProvider, (_, _) {});
    container.listen(scooterCapabilitiesProvider, (_, _) {});
  }

  final MockPlatformService platform;
  final hpms = _Hpms();
  final events = StreamController<dynamic>();
  final calls = <String>[];
  late final ProviderContainer container;
  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;

  Future<void> unlock() async {
    notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1, 'INT_VEHICLE_SPEED': 0});
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  void dispose() {
    container.dispose();
    events.close();
  }
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  group('the file, as each dashboard reads it', () {
    test('featureListV2 (5.0.x): purchased and free on, trial on, the rest off; absent counts as on', () {
      final t = TechPack.parse(
        _file(_v2, {'DIY_MODE': 'OFF_EXPIRED', 'SMART_PARK': 'ON_TRIAL', 'MOODS': 'ON_FREE', 'CALLING': 'TRIAL_AVAILABLE'}),
        list: _v2,
        source: 'file',
      )!;
      expect(t.allows('DIY_MODE'), isFalse);
      expect(t.allows('SMART_PARK'), isTrue);
      expect(t.allows('MOODS'), isTrue);
      expect(t.allows('CALLING'), isFalse);
      expect(t.allows('CRUISE_CONTROL'), isTrue, reason: 'not in the file');
      expect(t.disabled, ['CALLING', 'DIY_MODE']);
    });

    test('a bad entry stops the list and keeps what came before; not JSON reads as nothing', () {
      final t = TechPack.parse(
        '{"featureListV2":[{"feature":"DIY_MODE","featureStatus":"OFF_EXPIRED"},{"feature":7},{"feature":"MOODS","featureStatus":"OFF_EXPIRED"}]}',
        list: _v2,
        source: 'file',
      )!;
      expect(t.features.keys, ['DIY_MODE']);
      expect(TechPack.parse('nope', list: _v2, source: 'file'), isNull);
    });

    test('featureList (4.6.14, 7.1.30) only draws badges there: nothing is hidden', () {
      final t = TechPack.parse(_file(_v1, {'HILL_HOLD': 'OFF_EXPIRED'}), list: _v1, source: 'file')!;
      expect(t.features, {'HILL_HOLD': TechPackState.disabled});
      expect(t.allows('HILL_HOLD'), isTrue);
      expect(t.disabled, isEmpty);
    });

    test('each software reads its own list', () {
      expect(const StockProfile().techPackFeatureList, _v1);
      expect(const MoveOs5Profile().techPackFeatureList, _v2);
      expect(const Service7Profile().techPackFeatureList, _v1);
    });
  });

  group('reading it on the scooter', () {
    test('read at unlock; DIY off on 5.0.2 takes the custom mode away, as stock hides it', () async {
      final s = _Scooter('gen1-moveos5-5.0.2', platform: MockPlatformService()
        ..techPackConfig = (path: '/data/ola/config/tech_pack_config.json', text: _file(_v2, {'DIY_MODE': 'OFF_EXPIRED'}), denied: false, missing: false));
      expect(s.container.read(scooterCapabilitiesProvider).diyMode, isTrue, reason: 'nothing read yet');
      await s.unlock();
      expect(s.container.read(scooterCapabilitiesProvider).diyMode, isFalse);
      final log = AnalyticsLogger.instance.recent('tech_pack', 'read').single['data'] as Map;
      expect(log['source'], 'file');
      expect(log['disabled'], ['DIY_MODE']);
      expect(log.toString(), isNot(contains('never-logged')));
      s.dispose();
    });

    test('a file this app may not read comes through the diagnostics shell, only that path', () async {
      final shell = _Shell(_file(_v2, {'DIY_MODE': 'OFF_NOT_PURCHASED'}));
      recoveryService = RecoveryService(clientFactory: (_, _) => shell);
      addTearDown(() => recoveryService = RecoveryService());
      final s = _Scooter('gen2-moveos5-5.0.4', platform: MockPlatformService()
        ..techPackConfig = (path: '/data/ola/config/tech_pack_config.json', text: null, denied: true, missing: false));
      await s.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(shell.executed, ['cat /data/ola/config/tech_pack_config.json']);
      expect(s.container.read(scooterCapabilitiesProvider).diyMode, isFalse);
      expect((AnalyticsLogger.instance.recent('tech_pack', 'read').single['data'] as Map)['source'], 'diagnostics');
      s.dispose();
    });

    test('nothing readable: nothing hidden, and the log says why', () async {
      final shell = _Shell('cat: permission denied');
      recoveryService = RecoveryService(clientFactory: (_, _) => shell);
      addTearDown(() => recoveryService = RecoveryService());
      final s = _Scooter('gen1-moveos5-5.0.2', platform: MockPlatformService()
        ..techPackConfig = (path: '/data/ola/config/tech_pack_config.json', text: null, denied: true, missing: false));
      await s.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(s.container.read(scooterCapabilitiesProvider).diyMode, isTrue);
      expect((AnalyticsLogger.instance.recent('tech_pack', 'read').single['data'] as Map)['why'], 'unreadable');
      s.dispose();
    });
  });

  group('regen back to Default when the scooter withdraws it (4.6.14, 7.1.30)', () {
    test('INT_TECH_PACH_REGEN not 1 with a regen level set: one REGEN_SETTINGS_UPDATE 0, stopped', () async {
      final s = _Scooter('gen1-moveos4-4.6.14', platform: MockPlatformService());
      await s.unlock();
      s.notifier.onEvent({'REGEN_SETTINGS_UPDATE': 2});
      expect(s.calls, isEmpty);
      s.notifier.onEvent({'INT_TECH_PACH_REGEN': 0});
      s.notifier.onEvent({'INT_TECH_PACH_REGEN': 0});
      await Future<void>.delayed(Duration.zero);
      expect(s.calls, ['REGEN_SETTINGS_UPDATE=0']);
      expect(AnalyticsLogger.instance.recent('tech_pack', 'regen_reset'), hasLength(1));
      s.dispose();
    });

    test('5.0.x dashboards ignore the signal, so does this; Default is left alone', () async {
      final s = _Scooter('gen1-moveos5-5.0.2', platform: MockPlatformService());
      await s.unlock();
      s.notifier.onEvent({'REGEN_SETTINGS_UPDATE': 2, 'INT_TECH_PACH_REGEN': 0});
      final four = _Scooter('gen1-moveos4-4.6.14', platform: MockPlatformService());
      await four.unlock();
      four.notifier.onEvent({'INT_TECH_PACH_REGEN': 0});
      await Future<void>.delayed(Duration.zero);
      expect(s.calls, isEmpty);
      expect(four.calls, isEmpty, reason: 'already Default');
      expect(four.container.read(vehicleProvider).regenMode, RegenMode.standard);
      s.dispose();
      four.dispose();
    });
  });

  group('handed to the profile service as 5.0.x does', () {
    test('every feature read, with on or off, after each read; 4.6.14 and 7.1.30 send nothing', () async {
      final file = _file(_v2, {'DIY_MODE': 'OFF_EXPIRED', 'MOODS': 'ON_TRIAL'});
      final s = _Scooter('gen1-moveos5-5.0.2', platform: MockPlatformService()
        ..techPackConfig = (path: '/data/ola/config/tech_pack_config.json', text: file, denied: false, missing: false));
      await s.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(s.hpms.sent, [
        [
          ['DIY_MODE', false],
          ['MOODS', true],
        ],
      ]);
      expect(AnalyticsLogger.instance.recent('tech_pack', 'sent_to_profile').single['data'], {'count': 2});
      for (final sw in ['gen1-moveos4-4.6.14', 'gen3-moveos5-7.1.30']) {
        final o = _Scooter(sw, platform: MockPlatformService()
          ..techPackConfig = (path: '/data/ola/config/tech_pack_config.json', text: _file(_v1, {'HILL_HOLD': 'ON_FREE'}), denied: false, missing: false));
        await o.unlock();
        await Future<void>.delayed(Duration.zero);
        expect(o.hpms.sent, isEmpty, reason: sw);
        o.dispose();
      }
      s.dispose();
    });

    test('a file that is there but not JSON goes as an empty list, as stock; no file sends nothing', () async {
      final s = _Scooter('gen2-moveos5-5.0.4', platform: MockPlatformService()
        ..techPackConfig = (path: '/data/ola/config/tech_pack_config.json', text: 'garbage', denied: false, missing: false));
      await s.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(s.hpms.sent, [[]]);
      final none = _Scooter('gen2-moveos5-5.0.4', platform: MockPlatformService());
      await none.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(none.hpms.sent, isEmpty);
      s.dispose();
      none.dispose();
    });
  });

  group('tyre pressure off in the scooter\'s config (enable_tpms_feature)', () {
    String som(Map<String, Object?> hmi) => jsonEncode({'HMI': hmi});

    test('the flag as stock reads it: missing counts as off, an AI auto-indicator config skips it, unreadable leaves it', () {
      expect(SomConfig.tpmsAllowed(som({'enable_tpms_feature': true})), isTrue);
      expect(SomConfig.tpmsAllowed(som({'enable_tpms_feature': false})), isFalse);
      expect(SomConfig.tpmsAllowed(som({})), isFalse);
      expect(SomConfig.tpmsAllowed(som({'enable_tpms_feature': false, 'enableAiAutoIndicatorOff': true})), isNull);
      expect(SomConfig.tpmsAllowed('not json'), isNull);
      expect(SomConfig.tpmsAllowed(null), isNull);
    });

    test('each software reads its own path', () {
      expect(const MoveOs5Profile().somApplicationConfigPaths.first, '/data/ola/config/som_application_config.json');
      expect(const Service7Profile().somApplicationConfigPaths.first, '/data/vendor/ola/config/som_application_config.json');
    });

    test('off: the readout goes and the alert is switched off, as stock does', () async {
      final platform = MockPlatformService()
        ..stockConfigs['/data/ola/config/som_application_config.json'] = som({'enable_tpms_feature': false});
      final s = _Scooter('gen1-moveos5-5.0.2', platform: platform);
      await s.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(s.container.read(scooterCapabilitiesProvider).tpms, isFalse);
      expect(s.calls, contains('TPMS_TOGGLE=0'));
      expect(AnalyticsLogger.instance.recent('tech_pack', 'som_config').single['data'], containsPair('tpms', false));
      s.dispose();
    });

    test('unreadable: nothing hidden, and the log says why', () async {
      final s = _Scooter('gen1-moveos5-5.0.2', platform: MockPlatformService());
      await s.unlock();
      await Future<void>.delayed(Duration.zero);
      expect(s.container.read(scooterCapabilitiesProvider).tpms, isTrue);
      expect(s.calls, isNot(contains('TPMS_TOGGLE=0')));
      expect((AnalyticsLogger.instance.recent('tech_pack', 'som_config').single['data'] as Map)['why'], 'missing');
      s.dispose();
    });
  });
}
