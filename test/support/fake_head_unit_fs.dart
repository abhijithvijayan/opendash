/// A head unit's files as the diagnostics service would change them: the
/// firmware block's commands run here, word for word, so a test checks what
/// the commands do, not which strings were sent.
class FakeHeadUnitFs {
  final files = <String, String>{};
  final locked = <String>{};
  final dirs = <String>{};
  final sent = <String>[];

  /// A head unit whose toybox has no chattr / lsattr.
  bool canLock = true;

  /// A head unit where the edit cannot be made.
  bool failSed = false;

  /// One where the edited copy cannot be put in place of the file.
  bool failMv = false;

  /// Ola's data aggregator: its process, null where there is none, and
  /// whether Android brings it back once stopped.
  int? aggregator;
  bool aggregatorBack = true;
  int aggregatorStops = 0;

  /// What [run] answers: null for a command that failed.
  String? run(String cmd) {
    sent.add(cmd);
    var a = cmd.split(' ');
    if (a.first == 'toybox') {
      if (!canLock && (a[1] == 'chattr' || a[1] == 'lsattr')) return null;
      a = a.sublist(1);
    }
    switch (a.first) {
      case 'pidof':
        return a[1] == 'com.olaelectric.dataaggregator' ? aggregator?.toString() : null;
      case 'kill':
        if (int.parse(a[1]) != aggregator) return null;
        aggregatorStops++;
        aggregator = aggregatorBack ? aggregator! + 100 : null;
        return '';
      case 'am':
        if (a[1] != 'startservice') return null;
        aggregator = 4000;
        return '';
      case 'cat':
        return files[a[1]];
      case 'ls':
        return files.containsKey(a[1]) ? a[1] : null;
      case 'lsattr':
        return files.containsKey(a[1]) ? '${locked.contains(a[1]) ? '----i' : '-----'}--A-E----e----- ${a[1]}' : null;
      case 'mkdir':
        dirs.add(a.last);
        return '';
      case 'touch':
        files.putIfAbsent(a[1], () => '');
        return '';
      case 'chattr':
        if (!files.containsKey(a[2])) return null;
        a[1] == '+i' ? locked.add(a[2]) : locked.remove(a[2]);
        return '';
      case 'cp':
        final noClobber = a[1].startsWith('-') && a[1].contains('n');
        final from = a[a.length - 2], to = a.last;
        if (!files.containsKey(from)) return null;
        if (noClobber && files.containsKey(to)) return '';
        if (locked.contains(to)) return null;
        files[to] = files[from]!;
        return '';
      case 'chmod':
        return files.containsKey(a[2]) ? '' : null;
      case 'mv':
        if (failMv || !files.containsKey(a[1]) || locked.contains(a[1]) || locked.contains(a[2])) return null;
        files[a[2]] = files.remove(a[1])!;
        return '';
      case 'rm':
        if (a[1] == '-f') {
          if (locked.contains(a[2])) return null;
          files.remove(a[2]);
          return '';
        }
        if (!files.containsKey(a[1]) || locked.contains(a[1])) return null;
        files.remove(a[1]);
        return '';
      case 'sed':
        // toybox sed -i -E -e <s///> -e <s///> file: the real ones were run
        // on Android 10 and 13 (2026-12-16).
        final f = a.last;
        if (failSed || a[1] != '-i' || a[2] != '-E' || !files.containsKey(f) || locked.contains(f)) return null;
        var text = files[f]!;
        for (var i = 3; i < a.length - 1; i += 2) {
          final m = RegExp(r'^s/(.+)/\\1([A-Za-z_0-9]+)/$').firstMatch(a[i + 1]);
          if (a[i] != '-e' || m == null) return null;
          text = text.split('\n').map((l) => l.replaceFirstMapped(RegExp(m[1]!), (x) => '${x[1]}${m[2]}')).join('\n');
        }
        files[f] = text;
        return '';
      case 'sh':
        // No scooter lets a shell write there (Gen 3 log, 2026-12-16).
        return null;
    }
    return null;
  }

  /// HOTA rewriting the file from a cloud config command: refused while
  /// locked, as `writeConfigsToFile` is (it catches the failure).
  bool cloudRewrite(String path, String text) {
    if (locked.contains(path)) return false;
    files[path] = text;
    return true;
  }
}
