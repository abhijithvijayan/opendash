import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';

/// The catalogue's `parts`: the parts of OpenDash that are apps of their own.
void main() {
  const signer = '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee';
  Map<String, Object?> link([Map<String, Object?> over = const {}]) => {
    'id': 'link',
    'name': 'OpenDash Link',
    'package': 'in.abhijithvijayan.opendash.link',
    'releasesRepo': 'abhijithvijayan/opendash-link-releases',
    'releaseFile': 'link-release.json',
    'signer': signer,
    'minOpenDash': 59984,
    'needs': 'link',
    'why': "It lets OpenDash get its updates over the scooter's own mobile data.",
    ...over,
  };

  String doc(Object? parts) => jsonEncode({'schema': 1, 'issued': 1, 'apps': <Object>[], if (parts != null) 'parts': parts});

  test('a part reads, field for field, and writes back as it was', () {
    final part = readPart(link())!;
    expect(part.id, 'link');
    expect(part.name, 'OpenDash Link');
    expect(part.package, 'in.abhijithvijayan.opendash.link');
    expect(part.releasesRepo, 'abhijithvijayan/opendash-link-releases');
    expect(part.releaseFile, 'link-release.json');
    expect(part.signer, signer);
    expect(part.minOpenDash, 59984);
    expect(part.needs, 'link');
    expect(part.withdrawn, isFalse);
    expect(readPart(part.toJson()), part);
  });

  test('what is optional has a plain default', () {
    final part = readPart(link()..remove('minOpenDash')..remove('needs')..remove('why'))!;
    expect(part.minOpenDash, 0);
    expect(part.needs, isNull);
    expect(part.why, '');
    expect(readPart(link({'withdrawn': true}))!.withdrawn, isTrue);
  });

  test('a file without parts, or with something that is not a list, has none', () {
    expect(parseCatalog(doc(null))!.parts, isEmpty);
    expect(parseCatalog(doc('link'))!.parts, isEmpty);
    expect(parseCatalog(doc({'id': 'link'}))!.parts, isEmpty);
  });

  test('an entry that does not read is dropped, not the file and not the others', () {
    final parsed = parseCatalog(doc([link(), 'junk', link({'id': 'Second One'}), link({'id': 'aux', 'package': 'in.abhijithvijayan.opendash.aux'})]))!;
    expect([for (final p in parsed.parts) p.id], ['link', 'aux']);
  });

  test('a second entry with the same id or the same package is dropped', () {
    expect(readParts([link(), link({'name': 'Other'})]).single.name, 'OpenDash Link');
    expect(readParts([link(), link({'id': 'link2'})]), hasLength(1));
  });

  group('every field is checked, so it can go into a request or onto a card as it is', () {
    final bad = <String, Map<String, Object?>>{
      'no id': {'id': null},
      'an id with a space': {'id': 'the link'},
      'an id in capitals': {'id': 'Link'},
      'an empty name': {'name': ' '},
      'a name too long for a card': {'name': 'x' * 40},
      'a name over two lines': {'name': 'OpenDash\nLink'},
      'a package that is not one': {'package': 'OpenDash Link'},
      'a package with a path in it': {'package': 'in.abhijithvijayan/../x'},
      'a repo that is an address': {'releasesRepo': 'https://github.com/a/b'},
      'a repo with a way out of it': {'releasesRepo': 'a/../../b'},
      'a repo with a query': {'releasesRepo': 'a/b?x=1'},
      'a release file that is a path': {'releaseFile': '../opendash-release.json'},
      'a release file that is not json': {'releaseFile': 'link-release.apk'},
      'a signer that is not a certificate digest': {'signer': 'abc'},
      'a signer in capitals': {'signer': signer.toUpperCase()},
      'a lowest build that is not a number': {'minOpenDash': '59984'},
      'a negative lowest build': {'minOpenDash': -1},
      'a need that is not a name': {'needs': 'over the air'},
      'a why too long for a card': {'why': 'y' * 120},
      'a withdrawn that is not yes or no': {'withdrawn': 'yes'},
    };
    for (final MapEntry(key: name, value: over) in bad.entries) {
      test(name, () {
        final entry = link(over)..removeWhere((k, v) => v == null);
        expect(readPart(entry), isNull);
      });
    }
  });
}
