import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/firmware_block.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/recovery_service.dart';
import 'package:opendash/state/firmware_block_state.dart';
import 'package:opendash/state/firmware_state.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';
import '../support/fake_head_unit_fs.dart';

const _stock = '{\n  "config-name": "ola-service",\n  "otam": {\n    "ota_download_threshold_soc": 30,\n    "ota_install_threshold_soc": 50\n  },\n  "ohs": {"timer": 10}\n}';
const gen1 = '/data/ola/config/som_service_config.json', gen1Vendor = '/vendor/etc/config/som_service_config.json';
const gen3 = '/data/vendor/ola/config/som_service_config.json', gen3Vendor = '/vendor/etc/ola/config/som_service_config.json';

void main() {
  late FakeHeadUnitFs fs;
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    fs = FakeHeadUnitFs();
    FirmwareBlockNotifier.watching = true;
    FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
      final out = <String?>[];
      var failed = false;
      for (final c in cmds) {
        if (failed && stopOnFail) {
          out.add(null);
          continue;
        }
        final r = fs.run(c);
        out.add(r);
        if (r == null) failed = true;
      }
      return out;
    };
  });
  tearDown(() {
    FirmwareBlockNotifier.runner = FirmwareBlockNotifier.recoveryRunner;
    FirmwareBlockNotifier.watching = false;
    FirmwareBlockNotifier.bootId = FirmwareBlockNotifier.readBootId;
    PrefsService.resetForTest();
  });

  void run(void Function(FakeAsync async, ProviderContainer c) body, {String service = '7.1.30'}) {
    fakeAsync((async) {
      final c = ProviderContainer();
      c.listen(firmwareBlockProvider, (_, _) {});
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked);
      c.read(vehicleProvider.notifier).software.value = StockIdentity(version: service, source: 'read');
      async.flushMicrotasks();
      body(async, c);
      c.dispose();
    });
  }

  Future<void> check(FakeAsync async, ProviderContainer c) async {
    c.read(firmwareBlockProvider.notifier).check(from: 'test');
    async.flushMicrotasks();
  }

  test('Gen 3 with no /data copy: made from /vendor, blocked, locked, a marker beside it', () {
    fs.files[gen3Vendor] = _stock;
    run((async, c) {
      check(async, c);
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
      expect(ServicesConfig.parse(fs.files[gen3]!)!.blocked, isTrue);
      expect(fs.locked, {gen3});
      expect(fs.files.containsKey('$gen3.opendash-absent'), isTrue);
      expect(fs.files[gen3Vendor], _stock, reason: '/vendor is never written');
    });
  });

  test('Gen 1 with a /data copy: the original is kept beside it, then blocked and locked', () {
    fs.files[gen1] = _stock;
    run(service: '4.6.14', (async, c) {
      check(async, c);
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
      expect(fs.files['$gen1.opendash-stock'], _stock);
      expect(fs.locked, {gen1});
    });
  });

  group('mobile data kept while riding is written in the same edit', () {
    String withLte(String flag, {int download = 30, int install = 50}) =>
        '{\n  "config-name": "ola-service",\n  "otam": {\n    "ota_download_threshold_soc": $download,\n    "ota_install_threshold_soc": $install\n  },\n'
        '  "connectivity_service": {"Drive_Mode_LTE_Disable": "$flag", "Band3_Action": "no_action"},\n  "ohs": {"timer": 10}\n}';
    String? flagOf(String path) => ServicesConfig.parse(fs.files[path]!)!.lteFlag;
    Map<String, Object?> last() => AnalyticsLogger.instance.recent('firmware', 'block').last['data'] as Map<String, Object?>;

    test('a first block: thresholds raised and the switch-off set to FEATURE_OFF, nothing else, then locked', () {
      fs.files[gen1] = withLte('FALSE');
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(fs.files[gen1], withLte('FEATURE_OFF', download: 101, install: 101));
        expect(fs.files['$gen1.opendash-stock'], withLte('FALSE'), reason: 'the original is kept as it was');
        expect(fs.locked, {gen1});
        expect(last(), allOf(containsPair('result', 'applied'), containsPair('lte', 'FEATURE_OFF')));
      });
    });

    test('a copy an earlier build blocked and locked: edited once more, and never again', () {
      fs.files[gen1] = withLte('TRUE', download: 101, install: 101);
      fs.files['$gen1.opendash-stock'] = withLte('TRUE');
      fs.locked.add(gen1);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(flagOf(gen1), 'FEATURE_OFF');
        expect(ServicesConfig.parse(fs.files[gen1]!)!.blocked, isTrue);
        expect(fs.locked, {gen1});
        expect(fs.files['$gen1.opendash-stock'], withLte('TRUE'));
        expect(last(), allOf(containsPair('result', 'reapplied'), containsPair('lte', 'FEATURE_OFF')));
        final sent = fs.sent.length;
        check(async, c);
        expect(fs.sent.skip(sent).where((s) => !s.startsWith('cat ') && !s.startsWith('ls ') && !s.contains('lsattr')), isEmpty, reason: 'read only');
      });
    });

    test('the rider turned it off: the block is put on without it', () async {
      await PrefsService.setBool(PrefsKeys.driveLteLeave, true);
      fs.files[gen1] = withLte('FALSE');
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(flagOf(gen1), 'FALSE');
      });
    });

    test("turned off after OpenDash set it: Ola's FALSE goes back in the same way, and the block holds", () async {
      await PrefsService.setBool(PrefsKeys.driveLteLeave, true);
      fs.files[gen1] = withLte('FEATURE_OFF', download: 101, install: 101);
      fs.files[gen1Vendor] = withLte('FALSE');
      fs.files['$gen1.opendash-stock'] = withLte('FALSE');
      fs.locked.add(gen1);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(fs.files[gen1], withLte('FALSE', download: 101, install: 101));
        expect(fs.locked, {gen1});
        expect(last(), containsPair('lte', 'FALSE'));
      });
    });

    test('a scooter whose factory copy already says FEATURE_OFF: never changed either way', () async {
      await PrefsService.setBool(PrefsKeys.driveLteLeave, true);
      fs.files[gen1] = withLte('FEATURE_OFF', download: 101, install: 101);
      fs.files[gen1Vendor] = withLte('FEATURE_OFF');
      fs.locked.add(gen1);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(flagOf(gen1), 'FEATURE_OFF');
        expect(fs.sent.where((s) => s.contains('sed')), isEmpty);
      });
    });

    test('a file with no such key: blocked as before', () {
      fs.files[gen1] = _stock;
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(last(), containsPair('lte', ''));
      });
    });

    test('the edit fails on a copy already blocked: it stays blocked and locked, and is not tried again', () {
      fs.files[gen1] = withLte('FALSE', download: 101, install: 101);
      fs.files['$gen1.opendash-stock'] = withLte('FALSE');
      fs.locked.add(gen1);
      fs.failSed = true;
      run(service: '4.6.14', (async, c) {
        check(async, c);
        final s = c.read(firmwareBlockProvider);
        expect((s.status, s.locked), (FirmwareBlockStatus.blocked, true));
        expect(fs.locked, {gen1}, reason: 'never unlocked');
        expect(flagOf(gen1), 'FALSE');
        expect(last(), containsPair('result', 'lte_failed'));
        expect(fs.files.containsKey('$gen1.opendash-new'), isFalse);
        final sent = fs.sent.length;
        check(async, c);
        expect(fs.sent.skip(sent).where((s) => s.contains('sed')), isEmpty);
      });
    });

    test("held while Ola's update runs: the blocked copy is left, and written once that is over", () {
      fs.files[gen1] = withLte('FALSE', download: 101, install: 101);
      fs.files['$gen1.opendash-stock'] = withLte('FALSE');
      fs.locked.add(gen1);
      FirmwareBlockNotifier.updateInProgress = (_) => true;
      addTearDown(() => FirmwareBlockNotifier.updateInProgress = FirmwareBlockNotifier.firmwareBusy);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(flagOf(gen1), 'FALSE');
        expect(fs.sent.where((s) => s.contains('sed') || s.contains('chattr')), isEmpty);
        FirmwareBlockNotifier.updateInProgress = (_) => false;
        check(async, c);
        expect(flagOf(gen1), 'FEATURE_OFF');
        expect(fs.locked, {gen1});
      });
    });
  });

  group("Ola's background writes are cut in the same edit", () {
    String file({required bool snapshots, String lte = 'FEATURE_OFF', bool blocked = true}) =>
        '{\n  "config-name": "ola-service",\n  "data_aggregator": {\n    "enable_hpe_packet": true,\n    "enable_hf_data_packet": $snapshots,\n    "enable_version_packet": true\n  },\n'
        '  "otam": {\n    "ota_download_threshold_soc": ${blocked ? 101 : 30},\n    "ota_install_threshold_soc": ${blocked ? 101 : 50}\n  },\n'
        '  "connectivity_service": {"Drive_Mode_LTE_Disable": "$lte"}\n}';
    Map<String, Object?> last() => AnalyticsLogger.instance.recent('firmware', 'block').last['data'] as Map<String, Object?>;
    void blockedBefore() {
      fs.files[gen1] = file(snapshots: true);
      fs.files['$gen1.opendash-stock'] = file(snapshots: true, lte: 'FALSE', blocked: false);
      fs.locked.add(gen1);
    }

    setUp(() => FirmwareBlockNotifier.bootId = () => 'boot-1');

    test('a first block sets it with the rest, changes nothing else, and counts from the next boot', () {
      fs.files[gen1] = file(snapshots: true, lte: 'FALSE', blocked: false);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(fs.files[gen1], file(snapshots: false));
        expect(fs.locked, {gen1});
        expect(c.read(firmwareBlockProvider).snapshots, SnapshotWrites.restart);
        FirmwareBlockNotifier.bootId = () => 'boot-2';
        check(async, c);
        expect(c.read(firmwareBlockProvider).snapshots, SnapshotWrites.off);
      });
    });

    test('Gen 3 with only the factory copy: set in the copy OpenDash makes', () {
      fs.files[gen3Vendor] = file(snapshots: true, lte: 'FALSE', blocked: false);
      run((async, c) {
        check(async, c);
        expect(fs.files[gen3], file(snapshots: false));
        expect(fs.files[gen3Vendor], file(snapshots: true, lte: 'FALSE', blocked: false));
      });
    });

    test('a copy an earlier build blocked: edited once more, then only read', () {
      blockedBefore();
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(fs.files[gen1], file(snapshots: false));
        expect(fs.locked, {gen1});
        expect(last(), allOf(containsPair('result', 'reapplied'), containsPair('snapshots_to', false)));
        final sent = fs.sent.length;
        check(async, c);
        expect(fs.sent.length - sent, FirmwareBlock.readCommands(const [gen1, gen1Vendor]).length);
      });
    });

    test('turned off: back as Ola ships it, the block and mobile data hold', () {
      blockedBefore();
      run(service: '4.6.14', (async, c) {
        check(async, c);
        c.read(firmwareBlockProvider.notifier).setCutWrites(false, from: 'test');
        async.flushMicrotasks();
        expect(fs.files[gen1], file(snapshots: true));
        expect(fs.locked, {gen1});
        final v = c.read(firmwareBlockProvider);
        expect((v.status, v.cutWrites, v.snapshots), (FirmwareBlockStatus.blocked, false, SnapshotWrites.on));
      });
    });

    group("Ola's service is restarted to read it", () {
      SnapshotWrites now(ProviderContainer c) => c.read(firmwareBlockProvider).snapshots;

      test('in Park, once, with nothing asked; back on works the same', () {
        blockedBefore();
        fs.aggregator = 1500;
        run(service: '4.6.14', (async, c) {
          check(async, c);
          async.elapse(FirmwareBlockNotifier.backEvery * 2);
          expect(now(c), SnapshotWrites.off);
          expect(fs.aggregatorStops, 1);
          expect(AnalyticsLogger.instance.recent('storage', 'snapshots_apply').single['data'], containsPair('result', 'applied'));
          check(async, c);
          async.elapse(FirmwareBlockNotifier.checkEvery);
          expect(fs.aggregatorStops, 1, reason: 'never again while it holds');
          c.read(firmwareBlockProvider.notifier).setCutWrites(false, from: 'test');
          async.elapse(FirmwareBlockNotifier.backEvery * 2);
          expect(now(c), SnapshotWrites.on);
          expect(fs.aggregatorStops, 2);
        });
      });

      test('a switch moved while it comes back is taken after', () {
        blockedBefore();
        fs.aggregator = 1500;
        run(service: '4.6.14', (async, c) {
          check(async, c);
          expect(now(c), SnapshotWrites.applying);
          c.read(firmwareBlockProvider.notifier).setCutWrites(false, from: 'test');
          async.elapse(const Duration(seconds: 10));
          expect(fs.files[gen1], file(snapshots: true));
          expect(now(c), SnapshotWrites.on);
          expect(fs.aggregatorStops, 2);
        });
      });

      test('not brought back by Android: started by name', () {
        blockedBefore();
        fs
          ..aggregator = 1500
          ..aggregatorBack = false;
        run(service: '4.6.14', (async, c) {
          check(async, c);
          async.elapse(FirmwareBlockNotifier.backWithin * 2);
          expect(fs.aggregator, 4000);
          expect(now(c), SnapshotWrites.off);
        });
      });

      test('none running, or it cannot be stopped: left to the next boot, not tried again', () {
        blockedBefore();
        fs.aggregator = 1500;
        final real = FirmwareBlockNotifier.runner;
        var kills = 0;
        FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
          if (!cmds.first.startsWith('kill ')) return real(cmds, name: name, stopOnFail: stopOnFail);
          kills++;
          return [null];
        };
        run(service: '4.6.14', (async, c) {
          check(async, c);
          async.elapse(FirmwareBlockNotifier.checkEvery * 2);
          expect(now(c), SnapshotWrites.restart);
          expect(kills, 1);
          expect(fs.sent.where((s) => s.startsWith('am ')), isEmpty);
          expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        });
      });

      test("never while Ola's update runs: after it", () {
        blockedBefore();
        fs.aggregator = 1500;
        final real = FirmwareBlockNotifier.runner;
        addTearDown(() => FirmwareBlockNotifier.updateInProgress = FirmwareBlockNotifier.firmwareBusy);
        FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
          if (name == 'aggregator_pid' && fs.aggregatorStops == 0) FirmwareBlockNotifier.updateInProgress = (_) => true;
          return real(cmds, name: name, stopOnFail: stopOnFail);
        };
        run(service: '4.6.14', (async, c) {
          check(async, c);
          async.elapse(const Duration(seconds: 30));
          expect(fs.aggregatorStops, 0);
          FirmwareBlockNotifier.runner = real;
          FirmwareBlockNotifier.updateInProgress = (_) => false;
          check(async, c);
          async.elapse(const Duration(seconds: 10));
          expect(now(c), SnapshotWrites.off);
        });
      });
    });

    test('a restart is owed only while the file and what Ola runs on differ', () {
      blockedBefore();
      run(service: '4.6.14', (async, c) {
        SnapshotWrites now() => c.read(firmwareBlockProvider).snapshots;
        void cut(bool on) {
          c.read(firmwareBlockProvider.notifier).setCutWrites(on, from: 'test');
          async.flushMicrotasks();
        }

        check(async, c);
        expect(now(), SnapshotWrites.restart);
        cut(false);
        expect(now(), SnapshotWrites.on, reason: 'undone before it ever counted');
        cut(true);
        FirmwareBlockNotifier.bootId = () => 'boot-2';
        check(async, c);
        expect(now(), SnapshotWrites.off);
        cut(false);
        expect(now(), SnapshotWrites.onRestart);
        cut(true);
        expect(now(), SnapshotWrites.off, reason: 'Ola never ran with them back');
        c.read(firmwareBlockProvider.notifier).setOn(false, from: 'test');
        async.flushMicrotasks();
        expect(now(), SnapshotWrites.off, reason: 'held without the block');
        c.read(firmwareBlockProvider.notifier).setOn(true, from: 'test');
        async.flushMicrotasks();
        expect(now(), SnapshotWrites.off);
      });
    });

    test('moved while a check runs: checked again after it, not left an hour', () {
      blockedBefore();
      run(service: '4.6.14', (async, c) {
        final n = c.read(firmwareBlockProvider.notifier);
        n.check(from: 'test');
        n.setCutWrites(false, from: 'test');
        async.flushMicrotasks();
        expect(fs.files[gen1], file(snapshots: true));
        expect(c.read(firmwareBlockProvider).cutWrites, isFalse);
      });
    });

    test('its edit fails: the block and mobile data are still written, without it', () {
      fs.files[gen1] = file(snapshots: true, lte: 'FALSE', blocked: false);
      final real = FirmwareBlockNotifier.runner;
      FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async =>
          cmds.any((x) => x.contains('enable_hf_data_packet')) ? null : real(cmds, name: name, stopOnFail: stopOnFail);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(fs.files[gen1], file(snapshots: true));
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(fs.locked, {gen1});
        expect(AnalyticsLogger.instance.recent('firmware', 'block').map((e) => (e['data'] as Map)['result']), contains('snapshots_failed'));
      });
    });

    group('with the firmware block off', () {
      final stock = file(snapshots: true, lte: 'FALSE', blocked: false), cut = file(snapshots: false, lte: 'FALSE', blocked: false);
      SnapshotWrites now(ProviderContainer c) => c.read(firmwareBlockProvider).snapshots;
      setUp(() => PrefsService.setBool(PrefsKeys.firmwareBlockOff, true));

      test('that switch alone: updates still come, nothing locked or kept beside it', () {
        fs.files[gen1] = stock;
        run(service: '4.6.14', (async, c) {
          check(async, c);
          expect(fs.files, {gen1: cut});
          expect(fs.locked, isEmpty);
          expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.off);
          expect(now(c), SnapshotWrites.restart);
          final sent = fs.sent.length;
          check(async, c);
          expect(fs.sent.skip(sent).where((s) => s.contains('sed') || s.startsWith('mv ')), isEmpty);
          c.read(firmwareBlockProvider.notifier).setCutWrites(false, from: 'test');
          async.flushMicrotasks();
          expect(fs.files, {gen1: stock});
        });
      });

      test("Ola's cloud writes the file: its settings kept, the switch set again within the hour", () {
        fs.files[gen1] = stock;
        run(service: '4.6.14', (async, c) {
          check(async, c);
          expect(fs.cloudRewrite(gen1, stock.replaceFirst('30', '40')), isTrue);
          async.elapse(FirmwareBlockNotifier.checkEvery);
          expect(fs.files[gen1], cut.replaceFirst('30', '40'));
        });
      });

      test('only a factory copy: one is made; an update that brings a new factory copy is not hidden', () {
        fs.files[gen3Vendor] = stock;
        run((async, c) {
          check(async, c);
          expect(fs.files[gen3], cut);
          final updated = stock.replaceFirst('30', '35');
          fs.files[gen3Vendor] = updated;
          check(async, c);
          expect(fs.files[gen3], cut.replaceFirst('30', '35'));
          // The new one has no such switch: Ola's own is read again.
          fs.files[gen3Vendor] = _stock;
          check(async, c);
          expect(fs.files.keys, [gen3Vendor]);
        });
      });

      test("Ola writes over the copy OpenDash made: Ola's from then on", () {
        fs.files[gen3Vendor] = stock;
        run((async, c) {
          check(async, c);
          fs.cloudRewrite(gen3, stock.replaceFirst('30', '45'));
          check(async, c);
          expect(fs.files[gen3], cut.replaceFirst('30', '45'));
          expect(fs.files.containsKey('$gen3.opendash-absent'), isFalse);
          c.read(firmwareBlockProvider.notifier).setCutWrites(false, from: 'test');
          async.flushMicrotasks();
          expect(fs.files[gen3], stock.replaceFirst('30', '45'), reason: 'put back, never removed');
        });
      });

      test('turned off on a factory-only scooter: the copy goes', () {
        fs.files[gen3Vendor] = stock;
        run((async, c) {
          check(async, c);
          c.read(firmwareBlockProvider.notifier).setCutWrites(false, from: 'test');
          async.flushMicrotasks();
          expect(fs.files, {gen3Vendor: stock});
        });
      });

      for (final (name, path, vendor, service) in [('Gen 1', gen1, null, '4.6.14'), ('Gen 3', gen3, gen3Vendor, '7.1.30')]) {
        test("$name: the block on and off again: thresholds Ola's, the switch held, Ola's service not restarted for it", () {
          fs.files[vendor ?? path] = stock;
          fs.aggregator = 1500;
          run(service: service, (async, c) {
            void block(bool on) {
              c.read(firmwareBlockProvider.notifier).setOn(on, from: 'test');
              async.elapse(const Duration(seconds: 10));
            }

            check(async, c);
            async.elapse(const Duration(seconds: 10));
            expect((now(c), fs.aggregatorStops), (SnapshotWrites.off, 1));
            block(true);
            expect(fs.files[path], file(snapshots: false));
            expect(fs.locked, {path});
            block(false);
            expect(fs.files[path], cut);
            expect(fs.locked, isEmpty);
            expect((now(c), fs.aggregatorStops), (SnapshotWrites.off, 1));
          });
        });
      }

      test("not while Ola's update runs; after it", () {
        fs.files[gen1] = stock;
        FirmwareBlockNotifier.updateInProgress = (_) => true;
        addTearDown(() => FirmwareBlockNotifier.updateInProgress = FirmwareBlockNotifier.firmwareBusy);
        run(service: '4.6.14', (async, c) {
          check(async, c);
          expect(fs.files, {gen1: stock});
          FirmwareBlockNotifier.updateInProgress = (_) => false;
          check(async, c);
          expect(fs.files, {gen1: cut});
        });
      });

      test('its edit fails: nothing changed or left behind, not tried again', () {
        fs.files[gen3Vendor] = stock;
        fs.failSed = true;
        run((async, c) {
          check(async, c);
          check(async, c);
          expect(fs.files, {gen3Vendor: stock});
          expect(fs.sent.where((s) => s.contains('sed')), hasLength(1));
        });
      });
    });

    group('one writer for both', () {
      final stock = file(snapshots: true, lte: 'FALSE', blocked: false);
      int swaps() => fs.sent.where((s) => s.startsWith('mv ') || (s.startsWith('rm ') && !s.startsWith('rm -f'))).length;

      // Every order of the two switches, on both kinds of scooter: each
      // move ends as both ask, in one write, and no check after it writes.
      for (final (name, path, vendor, service) in [('Gen 1', gen1, null, '4.6.14'), ('Gen 1 with a factory copy', gen1, gen1Vendor, '4.6.14'), ('Gen 3', gen3, gen3Vendor, '7.1.30')]) {
        test('$name: whatever order they are moved in', () {
          final own = vendor == null || path == gen1;
          if (own) fs.files[path] = stock;
          if (vendor != null) fs.files[vendor] = stock;
          fs.aggregator = 1500;
          run(service: service, (async, c) {
            final n = c.read(firmwareBlockProvider.notifier);
            check(async, c);
            async.elapse(const Duration(seconds: 30));
            var block = true, cut = true;
            void holds(String at) {
              final f = fs.files[path];
              final v = c.read(firmwareBlockProvider);
              expect(v.status, block ? FirmwareBlockStatus.blocked : FirmwareBlockStatus.off, reason: at);
              expect(v.snapshots, cut ? SnapshotWrites.off : SnapshotWrites.on, reason: at);
              expect(fs.locked, block ? {path} : isEmpty, reason: at);
              if (!own && !block && !cut) {
                expect(fs.files, {vendor: stock}, reason: at);
              } else {
                expect(f, file(snapshots: !cut, lte: block ? 'FEATURE_OFF' : 'FALSE', blocked: block), reason: at);
              }
              expect(fs.files.keys.where((k) => k.endsWith('-new')), isEmpty, reason: at);
              if (!block) expect(fs.files.keys.where((k) => k.endsWith('-stock')), isEmpty, reason: at);
            }

            holds('start');
            // 0 moves the block, 1 the writes: every sequence of six.
            for (var seq = 0; seq < 64; seq++) {
              for (var i = 0; i < 6; i++) {
                final before = swaps();
                if ((seq >> i) & 1 == 0) {
                  n.setOn(block = !block, from: 'test');
                } else {
                  n.setCutWrites(cut = !cut, from: 'test');
                }
                async.elapse(const Duration(seconds: 30));
                final at = 'sequence $seq, move $i: block $block, cut $cut';
                holds(at);
                expect(swaps() - before, lessThanOrEqualTo(!own && !block && !cut ? 2 : 1), reason: '$at: written once');
                final sent = fs.sent.length;
                check(async, c);
                expect(fs.sent.length - sent, 5, reason: '$at: then only read');
              }
            }
          });
        });
      }

      test('the block cannot be written: the storage switch still is, alone', () {
        fs.files[gen1] = stock;
        final real = FirmwareBlockNotifier.runner;
        FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async =>
            cmds.any((x) => x.contains('ota_install')) ? null : real(cmds, name: name, stopOnFail: stopOnFail);
        run(service: '4.6.14', (async, c) {
          check(async, c);
          final v = c.read(firmwareBlockProvider);
          expect((v.status, v.snapshots), (FirmwareBlockStatus.failed, SnapshotWrites.restart));
          expect(fs.files, {gen1: file(snapshots: false, lte: 'FALSE', blocked: false)});
          expect(fs.locked, isEmpty);
          FirmwareBlockNotifier.runner = real;
          check(async, c);
          expect(fs.files[gen1], file(snapshots: false));
          expect(fs.locked, {gen1});
        });
      });

      for (final block in [true, false]) {
        test("Ola writes the file in the middle of an edit (block ${block ? 'on' : 'off'}): its settings are kept", () {
          PrefsService.setBool(PrefsKeys.firmwareBlockOff, !block);
          fs.files[gen1] = stock;
          final ola = stock.replaceFirst('"enable_version_packet": true', '"enable_version_packet": false');
          final real = FirmwareBlockNotifier.runner;
          var wrote = false;
          FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
            final r = await real(cmds, name: name, stopOnFail: stopOnFail);
            if (name == 'firmware_block_edited' && !wrote) wrote = fs.cloudRewrite(gen1, ola);
            return r;
          };
          run(service: '4.6.14', (async, c) {
            check(async, c);
            expect(wrote, isTrue);
            expect(fs.files[gen1], file(snapshots: false, lte: block ? 'FEATURE_OFF' : 'FALSE', blocked: block).replaceFirst('"enable_version_packet": true', '"enable_version_packet": false'));
            expect(fs.files['$gen1.opendash-stock'], block ? ola : null);
            expect(swaps(), 1);
          });
        });
      }

      test('the swap fails: the file as it was, nothing left beside it', () {
        for (final (path, service) in [(gen1, '4.6.14'), (gen3Vendor, '7.1.30')]) {
          fs = FakeHeadUnitFs()
            ..files[path] = stock
            ..failMv = true;
          run(service: service, (async, c) {
            check(async, c);
            expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.failed);
            expect(fs.files, {path: stock});
            expect(fs.locked, isEmpty);
          });
        }
      });

      test('a release cut short after the swap: only the kept original is tidied away', () {
        PrefsService.setBool(PrefsKeys.firmwareBlockOff, true);
        final cut = file(snapshots: false, lte: 'FALSE', blocked: false);
        fs.files[gen1] = cut;
        fs.files['$gen1.opendash-stock'] = stock;
        run(service: '4.6.14', (async, c) {
          check(async, c);
          expect(fs.files, {gen1: cut});
          expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.off);
        });
      });

      test("the block's own copy whose lock went, written over by Ola: Ola's is never removed", () {
        fs.files[gen3Vendor] = stock;
        run((async, c) {
          check(async, c);
          fs.locked.clear();
          final ola = stock.replaceFirst('30', '45');
          fs.cloudRewrite(gen3, ola);
          check(async, c);
          expect(fs.files['$gen3.opendash-stock'], ola);
          c.read(firmwareBlockProvider.notifier).setOn(false, from: 'test');
          async.flushMicrotasks();
          expect(fs.files, {gen3Vendor: stock, gen3: file(snapshots: false, lte: 'FALSE', blocked: false).replaceFirst('30', '45')});
        });
      });
    });

    test('a file with no such switch: said, and blocked as before', () {
      fs.files[gen1] = _stock;
      run(service: '4.6.14', (async, c) {
        check(async, c);
        final v = c.read(firmwareBlockProvider);
        expect((v.status, v.snapshots), (FirmwareBlockStatus.blocked, SnapshotWrites.absent));
      });
    });
  });

  group('the write fails', () {
    void failed(void Function() how) {
      fs.files[gen1] = _stock;
      fs.locked.add(gen1);
      fs.files['$gen1.opendash-stock'] = _stock;
      how();
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.failed);
        expect(fs.files[gen1], _stock, reason: "Ola's file is as it was");
        expect(fs.files.containsKey('$gen1.opendash-new'), isFalse, reason: 'no half-made copy left');
      });
    }

    test("the edit: Ola's file untouched, and a lock an earlier beta left on it comes off", () {
      failed(() => fs.failSed = true);
      expect(fs.locked, isEmpty);
      expect(AnalyticsLogger.instance.recent('firmware', 'block').last['data'], containsPair('at', 'edit'));
    });

    test("never locks Ola's own values", () {
      fs.files[gen1] = _stock;
      fs.failMv = true;
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.failed);
        expect(fs.files[gen1], _stock);
        expect(fs.locked, isEmpty);
      });
    });

    // What beta.27 to beta.29 left on every scooter that tried.
    test('a file an earlier beta locked at stock values is blocked by the next check', () {
      fs.files[gen1] = _stock;
      fs.files['$gen1.opendash-stock'] = _stock;
      fs.locked.add(gen1);
      run(service: '4.6.14', (async, c) {
        check(async, c);
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(ServicesConfig.parse(fs.files[gen1]!)!.blocked, isTrue);
        expect(fs.locked, {gen1});
      });
    });
  });

  test('already blocked and locked: nothing is written', () {
    fs.files[gen3Vendor] = _stock;
    run((async, c) {
      check(async, c);
      final sent = fs.sent.length;
      check(async, c);
      expect(fs.sent.length - sent, FirmwareBlock.readCommands(const [gen3, gen3Vendor]).length, reason: 'only read');
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
    });
  });

  test("Ola's cloud cannot undo it while locked; if the lock went, the hourly check puts it back", () {
    fs.files[gen1] = _stock;
    run(service: '4.6.14', (async, c) {
      check(async, c);
      expect(fs.cloudRewrite(gen1, _stock), isFalse, reason: 'the lock holds');
      fs.locked.clear();
      expect(fs.cloudRewrite(gen1, _stock.replaceFirst('"ohs"', '"ccm": {}, "ohs"')), isTrue);
      async.elapse(FirmwareBlockNotifier.checkEvery);
      expect(ServicesConfig.parse(fs.files[gen1]!)!.blocked, isTrue);
      expect(fs.files[gen1]!.contains('"ccm"'), isTrue, reason: "the cloud's new settings are kept, only the two numbers change");
      expect(fs.files['$gen1.opendash-stock'], _stock, reason: 'the first original stays the one put back');
      expect(fs.locked, {gen1});
      expect(AnalyticsLogger.instance.recent('firmware', 'block').last['data'], containsPair('result', 'reapplied'));
    });
  });

  test('turned off: unlocked and the original back; Gen 3: the copy OpenDash made removed', () {
    fs.files[gen3Vendor] = _stock;
    run((async, c) {
      check(async, c);
      c.read(firmwareBlockProvider.notifier).setOn(false, from: 'test');
      async.flushMicrotasks();
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.off);
      expect(fs.files.keys, [gen3Vendor], reason: 'as Ola left it');
      expect(fs.locked, isEmpty);
      expect(PrefsService.getBool(PrefsKeys.firmwareBlockOff, false), isTrue);
    });
  });

  test("turned off over someone else's lock: only the lock comes off, Ola's file stays", () {
    fs.files[gen1] = _stock;
    fs.locked.add(gen1);
    PrefsService.setBool(PrefsKeys.firmwareBlockOff, true);
    run(service: '4.6.14', (async, c) {
      check(async, c);
      expect(fs.files[gen1], _stock);
      expect(fs.locked, isEmpty);
    });
  });

  // Android 10's toybox has chattr, but no `chattr` link (api29 emulator,
  // 2026-12-15). A head unit that cannot lock at all still gets the block,
  // said as unlocked, and is not rewritten every hour for it.
  test('a head unit that cannot lock: blocked all the same, not rewritten each hour', () {
    fs.files[gen1] = _stock;
    fs.canLock = false;
    run(service: '4.6.14', (async, c) {
      check(async, c);
      final b = c.read(firmwareBlockProvider);
      expect((b.status, b.locked), (FirmwareBlockStatus.blocked, false));
      expect(ServicesConfig.parse(fs.files[gen1]!)!.blocked, isTrue);
      final writes = fs.sent.where((s) => s.startsWith('mv ')).length;
      async.elapse(FirmwareBlockNotifier.checkEvery * 3);
      expect(fs.sent.where((s) => s.startsWith('mv ')).length, writes, reason: 'no rewrite while it holds');
    });
  });

  test('blocked but the lock went: locked again, nothing rewritten', () {
    fs.files[gen1] = _stock;
    run(service: '4.6.14', (async, c) {
      check(async, c);
      fs.locked.clear();
      final writes = fs.sent.where((s) => s.startsWith('mv ')).length;
      check(async, c);
      expect(fs.locked, {gen1});
      expect(fs.sent.where((s) => s.startsWith('mv ')).length, writes);
      expect(AnalyticsLogger.instance.recent('firmware', 'block').last['data'], containsPair('result', 'relocked'));
    });
  });

  test('every start says whether it holds, so a log can tell', () {
    fs.files[gen1] = _stock;
    run(service: '4.6.14', (async, c) {
      check(async, c);
      c.read(firmwareBlockProvider.notifier).check(from: 'start');
      async.flushMicrotasks();
      expect(AnalyticsLogger.instance.recent('firmware', 'block').last['data'], allOf(containsPair('result', 'ok'), containsPair('locked', true)));
    });
  });

  test("Ola's update offered: logged against the block; a download starting while it holds is a breach, checked at once", () {
    fs.files[gen1] = _stock;
    run(service: '4.6.14', (async, c) {
      check(async, c);
      c.read(firmwareProvider.notifier).onNotice({'kind': 'available', 'version': '4.7.1'});
      async.flushMicrotasks();
      expect(AnalyticsLogger.instance.recent('firmware', 'block_seen').last['data'], allOf(containsPair('kind', 'available'), containsPair('status', 'blocked')));
      expect(AnalyticsLogger.instance.recent('firmware', 'block_breach'), isEmpty);
      c.read(firmwareProvider.notifier).onNotice({'kind': 'download_status', 'state': 1, 'progress': 5});
      async.flushMicrotasks();
      expect(AnalyticsLogger.instance.recent('firmware', 'block_breach').single['data'], containsPair('locked', true));
      expect(AnalyticsLogger.instance.recent('firmware', 'block').last['data'], containsPair('from', 'breach'));
    });
  });

  test('a file OpenDash does not understand is left alone', () {
    fs.files[gen1] = '{"config-name": "something-else"}';
    run(service: '4.6.14', (async, c) {
      check(async, c);
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.unreadable);
      expect(fs.sent.where((s) => !s.startsWith('cat') && !s.startsWith('ls') && !s.startsWith('toybox lsattr')), isEmpty);
    });
  });

  test('not while an update from Ola is downloading or installing', () {
    fs.files[gen3Vendor] = _stock;
    FirmwareBlockNotifier.updateInProgress = (_) => true;
    addTearDown(() => FirmwareBlockNotifier.updateInProgress = FirmwareBlockNotifier.firmwareBusy);
    run((async, c) {
      check(async, c);
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.waiting);
      expect(fs.files.containsKey(gen3), isFalse);
    });
  });

  test('a service that cannot run commands: said, nothing sent', () {
    run((async, c) {
      FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async => null;
      check(async, c);
      expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.unavailable);
    });
  });

  // The scooter as Kotlin tells of it: who it is first, the link after. The
  // mock is never "disconnected", so only the real notifier shows this.
  group('held at the start, done as soon as it may be', () {
    void scooter(void Function(FakeAsync async, ProviderContainer c, void Function(Map<String, Object?>) send) body) {
      RidingLockout.settle = RidingLockout.settleOnScooter;
      addTearDown(() => RidingLockout.settle = Duration.zero);
      fs.files[gen1] = _stock;
      fakeAsync((async) {
        final events = StreamController<dynamic>(sync: true);
        final c = ProviderContainer(overrides: [
          vehicleProvider.overrideWith(() => AidlVehicleNotifier(events: events.stream, invoke: (_, _) async => null)),
        ]);
        c.listen(firmwareBlockProvider, (_, _) {});
        events.add({'_contract': {'version': '4.6.14', 'source': 'read', 'checked': true}});
        async.flushMicrotasks();
        body(async, c, events.add);
        c.dispose();
      });
    }

    FirmwareBlockStatus status(ProviderContainer c) => c.read(firmwareBlockProvider).status;
    int reads() => fs.sent.where((s) => s == 'cat $gen1').length;

    test('the scooter connects after it is known: blocked seconds later, not at the hourly check', () {
      scooter((async, c, send) {
        expect(status(c), FirmwareBlockStatus.waiting);
        async.elapse(const Duration(milliseconds: 600));
        send({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_SPEED': 0});
        async.elapse(const Duration(seconds: 2));
        expect(status(c), FirmwareBlockStatus.blocked);
        expect(ServicesConfig.parse(fs.files[gen1]!)!.blocked, isTrue);
        expect(fs.locked, {gen1});
        final sent = fs.sent.length;
        async.elapse(const Duration(seconds: 1));
        expect(fs.sent, hasLength(sent));
      });
    });

    test('started on the move: nothing written until it stops, then at once', () {
      scooter((async, c, send) {
        send({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 30});
        for (var i = 0; i < 60; i++) {
          async.elapse(const Duration(seconds: 1));
          send({'INT_VEHICLE_SPEED': 30 + i % 2});
        }
        expect(status(c), FirmwareBlockStatus.waiting);
        expect(fs.files[gen1], _stock);
        expect(reads(), 1);
        send({'INT_VEHICLE_SPEED': 0});
        async.elapse(const Duration(seconds: 2));
        expect(status(c), FirmwareBlockStatus.blocked);
      });
    });

    test("Ola's download ends: blocked then", () {
      scooter((async, c, send) {
        c.read(firmwareProvider.notifier).onNotice({'kind': 'download_status', 'version': '5.1', 'progress': 10});
        send({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_SPEED': 0});
        async.elapse(const Duration(seconds: 2));
        expect(status(c), FirmwareBlockStatus.waiting);
        expect(fs.files[gen1], _stock);
        c.read(firmwareProvider.notifier).onNotice({'kind': 'download_done', 'version': '5.1'});
        async.flushMicrotasks();
        expect(status(c), FirmwareBlockStatus.blocked);
      });
    });

    test('a service that runs no commands is not asked again as the scooter stops and goes', () {
      var asked = 0;
      FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
        asked++;
        return null;
      };
      scooter((async, c, send) {
        for (var i = 0; i < 10; i++) {
          send({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': i.isEven ? 0 : 20});
          async.elapse(const Duration(seconds: 2));
        }
        expect(status(c), FirmwareBlockStatus.unavailable);
        expect(asked, 1);
      });
    });
  });

  group('the diagnostics service does not answer at the start', () {
    test('asked again each minute, so one that comes up late still gets the block', () {
      fs.files[gen3Vendor] = _stock;
      final answering = FirmwareBlockNotifier.runner;
      FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async => null;
      run((async, c) {
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.unavailable);
        async.elapse(const Duration(seconds: 90));
        FirmwareBlockNotifier.runner = answering;
        async.elapse(const Duration(seconds: 31));
        expect(c.read(firmwareBlockProvider).status, FirmwareBlockStatus.blocked);
        expect(fs.locked, {gen3});
      });
    });

    test('five times, then left to the hourly check', () {
      var asked = 0;
      FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
        asked++;
        return null;
      };
      run((async, c) {
        async.elapse(const Duration(minutes: 59));
        expect(asked, 1 + 5);
      });
    });

    test('one that runs no commands at all is not asked again', () {
      var asked = 0;
      addTearDown(() => recoveryService.executeAbsent = false);
      FirmwareBlockNotifier.runner = (cmds, {required name, stopOnFail = true}) async {
        asked++;
        recoveryService.executeAbsent = true;
        return null;
      };
      run((async, c) {
        async.elapse(const Duration(minutes: 59));
        expect(asked, 1);
      });
    });
  });
}
