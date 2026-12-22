import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/sound_settings.dart';
import '../helpers/stock.dart';

/// The chime level HHMIS stores and the notification stream the chimes
/// really play on (2026-12-06: full volume with 3 of 7 stored).
class _Harness {
  /// [followsCommand]: HHMIS moves the stream to the level it stores, as
  /// 4.6.14 does; without it the stream stays put, as on the 2026-12-06 log.
  _Harness({StockIdentity? identity, Map<String, int> streams = const {}, bool followsCommand = false}) {
    container = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: identity,
            events: events.stream,
            invoke: (m, a) async {
              calls.add('$m $a');
              if (followsCommand && m == 'setChimeVolume') {
                final max = platform.streams['chime_max']!;
                platform.streams = {...platform.streams, 'chime': max == 7 ? (a! as int) ~/ 2 : a! as int};
              }
              return true;
            },
          )),
    ]);
    platform.streams = {...streams};
  }

  final events = StreamController<dynamic>();
  final calls = <String>[];
  late final ProviderContainer container;

  final platform = MockPlatformService();
  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  SoundSettings get sound => container.read(soundSettingsProvider);
  List<String> get chimeCalls => calls.where((c) => c.startsWith('setChimeVolume')).toList();
  List<String> get volumeCalls => calls.where((c) => c.contains('Volume')).toList();

  /// Bound, parked and unlocked, with the stored chime [level] in the batch.
  void boundWith(int level, {int state = HhmisCmd.vehicleStatePark}) =>
      notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': state, '_chimeVolume': level});

  void dispose() {
    container.dispose();
    events.close();
  }
}

List<Map<String, Object?>> _data(String cat, String evt) =>
    [for (final e in AnalyticsLogger.instance.recent(cat, evt)) (e['data']! as Map).cast<String, Object?>()];

Future<void> _settle() => pumpEventQueue();

void main() {
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    PrefsService.resetForTest();
    SoundSettingsNotifier.verifyDelay = Duration.zero;
  });

  test('a stream louder than the stored level is what the slider shows, and is logged beside it', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7, 'motor': 4, 'motor_max': 7});
    h.boundWith(3);
    expect(h.sound.chimeShown, 100);
    expect(h.sound.chimeVolume, 43, reason: 'the stored level stays the intended one');
    expect(_data('sound', 'chime_stream').first, {
      'why': 'echo',
      'stored': 3,
      'stream': 7,
      'stream_max': 7,
      'shown': 100,
      'motor_stored': null,
      'motor_stream': 4,
      'motor_stream_max': 7,
    });
    h.dispose();
  });

  test('a stream on the stored level shows the stored level and sends nothing', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 3, 'chime_max': 7});
    h.boundWith(3);
    await _settle();
    expect(h.sound.chimeVolume, 43);
    expect(h.volumeCalls, isEmpty);
    expect(_data('sound', 'chime_resync'), isEmpty);
    h.dispose();
  });

  test('one step apart: the stream is shown, nothing is sent', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 4, 'chime_max': 7});
    h.boundWith(3);
    await _settle();
    expect(h.sound.chimeShown, 57);
    expect(h.volumeCalls, isEmpty);
    expect(h.platform.chimeStreamSets, isEmpty);
    h.dispose();
  });

  test('the stored level is sent once per bind, only while the stream is off by more than a step', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7});
    h.boundWith(3);
    h.notifier.onEvent({'_chimeVolume': 3});
    h.container.read(soundSettingsProvider.notifier).readStreams();
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 6']);
    expect(_data('sound', 'chime_resync'), [
      {'stored': 3, 'stream': 7, 'stream_max': 7, 'sent': true},
    ]);
    expect(h.platform.chimeStreamSets, [3], reason: 'the command alone left the stream at full volume');
    expect(h.sound.chimeShown, 43);

    h.notifier.onEvent({'_chimeVolume': 3});
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 6']);

    h.notifier.onEvent({'_connected': false});
    h.platform.streams = {'chime': 7, 'chime_max': 7};
    h.boundWith(3);
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 6', 'setChimeVolume 6'], reason: 'a new bind may send it once more');
    expect(h.platform.chimeStreamSets, [3, 3]);
    h.dispose();
  });

  test('a build nobody has ridden gets no command, only the direct stream set', () async {
    final h = _Harness(streams: {'chime': 7, 'chime_max': 7});
    h.notifier.onEvent({'_contract': stockContract('gen1-moveos5-5.0.2', checked: false)});
    expect(h.notifier.unchecked.value, isNotNull);
    h.boundWith(3);
    await _settle();
    expect(h.chimeCalls, isEmpty);
    expect(_data('sound', 'chime_resync').single, {'stored': 3, 'stream': 7, 'stream_max': 7, 'sent': false, 'why': 'unchecked'});
    expect(h.platform.chimeStreamSets, [3]);
    expect(h.sound.chimeShown, 43);
    expect(_data('sound', 'chime_set').single, {'target': 3, 'via': 'stream', 'before': 7, 'after': 3, 'ok': true});
    h.dispose();
  });

  test('nothing is sent while the software is not known yet', () async {
    final h = _Harness(streams: {'chime': 7, 'chime_max': 7});
    h.boundWith(3);
    await _settle();
    expect(h.chimeCalls, isEmpty);
    expect(_data('sound', 'chime_resync').single['why'], 'identifying');
    h.dispose();
  });

  test('locked: held until an echo arrives unlocked', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7});
    h.boundWith(3, state: HhmisCmd.vehicleStateLock);
    await _settle();
    expect(h.chimeCalls, isEmpty);
    expect(_data('sound', 'chime_resync').single['why'], 'locked');
    h.container.read(soundSettingsProvider.notifier).readStreams();
    await _settle();
    expect(h.chimeCalls, isEmpty);
    expect(h.platform.chimeStreamSets, isEmpty, reason: 'nothing while locked, not even the stream');
    h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark, '_chimeVolume': 3});
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 6']);
    expect(h.platform.chimeStreamSets, [3]);
    h.dispose();
  });

  test('7.1.30: the stream runs 0-15 and the echo is halved, so 6 of 15 is 3 of 7', () async {
    final h = _Harness(identity: stockIdentity('gen3-moveos5-7.1.30'), streams: {'chime': 6, 'chime_max': 15});
    h.boundWith(6);
    await _settle();
    expect(h.sound.chimeVolume, 43);
    expect(h.sound.chimeShown, 40, reason: '6 of 15');
    expect(h.volumeCalls, isEmpty);

    h.platform.streams = {'chime': 15, 'chime_max': 15};
    h.container.read(soundSettingsProvider.notifier).readStreams();
    expect(h.sound.chimeShown, 100);
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 6'], reason: 'the 0-14 its own dashboard sends');
    expect(h.platform.chimeStreamSets, [6], reason: '43 % of 15');
    expect(h.sound.chimeShown, 40);
    h.dispose();
  });

  test('a stored level under the 40 % floor is put back at the floor', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7});
    h.boundWith(2);
    await _settle();
    expect(SoundSettingsNotifier.percentOfStored(2), lessThan(SoundSettingsNotifier.chimeFloor));
    expect(h.chimeCalls, ['setChimeVolume 6'], reason: '40 % on the 0-14 scale');
    expect(h.platform.chimeStreamSets, [3], reason: '40 % of 7, rounded');
    h.dispose();
  });

  test('the motor stream is read and logged, never sent', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 3, 'chime_max': 7, 'motor': 7, 'motor_max': 7});
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark, '_motorVolume': 1, '_chimeVolume': 3});
    await _settle();
    expect(h.volumeCalls, isEmpty);
    expect(h.sound.motorVolume, 14, reason: 'the motor slider stays on the stored level');
    final logged = _data('sound', 'chime_stream').last;
    expect((logged['motor_stored'], logged['motor_stream'], logged['motor_stream_max']), (1, 7, 7));
    h.dispose();
  });

  test('off Android there is no stream: the stored level is shown and nothing is logged', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'));
    h.boundWith(3);
    await _settle();
    expect(h.sound.chimeVolume, 43);
    expect(_data('sound', 'chime_stream'), isEmpty);
    h.dispose();
  });

  test('the rider\'s own change is not undone by a resync before its echo', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 3, 'chime_max': 7});
    h.boundWith(3);
    final n = h.container.read(soundSettingsProvider.notifier);
    n.setChimeVolume(100);
    h.platform.streams = {'chime': 7, 'chime_max': 7};
    n.readStreams();
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 14']);
    expect(h.sound.chimeShown, 100);
    expect(h.platform.chimeStreamSets, isEmpty);
    h.dispose();
  });

  test('restarted on an unlocked scooter with no echo: the bind sets the stream to the rider\'s own level', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7});
    expect(h.sound.chimeVolume, 60, reason: 'OpenDash\'s saved level, nothing stored yet');
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark});
    expect(_data('sound', 'chime_stream').single['why'], 'bind');
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 8']);
    expect(h.platform.chimeStreamSets, [4], reason: '60 % of 7');
    expect(_data('sound', 'chime_set'), [
      {'target': 4, 'via': 'command', 'before': 7, 'after': 7, 'ok': false},
      {'target': 4, 'via': 'stream', 'before': 7, 'after': 4, 'ok': true},
    ]);
    expect(h.sound.chimeShown, 57);
    h.notifier.onEvent({'INT_SPEED': 0});
    expect(_data('sound', 'chime_stream'), hasLength(1), reason: 'once per bind');
    h.dispose();
  });

  test('bound while locked: nothing until the scooter is unlocked', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7});
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': HhmisCmd.vehicleStateLock});
    await _settle();
    expect(_data('sound', 'chime_stream'), isEmpty);
    expect(h.platform.chimeStreamSets, isEmpty);
    h.notifier.onEvent({'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark});
    await _settle();
    expect(h.platform.chimeStreamSets, [4]);
    h.dispose();
  });

  test('a slider change is read back once it rests, and the stream set when the command did not move it', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 3, 'chime_max': 7});
    h.boundWith(3);
    await _settle();
    final n = h.container.read(soundSettingsProvider.notifier);
    n.setChimeVolume(80);
    n.setChimeVolume(100);
    expect(h.sound.chimeShown, 100);
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 11', 'setChimeVolume 14']);
    expect(_data('sound', 'chime_set'), [
      {'target': 7, 'via': 'command', 'before': 3, 'after': 3, 'ok': false},
      {'target': 7, 'via': 'stream', 'before': 3, 'after': 7, 'ok': true},
    ]);
    expect(h.platform.chimeStreamSets, [7]);
    expect(h.sound.chimeShown, 100);
    h.dispose();
  });

  test('no direct set when the stock command alone moved the stream', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos4-4.6.14'), streams: {'chime': 3, 'chime_max': 7}, followsCommand: true);
    h.boundWith(3);
    await _settle();
    h.container.read(soundSettingsProvider.notifier).setChimeVolume(100);
    await _settle();
    expect(h.chimeCalls, ['setChimeVolume 14']);
    expect(h.platform.chimeStreamSets, isEmpty);
    expect(_data('sound', 'chime_set').single, {'target': 7, 'via': 'command', 'before': 3, 'after': 7, 'ok': true});

    h.platform.streams = {'chime': 0, 'chime_max': 7};
    h.notifier.onEvent({'_connected': false});
    h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': HhmisCmd.vehicleStatePark});
    await _settle();
    expect(h.chimeCalls.last, 'setChimeVolume 14', reason: 'the bind resends the rider\'s level');
    expect(h.platform.chimeStreamSets, isEmpty);
    h.dispose();
  });

  test('Android refuses the stream (Do Not Disturb): the slider shows what plays and says so', () async {
    final h = _Harness(identity: stockIdentity('gen1-moveos5-5.0.2'), streams: {'chime': 7, 'chime_max': 7});
    h.platform.chimeStreamRefused = true;
    h.boundWith(3);
    await _settle();
    expect(h.platform.chimeStreamSets, [3]);
    expect(_data('sound', 'chime_set').last, {'target': 3, 'via': 'stream', 'before': 7, 'after': 7, 'ok': false});
    expect(h.sound.chimeStuck, isTrue);
    expect(h.sound.chimeShown, 100);

    h.platform.chimeStreamRefused = false;
    h.container.read(soundSettingsProvider.notifier).readStreams();
    await _settle();
    expect(h.sound.chimeStuck, isFalse);
    expect(h.sound.chimeShown, 43);
    h.dispose();
  });
}
