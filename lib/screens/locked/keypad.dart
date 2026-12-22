import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/services.dart';

import '../../services/analytics_logger.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../themes/engine/theme_api.dart' show LockStyle, KeyShape;
import '../../themes/engine/wallpaper_glass.dart';

/// 3x4 keypad of 112px round keys. Keys press in and darken like a physical
/// safe keypad. One key at a time: a tap within [debounce] of the last one,
/// or while a finger is down on another key, is dropped (seen once: one
/// press registered as two digits 1 ms apart and cost a passcode attempt).
class Keypad extends StatefulWidget {
  const Keypad({
    super.key,
    required this.onDigit,
    required this.onDelete,
    this.onClear,
    this.enabled = true,
    this.style = const LockStyle(),
    this.wallpaper = false,
    this.wallpaperGlassStrengths = const {},
  });

  final ValueChanged<int> onDigit;
  final VoidCallback onDelete;

  /// Holding the delete key: the whole entry goes.
  final VoidCallback? onClear;
  final bool enabled;

  /// The theme's look for the keys. Same keys, same rules, same timing.
  final LockStyle style;
  final bool wallpaper;
  final Map<String, double> wallpaperGlassStrengths;

  static const keySize = 112.0;
  static const columnGap = 20.0;
  static const rowGap = 16.0;
  static const width = keySize * 3 + columnGap * 2;
  static const height = keySize * 4 + rowGap * 3;
  static const debounce = Duration(milliseconds: 50);

  @override
  State<Keypad> createState() => _KeypadState();
}

class _KeypadState extends State<Keypad> {
  static const _delete = -1;
  final Set<int> _down = {};
  final Map<int, Duration> _pressedAt = {};
  Duration? _lastAccepted;

  // TODO(keypad-press-twice): the first log showed short presses that slid 13 to 37 px, all on
  // the passcode gate; keys now count on lift. Check the next logs: ui.keypad_no_digit should be rare and only
  // with a large moved_px. Why the gate lost taps the lock screen kept is not known.
  // A press that lit a key and entered nothing: a key often had to be
  // pressed twice even after it was seen to glow. A key
  // lights on finger-down and enters on a completed tap, so a press that
  // slides, is held, or loses to another gesture lights it for nothing.
  // Each such press is logged with how it ended, how long it was held and
  // how far the finger moved: never which key, which would give the
  // passcode away.
  final Map<int, Offset> _downAt = {};
  final Map<int, double> _moved = {};
  final Set<int> _tapped = {};

  void _pressBegan(int id, PointerDownEvent e) {
    _pressedAt[id] = e.timeStamp;
    _downAt[id] = e.position;
    _moved[id] = 0;
    _tapped.remove(id);
  }

  void _pressMoved(int id, PointerMoveEvent e) {
    final from = _downAt[id];
    if (from == null) return;
    final d = (e.position - from).distance;
    if (d > (_moved[id] ?? 0)) _moved[id] = d;
  }

  /// After the gesture arena has had its say on this pointer.
  void _pressEnded(int id, PointerEvent e, String end) {
    final began = _pressedAt[id];
    final moved = _moved[id] ?? 0;
    _downAt.remove(id);
    Future.microtask(() {
      if (!mounted || _tapped.remove(id)) return;
      _noDigit(id, end, began == null ? null : e.timeStamp - began, moved);
    });
  }

  void _noDigit(int id, String end, Duration? held, double moved) {
    logEvent('ui', 'keypad_no_digit', {
      'key': id == _delete ? 'delete' : 'digit',
      'end': end,
      'held_ms': held?.inMilliseconds,
      // Physical pixels: the keypad is drawn scaled, the finger is not.
      'moved_px': moved.round(),
      'enabled': widget.enabled,
      'others_down': _down.where((k) => k != id).length,
    });
  }

  @override
  void dispose() {
    // The keypad went away under a finger (the screen changed mid-press).
    for (final id in _downAt.keys.toList()) {
      _noDigit(id, 'keypad_gone', null, _moved[id] ?? 0);
    }
    super.dispose();
  }

  /// Compares pointer-down event timestamps. Equal stamps are one input
  /// packet, i.e. overlapping fingers, which the multi-touch check covers.
  bool _accept(int key) {
    if (_down.any((k) => k != key)) {
      logEvent('ui', 'keypad_debounce_drop', {'reason': 'multi_touch'});
      return false;
    }
    final at = _pressedAt[key];
    final last = _lastAccepted;
    if (at != null && last != null) {
      final gap = at - last;
      if (gap > Duration.zero && gap < Keypad.debounce) {
        logEvent('ui', 'keypad_debounce_drop', {
          'reason': 'debounce',
          'gap_us': gap.inMicroseconds,
        });
        return false;
      }
    }
    if (at != null) _lastAccepted = at;
    return true;
  }

  // A press the debounce drops has its own event.
  void _activate(int id, VoidCallback action) {
    _tapped.add(id);
    if (_accept(id)) action();
  }

  Widget _key(
    int id, {
    required VoidCallback onTap,
    required Widget child,
    required String wallpaperKey,
    bool flat = false,
    VoidCallback? onHold,
  }) => Listener(
    onPointerDown: (e) => _pressBegan(id, e),
    onPointerMove: (e) => _pressMoved(id, e),
    onPointerUp: (e) => _pressEnded(id, e, 'up'),
    onPointerCancel: (e) => _pressEnded(id, e, 'cancel'),
    child: _Key(
      enabled: widget.enabled,
      flat: flat,
      square: widget.style.keyShape == KeyShape.square,
      accent: widget.style.accent?.of(DashColors.current),
      wallpaper: widget.wallpaper,
      glassStrength: widget.wallpaperGlassStrengths[wallpaperKey] ?? 0,
      onDown: (down) => down ? _down.add(id) : _down.remove(id),
      onTap: () => _activate(id, onTap),
      onHold: onHold == null ? null : () => _activate(id, onHold),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    const keySize = Keypad.keySize;
    const columnGap = Keypad.columnGap;
    const rowGap = Keypad.rowGap;
    final enabled = widget.enabled;
    Widget row(List<Widget> keys) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < keys.length; i++) ...[
          if (i > 0) const SizedBox(width: columnGap),
          keys[i],
        ],
      ],
    );

    final family = widget.style.fontFamily;
    final baseDigitStyle = family == null
        ? DashText.value(48)
        : DashText.value(56).copyWith(
            fontFamily: family,
            fontVariations: const [],
            fontWeight: FontWeight.w600,
          );
    final digitStyle = widget.wallpaper
        ? baseDigitStyle.copyWith(
            shadows: [
              Shadow(
                color: DashColors.ink.withValues(alpha: 0.9),
                blurRadius: 4,
              ),
            ],
          )
        : baseDigitStyle;
    String cellForDigit(int digit) => switch (digit) {
      1 || 2 || 3 => 'keypad-0-${digit - 1}',
      4 || 5 || 6 => 'keypad-1-${digit - 4}',
      7 || 8 || 9 => 'keypad-2-${digit - 7}',
      0 => 'keypad-3-1',
      _ => throw ArgumentError.value(digit, 'digit'),
    };
    Widget digit(int d) => _key(
      d,
      onTap: () => widget.onDigit(d),
      wallpaperKey: cellForDigit(d),
      child: Text('$d', style: digitStyle),
    );

    return AnimatedOpacity(
      opacity: enabled ? 1 : 0.3,
      duration: DashMotion.normal,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row([digit(1), digit(2), digit(3)]),
            const SizedBox(height: rowGap),
            row([digit(4), digit(5), digit(6)]),
            const SizedBox(height: rowGap),
            row([digit(7), digit(8), digit(9)]),
            const SizedBox(height: rowGap),
            row([
              const SizedBox(width: keySize, height: keySize),
              digit(0),
              _key(
                _delete,
                onTap: widget.onDelete,
                onHold: widget.onClear,
                wallpaperKey: 'keypad-3-2',
                flat: true,
                child: Icon(
                  Icons.backspace_outlined,
                  size: 36,
                  color: DashColors.ash,
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

class _Key extends StatefulWidget {
  const _Key({
    required this.child,
    required this.onTap,
    required this.onDown,
    required this.enabled,
    this.onHold,
    this.flat = false,
    this.square = false,
    this.accent,
    this.wallpaper = false,
    this.glassStrength = 0,
  });
  final Widget child;
  final VoidCallback onTap;

  /// Held for [kLongPressTimeout] on the key: this, and no tap on lift.
  final VoidCallback? onHold;
  final ValueChanged<bool> onDown;
  final bool enabled;
  final bool flat;
  final bool square;

  /// A pressed key's edge (`LockStyle.accent`); null keeps the slate one.
  final Color? accent;
  final bool wallpaper;
  final double glassStrength;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  bool _down = false;
  Timer? _hold;
  bool _held = false;

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  void _release() {
    _hold?.cancel();
    _pointer = null;
    _set(false);
  }

  void _set(bool down) {
    widget.onDown(down);
    if (_down != down) setState(() => _down = down);
  }

  /// How far past its edge a finger may drift and still be on the key.
  static const slack = 16.0;

  int? _pointer;

  bool _on(Offset local) =>
      local.dx >= -slack &&
      local.dy >= -slack &&
      local.dx <= Keypad.keySize + slack &&
      local.dy <= Keypad.keySize + slack;

  // A key is a button, not a tap gesture: it counts when the finger lifts
  // on it. As a tap it lost presses that slid a little or that another
  // gesture claimed. In one log three of fifteen presses on the passcode
  // gate lit the key and entered nothing, each held 53 to 93 ms and moved
  // 13 to 37 px. Sliding off the
  // key before lifting still takes the press back.
  @override
  Widget build(BuildContext context) {
    final radius = widget.square ? 4.0 : Keypad.keySize / 2;
    final face = AnimatedContainer(
      duration: DashMotion.fast,
      width: Keypad.keySize,
      height: Keypad.keySize,
      decoration: widget.wallpaper
          ? BoxDecoration(
              shape: widget.square ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: widget.square ? BorderRadius.circular(4) : null,
              color: _down
                  ? DashColors.slate.withValues(alpha: 0.26)
                  : Colors.transparent,
              border: widget.flat
                  ? null
                  : Border.all(
                      color:
                          (_down
                                  ? widget.accent ?? DashColors.ash
                                  : DashColors.slate)
                              .withValues(alpha: 0.72),
                      width: 1.5,
                    ),
            )
          : widget.square
          ? BoxDecoration(
              shape: BoxShape.rectangle,
              borderRadius: BorderRadius.circular(4),
              color: widget.flat
                  ? (_down
                        ? DashColors.slate.withValues(alpha: 0.5)
                        : Colors.transparent)
                  : (_down ? DashColors.slate : DashColors.inkLift),
              border: widget.flat
                  ? null
                  : Border.all(
                      color: _down
                          ? widget.accent ?? DashColors.ash
                          : DashColors.slate,
                      width: 2,
                    ),
            )
          : BoxDecoration(
              shape: BoxShape.circle,
              color: widget.flat
                  ? (_down
                        ? DashColors.slate.withValues(alpha: 0.5)
                        : Colors.transparent)
                  // A touch of slate keeps the key visible on the light theme.
                  : (_down
                        ? DashColors.slate.withValues(alpha: 0.9)
                        : Color.lerp(
                            DashColors.inkLift,
                            DashColors.slate,
                            0.35,
                          )!),
              border: widget.flat
                  ? null
                  : Border.all(
                      color: DashColors.slate.withValues(
                        alpha: _down ? 1 : 0.9,
                      ),
                      width: 1.5,
                    ),
            ),
      child: Center(child: widget.child),
    );
    final faceWithGlass = widget.wallpaper && widget.glassStrength > 0
        ? WallpaperGlass(
            tint: DashColors.ink,
            strength: widget.glassStrength,
            radius: radius,
            child: face,
          )
        : face;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (_pointer != null) return;
        _pointer = e.pointer;
        _held = false;
        _set(true);
        if (widget.onHold != null) {
          _hold = Timer(kLongPressTimeout, () {
            if (!mounted || _pointer == null || !widget.enabled) return;
            _held = true;
            HapticFeedback.mediumImpact();
            widget.onHold?.call();
          });
        }
      },
      onPointerMove: (e) {
        if (!mounted || e.pointer != _pointer || _on(e.localPosition)) return;
        _release();
      },
      // A finger that lifts after the keypad has gone enters nothing.
      onPointerUp: (e) {
        if (!mounted || e.pointer != _pointer) return;
        _release();
        if (_held) return;
        HapticFeedback.lightImpact();
        widget.onTap();
      },
      onPointerCancel: (e) {
        if (!mounted || e.pointer != _pointer) return;
        _release();
      },
      child: AnimatedScale(
        scale: _down ? 0.94 : 1,
        duration: DashMotion.fast,
        child: faceWithGlass,
      ),
    );
  }
}

/// Six PIN slots. Shakes and flashes red on failure, flashes mint on success.
class PinDots extends StatefulWidget {
  const PinDots({
    super.key,
    required this.filled,
    required this.shakeTrigger,
    required this.color,
    this.slanted = false,
    this.backing = 0,
    this.solid = false,
    this.halo,
  });

  final int filled;

  /// Over a picture: each dot's own round glass at this strength (0: none),
  /// and a halo in [halo] around each.
  final double backing;
  final Color? halo;

  /// Each dot's round is the ink, solid ([PackCore.solid]): the dots are in
  /// the fault red over a picture no glass holds them on.
  final bool solid;

  /// Slanted slots in place of round dots (`LockStyle.slantedSlots`).
  final bool slanted;

  /// Any change to this value replays the shake.
  final int shakeTrigger;
  final Color color;

  static const count = 6;

  @override
  State<PinDots> createState() => _PinDotsState();
}

class _PinDotsState extends State<PinDots> with SingleTickerProviderStateMixin {
  bool get _backs => widget.backing > 0 || widget.solid;

  Widget _backed(Widget dot) => !_backs
      ? dot
      : SizedBox(
          width: (widget.slanted ? 40 : 24) + 16,
          height: 40,
          child: widget.solid
              ? DecoratedBox(
                  key: const ValueKey('pin-dot-solid'),
                  decoration: BoxDecoration(
                    color: (widget.halo ?? DashColors.ink).withValues(alpha: 1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Center(child: dot),
                )
              : WallpaperGlass(
            tint: widget.halo ?? DashColors.ink,
            strength: widget.backing,
            radius: 20,
            child: Center(child: dot),
          ),
        );

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void didUpdateWidget(PinDots old) {
    super.didUpdateWidget(old);
    if (old.shakeTrigger != widget.shakeTrigger) _shake.forward(from: 0);
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _shake,
      builder: (context, child) {
        final t = _shake.value;
        final dx = math.sin(t * math.pi * 3) * 14 * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < PinDots.count; i++) ...[
            if (i > 0) SizedBox(width: (widget.slanted ? 20 : 36) - (_backs ? 16 : 0)),
            _backed(AnimatedContainer(
              transform: widget.slanted ? Matrix4.skewX(-0.3) : null,
              transformAlignment: Alignment.center,
              duration: DashMotion.fast,
              width: widget.slanted ? 40 : 24,
              height: 24,
              decoration: BoxDecoration(
                // A round dot is a 24 px box rounded by half, not a circle
                // shape: a theme change eases slot to dot, and a circle
                // cannot take a radius on the way.
                borderRadius: BorderRadius.circular(widget.slanted ? 4 : 12),
                color: i < widget.filled ? widget.color : Colors.transparent,
                // Empty slots in ash, not slate: on the light lock screen
                // slate all but vanished, and they say how many digits to type.
                border: Border.all(
                  color: i < widget.filled ? widget.color : DashColors.ash,
                  width: 2,
                ),
                boxShadow: [
                  if (widget.halo case final h?)
                    BoxShadow(color: h.withValues(alpha: 0.75), blurRadius: 4, spreadRadius: 2),
                  if (i < widget.filled)
                    BoxShadow(
                      color: widget.color.withValues(alpha: 0.45),
                      blurRadius: 10,
                    ),
                ],
              ),
            )),
          ],
        ],
      ),
    );
  }
}
