import 'dart:typed_data';

import 'parcel_codec.dart';

/// One `IBluetoothSettings` call: the stock method's name and the request
/// payload that follows the interface token. `SystemSettingsClient.kt`
/// finds the method's transaction code in the HSSS installed on the
/// scooter, adds the token, transacts, checks the reply's exception header
/// and hands back what follows it.
typedef HsssRequest = ({String method, Uint8List data});

/// Client side of HSSS `com.olaelectric.systemsettings.IBluetoothSettings`
/// (`com.olaelectric.connectivityservice`, system uid), the interface stock
/// HHMIC drives Bluetooth through. Calls are made by method name, never by
/// transaction code: no code is written in Dart. Layouts are from
/// `IBluetoothSettings$Stub.onTransact` in HSSS.apk; what each call does is
/// from `BTInfoManager` / `BTPairingManagerRepo`. None is oneway: every
/// reply starts with the exception header.
///
/// A `BluetoothDevice` argument is an int 1 followed by the device, which
/// parcels as its address string. A boolean is an int.
///
/// Left out on purpose:
///  - `pairingPopUp`: dereferences a null `PairingInfo` and always
///    throws. The pairing code and the phone's name come from
///    `IPairingStatusUpdate`.
///  - `pairingStatus` is only ever false; `getIncomingCallName` returns
///    null; `getCurrentDeviceState` throws with no device.
///  - `unregisterReceivers`, `unregisterAllBtProfiles`: they silence HSSS
///    for every client. `registerReceivers` is Kotlin's to send.
///  - `callAction("REJECT")` also texts the caller through MAP; only
///    ACCEPT and TERMINATE are offered.
///  - `disableBT`: stock never switches the adapter off (its toggle
///    makes it unconnectable instead).
///  - `discoveryStatus`: stock scans only to reconnect a paired
///    phone; pairing starts on the phone.
abstract final class HsssBluetooth {
  static const enableBT = 'enableBT';
  static const isBtEnabled = 'isBtEnabled';
  static const pairingAction = 'pairingAction';
  static const forgetDevice = 'forgetDevice';
  static const disconnectDevice = 'disconnectDevice';

  /// One profile of the phone HSSS holds as its own (`mDevice`: the last one
  /// it was asked to connect, or to take calls from), which it does not name.
  /// Its answer is no use; `getConnectionState` says. HSSS's
  /// `connectBTProfile` connects nothing: [connectDevice] does.
  static const disconnectBTProfile = 'disconnectBTProfile';
  static const connectDevice = 'connectDevice';
  static const callAction = 'callAction';

  /// HSSS takes its profile proxies (A2DP sink, AVRCP controller, HFP
  /// client, MAP and PBAP). Stock HHMIC calls it whenever it sets its
  /// Bluetooth listeners up (`BTInfoManager$1.registerProxyListeners`).
  /// Without the proxies HSSS's `disconnectDevice` and `callAction` answer
  /// "done" and do nothing.
  static const registerAllBtProfiles = 'registerAllBtProfiles';
  static const setScanMode = 'setScanMode';
  static const setAllBtProfilesPriority = 'setAllBtProfilesPriority';
  static const getBondedDevices = 'getBondedDevices';
  static const isBTProfileNull = 'isBTProfileNull';
  static const getConnectionState = 'getConnectionState';
  static const getScanMode = 'getScanMode';
  static const enablePhoneCalls = 'enablePhoneCalls';

  /// A call's audio on the scooter: HSSS routes nothing by itself; stock
  /// HHMIC sets it at every call state (`TelephonyInfoManager.checkIsCallAllowed`).
  static const setAudioRouteAllowed = 'setAudioRouteAllowed';
  static const connectAudio = 'connectAudio';
  static const disconnectAudio = 'disconnectAudio';
  static const getAudioState = 'getAudioState';

  /// Pulls the connected phone's contacts again (stock "Sync contacts
  /// again", `TelephonyInfoManager` `ACTION_SYNC_CONTACT_AGAIN`).
  static const syncPhonebookAgain = 'syncPhonebookAgain';

  /// The name phones see: stock sets "`<scooter name>_Music`" at start and on
  /// a rename (`BTInfoManager.updateDiscoverableName`).
  static const setDiscoverableName = 'setDiscoverableName';

  /// Every call this file can build; `HsssCalls.ALLOWED` in Kotlin refuses
  /// any other (a test compares the two lists).
  static const all = {
    enableBT, isBtEnabled, pairingAction, forgetDevice, disconnectDevice, disconnectBTProfile, connectDevice, callAction, registerAllBtProfiles,
    setScanMode,
    setAllBtProfilesPriority, getBondedDevices, isBTProfileNull, getConnectionState, getScanMode, enablePhoneCalls,
    setAudioRouteAllowed, connectAudio, disconnectAudio, getAudioState, syncPhonebookAgain,
    setDiscoverableName,
  };

  /// The calls that change nothing: the probe on each bind.
  static const readOnly = {isBtEnabled, getBondedDevices, isBTProfileNull, getConnectionState, getScanMode};

  /// `BluetoothAdapter` scan modes. Stock sets [scanDiscoverable] while a
  /// phone may connect and [scanNone] while Bluetooth is locked.
  static const scanNone = 20;
  static const scanDiscoverable = 23;

  /// `BluetoothProfile` priority stock sets on a phone it connects.
  static const priorityOn = 100;

  /// Stock's `initiateReconnection` raises the last phone to this.
  static const priorityReconnect = 1000;

  /// A profile name `getConnectionState` accepts; an unknown string throws
  /// inside HSSS.
  static const profileHfpClient = 'HEADSET_CLIENT';
  static const profileMusic = 'A2DP_SINK';

  /// `isBTProfileNull` takes the `BluetoothProfile` id.
  static const profileIdHfpClient = 16;

  static const pairAccept = 'ACCEPT';
  static const pairReject = 'REJECT';
  static const callAccept = 'ACCEPT';
  static const callTerminate = 'TERMINATE';

  static HsssRequest _req(String method, [void Function(ParcelWriter w)? write]) {
    final w = ParcelWriter();
    write?.call(w);
    return (method: method, data: w.toBytes());
  }

  static void _device(ParcelWriter w, String address) {
    w.writeInt(1);
    w.writeString(address);
  }

  static HsssRequest isBtEnabledRequest() => _req(isBtEnabled);
  static HsssRequest registerAllBtProfilesRequest() => _req(registerAllBtProfiles);
  static HsssRequest getScanModeRequest() => _req(getScanMode);
  static HsssRequest getBondedDevicesRequest() => _req(getBondedDevices);
  static HsssRequest isBTProfileNullRequest(int profileId) => _req(isBTProfileNull, (w) => w.writeInt(profileId));

  static HsssRequest getConnectionStateRequest(String address, String profile) => _req(getConnectionState, (w) {
        _device(w, address);
        w.writeString(profile);
      });

  static HsssRequest enableBTRequest() => _req(enableBT);
  static HsssRequest setScanModeRequest(int mode) => _req(setScanMode, (w) => w.writeInt(mode));
  static HsssRequest connectDeviceRequest(String address) => _req(connectDevice, (w) => _device(w, address));
  static HsssRequest disconnectDeviceRequest(String address) => _req(disconnectDevice, (w) => _device(w, address));
  static HsssRequest disconnectBTProfileRequest(String profile) => _req(disconnectBTProfile, (w) => w.writeString(profile));
  static HsssRequest forgetDeviceRequest(String address) => _req(forgetDevice, (w) => _device(w, address));
  static HsssRequest pairingActionRequest(String action) => _req(pairingAction, (w) => w.writeString(action));

  static HsssRequest setAllBtProfilesPriorityRequest(int priority, String address) =>
      _req(setAllBtProfilesPriority, (w) {
        w.writeInt(priority);
        _device(w, address);
      });

  static HsssRequest enablePhoneCallsRequest(bool on, String address) => _req(enablePhoneCalls, (w) {
        w.writeBool(on);
        _device(w, address);
      });

  static HsssRequest setAudioRouteAllowedRequest(String address, bool allowed) => _req(setAudioRouteAllowed, (w) {
        _device(w, address);
        w.writeBool(allowed);
      });
  static HsssRequest connectAudioRequest(String address) => _req(connectAudio, (w) => _device(w, address));
  static HsssRequest disconnectAudioRequest(String address) => _req(disconnectAudio, (w) => _device(w, address));
  static HsssRequest getAudioStateRequest(String address) => _req(getAudioState, (w) => _device(w, address));
  static HsssRequest setDiscoverableNameRequest(String name) => _req(setDiscoverableName, (w) => w.writeString(name));
  static HsssRequest syncPhonebookAgainRequest(String address) => _req(syncPhonebookAgain, (w) => _device(w, address));

  static HsssRequest callActionRequest(String action, String address) => _req(callAction, (w) {
        w.writeString(action);
        _device(w, address);
      });

  static bool decodeBool(List<int> reply) => ParcelReader(reply).readBool();
  static int decodeInt(List<int> reply) => ParcelReader(reply).readInt();

  /// `BluetoothDeviceSet`: a presence int, a byte (in an int slot) saying
  /// whether the list is there, then `writeList` of `BluetoothDevice`:
  /// a count and, per device, VAL_PARCELABLE (4), the class name and the
  /// address. Returns the addresses.
  ///
  /// Android 13 (Gen 3) puts the entry's length in bytes after the 4, and
  /// more after the address (its type, who asked): read as Android 10's,
  /// every probe with a phone paired failed with "list entry 4" (11 of 22
  /// in a rider's log, 2026-11-28) and the Bluetooth page stayed read-only.
  static List<String> decodeBondedDevices(List<int> reply) {
    const device = 'android.bluetooth.BluetoothDevice';
    final r = ParcelReader(reply);
    if (r.readInt() == 0 || r.readInt() == 0) return const [];
    final count = r.readInt();
    if (count < 0 || count > 64) throw ParcelFormatException('device count $count');
    final out = <String>[];
    for (var i = 0; i < count; i++) {
      final type = r.readInt();
      if (type != 4) throw ParcelFormatException('list entry $type');
      final start = r.position;
      String? name;
      try {
        name = r.readString();
      } on ParcelFormatException {
        name = null;
      }
      if (name == device) {
        out.add(r.readString() ?? '');
        continue;
      }
      r.position = start;
      final length = r.readInt();
      final end = r.position + length;
      if (length < 0 || r.readString() != device) throw ParcelFormatException('list entry $type');
      out.add(r.readString() ?? '');
      r.position = end;
    }
    return out;
  }
}
