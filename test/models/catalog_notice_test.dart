import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';

/// Notices and links in the signed catalogue: each read on its own, so a
/// bad one is dropped and never costs the file.
void main() {
  const good = <String, Object?>{
    'id': 'fix-0.6.1',
    'kind': 'critical',
    'title': 'Update OpenDash now',
    'body': 'A bug in 0.6.0 can leave the lock screen stuck. 0.6.1 fixes it.',
    'action': {'type': 'update', 'label': 'Open Updates'},
    'minVersion': '0.6.0',
    'maxVersion': '0.6.0',
    'channels': ['stable', 'beta'],
    'generations': [1, 2],
    'moveos': [4, 5],
    'from': '2026-12-10',
    'until': '2026-12-31T18:00:00Z',
    'repeat': 'untilVersion',
    'fixedIn': '0.6.1',
  };
  String? reason(Map<String, Object?> e) => readNotice(e, 0).reason;

  test('a full notice reads, every field', () {
    final n = readNotice(good, 3).notice!;
    expect(n.id, 'fix-0.6.1');
    expect(n.kind, 'critical');
    expect(n.order, 3);
    expect(n.action!.type, 'update');
    expect(n.action!.label, 'Open Updates');
    expect(n.minVersion, '0.6.0');
    expect(n.channels, ['stable', 'beta']);
    expect(n.generations, [1, 2]);
    expect(n.moveos, [4, 5]);
    expect(n.from, DateTime(2026, 12, 10));
    expect(n.until, DateTime.utc(2026, 12, 31, 18).add(const Duration(milliseconds: 1)));
    expect(n.fixedIn, '0.6.1');
    expect(n.once, isFalse);
  });

  test('the least a notice needs: id, kind, title, body; once by default', () {
    final n = readNotice({'id': 'a', 'kind': 'info', 'title': 'T', 'body': 'B'}, 0).notice!;
    expect(n.once, isTrue);
    expect(n.action, isNull);
    expect(n.channels, isNull);
  });

  test('a day alone for until is the whole of that day', () {
    final n = readNotice({...good, 'until': '2026-12-31'}, 0).notice!;
    expect(n.until, DateTime(2027, 1, 1));
  });

  group('qr: a code on the card itself', () {
    const url = 'https://example.org/new-thing';
    ({CatalogNotice? notice, String? reason, String? ignored}) read(Object? qr) => readNotice({...good, 'qr': qr}, 0);

    test('an https address and a caption read', () {
      final r = read({'url': url, 'caption': 'Scan to see it'});
      expect(r.notice!.qr!.url, url);
      expect(r.notice!.qr!.caption, 'Scan to see it');
      expect(r.ignored, isNull);
    });

    test('no caption: the build\'s own', () {
      expect(read({'url': url}).notice!.qr!.caption, kNoticeQrCaption);
    });

    test('a qr that does not read is left off; the notice stays, the part is named', () {
      for (final bad in <Object?>[
        'https://example.org',
        {'caption': 'x'},
        {'url': 'http://example.org/x'},
        {'url': 'https://example.org/${'a' * kNoticeUrlMax}'},
        {'url': 'https://example.org/a b'},
        {'url': 'https://user:pw@example.org/'},
        {'url': url, 'caption': 'W' * (kNoticeLabelMax + 1)},
        {'url': url, 'caption': '<b>x</b>'},
        {'url': url, 'caption': 3},
      ]) {
        final r = read(bad);
        expect(r.notice, isNotNull, reason: '$bad');
        expect(r.notice!.qr, isNull, reason: '$bad');
        expect(r.ignored, 'qr', reason: '$bad');
      }
    });

    test('a notice without qr is as before', () {
      final r = readNotice(good, 0);
      expect(r.notice!.qr, isNull);
      expect(r.ignored, isNull);
      expect(r.notice!.button, same(r.notice!.action));
    });

    test('a link button to the same address is left to the code; another address keeps its button', () {
      final same = readNotice({...good, 'action': {'type': 'link', 'label': 'Open', 'url': url}, 'qr': {'url': url}}, 0).notice!;
      expect(same.action, isNotNull);
      expect(same.button, isNull);
      final other = readNotice({...good, 'action': {'type': 'link', 'label': 'Open', 'url': 'https://example.org/b'}, 'qr': {'url': url}}, 0).notice!;
      expect(other.button, isNotNull);
      final update = readNotice({...good, 'qr': {'url': url}}, 0).notice!;
      expect(update.button!.type, 'update');
    });

    test('readNotices keeps the notice and names what it left off', () {
      final r = readNotices([
        {...good, 'qr': {'url': 'http://x.org'}},
      ]);
      expect(r.notices, hasLength(1));
      expect(r.dropped, isEmpty);
      expect(r.ignored, [('fix-0.6.1', 'qr')]);
    });
  });

  test('fields it does not know are ignored', () {
    expect(reason({...good, 'colour': 'red', 'priority': 9}), isNull);
  });

  group('drops, with the reason', () {
    final cases = <String, (Map<String, Object?>, String)>{
      'not a map': (const {}, 'id'),
      'no id': ({...good}..remove('id'), 'id'),
      'an id with spaces or capitals': ({...good, 'id': 'Big News'}, 'id'),
      'an unknown kind': ({...good, 'kind': 'promo'}, 'kind'),
      'no kind': ({...good}..remove('kind'), 'kind'),
      'a title past 60': ({...good, 'title': 'x' * 61}, 'title'),
      'an empty title': ({...good, 'title': '  \u0007 '}, 'title'),
      'a body past 280': ({...good, 'body': 'x' * 281}, 'body'),
      'a body that is not text': ({...good, 'body': 3}, 'body'),
      'HTML in the body': ({...good, 'body': 'Read <a href="x">this</a>'}, 'markup'),
      'an entity in the title': ({...good, 'title': 'Fish &amp; chips'}, 'markup'),
      'an http link': ({...good, 'action': {'type': 'link', 'label': 'Read', 'url': 'http://example.org/x'}}, 'action'),
      'a link with a password': ({...good, 'action': {'type': 'link', 'label': 'Read', 'url': 'https://a:b@example.org'}}, 'action'),
      'a link with no address': ({...good, 'action': {'type': 'link', 'label': 'Read'}}, 'action'),
      'a label past 24': ({...good, 'action': {'type': 'update', 'label': 'x' * 25}}, 'action'),
      'an action no build knows': ({...good, 'action': {'type': 'install', 'label': 'Go'}}, 'action'),
      'an action that is not a map': ({...good, 'action': 'update'}, 'action'),
      'a version that is not one': ({...good, 'minVersion': 'latest'}, 'version'),
      'a channel no build knows': ({...good, 'channels': ['nightly']}, 'channels'),
      'an empty channel list': ({...good, 'channels': <String>[]}, 'channels'),
      'a generation as text': ({...good, 'generations': ['1']}, 'generations'),
      'a MoveOS as text': ({...good, 'moveos': '5'}, 'moveos'),
      'a date that is not one': ({...good, 'from': 'tomorrow'}, 'dates'),
      'until before from': ({...good, 'from': '2026-12-31', 'until': '2026-12-01'}, 'dates'),
      'untilVersion without fixedIn': ({...good}..remove('fixedIn'), 'repeat'),
      'fixedIn on a once notice': ({...good, 'repeat': 'once'}, 'repeat'),
      'a repeat no build knows': ({...good, 'repeat': 'daily'}, 'repeat'),
    };
    for (final MapEntry(key: name, value: (e, why)) in cases.entries) {
      test(name, () => expect(reason(e), why));
    }
  });

  test('hidden characters are taken out; a title is one line, a body keeps its breaks', () {
    final n = readNotice({
      ...good,
      'title': 'Up\u202Edate\u200B\nnow\u0000',
      'body': 'One.\r\n\n\n\nTwo\u2066.',
    }, 0).notice!;
    expect(n.title, 'Update now');
    expect(n.body, 'One.\n\nTwo.');
  });

  test('length counts characters, not bytes', () {
    expect(reason({...good, 'title': 'é' * 60}), isNull);
  });

  test('readNotices keeps the good, drops the rest by id and reason, and an id used twice', () {
    final r = readNotices([
      good,
      {...good, 'kind': 'promo', 'id': 'b'},
      {...good, 'title': 'Again'},
      'nonsense',
      {'id': 'Not An Id'},
    ]);
    expect(r.notices.map((n) => n.id), ['fix-0.6.1']);
    expect(r.dropped, [('b', 'kind'), ('fix-0.6.1', 'duplicate'), (null, 'shape'), (null, 'id')]);
  });

  group('the file', () {
    final base = <String, Object?>{'schema': 1, 'issued': 1, 'apps': []};

    test('a file with notices and links reads as schema 1: no build is turned away', () {
      final doc = parseCatalog(jsonEncode({
        ...base,
        'notices': [good],
        'links': {'youtube': 'https://www.youtube.com/@x', 'instagram': 'https://www.instagram.com/y'},
      }))!;
      expect(doc.schema, 1);
      expect(kCatalogMaxSchema, 1, reason: 'notices are a field older builds ignore, never a schema bump');
      expect(readNotices(doc.notices).notices, hasLength(1));
      expect(doc.links, {'youtube': 'https://www.youtube.com/@x', 'instagram': 'https://www.instagram.com/y'});
    });

    test('notices or links of the wrong shape cost nothing else in the file', () {
      final doc = parseCatalog(jsonEncode({...base, 'apps': [{'id': 'a'}], 'notices': 'soon', 'links': ['x']}))!;
      expect(doc.apps, hasLength(1));
      expect(doc.notices, isEmpty);
      expect(doc.links, isEmpty);
    });

    test('a link that is not https, or a name no build shows, is left out', () {
      expect(readLinks({'youtube': 'http://youtube.com/x', 'instagram': 'https://www.instagram.com/y', 'tiktok': 'https://t.example'}),
          {'instagram': 'https://www.instagram.com/y'});
      expect(readLinks(null), isEmpty);
    });

    test('a build before notices reads the same apps from a file with them', () {
      final apps = [{'id': 'a', 'name': 'A'}];
      final without = parseCatalog(jsonEncode({...base, 'apps': apps}))!;
      final withThem = parseCatalog(jsonEncode({...base, 'apps': apps, 'notices': [good, 'junk'], 'links': {'x': 1}}))!;
      expect(withThem.apps, without.apps);
      expect(withThem.themes, without.themes);
      expect(withThem.flagged, without.flagged);
    });

    test('the example notices in the test fixture all read', () {
      final doc = parseCatalog(File('test/fixtures/catalog/notices.json').readAsStringSync())!;
      final r = readNotices(doc.notices);
      expect(r.dropped, isEmpty);
      expect(r.notices.map((n) => n.kind).toSet(), kNoticeKinds.toSet(), reason: 'one example of each kind');
    });

    test('the build carries the project\'s two pages for when the catalogue names none', () {
      // Every place but the community: only the catalogue names that one.
      expect(kDefaultFollowLinks.keys.toSet(), kFollowLinkNames.toSet()..remove(kCommunityLink));
      expect(kFollowLinkNames.first, kCommunityLink, reason: 'the community comes first where it is named');
      expect(readLinks(kDefaultFollowLinks), kDefaultFollowLinks);
    });
  });

  group('show, ifFlagged and review', () {
    const base = <String, Object?>{'id': 'n', 'kind': 'info', 'title': 'T', 'body': 'B'};

    test('show: dash when absent; dash, phone or both; anything else drops the notice', () {
      final n = readNotice(base, 0).notice!;
      expect(n.show, 'dash');
      expect((n.onDash, n.onPhone), (true, false));
      expect(readNotice({...base, 'show': 'phone'}, 0).notice!.onDash, isFalse);
      final both = readNotice({...base, 'show': 'both'}, 0).notice!;
      expect((both.onDash, both.onPhone), (true, true));
      expect(reason({...base, 'show': 'watch'}), 'show');
      expect(reason({...base, 'show': 1}), 'show');
    });

    test('ifFlagged names a flagged id; review needs it', () {
      final n = readNotice({...base, 'ifFlagged': 's1mods', 'action': {'type': 'review', 'label': 'Review'}}, 0).notice!;
      expect(n.ifFlagged, 's1mods');
      expect(n.action!.type, 'review');
      expect(n.button!.type, 'review');
      expect(reason({...base, 'ifFlagged': 'Bad Id'}), 'ifFlagged');
      expect(reason({...base, 'action': {'type': 'review', 'label': 'Review'}}), 'action');
      expect(reason({...base, 'ifFlagged': 's1mods', 'action': {'type': 'review'}}), 'action', reason: 'its label is required');
    });

    test('a build before review drops the whole notice, as it drops any action it does not know', () {
      // What 0.6.0-beta.6 reads: update and link only.
      expect(reason({...base, 'action': {'type': 'uninstall', 'label': 'Go'}}), 'action');
    });

    test('OpenDash versions as build numbers', () {
      expect(openDashBuildOf('0.6.0-beta.7'), 59957);
      expect(openDashBuildOf('0.6.0-beta.6'), 59956);
      expect(openDashBuildOf('0.6.0'), 60000);
      expect(openDashBuildOf('0.3.0-alpha.1'), 29902);
      expect(openDashBuildOf('0.6.0-rc.1'), isNull);
    });

    test('the author rules: a phone notice or an ifFlagged one keeps old builds off by minVersion', () {
      List<String> check(Map<String, Object?> e) => noticeAuthorProblems([e]);
      expect(check(base), isEmpty);
      expect(check({...base, 'show': 'both'}), isEmpty);
      expect(check({...base, 'show': 'phone'}).single, contains('"minVersion": "$kFirstNoticeShowVersion"'));
      expect(check({...base, 'show': 'phone', 'minVersion': '0.6.0-beta.6'}), hasLength(1));
      expect(check({...base, 'show': 'phone', 'minVersion': kFirstNoticeShowVersion}), isEmpty);
      expect(check({...base, 'show': 'phone', 'minVersion': '0.7.0'}), isEmpty);
      expect(check({...base, 'ifFlagged': 's1mods'}), hasLength(1));
      expect(check({...base, 'ifFlagged': 's1mods', 'minVersion': '0.6.0'}), isEmpty);
      expect(check({...base, 'ifFlagged': 's1mods', 'action': {'type': 'review', 'label': 'Review'}}), isEmpty);
    });
  });
}
