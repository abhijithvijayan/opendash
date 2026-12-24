import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/protected_packages.dart';

void main() {
  test('OpenDash and its helper are never closed', () {
    expect(alwaysProtected('in.abhijithvijayan.opendash'), isTrue);
    expect(alwaysProtected('in.abhijithvijayan.opendash.helper'), isTrue);
    expect(alwaysProtected('in.abhijithvijayan.opendash.link'), isTrue);
  });

  test('the projection apps close like any app the rider opened', () {
    expect(alwaysProtected('in.abhijithvijayan.opendash.auto'), isFalse);
    expect(alwaysProtected('in.abhijithvijayan.opendash.play'), isFalse);
  });

  test('stock and Android core stay protected', () {
    expect(alwaysProtected('com.olaelectric.hmiclient'), isTrue);
    expect(alwaysProtected('android'), isTrue);
    expect(alwaysProtected(''), isTrue);
    expect(alwaysProtected('com.andrerinas.headunitrevived'), isFalse);
  });
}
