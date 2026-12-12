import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/gallery_index.dart';

Map<String, Object?> entry(String id, {int version = 1, String? kind, String url = '', String? appearance}) => {
      'id': id,
      'version': version,
      'name': id.toUpperCase(),
      'blurb': 'b',
      'author': 'a',
      'appearance': ?appearance,
      'sha256': 'a' * 64,
      'bytes': 1000,
      'url': url.isEmpty ? 'packs/$id-$version.odtheme' : url,
      'preview': 'previews/$id-$version.png',
      'previewSha256': 'b' * 64,
      'minOpenDash': 0,
      'kind': ?kind,
    };

GalleryIndex? read(List<Object?> packs, {int format = 1, int issued = 3}) =>
    parseGalleryIndex(utf8.encode(jsonEncode({'format': format, 'name': 'OpenDash gallery', 'issued': issued, 'packs': packs})));

void main() {
  test('hosted and linked list alike; paid and unknown kinds are skipped, not an error', () {
    final i = read([entry('dusk', kind: 'hosted'), entry('dawn', kind: 'linked'), entry('gold', kind: 'paid'), entry('odd', kind: 'later')])!;
    expect([for (final p in i.packs) p.id], ['dusk', 'dawn']);
    expect(i.skipped, 2);
  });

  test('an entry without a kind reads as hosted (other sources follow the format without it)', () {
    expect(read([entry('dusk')])!.packs.single.kind, 'hosted');
  });

  test('a duplicate id keeps the highest version', () {
    expect(read([entry('dusk', version: 2), entry('dusk', version: 5), entry('dusk', version: 3)])!.packs.single.version, 5);
  });

  test('an entry that cannot be read is skipped on its own', () {
    final bad = {...entry('dusk'), 'sha256': 'nope'};
    final i = read([bad, entry('dawn'), {...entry('up'), 'url': '../escape.odtheme'}, {...entry('abs'), 'url': '/root.odtheme'}, {...entry('Bad')}])!;
    expect([for (final p in i.packs) p.id], ['dawn']);
    expect(i.skipped, 4);
  });

  test('a newer format, no issued, or not JSON is no index', () {
    expect(read([entry('dusk')], format: 2), isNull);
    expect(parseGalleryIndex(utf8.encode('{"format":1,"packs":[]}')), isNull);
    expect(parseGalleryIndex(utf8.encode('<html>')), isNull);
    expect(parseGalleryIndex(List.filled(galleryIndexMaxBytes + 1, 32)), isNull);
  });

  test('a one-sided pack says so; paths resolve beside the index', () {
    final i = read([entry('dusk', appearance: 'dark'), entry('dawn', appearance: 'light'), entry('noon')])!;
    expect([for (final p in i.packs) p.sideLabel], ['Dark only', 'Light only', null]);
    expect(galleryResolve('https://g.example/themes/v1/index.json', i.packs.first.url), 'https://g.example/themes/v1/packs/dusk-1.odtheme');
    expect(i.packs.first.previewSha256, 'b' * 64);
  });

  test('a picture set says how many pictures; anything else is no count', () {
    final i = read([
      {...entry('six'), 'pictures': 6},
      {...entry('none')},
      {...entry('many'), 'pictures': 99},
      {...entry('text'), 'pictures': '6'},
    ])!;
    expect([for (final p in i.packs) p.pictures], [6, 0, 0, 0]);
  });
}
