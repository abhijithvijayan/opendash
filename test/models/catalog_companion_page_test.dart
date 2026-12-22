import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/screens/settings/sections/about_section.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/qr_card.dart';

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

  test('the project\'s page and where a report goes can be named too', () {
    final c = parseCatalog(doc({'project': 'https://apps.example.org', 'issues': 'https://apps.example.org/report', 'telegram': 'https://t.me/x'}))!;
    expect(c.projectPage, 'https://apps.example.org');
    expect(c.issuesPage, 'https://apps.example.org/report');
    expect(c.links, {'telegram': 'https://t.me/x'});
    final none = parseCatalog(doc({'project': 'ftp://x', 'issues': 3}))!;
    expect(none.projectPage, isNull);
    expect(none.issuesPage, isNull);
  });

  test('a report goes to the page the catalogue names, with the same details', () {
    final github = reportIssueUrl(model: 'S1 Pro', moveOs: '4.6.14');
    expect(reportAt(github, null), github);
    final moved = Uri.parse(reportAt(github, 'https://apps.example.org/report'));
    expect('${moved.origin}${moved.path}', 'https://apps.example.org/report');
    expect(moved.queryParameters['body'], Uri.parse(github).queryParameters['body']);
    expect(moved.queryParameters['body'], contains('Scooter: S1 Pro'));
  });

  test('About names the page under its code, and says GitHub only for GitHub', () {
    expect(AboutSection.projectCard('https://github.com/abhijithvijayan/opendash').title, 'OpenDash on GitHub');
    final moved = AboutSection.projectCard('https://apps.example.org');
    expect(moved.title, 'OpenDash');
    expect(moved.url, 'https://apps.example.org');
    expect(moved.shown, 'apps.example.org');
    expect(moved.caption, isNot(contains('GitHub')));
  });

  test('it is not one of the places to follow', () {
    expect(parseCatalog(doc({'companion': 'https://releases.example.org/companion'}))!.links, isEmpty);
  });

  test('under the code the address reads without its scheme', () {
    expect(shownAddress('https://github.com/abhijithvijayan/opendash-companion/releases/latest'), 'github.com/abhijithvijayan/opendash-companion');
    expect(shownAddress('https://releases.example.org/companion'), 'releases.example.org/companion');
  });
}
