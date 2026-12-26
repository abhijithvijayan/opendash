import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/bluetooth_page_request.dart';
import 'package:opendash/state/bt_settings.dart';
import 'package:opendash/state/companion_query.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

class _ReadOnly extends BtSettingsNotifier {
  @override
  BtSettings build() => super.build().copyWith(readOnly: 'Not available');
}

class _NeverBack extends BtSettingsNotifier {
  @override
  Future<bool> sendConnect(BtPhone phone, bool connect) async => connect ? true : super.sendConnect(phone, connect);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    final before = [for (final a in appCatalog) if (a.downloadable) a];
    addTearDown(() => CatalogStore.set(before));
    CatalogStore.set([...before, const CatalogApp(id: 'openauto', name: 'Android Auto', package: openDashAutoPackage, description: '', releaseUrl: '', license: '')]);
  });
  tearDown(PrefsService.resetForTest);

  void run(void Function(FakeAsync async, ProviderContainer c, String Function() ask) body, {List<Object> overrides = const []}) => fakeAsync((async) {
        final c = ProviderContainer(overrides: [...overrides.cast()]);
        c
          ..listen(companionQueryProvider, (_, _) {})
          ..listen(bluetoothPageRequestProvider, (_, _) {})
          ..listen(btScreenOpenProvider, (_, _) {})
          ..listen(projectionResumeProvider, (_, _) {})
          ..listen(btSettingsProvider, (_, _) {});
        c.read(vehicleProvider.notifier)
          ..setConnected(true)
          ..setLocked(false)
          ..setVehicleState(VehicleState.parked);
        async.elapse(const Duration(seconds: 3));
        // As Kotlin hands it over.
        String ask() {
          const codec = StandardMethodCodec();
          String? answer;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage('in.abhijithvijayan.opendash.companion_query',
                  codec.encodeMethodCall(const MethodCall('bluetoothPage', openDashAutoPackage)), null)
              .then((r) => answer = codec.decodeEnvelope(r!) as String?);
          async.flushMicrotasks();
          return answer!;
        }

        body(async, c, ask);
        c.dispose();
      });

  test('parked: the page opens, with the way back; a phone pairs and the app comes back by itself', () {
    run((async, c, ask) {
      expect(ask(), 'opened');
      expect(c.read(btScreenOpenProvider), isTrue);
      expect(c.read(bluetoothPageRequestProvider)?.package, openDashAutoPackage);
      expect(c.read(projectionResumeProvider)?.package, openDashAutoPackage);
      final v = c.read(vehicleProvider.notifier)..setBtConnected(false);
      async.flushMicrotasks();
      expect(v.state.btConnected, isFalse);
      final bt = c.read(btSettingsProvider.notifier)..simulatePairingRequest();
      bt.acceptPairing();
      async.elapse(BluetoothPageRequest.backAfter + const Duration(seconds: 1));
      expect(c.read(btScreenOpenProvider), isFalse);
      expect(AnalyticsLogger.instance.recent('bt', 'page_back').single['data'], {'from': 'bonded'});
    });
  });

  test('locked, or on the move: said, and nothing opens', () {
    run((async, c, ask) {
      final v = c.read(vehicleProvider.notifier)..setLocked(true);
      async.flushMicrotasks();
      expect(ask(), 'locked');
      v
        ..setLocked(false)
        ..setSpeed(20);
      async.elapse(const Duration(seconds: 1));
      expect(ask(), 'moving');
      expect(c.read(btScreenOpenProvider), isFalse);
      expect(c.read(bluetoothPageRequestProvider), isNull);
    });
  });

  test("Bluetooth not OpenDash's to manage on this scooter: Android's page is the app's to open", () {
    run((async, c, ask) {
      expect(ask(), 'unavailable');
      expect(c.read(btScreenOpenProvider), isFalse);
    }, overrides: [btSettingsProvider.overrideWith(_ReadOnly.new)]);
  });

  group('OpenAuto asks for its phone to be connected again', () {
    String? asked(FakeAsync async) {
      const codec = StandardMethodCodec();
      String? answer;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('in.abhijithvijayan.opendash.companion_query',
              codec.encodeMethodCall(const MethodCall('reconnectPhone', openDashAutoPackage)), null)
          .then((r) => answer = codec.decodeEnvelope(r!) as String?);
      async.flushMicrotasks();
      return answer;
    }

    void connect(FakeAsync async, ProviderContainer c) {
      c.read(vehicleProvider.notifier).setBtConnected(true, name: VehicleNotifier.mockDeviceName);
      async.flushMicrotasks();
    }

    test('parked: dropped, connected again, and no toast says so', () {
      run((async, c, _) {
        c.listen(btWatcherProvider, (_, _) {});
        connect(async, c);
        async.elapse(const Duration(seconds: 10));
        final links = <bool>[];
        c.listen(vehicleProvider.select((v) => v.btConnected), (_, on) => links.add(on));
        expect(asked(async), 'started');
        expect(asked(async), 'busy');
        async.elapse(const Duration(seconds: 15));
        expect(links, [false, true]);
        expect(AnalyticsLogger.instance.recent('bt', 'reconnect_done').single['data'], containsPair('outcome', 'connected'));
        expect(AnalyticsLogger.instance.recent('bt', 'disconnect_quiet').single['data'], {'reason': 'projection_reconnect'});
        expect(c.read(btSettingsProvider.notifier).reconnecting, isFalse);
      });
    });

    test('never locked, out of Park, on a call or with no phone', () {
      run((async, c, _) {
        final v = c.read(vehicleProvider.notifier)..setBtConnected(false);
        async.flushMicrotasks();
        expect(asked(async), 'unavailable');
        connect(async, c);
        v.setLocked(true);
        async.flushMicrotasks();
        expect(asked(async), 'locked');
        v
          ..setLocked(false)
          ..setVehicleState(VehicleState.ready);
        async.flushMicrotasks();
        expect(asked(async), 'moving');
        v
          ..setVehicleState(VehicleState.parked)
          ..simulateIncomingCall();
        async.flushMicrotasks();
        expect(asked(async), 'busy');
        expect(v.state.btConnected, isTrue);
        expect(AnalyticsLogger.instance.recent('bt', 'reconnect_done'), isEmpty);
      });
    });

    test('locked while the link is down: not connected into a locked scooter', () {
      run((async, c, _) {
        connect(async, c);
        expect(asked(async), 'started');
        async.elapse(const Duration(milliseconds: 600));
        c.read(vehicleProvider.notifier).setLocked(true);
        async.elapse(const Duration(seconds: 30));
        expect(c.read(vehicleProvider).btConnected, isFalse);
        expect(AnalyticsLogger.instance.recent('bt', 'reconnect_done').single['data'], containsPair('outcome', 'stood_down'));
      });
    });

    test('a phone that does not come back is tried twice, then said', () {
      run((async, c, _) {
        c.listen(toastProvider, (_, _) {});
        connect(async, c);
        expect(asked(async), 'started');
        async.elapse(const Duration(seconds: 25));
        expect(AnalyticsLogger.instance.recent('bt', 'reconnect_done').single['data'],
            allOf(containsPair('outcome', 'failed'), containsPair('tries', 2)));
        expect(c.read(toastProvider)?.message, contains("didn't reconnect"));
      }, overrides: [btSettingsProvider.overrideWith(_NeverBack.new)]);
    });
  });

  test('the page closed before a phone paired: the app is not brought back later', () {
    run((async, c, ask) {
      ask();
      c.read(btScreenOpenProvider.notifier).close();
      async.flushMicrotasks();
      c.read(bluetoothPageRequestProvider.notifier).bonded();
      async.elapse(const Duration(seconds: 5));
      expect(AnalyticsLogger.instance.recent('bt', 'page_back'), isEmpty);
    });
  });
}
