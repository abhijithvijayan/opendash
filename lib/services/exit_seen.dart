import '../state/outside_apps.dart' show isStockPackage;
import 'analytics_logger.dart';
import 'prefs_service.dart';
import 'recovery_service.dart';
import 'trusted_clock.dart';

/// One kill of an OpenDash process the system log recorded.
class SeenKill {
  const SeenKill({required this.at, required this.who, required this.by, this.adj, this.freedMb, this.reason, this.stopped});

  /// The log's own time, in seconds since the epoch.
  final double at;

  /// `opendash`, `helper`, or either with its process (`opendash:remote`).
  final String who;

  /// `lmk` (the low-memory killer) or `am_kill` (Android's own decision).
  final String by;
  final int? adj;
  final int? freedMb;
  final String? reason;

  /// For a force-stop (`reason` `stop`), whose package was stopped: `own`
  /// (OpenDash or one of its parts), `stock` or `other`; never the name.
  /// Android also kills a process that loaded the stopped package's code.
  final String? stopped;
}

/// Why OpenDash or its helper stopped while nobody was looking: the memory
/// killer's lines in the system log, read once at each start through the
/// diagnostics service. Android 10 keeps no exit record of its own (11 and
/// later do, `ExitReasons.kt`), and neither records the helper's. A Gen 3
/// lost both to a rider's app eating memory (2026-12-13/14) and only the
/// gap in the log said so.
class ExitSeen {
  static const command = RecoveryService.killLogCommand;
  static const _own = 'in.abhijithvijayan.opendash';

  static final _line = RegExp(r'^\s*(\d+\.\d+)\s+\d+\s+\d+\s+\w\s+(\S+?)\s*:\s*(.*)$');
  static final _lmk = RegExp(r"Kill '([^']+)' \(\d+\), uid \d+, oom(?:_score)?_adj (-?\d+) to free (\d+)kB");
  static final _amKill = RegExp(r'^\[\d+,\d+,([^,]+),(-?\d+),([^\]]*)\]');

  static String? _who(String process) {
    if (process == '$_own.helper' || process.startsWith('$_own.helper:')) return 'helper${process.substring('$_own.helper'.length)}';
    if (process == _own || process.startsWith('$_own:')) return 'opendash${process.substring(_own.length)}';
    return null;
  }

  static String stoppedKind(String package) {
    if (package == _own || package.startsWith('$_own.')) return 'own';
    return isStockPackage(package) ? 'stock' : 'other';
  }

  static List<SeenKill> parse(String text, {required double after}) {
    final out = <SeenKill>[];
    for (final raw in text.split('\n')) {
      final m = _line.firstMatch(raw);
      if (m == null) continue;
      final at = double.tryParse(m.group(1)!);
      if (at == null || at <= after) continue;
      final tag = m.group(2)!;
      final msg = m.group(3)!;
      if (tag == 'lowmemorykiller' || tag == 'lmkd') {
        final k = _lmk.firstMatch(msg);
        final who = k == null ? null : _who(k.group(1)!);
        if (who == null) continue;
        out.add(SeenKill(at: at, who: who, by: 'lmk', adj: int.parse(k!.group(2)!), freedMb: int.parse(k.group(3)!) ~/ 1024));
      } else if (tag == 'am_kill') {
        final k = _amKill.firstMatch(msg);
        final who = k == null ? null : _who(k.group(1)!);
        if (who == null) continue;
        final words = k!.group(3)!.split(' ');
        out.add(SeenKill(
          at: at,
          who: who,
          by: 'am_kill',
          adj: int.parse(k.group(2)!),
          reason: words.first,
          stopped: words.first == 'stop' && words.length > 1 ? stoppedKind(words[1]) : null,
        ));
      }
    }
    return out;
  }

  /// Logs the kills since the last read (`app.killed`), once each.
  static Future<void> logNew() async {
    if (recoveryService.executeAbsent) return;
    final text = await recoveryService.readKillLog();
    if (text == null) return;
    final after = PrefsService.getInt(PrefsKeys.exitSeenAt, 0) / 1000;
    final kills = parse(text, after: after);
    final now = TrustedClock.trusted ? TrustedClock.now().millisecondsSinceEpoch / 1000 : null;
    for (final k in kills) {
      logEvent('app', 'killed', {
        'who': k.who,
        'by': k.by,
        'adj': k.adj,
        'freed_mb': k.freedMb,
        'reason': k.reason,
        if (k.stopped != null) 'stopped': k.stopped,
        'ago_s': now == null ? null : (now - k.at).round(),
      });
    }
    if (kills.isNotEmpty) await PrefsService.setInt(PrefsKeys.exitSeenAt, (kills.last.at * 1000).round());
  }
}
