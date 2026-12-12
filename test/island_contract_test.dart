import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/dash_island.dart';

void main() {
  final contract = File('android/helper-contract/in/abhijithvijayan/opendash/helper/HelperContract.kt').readAsStringSync();
  final gesture = File('android/island/in/abhijithvijayan/opendash/island/IslandGesture.kt').readAsStringSync();

  test('Dart and the helper contract agree on the sheet version', () {
    expect(contract, contains('const val VERSION = 6'));
    expect(contract, contains('const val SHEET_SINCE = ${DashIsland.sheetSince}'));
    expect(contract, contains('const val EV_PULL = "pull"'));
    expect(contract, contains('const val EV_GUIDE = "guide"'));
  });

  test('Dart and the island module name the gestures alike', () {
    for (final kind in DashIsland.gestureKinds) {
      expect(gesture, contains('"$kind"'), reason: kind);
    }
  });
}
