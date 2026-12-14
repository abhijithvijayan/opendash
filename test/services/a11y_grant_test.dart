import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/recovery_service.dart';

/// The commands that switch OpenDash's accessibility services on, run by a
/// real shell against a stand-in `settings` that keeps the list in a file
/// and records every write.
void main() {
  late Directory dir;
  late File store;
  late File writes;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('a11y-grant');
    store = File('${dir.path}/enabled')..writeAsStringSync('');
    writes = File('${dir.path}/writes')..writeAsStringSync('');
    File('${dir.path}/settings')
      ..writeAsStringSync('''#!/bin/sh
# settings get|put|delete secure <key> [value]
case "\$1" in
  get) if [ "\$3" = enabled_accessibility_services ]; then v=\$(cat "${store.path}"); [ -z "\$v" ] && echo null || echo "\$v"; else echo 1; fi ;;
  put) if [ "\$3" = enabled_accessibility_services ]; then printf '%s' "\$4" > "${store.path}"; echo "\$4" >> "${writes.path}"; fi ;;
  delete) if [ "\$3" = enabled_accessibility_services ]; then printf '' > "${store.path}"; echo "<deleted>" >> "${writes.path}"; fi ;;
esac
''');
    File('${dir.path}/sleep').writeAsStringSync('#!/bin/sh\n');
    Process.runSync('chmod', ['+x', '${dir.path}/settings', '${dir.path}/sleep']);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  List<String> run(String access, String before) {
    store.writeAsStringSync(before);
    // As the diagnostics service runs it: split at spaces, no shell of its
    // own (hence the \${IFS} inside).
    final argv = RecoveryService.accessGrants[access]!.split(' ');
    final r = Process.runSync(argv.first, argv.sublist(1), environment: {'PATH': '${dir.path}:/usr/bin:/bin'});
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return writes.readAsLinesSync();
  }

  const helper = 'in.abhijithvijayan.opendash.helper/in.abhijithvijayan.opendash.helper.HelperService';
  const back = 'in.abhijithvijayan.opendash/in.abhijithvijayan.opendash.IslandBackService';
  const other = 'com.other/com.other.Service';

  test('off the list: added beside what is there', () {
    final w = run('helper', other);
    expect(store.readAsStringSync(), '$other:$helper');
    expect(w.last, '$other:$helper');
  });

  test('an empty list: ours alone', () {
    run('helper', '');
    expect(store.readAsStringSync(), helper);
  });

  // 2026-12-14, a Gen 3: the helper crashed under memory pressure. Android
  // keeps a crashed service on the list and shows it "Not working"; adding
  // it again changed nothing. Off, then on, as Settings does.
  test('on the list but crashed: taken off, then put back, others kept', () {
    final w = run('helper', '$other:$helper:$back');
    expect(w, hasLength(2));
    expect(w.first, '$other:$back', reason: 'a write without it first');
    expect(store.readAsStringSync().split(':'), unorderedEquals([other, back, helper]));
  });

  test('alone on the list: the list is emptied, then it comes back', () {
    final w = run('back', back);
    expect(w.first, '<deleted>');
    expect(store.readAsStringSync(), back);
  });

  test('the back service is handled the same way', () {
    final w = run('back', '$helper:$back');
    expect(w.first, helper);
    expect(store.readAsStringSync().split(':'), unorderedEquals([helper, back]));
  });
}
