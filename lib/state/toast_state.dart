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

/// One transient message at a time. A new toast replaces the current one.
class ToastNotifier extends Notifier<ToastData?> {
  static const defaultDuration = Duration(seconds: 3);
  static const logCap = 80;
  Timer? _timer;
  int _nextId = 0;
  bool _held = false;

  /// While something outranks every toast (the idle-lock countdown), the
  /// toast waits: its time starts when [hold] is let go.
  void hold(bool on) {
    if (on == _held) return;
    _held = on;
    _timer?.cancel();
    final current = state;
    if (!on && current != null) _timer = Timer(current.duration, dismiss);
  }

  @override
  ToastData? build() {
    ref.onDispose(() => _timer?.cancel());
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
      if (!_held) _timer = Timer(d, dismiss);
      return;
    }
    final text = logAs ?? message;
    logEvent('ui', 'toast', {'message': text.length > logCap ? text.substring(0, logCap) : text, 'type': type.name});
    _timer?.cancel();
    // Longer updates and recovery messages need more time to read.
    state = ToastData(id: _nextId++, message: message, type: type, duration: d);
    if (!_held) _timer = Timer(d, dismiss);
  }

  void dismiss() {
    _timer?.cancel();
    _timer = null;
    state = null;
  }
}
