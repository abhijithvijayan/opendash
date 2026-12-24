import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/exit_seen.dart';

/// The memory killer's own lines about OpenDash and its helper, read from
/// the system log at the next start: Android 10 keeps no exit record.
void main() {
  const log = '''
--------- beginning of main
  1797239000.100   612   612 I lowmemorykiller: Kill 'in.abhijithvijayan.opendash' (4321), uid 10123, oom_adj 0 to free 412340kB
  1797239000.200   612   612 I lowmemorykiller: Kill 'in.abhijithvijayan.opendash.helper' (4400), uid 10124, oom_score_adj 200 to free 60000kB rss, 0kB swap; reason: low watermark is breached
  1797239000.300   900   950 I am_kill : [0,4500,in.abhijithvijayan.opendash:remote,900,empty #17]
  1797239000.400   900   950 I ActivityManager: Start proc 5000:in.abhijithvijayan.opendash/u0a123 for activity
  1797239000.500   612   612 I lowmemorykiller: Kill 'app.intra' (4600), uid 10200, oom_adj 0 to free 900000kB
  1797238000.000   612   612 I lowmemorykiller: Kill 'in.abhijithvijayan.opendash' (1000), uid 10123, oom_adj 0 to free 1kB
  garbage line in.abhijithvijayan.opendash
''';

  test('the kills of OpenDash and its helper since the last read, nothing else', () {
    final kills = ExitSeen.parse(log, after: 1797238500.0);
    expect(kills.map((k) => (k.who, k.by, k.adj)).toList(), [
      ('opendash', 'lmk', 0),
      ('helper', 'lmk', 200),
      ('opendash:remote', 'am_kill', 900),
    ]);
    expect(kills.first.freedMb, 402);
    expect(kills[2].reason, 'empty');
    expect(kills.last.at, 1797239000.3);
  });

  test('a force-stop says whose package was stopped, never its name', () {
    const stops = '''
  1797239001.000   900   950 I am_kill : [0,4500,in.abhijithvijayan.opendash,0,stop com.olaelectric.hmiclient due to from pid 4500]
  1797239002.000   900   950 I am_kill : [0,4501,in.abhijithvijayan.opendash,0,stop in.abhijithvijayan.opendash due to from pid 900]
  1797239003.000   900   950 I am_kill : [0,4502,in.abhijithvijayan.opendash,0,stop org.example.app]
  1797239004.000   900   950 I am_kill : [0,4503,in.abhijithvijayan.opendash,0,stop com.android.hmiserverapp]
''';
    final kills = ExitSeen.parse(stops, after: 0);
    expect(kills.map((k) => (k.reason, k.stopped)).toList(), [
      ('stop', 'stock'),
      ('stop', 'own'),
      ('stop', 'other'),
      ('stop', 'stock'),
    ]);
    expect(ExitSeen.parse(log, after: 0).every((k) => k.stopped == null), isTrue);
    expect(ExitSeen.stoppedKind('in.abhijithvijayan.opendash.link'), 'own');
    expect(ExitSeen.stoppedKind('in.abhijithvijayan.opendashx'), 'other');
  });

  test('an empty or refused read is no kills', () {
    expect(ExitSeen.parse('', after: 0), isEmpty);
  });

  test('the command is a fixed read of the log, nothing else', () {
    expect(ExitSeen.command, startsWith('logcat -d '));
    expect(ExitSeen.command, isNot(contains(';')));
    expect(ExitSeen.command, isNot(contains('|')));
  });
}
