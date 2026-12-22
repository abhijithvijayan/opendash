import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/rider_prefs.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('every stored key is classified', () {
    test('each PrefsKeys value is per rider or device, never both', () {
      final source = File('lib/services/prefs_service.dart').readAsStringSync();
      final values = RegExp(r"static const \w+ = '([^']+)';").allMatches(source).map((m) => m[1]!).toList();
      expect(values, isNotEmpty);
      for (final v in values) {
        final rider = RiderPrefs.perRider.contains(v);
        final device = RiderPrefs.device.contains(v);
        expect(rider != device, isTrue, reason: '$v must be in exactly one of RiderPrefs.perRider and RiderPrefs.device');
      }
      for (final k in [...RiderPrefs.perRider, ...RiderPrefs.device]) {
        expect(values, contains(k), reason: '$k is classified but not a PrefsKeys value');
      }
    });

    test('riding features: the ones the scooter keeps for everyone stay device-wide', () {
      for (final f in RidingFeature.values) {
        final key = PrefsKeys.ridingFeature(f.name);
        final device = {
          RidingFeature.sideStandCutOff,
          RidingFeature.vacationMode,
          RidingFeature.fallDetection,
          RidingFeature.tamper,
        }.contains(f);
        expect(RiderPrefs.isPerRider(key), !device, reason: key);
      }
      expect(RiderPrefs.isPerRider(PrefsKeys.ridingFeature('apb')), isTrue);
    });

    test('every per-rider key says how a new rider is seeded', () {
      for (final k in RiderPrefs.perRider) {
        expect(RiderPrefs.seed, contains(k), reason: '$k needs a RiderSeed in RiderPrefs.seed');
      }
      expect(RiderPrefs.seed.keys.toSet(), RiderPrefs.perRider);
      for (final f in RidingFeature.values) {
        final key = PrefsKeys.ridingFeature(f.name);
        if (!RiderPrefs.isPerRider(key)) continue;
        expect(RiderPrefs.seedOf(key), isNotNull, reason: '$key needs a RiderSeed in RiderPrefs.ridingSeed');
      }
      for (final k in RiderPrefs.freshValues.keys) {
        expect(RiderPrefs.seed[k], RiderSeed.fresh, reason: k);
      }
    });

    test('the switches the scooter replays per profile are never seeded; only auto brightness is ours', () {
      for (final f in RidingFeature.values) {
        final key = PrefsKeys.ridingFeature(f.name);
        if (!RiderPrefs.isPerRider(key)) continue;
        expect(RiderPrefs.seedOf(key), f == RidingFeature.autoBrightness ? RiderSeed.fromOwner : RiderSeed.scooter, reason: key);
      }
    });

    test('the keys stored outside PrefsKeys and the rider bookkeeping are device-wide', () {
      for (final k in ['faultHistory', 'lastKnown', '${PrefsKeys.appEntry}.x', '${PrefsKeys.accessDeclined}.y']) {
        expect(RiderPrefs.isPerRider(k), isFalse, reason: k);
      }
      for (final k in [PrefsKeys.riderLast, PrefsKeys.riderOwner, PrefsKeys.ridersKnown]) {
        expect(RiderPrefs.device, contains(k));
      }
    });
  });

  group('which rider a profile is', () {
    test('the first owner seen is recorded, and the owner has a namespace like anyone', () {
      expect(RiderPrefs.resolve(key: 'aa', type: 'OWNER', owner: null), (namespace: 'aa', owner: 'aa'));
      expect(RiderPrefs.resolve(key: 'aa', type: 'OWNER', owner: 'aa'), (namespace: 'aa', owner: 'aa'));
      expect(RiderPrefs.resolve(key: 'aa', type: null, owner: 'aa'), (namespace: 'aa', owner: 'aa'));
    });

    test('anyone else gets a namespace of their own, a new owner after a transfer too', () {
      expect(RiderPrefs.resolve(key: 'bb', type: 'SECONDARY', owner: 'aa'), (namespace: 'bb', owner: 'aa'));
      expect(RiderPrefs.resolve(key: 'bb', type: 'SECONDARY', owner: null), (namespace: 'bb', owner: null));
      expect(RiderPrefs.resolve(key: 'cc', type: 'OWNER', owner: 'aa'), (namespace: 'cc', owner: 'aa'));
      expect(RiderPrefs.resolve(key: 'bb', type: null, owner: 'aa'), (namespace: 'bb', owner: 'aa'));
    });

    test('nothing known decides nothing', () {
      expect(RiderPrefs.resolve(key: null, type: 'OWNER', owner: 'aa'), isNull);
      expect(RiderPrefs.resolve(key: '', type: 'OWNER', owner: 'aa'), isNull);
      expect(RiderPrefs.resolve(key: 'bb', type: null, owner: null), isNull);
    });

    test('a key that is not a plain hex digest is refused', () {
      expect(RiderPrefs.resolve(key: 'a.b', type: 'SECONDARY', owner: 'aa'), isNull);
      expect(RiderPrefs.resolve(key: 'x' * 65, type: 'SECONDARY', owner: 'aa'), isNull);
      expect(RiderPrefs.resolve(key: RiderPrefs.pending, type: 'OWNER', owner: null), isNull);
    });
  });

  group('one place for every rider\'s settings', () {
    test('a per-rider key is always under its rider, the owner too; a device key never', () {
      expect(RiderPrefs.storedAs('aa', PrefsKeys.use24h), 'rider.aa.${PrefsKeys.use24h}');
      expect(RiderPrefs.storedAs(RiderPrefs.pending, PrefsKeys.use24h), 'rider.pending.${PrefsKeys.use24h}');
      expect(RiderPrefs.storedAs('aa', PrefsKeys.vin), PrefsKeys.vin);
      expect(RiderPrefs.callerKey('aa', 'rider.aa.${PrefsKeys.use24h}'), PrefsKeys.use24h);
      expect(RiderPrefs.callerKey('aa', 'rider.bb.${PrefsKeys.use24h}'), isNull);
      expect(RiderPrefs.callerKey('aa', PrefsKeys.use24h), isNull, reason: 'a plain copy is no rider\'s');
      expect(RiderPrefs.callerKey('aa', PrefsKeys.vin), PrefsKeys.vin);
    });
  });

  /// What is on disk, every key as stored.
  Future<Map<String, Object?>> disk() async {
    final p = await SharedPreferences.getInstance();
    return {for (final k in p.getKeys()) k: p.get(k)};
  }

  Future<void> boot() async {
    PrefsService.resetForTest();
    await PrefsService.init();
  }

  group('the store per rider', () {
    setUp(() async {
      AnalyticsLogger.instance.resetForTest();
      SharedPreferences.setMockInitialValues({
        PrefsKeys.riderOwner: 'aa',
        PrefsKeys.ridersKnown: 'aa',
        PrefsKeys.riderLast: 'aa',
        'rider.aa.${PrefsKeys.themeChoice}': '{"theme":"apex"}',
        'rider.aa.${PrefsKeys.use24h}': true,
        'rider.aa.${PrefsKeys.brightness}': 70,
        'rider.aa.${PrefsKeys.ridingFeature('smartDrl')}': false,
        PrefsKeys.ridingFeature('sideStandCutOff'): true,
        PrefsKeys.analyticsEnabled: true,
        PrefsKeys.vin: 'V',
      });
      await boot();
    });

    test('the owner\'s settings are read from the owner\'s namespace', () {
      expect(PrefsService.rider, 'aa');
      expect(PrefsService.getString(PrefsKeys.themeChoice, ''), '{"theme":"apex"}');
      expect(PrefsService.getBool(PrefsKeys.use24h, false), isTrue);
    });

    test('a write lands in the rider\'s namespace, the owner\'s too, and a device key stays plain', () async {
      await PrefsService.setBool(PrefsKeys.useMiles, true);
      await PrefsService.setString(PrefsKeys.vin, 'W');
      final d = await disk();
      expect(d['rider.aa.${PrefsKeys.useMiles}'], isTrue);
      expect(d.containsKey(PrefsKeys.useMiles), isFalse);
      expect(d[PrefsKeys.vin], 'W');
    });

    test('a rider seen for the first time starts from the owner\'s look', () async {
      await PrefsService.useRider('bb');
      expect(PrefsService.rider, 'bb');
      expect(PrefsService.getString(PrefsKeys.themeChoice, ''), '{"theme":"apex"}');
      expect(PrefsService.getInt(PrefsKeys.brightness, 0), 70);
      expect(PrefsService.getBool(PrefsKeys.use24h, false), isTrue);
    });

    group('and the rest by kind', () {
      setUp(() async {
        SharedPreferences.setMockInitialValues({
          PrefsKeys.riderOwner: 'aa',
          PrefsKeys.ridersKnown: 'aa',
          PrefsKeys.riderLast: 'aa',
          'rider.aa.${PrefsKeys.themeChoice}': '{"theme":"apex"}',
          'rider.aa.${PrefsKeys.sound}': '{"preset":"x"}',
          'rider.aa.${PrefsKeys.useMiles}': true,
          'rider.aa.${PrefsKeys.ridingFeature('autoBrightness')}': false,
          'rider.aa.${PrefsKeys.riding}': '{"speedLimitEnabled":false,"speedLimit":40}',
          'rider.aa.${PrefsKeys.ridingFeature('motorCutOff')}': false,
          'rider.aa.${PrefsKeys.ridingFeature('smartDrl')}': false,
          'rider.aa.${PrefsKeys.shortcutKey}': 'maps',
          'rider.aa.${PrefsKeys.tripShowsRide}': true,
          'rider.aa.${PrefsKeys.welcomeTourSeen}': true,
          'rider.aa.${PrefsKeys.hintsUsed}': 7,
          'rider.aa.${PrefsKeys.hintsShown}': 9,
          'rider.aa.${PrefsKeys.hintsOn}': false,
          'rider.aa.${PrefsKeys.islandGuide}': 5,
          PrefsKeys.whatsNewSeen: '0.6.0',
        });
        await boot();
      });

      test('the owner\'s look and comfort copied; protections, guides and shortcuts the app\'s own', () async {
        final owner = await disk();
        await PrefsService.useRider('bb');
        expect(PrefsService.getString(PrefsKeys.sound, ''), '{"preset":"x"}');
        expect(PrefsService.getBool(PrefsKeys.useMiles, false), isTrue);
        expect(PrefsService.getBool(PrefsKeys.ridingFeature('autoBrightness'), true), isFalse);
        expect(PrefsService.has(PrefsKeys.riding), isFalse, reason: 'speed-limit warning on at its default');
        expect(PrefsService.has(PrefsKeys.ridingFeature('motorCutOff')), isFalse, reason: 'the scooter replays it');
        expect(PrefsService.has(PrefsKeys.ridingFeature('smartDrl')), isFalse, reason: 'the scooter replays it');
        expect(PrefsService.has(PrefsKeys.shortcutKey), isFalse);
        expect(PrefsService.has(PrefsKeys.tripShowsRide), isFalse);
        expect(PrefsService.getBool(PrefsKeys.welcomeTourSeen, true), isFalse, reason: 'the tour is theirs to see');
        for (final k in [PrefsKeys.hintsUsed, PrefsKeys.hintsShown, PrefsKeys.hintsOn, PrefsKeys.islandGuide]) {
          expect(PrefsService.has(k), isFalse, reason: k);
        }
        expect(PrefsService.getString(PrefsKeys.whatsNewSeen, ''), '0.6.0', reason: 'no backlog of old notes');
        final after = await disk();
        for (final e in owner.entries.where((e) => e.key.startsWith('rider.aa.'))) {
          expect(after[e.key], e.value, reason: 'the owner\'s ${e.key} is untouched');
        }
      });

      test('a rider seen before keeps what they have', () async {
        await PrefsService.useRider('bb');
        await PrefsService.setBool(PrefsKeys.welcomeTourSeen, true);
        await PrefsService.setString(PrefsKeys.shortcutKey, 'music');
        await PrefsService.useRider('aa');
        await PrefsService.useRider('bb');
        expect(PrefsService.getBool(PrefsKeys.welcomeTourSeen, false), isTrue);
        expect(PrefsService.getString(PrefsKeys.shortcutKey, ''), 'music');
      });

      test('Reset my dashboard settings takes the rider in use to the app\'s defaults, not the owner\'s, and leaves the scooter\'s switches', () async {
        await PrefsService.useRider('bb');
        await PrefsService.setString(PrefsKeys.themeChoice, '{"theme":"pulse"}');
        await PrefsService.setString(PrefsKeys.riding, '{"speedLimitEnabled":false}');
        await PrefsService.setBool(PrefsKeys.ridingFeature('motorCutOff'), false);
        await PrefsService.setBool(PrefsKeys.welcomeTourSeen, true);
        await PrefsService.setInt(PrefsKeys.hintsUsed, 3);
        await PrefsService.setString(PrefsKeys.vin, 'W');
        final owner = {for (final e in (await disk()).entries) if (e.key.startsWith('rider.aa.')) e.key: e.value};
        await PrefsService.resetRider();
        expect(PrefsService.has(PrefsKeys.themeChoice), isFalse, reason: 'the app\'s default, not apex');
        expect(PrefsService.has(PrefsKeys.useMiles), isFalse);
        expect(PrefsService.has(PrefsKeys.riding), isFalse);
        expect(PrefsService.has(PrefsKeys.hintsUsed), isFalse);
        expect(PrefsService.getBool(PrefsKeys.welcomeTourSeen, true), isFalse);
        expect(PrefsService.getBool(PrefsKeys.ridingFeature('motorCutOff'), true), isFalse, reason: 'the scooter\'s, left as replayed');
        expect(PrefsService.getString(PrefsKeys.vin, ''), 'W');
        final d = await disk();
        expect({for (final e in d.entries) if (e.key.startsWith('rider.aa.')) e.key: e.value}, owner);
      });
    });

    test('True Range learns per rider: a new rider starts from the owner\'s rides, then keeps their own', () async {
      await PrefsService.setString(PrefsKeys.rideSegments, '[owner]');
      await PrefsService.setString(PrefsKeys.rangeBasis, '{"2":1.4}');
      await PrefsService.useRider('bb');
      expect(PrefsService.getString(PrefsKeys.rideSegments, ''), '[owner]', reason: 'useful from the first ride');
      expect(PrefsService.getString(PrefsKeys.rangeBasis, ''), '{"2":1.4}');
      await PrefsService.setString(PrefsKeys.rideSegments, '[owner,bb]');
      await PrefsService.useRider('aa');
      expect(PrefsService.getString(PrefsKeys.rideSegments, ''), '[owner]', reason: 'another rider\'s rides are not the owner\'s');
      await PrefsService.useRider('bb');
      expect(PrefsService.getString(PrefsKeys.rideSegments, ''), '[owner,bb]');
    });

    test('Reset my dashboard settings keeps what True Range has learned', () async {
      await PrefsService.useRider('bb');
      await PrefsService.setString(PrefsKeys.rideSegments, '[bb]');
      await PrefsService.setString(PrefsKeys.rangeBasis, '{"2":1.1}');
      await PrefsService.resetRider();
      expect(PrefsService.getString(PrefsKeys.rideSegments, ''), '[bb]');
      expect(PrefsService.getString(PrefsKeys.rangeBasis, ''), '{"2":1.1}');
    });

    test('each rider\'s changes stay theirs; device keys are shared', () async {
      await PrefsService.useRider('bb');
      await PrefsService.setBool(PrefsKeys.use24h, false);
      await PrefsService.setString(PrefsKeys.themeChoice, '{"theme":"pulse"}');
      await PrefsService.setBool(PrefsKeys.analyticsEnabled, false);
      await PrefsService.setBool(PrefsKeys.ridingFeature('sideStandCutOff'), false);
      await PrefsService.useRider('aa');
      expect(PrefsService.getBool(PrefsKeys.use24h, false), isTrue);
      expect(PrefsService.getString(PrefsKeys.themeChoice, ''), '{"theme":"apex"}');
      expect(PrefsService.getBool(PrefsKeys.analyticsEnabled, true), isFalse);
      expect(PrefsService.getBool(PrefsKeys.ridingFeature('sideStandCutOff'), true), isFalse);
      await PrefsService.useRider('bb');
      expect(PrefsService.getBool(PrefsKeys.use24h, true), isFalse);
      expect(PrefsService.getString(PrefsKeys.themeChoice, ''), '{"theme":"pulse"}');
    });

    test('a rider seen before is not copied over again', () async {
      await PrefsService.useRider('bb');
      await PrefsService.remove(PrefsKeys.use24h);
      await PrefsService.useRider('aa');
      await PrefsService.setInt(PrefsKeys.brightness, 10);
      await PrefsService.useRider('bb');
      expect(PrefsService.has(PrefsKeys.use24h), isFalse);
      expect(PrefsService.getInt(PrefsKeys.brightness, 0), 70);
    });

    test('a start goes back to the last rider\'s settings', () async {
      await PrefsService.useRider('bb');
      await PrefsService.setBool(PrefsKeys.use24h, false);
      await boot();
      expect(PrefsService.rider, 'bb');
      expect(PrefsService.getBool(PrefsKeys.use24h, true), isFalse);
    });

    test('per-rider keys found by prefix are the rider\'s own', () async {
      await PrefsService.useRider('bb');
      await PrefsService.setBool(PrefsKeys.ridingFeature('hillHold'), true);
      expect(PrefsService.keysStartingWith('riding_'), unorderedEquals(['riding_hillHold', 'riding_sideStandCutOff']),
          reason: 'the owner\'s smartDrl is the scooter\'s to replay, not copied');
      await PrefsService.useRider('aa');
      expect(PrefsService.keysStartingWith('riding_'), unorderedEquals(['riding_smartDrl', 'riding_sideStandCutOff']));
    });
  });

  group('a fresh install', () {
    setUp(() async {
      AnalyticsLogger.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
      await boot();
    });

    test('settings made before any rider is known are held for the owner, who takes them', () async {
      expect(PrefsService.rider, RiderPrefs.pending);
      await PrefsService.setBool(PrefsKeys.use24h, true);
      await PrefsService.recordOwner('aa');
      expect(PrefsService.rider, 'aa');
      expect(PrefsService.getBool(PrefsKeys.use24h, false), isTrue);
      final d = await disk();
      expect(d['rider.aa.${PrefsKeys.use24h}'], isTrue);
      expect(d.keys.where((k) => k.startsWith('rider.pending.')), isEmpty);
      expect(d[PrefsKeys.riderLast], 'aa');
    });
  });

  test('True Range learned once for the scooter goes to the owner and every rider already known', () async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({
      PrefsKeys.riderOwner: 'aa',
      PrefsKeys.ridersKnown: 'aa,bb',
      PrefsKeys.riderLast: 'bb',
      PrefsKeys.rideSegments: '[shared]',
      PrefsKeys.rangeBasis: '{"2":1.3}',
    });
    await boot();
    final d = await disk();
    expect(d.containsKey(PrefsKeys.rideSegments), isFalse);
    for (final ns in ['aa', 'bb']) {
      expect(d['rider.$ns.${PrefsKeys.rideSegments}'], '[shared]', reason: ns);
      expect(d['rider.$ns.${PrefsKeys.rangeBasis}'], '{"2":1.3}', reason: ns);
    }
  });

  group('settings from before every rider had a namespace', () {
    const legacy = <String, Object>{
      PrefsKeys.themeChoice: '{"theme":"apex"}',
      PrefsKeys.use24h: true,
      PrefsKeys.brightness: 70,
      'riding_smartDrl': false,
    };
    const device = <String, Object>{
      'riding_sideStandCutOff': true,
      PrefsKeys.analyticsEnabled: false,
      PrefsKeys.vin: 'V',
      'faultHistory': '[]',
    };

    Map<String, Object?> under(Map<String, Object?> d, String ns) => {
          for (final e in d.entries)
            if (e.key.startsWith('rider.$ns.')) e.key.substring('rider.$ns.'.length): e.value,
        };

    void expectLegacyGone(Map<String, Object?> d) {
      for (final k in legacy.keys) {
        expect(d.containsKey(k), isFalse, reason: '$k left in plain');
      }
      for (final e in device.entries) {
        expect(d[e.key], e.value, reason: '${e.key} is the device\'s');
      }
    }

    setUp(AnalyticsLogger.instance.resetForTest);

    test('with the owner known, they move into the owner\'s namespace', () async {
      SharedPreferences.setMockInitialValues({
        ...legacy,
        ...device,
        PrefsKeys.riderOwner: 'aa',
        PrefsKeys.ridersKnown: 'bb',
        PrefsKeys.riderLast: '',
        'rider.bb.${PrefsKeys.use24h}': false,
      });
      await boot();
      final d = await disk();
      expect(under(d, 'aa'), legacy);
      expect(under(d, 'bb'), {...legacy, PrefsKeys.use24h: false}, reason: 'bb saw the plain values too; its own is kept');
      expectLegacyGone(d);
      expect(PrefsService.rider, 'aa');
      expect(PrefsService.getBool(PrefsKeys.use24h, false), isTrue);
      expect(d[PrefsKeys.ridersKnown].toString().split(','), containsAll(['aa', 'bb']));
      expect(AnalyticsLogger.instance.recent('rider', 'migrate').single['data'], {'moved': 4, 'to': 'owner'});
    });

    test('the last rider, when it was not the owner, stays the one on screen', () async {
      SharedPreferences.setMockInitialValues({
        ...legacy,
        PrefsKeys.riderOwner: 'aa',
        PrefsKeys.ridersKnown: 'bb',
        PrefsKeys.riderLast: 'bb',
        'rider.bb.${PrefsKeys.use24h}': false,
      });
      await boot();
      expect(PrefsService.rider, 'bb');
      expect(PrefsService.getBool(PrefsKeys.use24h, true), isFalse);
    });

    test('with no owner known, they are held, and the first owner seen takes them', () async {
      SharedPreferences.setMockInitialValues({...legacy, ...device});
      await boot();
      var d = await disk();
      expect(under(d, RiderPrefs.pending), legacy);
      expectLegacyGone(d);
      expect(d[PrefsKeys.riderLast], RiderPrefs.pending);
      expect(PrefsService.rider, RiderPrefs.pending);
      expect(PrefsService.getString(PrefsKeys.themeChoice, ''), '{"theme":"apex"}');
      expect(AnalyticsLogger.instance.recent('rider', 'migrate').single['data'], {'moved': 4, 'to': 'pending'});

      await PrefsService.recordOwner('aa');
      d = await disk();
      expect(under(d, 'aa'), legacy);
      expect(under(d, RiderPrefs.pending), isEmpty);
      expect(PrefsService.rider, 'aa');
      expect(d[PrefsKeys.riderOwner], 'aa');
    });

    test('another rider seen first starts from the held settings, which wait for the owner', () async {
      SharedPreferences.setMockInitialValues({...legacy, ...device});
      await boot();
      await PrefsService.useRider('bb');
      await PrefsService.setBool(PrefsKeys.use24h, false);
      expect(PrefsService.getString(PrefsKeys.themeChoice, ''), '{"theme":"apex"}');
      var d = await disk();
      expect(under(d, RiderPrefs.pending), legacy, reason: 'still held for the owner');

      await boot();
      expect(PrefsService.rider, 'bb');
      await PrefsService.recordOwner('aa');
      await PrefsService.useRider('aa');
      expect(PrefsService.getBool(PrefsKeys.use24h, false), isTrue);
      d = await disk();
      expect(under(d, 'aa'), legacy);
      expect(under(d, 'bb')[PrefsKeys.use24h], isFalse);
    });

    test('a second start does nothing', () async {
      SharedPreferences.setMockInitialValues({...legacy, ...device, PrefsKeys.riderOwner: 'aa'});
      await boot();
      final first = await disk();
      AnalyticsLogger.instance.resetForTest();
      await boot();
      expect(await disk(), first);
      expect(AnalyticsLogger.instance.recent('rider', 'migrate'), isEmpty);
    });

    test('a move cut short after the copy finishes at the next start without copying again', () async {
      SharedPreferences.setMockInitialValues({
        PrefsKeys.use24h: true,
        PrefsKeys.brightness: 70,
        ...device,
        PrefsKeys.riderOwner: 'aa',
        PrefsKeys.ridersKnown: 'aa',
        PrefsKeys.riderMigrating: 'aa',
        'rider.aa.${PrefsKeys.use24h}': false,
        'rider.aa.${PrefsKeys.brightness}': 70,
      });
      await boot();
      final d = await disk();
      expect(under(d, 'aa'), {PrefsKeys.use24h: false, PrefsKeys.brightness: 70}, reason: 'changed since: kept');
      expect(d.containsKey(PrefsKeys.use24h), isFalse);
      expect(d.containsKey(PrefsKeys.brightness), isFalse);
      expect(d.containsKey(PrefsKeys.riderMigrating), isFalse);
      for (final e in device.entries) {
        expect(d[e.key], e.value);
      }
    });

    test('an owner taking the held settings, cut short, is finished at the next start', () async {
      SharedPreferences.setMockInitialValues({
        PrefsKeys.riderOwner: 'aa',
        PrefsKeys.riderLast: RiderPrefs.pending,
        'rider.pending.${PrefsKeys.use24h}': true,
      });
      await boot();
      final d = await disk();
      expect(under(d, 'aa'), {PrefsKeys.use24h: true});
      expect(under(d, RiderPrefs.pending), isEmpty);
      expect(PrefsService.rider, 'aa');
    });

    test('nothing about a rider is logged but the count and where it went', () async {
      SharedPreferences.setMockInitialValues({...legacy, PrefsKeys.riderOwner: 'aa'});
      await boot();
      final line = AnalyticsLogger.instance.recent('rider', 'migrate').single.toString();
      expect(line, isNot(contains('aa')));
      expect(line, isNot(contains('apex')));
    });
  });
}
