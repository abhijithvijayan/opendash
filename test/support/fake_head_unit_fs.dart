import 'dart:convert';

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

  /// What [run] answers: null for a command that failed.
  String? run(String cmd) {
    sent.add(cmd);
    var a = cmd.split(' ');
    if (a.first == 'toybox') {
      if (!canLock && (a[1] == 'chattr' || a[1] == 'lsattr')) return null;
      a = a.sublist(1);
    }
    switch (a.first) {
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
        final noClobber = a[1].contains('n');
        if (!files.containsKey(a[2])) return null;
        if (noClobber && files.containsKey(a[3])) return '';
        if (locked.contains(a[3])) return null;
        files[a[3]] = files[a[2]]!;
        return '';
      case 'chmod':
        return files.containsKey(a[2]) ? '' : null;
      case 'mv':
        if (!files.containsKey(a[1]) || locked.contains(a[1]) || locked.contains(a[2])) return null;
        files[a[2]] = files.remove(a[1])!;
        return '';
      case 'rm':
        if (!files.containsKey(a[1]) || locked.contains(a[1])) return null;
        files.remove(a[1]);
        return '';
      case 'sh':
        final m = RegExp(r'^sh -c echo\$\{IFS\}([A-Za-z0-9+/=]+)\|base64\$\{IFS\}-d>(\S+)$').firstMatch(cmd);
        if (m == null || locked.contains(m[2])) return null;
        files[m[2]!] = utf8.decode(base64.decode(m[1]!));
        return '';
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
