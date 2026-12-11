import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/state/scooter_capabilities.dart';
import 'package:opendash/state/whats_new.dart';

import '../helpers/stock.dart';

void main() {
  test('versions compare by number, and a beta comes before its release', () {
    expect(compareVersions('0.4.0-beta.1', '0.3.9'), greaterThan(0));
    expect(compareVersions('0.3.10', '0.3.9'), greaterThan(0));
    expect(compareVersions('0.4.0', '0.4.0-beta.2'), greaterThan(0));
    expect(compareVersions('0.4.0-beta.10', '0.4.0-beta.2'), greaterThan(0));
    expect(compareVersions('0.4.0-beta.1', '0.4.0-beta.1'), 0);
    expect(compareVersions('0', '0.3.9'), lessThan(0));
    expect(compareVersions('1.0.0', '0.99.99'), greaterThan(0));
  });

  test('the notes for a version are the newest written for it or before it', () {
    expect(notesFor(appVersion)?.version, appVersion);
    expect(notesFor('0.0.1'), isNull);
    expect(notesFor('99.0.0')?.version, releaseNotes.keys.reduce((a, b) => compareVersions(a, b) > 0 ? a : b));
  });

  test('betas and stables share one order: a beta rider sees the notes of the beta they run, then the stable after', () {
    expect(compareVersions('0.4.0-beta.2', '0.4.0-beta.1'), greaterThan(0));
    expect(compareVersions('0.4.0-alpha.3', '0.4.0-beta.1'), lessThan(0));
    expect(compareVersions('0.4.1-beta.1', '0.4.0'), greaterThan(0));
    expect(notesFor('0.4.0')?.version, '0.4.0');
    expect(notesFor('0.4.1-beta.1')?.version, '0.4.0', reason: 'a later beta keeps the newest notes until it has its own');
    expect(notesFor('0.4.0-beta.2'), isNull, reason: 'notes for the stable are not shown on a beta before it');
  });

  test('each list is short enough for a 7-inch screen', () {
    for (final notes in releaseNotes.values) {
      expect(notes.items.length, inInclusiveRange(1, 7), reason: notes.version);
      for (final n in notes.items) {
        expect(n.text.length, lessThanOrEqualTo(90), reason: n.text);
      }
      expect({for (final n in notes.items) n.id}, hasLength(notes.items.length), reason: notes.version);
    }
  });

  // Riders read these, not developers (UX audit 2026-12-06, C4).
  test('the newest notes are in rider words: no developer jargon', () {
    final newest = releaseNotes.keys.reduce((a, b) => compareVersions(a, b) >= 0 ? a : b);
    final jargon = {
      'MoveOS': RegExp('moveos', caseSensitive: false),
      'regen': RegExp('regen', caseSensitive: false),
      'px': RegExp(r'\dpx\b|\bpx\b'),
      'Flutter': RegExp('flutter', caseSensitive: false),
      'HHMIS': RegExp('hhmis', caseSensitive: false),
      'CAN': RegExp(r'\bCAN\b'),
      'AIDL': RegExp('aidl', caseSensitive: false),
      'gRPC': RegExp('grpc', caseSensitive: false),
    };
    for (final n in releaseNotes[newest]!.items) {
      for (final MapEntry(key: word, value: re) in jargon.entries) {
        expect(re.hasMatch(n.text), isFalse, reason: '$newest "${n.text}" says $word');
      }
    }
  });

  // The tag says new, improved or fixed: the line does not say it again.
  test('every line has a kind, and its text does not repeat it', () {
    for (final notes in releaseNotes.values) {
      for (final n in notes.items) {
        expect(n.text, isNot(matches(RegExp(r'^(New|Improved|Fixed)\b', caseSensitive: false))), reason: n.text);
      }
    }
    final kinds = {for (final n in releaseNotes['0.4.0']!.items) n.id: n.kind};
    expect(kinds, {
      'themes': NoteKind.added,
      'trip': NoteKind.improved,
      'true-range': NoteKind.improved,
      'my-mode': NoteKind.improved,
      'connectivity': NoteKind.improved,
      'quick-controls': NoteKind.improved,
      'fixes': NoteKind.fixed,
    });
    expect({for (final k in NoteKind.values) k.word}, {'NEW', 'IMPROVED', 'FIXED'});
  });

  // A MoveOS 4 scooter has no DIY mode: the line, and its Show me, would lead nowhere.
  test('the My Mode line names DIY mode and is only for a scooter that has it', () {
    final n = releaseNotes['0.4.0']!.items.singleWhere((n) => n.id == 'my-mode');
    expect(n.needs, NoteNeed.customRide);
    expect(n.text, contains('DIY'));
    expect(n.showMe, ShowMe.customRide);
    expect([for (final n in releaseNotes['0.4.0']!.items) if (n.needs != null) n.id], ['my-mode']);
  });

  // MoveOS 4 has no low-battery deration to answer: the line would tell of nothing.
  test('the low-battery Got it line is only for a scooter that can send it', () {
    final notes = releaseNotes['0.5.0-beta.1']!;
    final n = notes.items.singleWhere((n) => n.id == 'low-battery-ack');
    expect(n.needs, NoteNeed.lowBatteryAck);
    List<String> ids(String build) =>
        [for (final l in linesFor(notes, const [], ScooterCapabilities(software: stockIdentity(build)))) l.id];
    expect(ids('gen1-moveos4-4.6.14'), isNot(contains('low-battery-ack')));
    for (final build in ['gen1-moveos5-5.0.2', 'gen2-moveos5-5.0.4', 'gen3-moveos5-7.1.30']) {
      expect(ids(build), contains('low-battery-ack'), reason: build);
    }
  });
}
