import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/emergency_sos.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/touch_watch.dart';
import 'package:opendash/services/platform_service.dart' show HelperInstall;
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/engine/theme_api.dart' show ChromeStyle;
import 'package:opendash/widgets/overlays/toast_overlay.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import '../conformance/support.dart';

/// 2026-12-06: a message is one line in its capsule, always. Every toast
/// OpenDash shows, read from the source where it is written, fits on one
/// line at the riding floor in the status strip's free width (parked, with
/// Apps and Settings in the right group and nothing lit on the left; both
/// panels draw the same 1280 design pixels). A message built at run time is
/// measured with the longest value it is likely to carry.
void main() {
  setUpAll(loadDashFonts);

  // 1280 - 96 (the right turn arrow) - 5 x 64 (Apps, Settings, signal,
  // Wi-Fi, Bluetooth) - 4 - (128 + 16).
  const slot = 1280 - 96 - 5 * 64 - 4 - (128 + 16);
  final room = MessageCapsule.textRoom(slot.toDouble(), height: StatusBar.capsuleHeight, floor: DashType.ridingValue);

  /// What a value put into a message is at its longest.
  String longest(String expr) {
    final e = expr.toLowerCase();
    if (RegExp(r'(mb|count|seconds|percent|limit|left|soc|level|phones|unread|strength|\bn\b|number|%)').hasMatch(e)) return '1024';
    if (e.contains('version')) return '0.10.12-beta.12';
    return 'YouTube Music';
  }

  final literal = RegExp("'((?:[^'\\\\]|\\\\.)*)'|\"((?:[^\"\\\\]|\\\\.)*)\"");
  final call = RegExp(r'(?:\btoasts?\.show|toastProvider\.notifier\)\s*\.show|\btoast|\b_toast)\(');

  List<(String, String)> messages() {
    final out = <(String, String)>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final m in call.allMatches(s)) {
        var j = m.end;
        var depth = 0;
        while (j < s.length) {
          final ch = s[j];
          if (ch == "'" || ch == '"') {
            j++;
            while (s[j] != ch) {
              if (s[j] == r'\') j++;
              j++;
            }
          } else if ('([{'.contains(ch)) {
            depth++;
          } else if (')]}'.contains(ch)) {
            if (depth == 0) break;
            depth--;
          } else if (ch == ',' && depth == 0) {
            break;
          }
          j++;
        }
        final arg = s.substring(m.end, j);
        final parts = [for (final l in literal.allMatches(arg)) l.group(1) ?? l.group(2)!];
        if (parts.isEmpty) continue;
        final texts = arg.contains('?') && arg.contains(':') ? parts : [parts.join()];
        for (final t in texts) {
          final shown = t
              .replaceAllMapped(RegExp(r'\$\{([^}]*)\}'), (x) => longest(x.group(1)!))
              .replaceAllMapped(RegExp(r'\$(\w+)'), (x) => longest(x.group(1)!))
              .replaceAll(r"\'", "'");
          if (shown.trim().length < 3) continue;
          out.add((shown, f.path));
        }
      }
    }
    return out.toList();
  }

  // Messages that do not come from a literal at the call: constants, and
  // what core builds for the strip itself.
  List<(String, String)> built() => [
        for (final m in [
          RidingSettingsNotifier.standBypassIgnoredMessage,
          RidingSettingsNotifier.vacationChargerMessage,
          EmergencySosNotifier.sosFailed,
          EmergencySosNotifier.sosAlerted,
          EmergencySosNotifier.safeAlerted,
          untrustedDataMessage,
          LockingNotifier.mayStillLockMessage,
          for (final r in HelperInstall.values) ?AccessNotifier.helperInstallToast(r, 'Install helper'),
          for (final r in ['disabled', 'uninstalled', 'other']) StockMissing.text(r),
          "Touch isn't working. Try restarting the scooter",
          "Touch isn't working. Lock, or restart",
          for (final l in TouchLoss.values) ToastOverlay.touchLostMessage(l),
          // Two-part messages: the headline and the detail each on one
          // line, so the card never cuts a word of either.
          'Restarting in 60 s',
          ToastOverlay.memoryRestartDetail,
          'Locking in 60 s',
          ToastOverlay.idleLockDetail,
          'Not locked',
          ToastOverlay.standUpDetail,
          'Memory low',
          'Breezy Weather is using 1.2 GB. Close it in Apps',
        ])
          (m, 'built'),
      ];

  test('every toast fits one line in the strip', () {
    final all = [...messages(), ...built()];
    expect(all.length, greaterThan(100), reason: 'the scan finds the toasts');
    final style = MessageCapsule.textStyle(DashType.ridingValue, const Color(0xFFFFFFFF), const ChromeStyle());
    final long = [
      for (final (m, f) in all)
        if ((TextPainter(text: TextSpan(text: m, style: style), textDirection: TextDirection.ltr)..layout()).width case final w when w > room) '${w.round()} > ${room.round()}: "$m" ($f)',
    ];
    expect(long, isEmpty, reason: long.join('\n'));
  });
}
