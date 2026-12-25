import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/stock_profile.dart';
import 'package:opendash/services/firmware_block.dart';
import 'package:opendash/services/services_config_file.dart';

/// Ola's updater (HOTA) downloads and installs by itself only at a charge
/// between two thresholds in som_service_config.json; at 101 no charge
/// reaches them. Read the same way on every generation (`config-name`
/// "ola-service", the `otam` block, SomConfigData/Otam in ota 4.6.5 to
/// 7.1.9); Gen 3 keeps the file under /data/vendor/ola/config.
void main() {
  const stock = '''{
  "config-name": "ola-service",
  "version": "1.0",
  "otam": {
    "ota_download_threshold_soc": 30,
    "ota_install_threshold_soc": 50,
    "ota_max_possible_soc": 100,
    "ota_charger_download_threshold_soc": 10
  },
  "ohs": {"timer": 10}
}''';

  test('the paths follow the software: Gen 3 under /data/vendor', () {
    expect(const StockProfile().somServiceConfigPaths, ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json']);
    expect(const MoveOs5Profile().somServiceConfigPaths, const StockProfile().somServiceConfigPaths);
    expect(const Service7Profile().somServiceConfigPaths,
        ['/data/vendor/ola/config/som_service_config.json', '/vendor/etc/ola/config/som_service_config.json']);
  });

  group('reading', () {
    test('stock: open, thresholds read', () {
      final c = ServicesConfig.parse(stock)!;
      expect((c.download, c.install, c.blocked), (30, 50, false));
    });

    test('anything not ola-service with both thresholds is not touched', () {
      expect(ServicesConfig.parse(stock.replaceFirst('ola-service', 'other')), isNull);
      expect(ServicesConfig.parse(stock.replaceFirst('"ota_install_threshold_soc": 50,', '')), isNull);
      expect(ServicesConfig.parse('not json'), isNull);
      expect(ServicesConfig.parse(''), isNull);
    });
  });

  group('the drive-mode switch-off in the same file', () {
    const lte = '{"config-name": "ola-service", "otam": {"ota_download_threshold_soc": 30, "ota_install_threshold_soc": 50}, '
        '"connectivity_service": {"Drive_Mode_LTE_Disable": "TRUE", "Band3_Action": "no_action"}}';
    String done(String t) => t.replaceFirst(': 30', ': 101').replaceFirst(': 50', ': 101').replaceFirst('"TRUE"', '"FEATURE_OFF"');

    test('read with the thresholds; held when set or when there is none to set', () {
      expect(ServicesConfig.parse(lte)!.lteFlag, 'TRUE');
      expect(ServicesConfig.parse(lte)!.lteHeld, isFalse);
      expect(ServicesConfig.parse(done(lte))!.lteHeld, isTrue);
      expect(ServicesConfig.parse(lte.replaceFirst('"Drive_Mode_LTE_Disable": "TRUE", ', ''))!.lteHeld, isTrue);
      // Twice in the text: the edit could change the wrong one.
      expect(ServicesConfig.parse(lte.replaceFirst('}}', '}, "x": {"Drive_Mode_LTE_Disable": "FALSE"}}'))!.lteHeld, isTrue);
    });

    test('the edited copy: the thresholds and that flag, nothing else', () {
      expect(ServicesConfig.onlyBlocked(lte, done(lte), lteTo: 'FEATURE_OFF'), isTrue);
      expect(ServicesConfig.onlyBlocked(lte, done(lte)), isFalse, reason: 'not asked for: a change to it is refused');
      expect(ServicesConfig.onlyBlocked(lte, done(lte).replaceFirst('FEATURE_OFF', 'FALSE'), lteTo: 'FEATURE_OFF'), isFalse);
      expect(ServicesConfig.onlyBlocked(lte, done(lte).replaceFirst('no_action', 'disable'), lteTo: 'FEATURE_OFF'), isFalse);
      // Put back: Ola's own word, and only that or FEATURE_OFF is ever written.
      expect(ServicesConfig.onlyBlocked(done(lte), done(lte).replaceFirst('FEATURE_OFF', 'FALSE'), lteTo: 'FALSE'), isTrue);
      expect(ServicesConfig.onlyBlocked(lte, done(lte).replaceFirst('FEATURE_OFF', 'MAYBE'), lteTo: 'MAYBE'), isFalse);
      expect(() => FirmwareBlock.editCommands(const ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json'], base: ConfigBase.inForce, edit: const ConfigEdit(block: true, lteTo: 'MAYBE')), throwsArgumentError);
    });

    test('one more expression in the same sed, with no space in it', () {
      const paths = ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json'];
      final sed = FirmwareBlock.editCommands(paths, base: ConfigBase.inForce, edit: const ConfigEdit(block: true, lteTo: 'FEATURE_OFF')).last.split(' ');
      expect(sed.where((w) => w == '-e'), hasLength(3));
      expect(sed[sed.length - 2], r's/("Drive_Mode_LTE_Disable"[^"]*")[^"]*/\1FEATURE_OFF/');
      expect(FirmwareBlock.editCommands(paths, base: ConfigBase.inForce, edit: const ConfigEdit(block: true)).last.split(' ').where((w) => w == '-e'), hasLength(2));
    });
  });

  group("the aggregator's snapshots in the same file", () {
    const paths = ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json'];
    const on = '{"config-name": "ola-service", "data_aggregator": {"enable_hpe_packet": true, "enable_hf_data_packet": true}, '
        '"otam": {"ota_download_threshold_soc": 30, "ota_install_threshold_soc": 50}}';
    String done(String t) => t.replaceFirst(': 30', ': 101').replaceFirst(': 50', ': 101').replaceFirst('hf_data_packet": true', 'hf_data_packet": false');

    test('read; only a plain true or false that is there once can be set', () {
      final c = ServicesConfig.parse(on)!;
      expect((c.snapshots, c.snapshotsEditable), (true, true));
      expect(ServicesConfig.parse(done(on))!.snapshots, isFalse);
      expect(ServicesConfig.parse(on.replaceFirst('hf_data_packet": true', 'hf_data_packet": "true"'))!.snapshotsEditable, isFalse);
      expect(ServicesConfig.parse(on.replaceFirst('enable_hf_data_packet', 'other'))!.snapshotsEditable, isFalse);
      expect(ServicesConfig.parse(on.replaceFirst('}}', '}, "x": {"enable_hf_data_packet": 1}}'))!.snapshotsEditable, isFalse);
    });

    test('the edited copy: that switch and the thresholds, nothing else', () {
      expect(ServicesConfig.onlyBlocked(on, done(on), snapshotsTo: false), isTrue);
      expect(ServicesConfig.onlyBlocked(on, done(on)), isFalse, reason: 'not asked for');
      expect(ServicesConfig.onlyBlocked(on, done(on).replaceFirst('hf_data_packet": false', 'hf_data_packet": true'), snapshotsTo: false), isFalse);
      expect(ServicesConfig.onlyBlocked(on, done(on).replaceFirst('hpe_packet": true', 'hpe_packet": false'), snapshotsTo: false), isFalse);
    });

    test('one more expression in the same sed, with no space in it', () {
      List<String> sed(bool to) => FirmwareBlock.editCommands(paths, base: ConfigBase.inForce, edit: ConfigEdit(block: true, lteTo: 'FEATURE_OFF', snapshotsTo: to)).last.split(' ');
      expect(sed(false).where((w) => w == '-e'), hasLength(4));
      expect(sed(false)[sed(false).length - 2], r's/("enable_hf_data_packet"[^a-z]*)true/\1false/');
      expect(sed(true)[sed(true).length - 2], r's/("enable_hf_data_packet"[^a-z]*)false/\1true/');
    });
  });

  group('the edited copy is held to the original before it is used', () {
    String raised(String t) => t
        .replaceFirst('"ota_download_threshold_soc": 30', '"ota_download_threshold_soc": 101')
        .replaceFirst('"ota_install_threshold_soc": 50', '"ota_install_threshold_soc": 101');

    test('the two numbers raised and nothing else', () {
      expect(ServicesConfig.onlyBlocked(stock, raised(stock)), isTrue);
      expect((jsonDecode(raised(stock)) as Map)['otam']['ota_charger_download_threshold_soc'], 10, reason: 'the charger thresholds are left');
    });

    test('refused: unchanged, half done, cut short, or anything else changed', () {
      expect(ServicesConfig.onlyBlocked(stock, stock), isFalse);
      expect(ServicesConfig.onlyBlocked(stock, stock.replaceFirst('"ota_download_threshold_soc": 30', '"ota_download_threshold_soc": 101')), isFalse);
      expect(ServicesConfig.onlyBlocked(stock, raised(stock).substring(0, 120)), isFalse);
      expect(ServicesConfig.onlyBlocked(stock, ''), isFalse);
      expect(ServicesConfig.onlyBlocked(stock, raised(stock).replaceFirst('{"timer": 10}', '{"timer": 11}')), isFalse);
    });

    test('an original that cannot be read is never edited', () {
      expect(ServicesConfig.onlyBlocked('{}', raised(stock)), isFalse);
    });
  });

  group('commands', () {
    const paths = ['/data/vendor/ola/config/som_service_config.json', '/vendor/etc/ola/config/som_service_config.json'];

    const data = '/data/vendor/ola/config/som_service_config.json';

    test('block: a missing /data copy is made from /vendor, marked, edited, then swapped in', () {
      final cmds = FirmwareBlock.editCommands(paths, base: ConfigBase.factory, edit: const ConfigEdit(block: true));
      expect(cmds.take(2), ['mkdir -p /data/vendor/ola/config', 'cp /vendor/etc/ola/config/som_service_config.json $data.opendash-new']);
      expect(FirmwareBlock.swapCommands(paths, mark: true), ['touch $data.opendash-absent', 'chmod 777 $data.opendash-new', 'mv $data.opendash-new $data']);
      expect(FirmwareBlock.lockCommand(paths), 'toybox chattr +i $data', reason: 'toybox by name: Android 10 has no chattr link');
      expect(FirmwareBlock.unlockCommand(paths), 'toybox chattr -i $data');
    });

    test('block: an existing /data copy is kept beside it first, once', () {
      expect(FirmwareBlock.swapCommands(paths, keep: true).first, 'cp -np $data $data.opendash-stock', reason: '-n: a kept original is never overwritten, even if told it was not kept');
      expect(FirmwareBlock.editCommands(paths, base: ConfigBase.inForce, edit: const ConfigEdit(block: true)).first, 'cp $data $data.opendash-new');
      expect(FirmwareBlock.swapCommands(paths).where((c) => c.contains('opendash-stock')), isEmpty,
          reason: 'the original is never overwritten by a blocked copy');
    });

    // A shell writing the file failed on every scooter that tried, Gen 1 to
    // 3, while cp worked (Gen 3 log and the usage stats, 2026-12-16).
    test('no shell anywhere: only file tools, each argument without a space', () {
      for (final c in [
        for (final b in ConfigBase.values) ...FirmwareBlock.editCommands(paths, base: b, edit: const ConfigEdit(block: true, lteTo: 'FALSE', snapshotsTo: false)),
        ...FirmwareBlock.swapCommands(paths, keep: true, mark: true, dropKept: true, dropMark: true),
        FirmwareBlock.readKeptCommand(paths),
        ...FirmwareBlock.readCommands(paths),
      ]) {
        expect(c.split(' ').first, isIn(['mkdir', 'cp', 'touch', 'toybox', 'chmod', 'mv', 'cat', 'ls', 'rm']), reason: c);
        expect(c, isNot(matches(RegExp(r'[|;<>`]|IFS'))), reason: c);
      }
      expect(FirmwareBlock.editCommands(paths, base: ConfigBase.inForce, edit: const ConfigEdit(block: true)).last.split(' '), [
        'toybox', 'sed', '-i', '-E',
        '-e', r's/("ota_download_threshold_soc"[^0-9]*)[0-9]+/\1101/',
        '-e', r's/("ota_install_threshold_soc"[^0-9]*)[0-9]+/\1101/',
        '$data.opendash-new',
      ]);
    });

    test('release: unlocked, then the original back, or the copy OpenDash made removed', () {
      expect(FirmwareBlock.releaseCommands(paths, saved: true, absent: false), [
        'mv /data/vendor/ola/config/som_service_config.json.opendash-stock /data/vendor/ola/config/som_service_config.json',
      ]);
      expect(FirmwareBlock.releaseCommands(paths, saved: false, absent: true), [
        'rm /data/vendor/ola/config/som_service_config.json',
        'rm /data/vendor/ola/config/som_service_config.json.opendash-absent',
      ]);
    });

    // The Companion's review: a lock with nothing of OpenDash's beside it
    // (someone else's) once meant `rm`, which on a Gen 1 is Ola's own copy.
    test('a lock with nothing of OpenDash\'s beside it is only taken off, the file kept', () {
      expect(FirmwareBlock.releaseCommands(paths, saved: false, absent: false), isEmpty, reason: 'only the unlock, sent apart');
    });

    test('only the profiles\' own paths are ever used', () {
      expect(() => FirmwareBlock.editCommands(const ['/data/x.json', '/vendor/x.json'], base: ConfigBase.inForce, edit: const ConfigEdit(block: true)), throwsArgumentError);
      expect(() => FirmwareBlock.swapCommands(const ['/data/x.json', '/vendor/x.json']), throwsArgumentError);
      expect(() => FirmwareBlock.releaseCommands(const ['/sdcard/x', '/v'], saved: true, absent: false), throwsArgumentError);
    });
  });
}
