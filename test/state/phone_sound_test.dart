import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';
import 'package:opendash/services/hsss_bluetooth.dart';
import 'package:opendash/services/parcel_codec.dart';
import 'package:opendash/state/bt_settings.dart';
import 'package:opendash/state/phone_sound.dart';
import 'package:opendash/state/projection_link.dart';

const phone = 'AA:BB:CC:DD:EE:01';

Uint8List i32(int v) => (ParcelWriter()..writeInt(v)).toBytes();

/// HSSS with one phone whose music link is [music]; [holds] is whether HSSS
/// has that phone as its own, which is the one a profile disconnect drops.
class Hsss extends BtBridge {
  final events_ = StreamController<dynamic>(sync: true);
  final sent = <String>[];
  bool music = true;
  bool holds = true;
  bool stubborn = false;
  bool knowsDrop = true;

  @override
  Stream<dynamic> events() => events_.stream;

  @override
  Future<Object?> invoke(String method, [Object? args]) async {
    if (method != 'hsss') return true;
    final call = (args as Map)['method'] as String;
    if (!HsssBluetooth.readOnly.contains(call)) sent.add(call);
    switch (call) {
      case HsssBluetooth.getScanMode:
        return i32(23);
      case HsssBluetooth.getBondedDevices:
        return (ParcelWriter()..writeInt(1)..writeInt(1)..writeInt(0)).toBytes();
      case HsssBluetooth.isBTProfileNull:
        return i32(0);
      case HsssBluetooth.getConnectionState:
        return i32(music ? 2 : 0);
      case HsssBluetooth.disconnectBTProfile:
        if (!knowsDrop) throw StateError('not in this service');
        if (holds && !stubborn) music = false;
      case HsssBluetooth.enablePhoneCalls:
        holds = true;
      case HsssBluetooth.connectDevice:
        music = true;
    }
    return i32(1);
  }

  void adapter({bool connected = true}) => events_.add({
        'state': {
          'enabled': true,
          'scanMode': 23,
          'name': 'scooter',
          'devices': [
            {'address': phone, 'name': 'Phone', 'connected': connected},
          ],
        },
      });
}

class Link implements ProjectionBridge {
  void Function(String, Map<Object?, Object?>)? handler;
  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? h) => handler = h;
  @override
  void sendVehicle(Map<String, Object> snapshot) {}
  @override
  Future<List<Map<Object?, Object?>>> clients() async => const [];

  void session(String s, {bool? onPhone}) =>
      handler!('session', {'app': 'android_auto', 'session': s, 'soundOnPhone': ?onPhone});
}

void main() {
  setUp(() => AnalyticsLogger.instance.resetForTest());

  void run(void Function(FakeAsync async, ProviderContainer c, Hsss hsss, Link link) body) => fakeAsync((async) {
        final hsss = Hsss();
        final link = Link();
        final c = ProviderContainer(overrides: [
          btBridgeProvider.overrideWithValue(hsss),
          btSettingsProvider.overrideWith(HsssBtSettingsNotifier.new),
          projectionBridgeProvider.overrideWithValue(link),
        ]);
        c.listen(btSettingsProvider, (_, _) {});
        c.listen(projectionLinkProvider, (_, _) {});
        c.listen(phoneSoundProvider, (_, _) {});
        c.read(vehicleProvider.notifier).setLocked(false);
        hsss.adapter();
        hsss.events_.add({'hsss': true});
        async.elapse(const Duration(seconds: 1));
        link.handler!('hello', {'app': 'android_auto', 'version': 3, 'build': 7});
        hsss.sent.clear();
        body(async, c, hsss, link);
        c.dispose();
      });

  List<Object?> outcomes() => [
        for (final e in AnalyticsLogger.instance.recent('bt', 'music_link')) '${(e['data'] as Map)['want']}:${(e['data'] as Map)['outcome']}',
      ];

  test('music kept on the phone: its music link goes for the session and only that, and is back after it', () {
    run((async, c, hsss, link) {
      link.session('connecting', onPhone: true);
      async.elapse(const Duration(seconds: 2));
      expect(hsss.sent, isEmpty, reason: 'not while Android Auto still starts over Bluetooth');
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(minutes: 1));
      expect(hsss.music, isFalse);
      expect(hsss.sent, ['disconnectBTProfile']);
      link.session('idle');
      async.elapse(const Duration(seconds: 9));
      expect(hsss.music, isFalse);
      async.elapse(const Duration(seconds: 5));
      expect(hsss.music, isTrue);
      expect(outcomes(), ['down:dropped', 'down:down', 'up:restored']);
    });
  });

  test('sound on the scooter, or an app that does not say: nothing is touched', () {
    run((async, c, hsss, link) {
      link.session('projecting', onPhone: false);
      async.elapse(const Duration(minutes: 1));
      link.session('idle');
      link.session('projecting');
      async.elapse(const Duration(minutes: 1));
      expect(hsss.sent, isEmpty);
    });
  });

  test('switched back on: the session starts again with sound, and Bluetooth music comes back', () {
    run((async, c, hsss, link) {
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(seconds: 40));
      link.session('idle');
      async.elapse(const Duration(seconds: 3));
      link.session('projecting', onPhone: false);
      async.elapse(const Duration(seconds: 15));
      expect(hsss.music, isTrue);
    });
  });

  test('a short break in the session does not bring the music back in between', () {
    run((async, c, hsss, link) {
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(seconds: 40));
      link.session('idle');
      async.elapse(const Duration(seconds: 6));
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(minutes: 1));
      expect(hsss.sent, ['disconnectBTProfile']);
      expect(hsss.music, isFalse);
    });
  });

  test('a phone that brings it back is dropped again, and left alone after a few times', () {
    run((async, c, hsss, link) {
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(seconds: 40));
      for (var i = 0; i < 10; i++) {
        hsss.music = true;
        hsss.events_.add({'music': {'address': phone, 'connected': true}});
        async.elapse(const Duration(seconds: 5));
      }
      expect(hsss.sent.where((m) => m == 'disconnectBTProfile'), hasLength(PhoneSound.maxDrops));
    });
  });

  test('HSSS holding no phone, or another: told which one, then dropped', () {
    run((async, c, hsss, link) {
      c.read(btSettingsProvider.notifier).setCallsAllowed(false);
      async.elapse(const Duration(seconds: 1));
      hsss
        ..holds = false
        ..sent.clear();
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(seconds: 4));
      expect(hsss.sent, ['disconnectBTProfile', 'enablePhoneCalls', 'disconnectBTProfile']);
      expect(hsss.music, isFalse);
    });
  });

  test('a phone that has gone, or a scooter locked, is not connected again', () {
    run((async, c, hsss, link) {
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(seconds: 40));
      hsss.adapter(connected: false);
      link.session('idle');
      async.elapse(const Duration(seconds: 30));
      expect(hsss.sent, isNot(contains('connectDevice')));

      hsss.adapter();
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(seconds: 40));
      c.read(vehicleProvider.notifier).setLocked(true);
      link.handler!('gone', {'app': 'android_auto', 'why': 'died'});
      async.elapse(const Duration(seconds: 30));
      expect(hsss.sent, isNot(contains('connectDevice')));
    });
  });

  test('a service without the call: said once in the log, nothing else sent', () {
    run((async, c, hsss, link) {
      hsss.knowsDrop = false;
      link.session('projecting', onPhone: true);
      async.elapse(const Duration(minutes: 1));
      expect(outcomes(), ['down:unavailable']);
      expect(hsss.sent.toSet(), {'disconnectBTProfile'});
    });
  });
}
