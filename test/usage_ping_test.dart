import 'package:opendash/state/cell_firewall_state.dart';
import 'package:opendash/state/drive_lte_state.dart';
import 'package:opendash/state/firmware_block_state.dart';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/services/storage_wear.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/storage_wear_state.dart';
import 'package:opendash/state/usage_ping.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('isoWeek', () {
    test('mid-year and year edges', () {
      expect(isoWeek(DateTime(2026, 11, 25)), '2026-W48');
      expect(isoWeek(DateTime(2027, 1, 1)), '2026-W53');
      expect(isoWeek(DateTime(2024, 12, 30)), '2025-W01');
      expect(isoWeek(DateTime(2026, 1, 1)), '2026-W01');
    });
  });

  group('payload', () {
    test(
      'says only what is published, and nothing that tells scooters apart',
      () {
        BuildInfo.number = 1612;
        addTearDown(() => BuildInfo.number = null);
        final p = usagePayload(
          week: '2026-W48',
          isNew: true,
          v: const VehicleData(
            hhmisBacked: true,
            vehicleType: 3,
            moveOsVersion: '4.6.14',
          ),
          software: const StockIdentity(
            version: '4.6.14',
            source: StockIdentity.sourceRead,
            name: 'gen1-moveos4-hhmis-4.6.14',
          ),
          android: '10',
          wcode: 'c' * 32,
          protection: protectionFacts(
            const FirmwareBlockView(on: true, status: FirmwareBlockStatus.blocked, locked: true),
            const CellFirewallView(on: true, status: CellFirewallStatus.applied),
          ),
        );
        expect(p, containsPair('fw_block', 'locked'));
        expect(p, containsPair('cell_fw', 'on'));
        expect(p.keys.toSet(), {
          'wcode',
          'v',
          'week',
          'new',
          'app',
          'build',
          'gen',
          'model',
          'moveos',
          'stock',
          'android',
          'theme',
          'upd_src',
          ...hardwareKeys,
          ...storageKeys,
          ...protectionKeys,
        });
        expect(p, containsPair('android', '10'));
        expect(p, containsPair('theme', 'classic'));
        expect(p, containsPair('gen', '1'));
        expect(p, containsPair('model', 'S1 Pro'));
        expect(p, containsPair('build', 1612));
        expect(p, containsPair('stock', '4.6.14'));
      },
    );

    test('the head unit\'s hardware: what every unit of a model and firmware shares, nothing that tells one apart', () {
      final h = hardwareFacts({
        'screen_px': '1280x768',
        'density': '236',
        'density_default': '480',
        'manufacturer': 'QUALCOMM',
        'model': 'Ola HU',
        'board': 'msmnile',
        'hardware': 'qcom',
        'abis': 'arm64-v8a,armeabi-v7a,armeabi',
        'ram_mb': '3712',
        'build_id': 'QKQ1.200830.002 release/keys:user, a very long firmware build name',
        'security_patch': '2021-10-05',
        'serial': 'ABC123',
        'stock_packages': 'com.olaelectric.hmiclient',
      });
      expect(h, {
        'screen': '1280x768',
        'density': '236',
        'density_default': '480',
        'maker': 'QUALCOMM',
        'device': 'Ola HU',
        'board': 'msmnile',
        'soc': 'qcom',
        'abi': 'arm64-v8a',
        'ram_gb': '4',
        'fw': 'QKQ1.200830.002 release_keys_user_ a very long firmware build name',
        'patch': '2021-10-05',
      });
      expect(hardwareFacts({}).values.toSet(), {
        '',
      }, reason: 'unknown is empty, never left out');
      expect(
        hardwareFacts({'screen_px': '768x1280'})['screen'],
        '1280x768',
        reason: 'the panel, whichever way up it was read',
      );
      expect(
        hardwareFacts({'build_id': 'x' * 100})['fw']!.length,
        80,
        reason: 'firmware names run long; the end is the build',
      );
    });

    test('nothing about the scooter before the stock service has spoken', () {
      final p = usagePayload(
        week: '2026-W48',
        isNew: false,
        v: const VehicleData(vehicleType: 3),
        android: '10',
      );
      expect([p['gen'], p['model'], p['moveos'], p['stock']], ['', '', '', '']);
    });
  });

  group('generation', () {
    StockIdentity build(String version, [String name = '']) =>
        StockIdentity(version: version, source: StockIdentity.sourceRead, name: name);

    // One service build runs on more than one generation. To 2026-11-30, 48
    // installs on 4.6.14 with Gen 2's 800x480 panel reported Gen 1, and 21
    // on 5.0.4 with Gen 1's 1280x768 panel reported Gen 2: the generation in
    // a recording's name is where it was recorded, not what is running it.
    test('on Android 10 the panel decides, whichever build is recorded', () {
      expect(generationFor(build('4.6.14', 'gen1-moveos4-hhmis-4.6.14'), android: '10', screen: '800x480', vehicleType: 6), '2');
      expect(generationFor(build('5.0.4', 'gen2-moveos5-hhmis-5.0.4'), android: '10', screen: '1280x768', vehicleType: 5), '1');
      expect(generationFor(build('5.0.2', 'gen1-moveos5-hhmis-5.0.2'), android: '10', screen: '1280x768'), '1');
      expect(generationFor(build('5.0.4', 'gen2-moveos5-hhmis-5.0.4'), android: '10', screen: '800x480'), '2');
    });

    test('a recorded build names it only when the head unit cannot', () {
      expect(generationFor(build('5.0.4', 'gen2-moveos5-hhmis-5.0.4'), android: '10', screen: ''), '2');
      expect(generationFor(build('7.1.30', 'gen3-moveos5-hhmis-7.1.30'), android: '13', screen: '800x480'), '3');
    });

    // The combinations in the installs to 2026-11-29 that sent no generation.
    test('a build nobody recorded is placed by what the head unit is', () {
      expect(generationFor(build('7.1.88'), android: '13', screen: '800x480', vehicleType: 25), '3');
      expect(generationFor(build('7.1.90'), android: '13', screen: '800x480'), '3');
      expect(generationFor(build('7.1.90'), android: '13', screen: '800x480', vehicleType: 26), '3');
      expect(generationFor(build('4.7.114'), android: '10', screen: '800x480', vehicleType: 6), '2');
      expect(generationFor(build('4.7.115'), android: '10', screen: '1280x768', vehicleType: 3), '1');
      expect(generationFor(build('4.6.12'), android: '10', screen: '1280x768'), '1');
    });

    test('nothing to go on says nothing', () {
      expect(generationFor(null, android: '13', screen: '800x480'), '');
      expect(generationFor(build('4.7.1'), android: '10', screen: '1024x600'), '');
    });
  });

  group('storage', () {
    test('the eMMC as coarse as a chip model, a year and two small numbers', () {
      expect(
        storageFacts(const StorageWear(chip: 'GX6BAB', made: '01/2023', lifeA: 11, lifeB: 3, preEol: 1, dataWrittenBytes: 1 << 40, ownWrittenBytes: 99)),
        {'emmc_chip': 'GX6BAB', 'emmc_year': '2023', 'emmc_life': '11', 'emmc_eol': '1'},
        reason: 'the worse estimate; never the month, nothing written',
      );
    });

    test('unknown or odd values go as empty', () {
      expect(storageFacts(null), {'emmc_chip': '', 'emmc_year': '', 'emmc_life': '', 'emmc_eol': ''});
      expect(
        storageFacts(const StorageWear(chip: 'a chip/with spaces', made: '2023', lifeA: 0, lifeB: 14, preEol: 9)),
        {'emmc_chip': '', 'emmc_year': '2023', 'emmc_life': '', 'emmc_eol': ''},
      );
    });

    test('the ping read before the scheduled read still carries the chip', () {
      final p = usagePayload(
        week: '2026-W49',
        isNew: false,
        v: const VehicleData(),
        android: '10',
        storage: const StorageWear(chip: 'GX6BAB', made: '01/2023', lifeA: 11, lifeB: 11, preEol: 1),
      );
      expect(p['emmc_life'], '11');
    });
  });

  group('sending', () {
    late ProviderContainer container;
    late MockPlatformService platform;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
      AnalyticsLogger.instance.resetForTest();
      TrustedClock.resetForTest();
      TrustedClock.wall = () => DateTime(2026, 11, 25, 9);
      UsagePing.sendsHere = () => true;
      StorageWearNotifier.read = () async => const StorageWear(chip: 'GX6BAB', made: '01/2023', lifeA: 11, lifeB: 11, preEol: 1);
      platform = MockPlatformService();
      backed = true;
      typeKnown = true;
      stock = '5.0.4';
      container = ProviderContainer(
        overrides: [
          platformServiceProvider.overrideWithValue(platform),
          vehicleProvider.overrideWith(_Scooter.new),
        ],
      );
    });

    tearDown(() {
      container.dispose();
      PrefsService.resetForTest();
      TrustedClock.resetForTest();
      UsagePing.sendsHere = () => false;
      StorageWearNotifier.read = StorageWear.read;
    });

    UsagePing ping() {
      container.read(usagePingProvider);
      return container.read(usagePingProvider.notifier);
    }

    List<Map<String, Object?>> sent() => [
      for (final b in platform.usagePings)
        jsonDecode(b) as Map<String, Object?>,
    ];

    test('the sent ping carries the eMMC fields, and with the longest hardware still fits the server\'s 1024 bytes', () {
      fakeAsync((async) {
        ping();
        async.elapse(UsagePing.firstAfter + UsagePing.waitAfter);
        async.flushMicrotasks();
        final p = sent().single;
        expect([p['emmc_chip'], p['emmc_year'], p['emmc_life'], p['emmc_eol']], ['GX6BAB', '2023', '11', '1']);
      });
      final worst = usagePayload(
        week: '2026-W49',
        isNew: true,
        v: const VehicleData(),
        android: '10',
        theme: 'a' * 24,
        device: {
          for (final k in ['manufacturer', 'model', 'board', 'hardware', 'abis', 'screen_px', 'density', 'density_default', 'ram_mb', 'security_patch']) k: 'x' * 40,
          'build_id': 'y' * 200,
        },
        storage: const StorageWear(chip: 'ABCDEFGHIJKL', made: '12/2030', lifeA: 11, lifeB: 11, preEol: 3),
        wcode: 'f' * 32,
      );
      final request = jsonEncode({'ping': jsonEncode(worst), 'n': 99999999});
      expect(utf8.encode(request).length, lessThanOrEqualTo(usagePingMaxBytes), reason: request);
    });

    test('waits a few minutes for the vehicle type, then goes without it', () {
      fakeAsync((async) {
        typeKnown = false;
        ping();
        async.elapse(UsagePing.firstAfter + UsagePing.waitAfter * (UsagePing.typeWaits - 1));
        expect(platform.usagePings, isEmpty);
        async.elapse(UsagePing.waitAfter * 2);
        async.flushMicrotasks();
        expect(sent().single['model'], '');
      });
    });

    test('carries the model once the scooter has said it', () async {
      await ping().sendIfDue();
      expect(sent().single['model'], 'S1 Pro');
    });

    test('carries the head unit\'s Android version', () async {
      await ping().sendIfDue();
      expect(sent().single['android'], platform.deviceInfo()['release']);
      expect(sent().single['android'], isNotEmpty);
    });

    test(
      'publishes the usage opt-in and anonymous payload for the companion',
      () {
        final config = ping().companionConfig();
        expect(config['enabled'], isTrue);
        expect(config['counted'], isFalse);
        final payload = config['payload'] as Map<String, Object?>;
        expect(payload['stock'], stock);
        expect(payload.containsKey('serial'), isFalse);
        expect(config['url'], usagePingUrl);
      },
    );

    test('once a week; the first one marks the install', () async {
      await ping().sendIfDue();
      await ping().sendIfDue();
      TrustedClock.wall = () => DateTime(2026, 12, 2, 9);
      await ping().sendIfDue();
      expect(sent().map((p) => (p['week'], p['new'])), [
        ('2026-W48', true),
        ('2026-W49', false),
      ]);
    });

    test('a failed send is tried again and still counts the install', () async {
      platform.usagePingStatus = 0;
      await ping().sendIfDue();
      platform.usagePingStatus = 204;
      await ping().sendIfDue();
      expect(sent().map((p) => p['new']), [true, true]);
      expect(
        AnalyticsLogger.instance
            .recent('usage', 'ping')
            .map((e) => (e['data'] as Map)['ok']),
        [false, true],
      );
    });

    // What the companion stages: the whole request, proof included.
    const staged = '{"ping":"{\\"v\\":2,\\"week\\":\\"2026-W48\\",\\"new\\":true}","n":4}';
    String handoff({String body = staged, Object? week = '2026-W48', bool accepted = false}) =>
        jsonEncode({'body': body, 'week': week, 'accepted': accepted});
    List<Map> handoffs() => [
      for (final e in AnalyticsLogger.instance.recent('usage', 'companion_handoff')) e['data'] as Map,
    ];

    test('the companion accepted handoff records the install without posting it again', () async {
      platform.usagePending = handoff(accepted: true);
      await ping().sendIfDue();
      expect(platform.usageRequests, isEmpty);
      expect(platform.usagePendingCleared, 1);
      expect(PrefsService.getBool(PrefsKeys.usagePingCounted, false), isTrue);
      expect(PrefsService.getString(PrefsKeys.usagePingWeek, ''), '2026-W48');
      expect(handoffs().single, containsPair('posted', false));
    });

    test('the scooter retries the exact staged proof when the phone did not get an answer', () async {
      platform.usagePending = handoff();
      await ping().sendIfDue();
      expect(platform.usageRequests, [staged], reason: 'the request as the phone built it: wrapped again, its proof is another and the server answers 400');
      expect(platform.usagePings, isEmpty, reason: 'not through the call that wraps and solves');
      expect(platform.usagePendingCleared, 1);
      expect(PrefsService.getBool(PrefsKeys.usagePingCounted, false), isTrue);
      expect(PrefsService.getString(PrefsKeys.usagePingWeek, ''), '2026-W48');
    });

    test('the mock is the device: the wrapping call wraps, the staged call does not', () async {
      await platform.usagePing('', 'p');
      await platform.usagePingStaged('', staged);
      expect(platform.usagePings, ['p']);
      expect(platform.usageRequests, ['{"ping":"p","n":0}', staged]);
    });

    test('a staged proof the server already has (409) counts once and is not sent again', () async {
      platform.usagePending = handoff();
      platform.usagePingStatus = 409;
      await ping().sendIfDue();
      expect(platform.usageRequests, [staged]);
      expect(PrefsService.getBool(PrefsKeys.usagePingCounted, false), isTrue);
      expect(platform.usagePending, isNull);
    });

    test('a rejected phone week is discarded and rebuilt with the scooter clock', () async {
      platform.usagePending = handoff(week: '2099-W01');
      platform.usagePingStatus = 400;
      await ping().sendIfDue();
      expect(platform.usageRequests.first, staged);
      expect(platform.usageRequests, hasLength(2));
      expect(sent().single['week'], '2026-W48');
      expect(platform.usagePendingCleared, 1);
    });

    test('a handoff the server will never take (413, 404) is dropped for our own, not retried for ever', () async {
      for (final status in [413, 404, 403]) {
        platform.usagePings.clear();
        platform.usageRequests.clear();
        platform.usagePending = handoff();
        platform.usagePingStatus = status;
        await ping().sendIfDue();
        expect(platform.usagePending, isNull, reason: '$status');
        expect(platform.usageRequests, hasLength(2), reason: '$status: the staged one, then ours');
        expect(sent().single['new'], isTrue, reason: '$status');
      }
    });

    test('a handoff that got no answer, a server error or a rate limit is kept and tried again', () async {
      for (final status in [0, 500, 503, 429, 408]) {
        platform.usageRequests.clear();
        platform.usagePending = handoff();
        platform.usagePingStatus = status;
        await ping().sendIfDue();
        expect(platform.usagePending, isNotNull, reason: '$status');
        expect(platform.usageRequests, [staged], reason: '$status: ours would count the install twice');
        expect(PrefsService.getBool(PrefsKeys.usagePingCounted, false), isFalse);
      }
      platform.usageRequests.clear();
      platform.usagePingStatus = 204;
      await ping().sendIfDue();
      expect(platform.usageRequests, [staged]);
      expect(PrefsService.getBool(PrefsKeys.usagePingCounted, false), isTrue);
    });

    test('a damaged handoff is never posted, logged or stored: our own ping goes', () async {
      final damaged = <String>[
        'not json',
        '[]',
        handoff(week: '2026-W48; DROP'),
        handoff(week: 202648),
        handoff(week: 'W48'),
        handoff(body: 'x'),
        handoff(body: '["ping"]'),
        handoff(body: '{"ping":"p"}'),
        handoff(body: '{"ping":"p","n":"4"}'),
        handoff(body: '{"ping":"p","n":4.5}'),
        handoff(body: '{"ping":"p","n":-1}'),
        handoff(body: '{"ping":{"v":2},"n":4}'),
        handoff(body: '{"ping":"p","n":4,"extra":1}'),
        handoff(body: '{"ping":"${'x' * 1024}","n":4}'),
        handoff(body: '{"ping":"${'x' * 1024}","n":4}', accepted: true),
      ];
      for (final d in damaged) {
        PrefsService.remove(PrefsKeys.usagePingWeek);
        platform.usagePings.clear();
        platform.usageRequests.clear();
        platform.usagePending = d;
        await ping().sendIfDue();
        expect(platform.usagePending, isNull, reason: d);
        expect(platform.usageRequests, hasLength(1), reason: d);
        expect(sent().single['week'], '2026-W48', reason: d);
        expect(PrefsService.getString(PrefsKeys.usagePingWeek, ''), '2026-W48', reason: d);
      }
      expect(handoffs(), isEmpty);
    });

    test('a staged body is taken up to the server\'s 1024 bytes, counted as bytes', () {
      String body(String fill) => '{"ping":"$fill","n":4}';
      final overhead = body('').length;
      Object? take(String b) => stagedUsagePing({'body': b, 'week': '2026-W48'});
      expect(take(body('x' * (usagePingMaxBytes - overhead))), isNotNull);
      expect(take(body('x' * (usagePingMaxBytes - overhead + 1))), isNull);
      expect(take(body('é' * ((usagePingMaxBytes - overhead) ~/ 2 + 1))), isNull);
    });

    test('while the phone is preparing its ping the scooter waits, for ten minutes and no longer', () async {
      final now = DateTime(2026, 11, 25, 9);
      String marker(DateTime created) => jsonEncode({'preparing': true, 'created': created.millisecondsSinceEpoch});
      platform.usagePending = marker(now.subtract(const Duration(minutes: 9)));
      await ping().sendIfDue();
      expect(platform.usageRequests, isEmpty);
      expect(platform.usagePending, isNotNull);
      platform.usagePending = marker(now.subtract(const Duration(minutes: 10)));
      await ping().sendIfDue();
      expect(platform.usageRequests, hasLength(1));
      expect(platform.usagePending, isNull);
    });

    test('a marker dated ahead of our clock is waited for ten minutes from when it is first seen, across a restart', () async {
      var now = DateTime(2026, 11, 25, 9);
      TrustedClock.wall = () => now;
      platform.usagePending = jsonEncode({
        'preparing': true,
        'created': now.add(const Duration(days: 2)).millisecondsSinceEpoch,
      });
      await ping().sendIfDue();
      expect(platform.usageRequests, isEmpty, reason: 'not ignored: the phone is about to send');
      now = now.add(const Duration(minutes: 9));
      container.invalidate(usagePingProvider);
      await ping().sendIfDue();
      expect(platform.usageRequests, isEmpty);
      now = now.add(const Duration(minutes: 1));
      await ping().sendIfDue();
      expect(platform.usageRequests, hasLength(1), reason: 'and no longer, however far ahead the phone is');
      expect(platform.usagePending, isNull);
      expect(PrefsService.getInt(PrefsKeys.usagePingPreparingSeen, 0), 0);
    });

    test('one look at a time: a second call while the handoff is on its way posts nothing', () async {
      platform.usagePending = handoff();
      final first = ping().sendIfDue();
      await ping().sendIfDue();
      await first;
      expect(platform.usageRequests, [staged]);
    });

    test('disposed while the handoff is on its way: nothing more is done', () async {
      platform.usagePending = handoff();
      final going = ping().sendIfDue();
      container.dispose();
      await going;
      expect(platform.usageRequests, isEmpty);
      expect(platform.usagePendingCleared, 0);
    });

    test('nothing while the clock cannot be trusted', () async {
      TrustedClock.debugSetLastGood(DateTime(2026, 11, 25, 10));
      TrustedClock.wall = () => DateTime(2024, 3, 1);
      await ping().sendIfDue();
      expect(platform.usagePings, isEmpty);
    });

    test('nothing once turned off, and it stays off', () async {
      ping().set(false);
      await ping().sendIfDue();
      expect(platform.usagePings, isEmpty);
      expect(PrefsService.getBool(PrefsKeys.usagePing, true), isFalse);
    });

    test('nothing before the stock service has answered: an emulator or a broken install is not counted', () async {
      backed = false;
      await ping().sendIfDue();
      expect(platform.usagePings, isEmpty);
      backed = true;
      container.invalidate(vehicleProvider);
      await ping().sendIfDue();
      expect(platform.usagePings, hasLength(1));
    });

    test('a short ride is enough: sent within two minutes of start, and soon after the service answers', () {
      fakeAsync((async) {
        ping();
        async.elapse(const Duration(minutes: 2));
        expect(platform.usagePings, hasLength(1));
      });
    });

    test(
      'waiting for the service is looked at every minute, not every half hour',
      () {
        fakeAsync((async) {
          backed = false;
          ping();
          async.elapse(const Duration(minutes: 5));
          expect(platform.usagePings, isEmpty);
          backed = true;
          container.invalidate(vehicleProvider);
          async.elapse(const Duration(minutes: 2));
          expect(platform.usagePings, hasLength(1));
        });
      },
    );

    test('nothing from a phone: no stock service installed, though the bridge reads as backed', () async {
      stock = '';
      container.invalidate(vehicleProvider);
      await ping().sendIfDue();
      expect(platform.usagePings, isEmpty);
    });

    group('week code', () {
      List<Map> pingEvents() => [for (final e in AnalyticsLogger.instance.recent('usage', 'ping')) e['data'] as Map];
      setUp(() {
        BuildInfo.number = 100;
        var n = 0;
        UsagePing.makeCode = () => (++n).toRadixString(16).padLeft(32, '0');
      });
      tearDown(() {
        BuildInfo.number = null;
        UsagePing.makeCode = UsagePing.secureCode;
      });

      test('the real code is 32 hex characters, a new one each time', () {
        final a = UsagePing.secureCode(), b = UsagePing.secureCode();
        expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
        expect(a, isNot(b));
      });

      test('each week\'s first ping carries that week\'s code; the next week has a new one', () async {
        await ping().sendIfDue();
        await ping().sendIfDue();
        TrustedClock.wall = () => DateTime(2026, 12, 2, 9);
        await ping().sendIfDue();
        expect(sent().map((p) => (p['week'], p['wcode'])), [
          ('2026-W48', '1'.padLeft(32, '0')),
          ('2026-W49', '2'.padLeft(32, '0')),
        ]);
      });

      test('an update within the week sends a correction with the same code, never marked new', () async {
        await ping().sendIfDue();
        BuildInfo.number = 101;
        container.invalidate(usagePingProvider);
        await ping().sendIfDue();
        expect(sent().map((p) => (p['wcode'], p['new'], p['build'])), [
          ('1'.padLeft(32, '0'), true, 100),
          ('1'.padLeft(32, '0'), false, 101),
        ]);
        await ping().sendIfDue();
        expect(sent(), hasLength(2), reason: 'nothing more has changed');
        final e = pingEvents().last;
        expect(e, containsPair('correction', true));
        expect(e['changed'], ['build']);
        expect(e.values.join(' '), isNot(contains('1'.padLeft(32, '0'))), reason: 'the code is never logged');
      });

      test('a firmware update within the week is a correction too', () async {
        await ping().sendIfDue();
        stock = '5.0.5';
        container.invalidate(vehicleProvider);
        await ping().sendIfDue();
        expect(sent().map((p) => (p['new'], p['stock'])), [(true, '5.0.4'), (false, '5.0.5')]);
      });

      test('the protections settling within the week correct the row; never back to unknown', () async {
        var facts = {'fw_block': 'unknown', 'cell_fw': 'unknown'};
        UsagePing.protectionRead = () => facts;
        addTearDown(() => UsagePing.protectionRead = null);
        await ping().sendIfDue();
        facts = {'fw_block': 'locked', 'cell_fw': 'on'};
        await ping().sendIfDue();
        expect(sent().map((p) => (p['new'], p['fw_block'], p['cell_fw'])), [(true, 'unknown', 'unknown'), (false, 'locked', 'on')]);
        facts = {'fw_block': 'unknown', 'cell_fw': 'unknown'};
        await ping().sendIfDue();
        expect(sent(), hasLength(2), reason: 'a restart\'s first moments never undo what is known');
      });

      test('the link getting further within the week corrects the row, a step at a time; the new week starts over', () async {
        await ping().sendIfDue();
        platform.linkReached = 'wifi';
        await ping().sendIfDue();
        platform.linkReached = 'm-fail';
        await ping().sendIfDue();
        await ping().sendIfDue();
        expect(sent().map((p) => (p['new'], p['link'])), [(true, 'none'), (false, 'wifi'), (false, 'm-fail')]);
        expect(pingEvents().last['changed'], ['link']);
        expect(platform.linkReachClears, 0);
        // Next week: what the link reached is forgotten with the week's code.
        TrustedClock.wall = () => DateTime(2026, 12, 2, 9);
        await ping().sendIfDue();
        expect(platform.linkReachClears, 1);
        expect(sent().last, containsPair('link', 'none'));
        expect(sent().last, containsPair('week', '2026-W49'));
      });

      test('the link in one word: what it reached, else whether it is on at all', () {
        for (final r in ['wifi', 'm-fail', 'm-up', 'm-udp', 'm-port', 'm-tcp']) {
          expect(linkReachLabel(r, enabled: true), r);
          expect(linkReachLabel(r, enabled: false), r, reason: 'what it reached this week stands after it is switched off');
        }
        expect(linkReachLabel('', enabled: true), 'none');
        expect(linkReachLabel('', enabled: false), 'off');
        // Nothing the platform might say but these words is ever sent.
        expect(linkReachLabel('udp 162.159.198.1:443 on mobile', enabled: true), 'none');
      });

      test("Ola's switch-off of mobile data in one word, and the week's memory of it goes with the week", () async {
        const on = true;
        DriveLteView v(DriveLteStatus s, {bool on = on, bool held = false}) => DriveLteView(on: on, status: s, held: held);
        expect(driveLteLabel(v(DriveLteStatus.clear, on: false), week: 'fixed'), 'off');
        expect(driveLteLabel(v(DriveLteStatus.unknown), week: ''), 'none');
        expect(driveLteLabel(v(DriveLteStatus.unavailable), week: ''), 'none');
        expect(driveLteLabel(v(DriveLteStatus.clear), week: ''), 'clear');
        expect(driveLteLabel(v(DriveLteStatus.clear, held: true), week: ''), 'held');
        expect(driveLteLabel(v(DriveLteStatus.clear, held: true), week: 'fixed'), 'fixed', reason: 'that it happened this week is what is counted');
        expect(driveLteLabel(v(DriveLteStatus.unsafe), week: 'stuck'), 'stuck');
        expect(driveLteLabel(v(DriveLteStatus.waiting), week: ''), 'stuck');
        await ping().sendIfDue();
        expect(sent().single, containsPair('lte', 'none'), reason: 'not read off the scooter');
        PrefsService.setString(PrefsKeys.driveLteWeek, 'fixed');
        TrustedClock.wall = () => DateTime(2026, 12, 2, 9);
        await ping().sendIfDue();
        expect(PrefsService.getString(PrefsKeys.driveLteWeek, ''), '');
      });

      test('switched off, the count says so', () async {
        PrefsService.setBool(PrefsKeys.linkEnabled, false);
        await ping().sendIfDue();
        expect(sent().single, containsPair('link', 'off'));
      });

      test('a theme change alone is no correction', () async {
        await ping().sendIfDue();
        container.read(storedThemeIdProvider.notifier).set('apex');
        await ping().sendIfDue();
        expect(sent(), hasLength(1));
      });

      test('a correction never blanks what the first ping said', () async {
        await ping().sendIfDue();
        typeKnown = false;
        container.invalidate(vehicleProvider);
        BuildInfo.number = 101;
        await ping().sendIfDue();
        expect(sent().map((p) => p['build']), [100], reason: 'the model is not known yet: waits');
        typeKnown = true;
        container.invalidate(vehicleProvider);
        await ping().sendIfDue();
        expect(sent().map((p) => (p['build'], p['model'])), [(100, 'S1 Pro'), (101, 'S1 Pro')]);
      });

      test('at most three corrections a week; the next week starts again', () async {
        await ping().sendIfDue();
        for (var b = 101; b <= 105; b++) {
          BuildInfo.number = b;
          await ping().sendIfDue();
        }
        expect(sent().map((p) => p['build']), [100, 101, 102, 103]);
        TrustedClock.wall = () => DateTime(2026, 12, 2, 9);
        await ping().sendIfDue();
        BuildInfo.number = 106;
        await ping().sendIfDue();
        expect(sent().skip(4).map((p) => (p['new'], p['build'], p['wcode'])), [
          (false, 105, '2'.padLeft(32, '0')),
          (false, 106, '2'.padLeft(32, '0')),
        ]);
      });

      test('a failed correction is tried again; one the server refuses ends the week\'s corrections', () async {
        await ping().sendIfDue();
        BuildInfo.number = 101;
        platform.usagePingStatus = 0;
        await ping().sendIfDue();
        platform.usagePingStatus = 403;
        await ping().sendIfDue();
        platform.usagePingStatus = 204;
        BuildInfo.number = 102;
        await ping().sendIfDue();
        expect(sent().map((p) => p['build']), [100, 101, 101]);
      });

      test('nothing is corrected while the clock cannot be trusted', () async {
        await ping().sendIfDue();
        BuildInfo.number = 101;
        TrustedClock.debugSetLastGood(DateTime(2026, 11, 25, 10));
        TrustedClock.wall = () => DateTime(2024, 3, 1);
        await ping().sendIfDue();
        expect(sent(), hasLength(1));
      });

      test('turned off, the code is forgotten', () async {
        await ping().sendIfDue();
        ping().set(false);
        expect(PrefsService.getString(PrefsKeys.usagePingWeekCode, ''), '');
      });

      String stagedWith(Map<String, Object?> inner, {String week = '2026-W48'}) => jsonEncode({
        'body': jsonEncode({'ping': jsonEncode(inner), 'n': 4}),
        'week': week,
      });

      test('the companion is given this week\'s code, and only once the clock is trusted', () {
        final config = ping().companionConfig();
        expect(config['wcode_week'], '2026-W48');
        expect((config['payload'] as Map)['wcode'], '1'.padLeft(32, '0'));
        TrustedClock.debugSetLastGood(DateTime(2026, 11, 25, 10));
        TrustedClock.wall = () => DateTime(2024, 3, 1);
        final untrusted = ping().companionConfig();
        expect(untrusted.containsKey('wcode_week'), isFalse);
        expect((untrusted['payload'] as Map).containsKey('wcode'), isFalse);
      });

      test('a staged ping with this week\'s code: a later update corrects its row', () async {
        final payload = Map<String, Object?>.from(ping().companionConfig()['payload'] as Map);
        platform.usagePending = stagedWith({...payload, 'week': '2026-W48', 'new': true});
        await ping().sendIfDue();
        expect(platform.usageRequests, hasLength(1));
        BuildInfo.number = 101;
        await ping().sendIfDue();
        expect(sent().single, containsPair('wcode', '1'.padLeft(32, '0')));
        expect(sent().single, containsPair('new', false));
        expect(sent().single, containsPair('build', 101));
      });

      test('a staged ping without our code (an older companion): nothing to correct this week', () async {
        platform.usagePending = stagedWith({'v': 2, 'week': '2026-W48', 'new': true, 'app': appVersion, 'build': 100});
        await ping().sendIfDue();
        BuildInfo.number = 101;
        await ping().sendIfDue();
        expect(sent(), isEmpty);
      });

      test('our code staged for another week is never used again', () async {
        final payload = Map<String, Object?>.from(ping().companionConfig()['payload'] as Map);
        platform.usagePending = stagedWith({...payload, 'week': '2026-W47', 'new': true}, week: '2026-W47');
        await ping().sendIfDue();
        expect(PrefsService.getString(PrefsKeys.usagePingWeekCode, ''), '');
        await ping().sendIfDue();
        expect(sent().single['wcode'], '2'.padLeft(32, '0'), reason: 'the phone sent it for its own week');
      });
    });

    test('nothing off a real scooter', () async {
      UsagePing.sendsHere = () => false;
      await ping().sendIfDue();
      expect(platform.usagePings, isEmpty);
    });
  });

  test('a build is given the ping address by the release workflow; any other build (a fork, a local build) sends none', () {
    expect(
      usagePingUrl,
      isEmpty,
      reason: 'tests run without --dart-define=USAGE_PING_URL',
    );
    UsagePing.sendsHere = UsagePing.sendsOnRelease;
    expect(UsagePing.sendsHere(), isFalse);
    UsagePing.sendsHere = () => false;
  });

  test('the request carries no header but the app name', () {
    final source = File(
      'android/app/src/main/kotlin/in/abhijithvijayan/opendash/UsagePing.kt',
    ).readAsStringSync();
    expect(
      RegExp(r'\.header\("([^"]+)"')
          .allMatches(source)
          .map((m) => m[1])
          .toList(),
      ['User-Agent'],
    );
  });

  // Whether the firmware block and the mobile-data block hold across
  // scooters (the owner, 2026-12-15): two coarse words, nothing that tells
  // one scooter from another.
  group('the protections', () {
    test('the firmware block in one word: locked, unlocked where it cannot lock, or why not', () {
      String fw(FirmwareBlockStatus s, {bool locked = false}) =>
          protectionFacts(FirmwareBlockView(on: true, status: s, locked: locked), null)['fw_block']!;
      expect(fw(FirmwareBlockStatus.blocked, locked: true), 'locked');
      expect(fw(FirmwareBlockStatus.blocked), 'unlocked');
      expect(fw(FirmwareBlockStatus.off), 'off');
      expect(fw(FirmwareBlockStatus.waiting), 'waiting');
      expect(fw(FirmwareBlockStatus.unreadable), 'unreadable');
      expect(fw(FirmwareBlockStatus.unavailable), 'unavailable');
      expect(fw(FirmwareBlockStatus.failed), 'failed');
      expect(fw(FirmwareBlockStatus.unknown), 'unknown');
    });

    test('the mobile-data block in one word', () {
      String cell(CellFirewallStatus s) => protectionFacts(null, CellFirewallView(on: true, status: s))['cell_fw']!;
      expect(cell(CellFirewallStatus.applied), 'on');
      expect(cell(CellFirewallStatus.off), 'off');
      expect(cell(CellFirewallStatus.unavailable), 'unavailable');
      expect(cell(CellFirewallStatus.unreachable), 'unavailable');
      expect(cell(CellFirewallStatus.failed), 'failed');
      expect(cell(CellFirewallStatus.applying), 'unknown');
      expect(cell(CellFirewallStatus.unknown), 'unknown');
    });

    test('where neither runs (not a head unit): empty, as the server reads a field not sent', () {
      expect(protectionFacts(null, null), {'fw_block': '', 'cell_fw': ''});
      expect(protectionKeys, ['fw_block', 'cell_fw']);
    });

    test('upd_src: a short, generic label for the source that last answered, never an address', () {
      const mirrors = ['https://m1.example/gh', 'https://m2.example/gh'];
      const ips = ['https://198.51.100.7/gh', 'https://203.0.113.9/gh'];
      String label(String? url) => updSourceLabel(url, mirrorUrls: mirrors, ipUrls: ips);
      expect(label(null), 'none');
      expect(label(''), 'none');
      expect(label(kGitHubApi), 'gh');
      // the single built-in Worker mirror is mirror1
      expect(updSourceLabel(kMirrorBase, mirrorUrls: const [kMirrorBase], ipUrls: ips), 'mirror1');
      expect(label('https://m1.example/gh'), 'mirror1');
      expect(label('https://m2.example/gh'), 'mirror2');
      expect(label('https://198.51.100.7/gh'), 'ip1');
      expect(label('https://203.0.113.9/gh'), 'ip2');
      // a catalogue-added source we do not carry ourselves
      expect(label('https://extra.example.org'), 'cat');
      // no address ever appears in the label
      expect(label('https://198.51.100.7/gh'), isNot(contains('198')));
    });
  });
}

/// Whether the mock's data reads as having come from the scooter's service.
bool backed = true;

/// The stock service's version, as OpenDash reads it from the installed
/// package: '' where there is no stock service, as on a phone.
String stock = '5.0.4';

/// Whether the test scooter has reported its vehicle type.
var typeKnown = true;

class _Scooter extends VehicleNotifier {
  @override
  VehicleData build() {
    software.value = StockIdentity(
      version: stock,
      source: StockIdentity.sourceRead,
    );
    return super.build().copyWith(hhmisBacked: backed, vehicleType: typeKnown ? 3 : null);
  }
}
