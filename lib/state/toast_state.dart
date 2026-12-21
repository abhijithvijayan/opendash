import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../theme/colors.dart';

enum ToastType {
  info,
  success,
  warning,
  error;

  Color get color => switch (this) {
        ToastType.info => DashColors.ash,
        ToastType.success => DashColors.eco,
        ToastType.warning => DashColors.warning,
        ToastType.error => DashColors.critical,
      };
}

class ToastData {
  const ToastData({
    required this.id,
    required this.message,
    required this.type,
    required this.duration,
    this.detail,
  });

  final int id;
  final String message;

  /// A second part, what to do ("Touch to stay unlocked"), in sentence
  /// case: [message] is then the headline, the state, kept short. Shown
  /// quieter beside it on one line, or under it as a card when that does
  /// not fit (`MessageCapsule`).
  final String? detail;

  String get whole => detail == null ? message : '$message · $detail';
  final ToastType type;
  final Duration duration;
}

final toastProvider = NotifierProvider<ToastNotifier, ToastData?>(ToastNotifier.new);

/// One transient message at a time. A new toast replaces the current one,
/// except that a warning or an error is given [readTime] first: an info
/// arriving sooner waits behind it (only the latest one waits), so "Scooter
/// did not confirm the lock" is not wiped a second later by "Bluetooth
/// disconnected". No longer than that, because an info is often the answer
/// to a tap. A success, a warning or an error replaces it at once: "Scooter
/// locked" takes back the lock warning.
class ToastNotifier extends Notifier<ToastData?> {
  static const defaultDuration = Duration(seconds: 3);
  static const logCap = 80;

  /// How long a warning or an error stands before an info may take its slot.
  static const readTime = Duration(seconds: 2);
  Timer? _timer;
  Timer? _reading;
  int _nextId = 0;
  bool _held = false;
  ToastData? _waiting;

  /// While something outranks every toast (the idle-lock countdown), the
  /// toast waits: its time starts when [hold] is let go.
  void hold(bool on) {
    if (on == _held) return;
    _held = on;
    _timer?.cancel();
    _reading?.cancel();
    _reading = null;
    final current = state;
    // Called while a provider builds: the timers start again, the state is untouched.
    if (!on && current != null) _arm(current);
  }

  @override
  ToastData? build() {
    ref.onDispose(() {
      _timer?.cancel();
      _reading?.cancel();
    });
    return null;
  }

  /// [logAs] replaces the text in the analytics log when the message
  /// carries something personal (a network name).
  void show(String message, {ToastType type = ToastType.info, Duration? duration, String? logAs}) {
    final d = duration ?? (message.length > 72
        ? const Duration(seconds: 7)
        : message.length > 42
            ? const Duration(seconds: 5)
            : defaultDuration);
    // The same message again while it is still up (two "Charger connected
    // but not charging" in one second): keep it up, once.
    final current = state;
    if (current != null && current.message == message && current.type == type) {
      _timer?.cancel();
      if (!_held) _timer = Timer(d, _expire);
      return;
    }
    final text = logAs ?? message;
    final logged = text.length > logCap ? text.substring(0, logCap) : text;
    // Longer updates and recovery messages need more time to read.
    final toast = ToastData(id: _nextId++, message: message, type: type, duration: d);
    if (current != null && type == ToastType.info && (_reading != null || _held && _serious(current))) {
      logEvent('ui', 'toast', {'message': logged, 'type': type.name, 'waits': true});
      _waiting = toast;
      return;
    }
    logEvent('ui', 'toast', {'message': logged, 'type': type.name});
    _waiting = null;
    _put(toast);
  }

  static bool _serious(ToastData t) => t.type == ToastType.warning || t.type == ToastType.error;

  void _put(ToastData toast) {
    _timer?.cancel();
    _reading?.cancel();
    _reading = null;
    state = toast;
    _arm(toast);
  }

  void _arm(ToastData toast) {
    if (_held) return;
    _timer = Timer(toast.duration, _expire);
    if (_serious(toast) && toast.duration > readTime) {
      _reading = Timer(readTime, () {
        _reading = null;
        if (_waiting != null) _expire();
      });
    }
  }

  void _expire() {
    final next = _waiting;
    _waiting = null;
    if (next == null) {
      dismiss();
    } else {
      _put(next);
    }
  }

  void dismiss() {
    _timer?.cancel();
    _timer = null;
    _reading?.cancel();
    _reading = null;
    _waiting = null;
    state = null;
  }
}
