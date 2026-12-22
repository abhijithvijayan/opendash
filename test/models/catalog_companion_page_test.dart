import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/state/catalog_state.dart';

// Read for a takedown, 2026-12-22: the code a rider scans for the companion
// app led to GitHub and nothing could move it.
void main() {
  String doc(Object? links) => jsonEncode({'schema': 1, 'issued': 1, 'apps': [], 'links': ?links});

  test('the catalogue may say where the companion app is had; only an https address counts', () {
    expect(parseCatalog(doc({'companion': 'https://releases.example.org/companion'}))!.companionPage, 'https://releases.example.org/companion');
    expect(parseCatalog(doc({'companion': 'http://releases.example.org/companion'}))!.companionPage, isNull);
    expect(parseCatalog(doc({'companion': 7}))!.companionPage, isNull);
    expect(parseCatalog(doc({'telegram': 'https://t.me/x'}))!.companionPage, isNull);
    expect(parseCatalog(doc(null))!.companionPage, isNull);
  });

  test('it is not one of the places to follow', () {
    expect(parseCatalog(doc({'companion': 'https://releases.example.org/companion'}))!.links, isEmpty);
  });

  test('under the code the address reads without its scheme', () {
    expect(shownAddress('https://github.com/abhijithvijayan/opendash-companion/releases/latest'), 'github.com/abhijithvijayan/opendash-companion');
    expect(shownAddress('https://releases.example.org/companion'), 'releases.example.org/companion');
  });
}
