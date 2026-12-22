import 'package:flutter/widgets.dart';

import '../../services/analytics_logger.dart';

/// One finger's stroke from down to up, in design pixels: [along] the
/// swipe's axis (signed), [across] it, over [ms] by the events' own clock.
///
/// Read by distance and average speed, not by Flutter's fling velocity: on
/// the head unit a release almost never counted as a fling (2026-11-30, 13
/// sideways drags while riding, the 3 that turned the page were the 3 past
/// half the panel; most pulls on the strip opened nothing).
class SwipeRead {
  const SwipeRead(this.along, this.across, this.ms);

  final double along;
  final double across;
  final double ms;

  /// A flick: shorter than a drag has to be, but quick.
  static const flickDistance = 40.0;
  static const flickSpeed = 400.0;

  /// Less than this is a tap that wandered, not a try.
  static const minTravel = 12.0;

  double get speed => ms > 0 ? along.abs() / ms * 1000 : 0;

  /// Moved, and more along the axis than across it.
  bool get isStroke => along.abs() >= minTravel && along.abs() > across.abs();

  /// A stroke along the axis in [direction] (+1 or -1) of [distance] or
  /// more, or a flick that way.
  bool reaches(double distance, {required double direction}) =>
      isStroke && along * direction > 0 && (along.abs() >= distance || (along.abs() >= flickDistance && speed >= flickSpeed));
}

/// A vertical swipe: off an edge, the pull down for the quick controls and
/// the swipe up into Apps; on a surface, the swipe that puts it away. A
/// stroke that did not open or close is logged as `ui.swipe_attempt`.
class EdgeSwipe extends StatefulWidget {
  const EdgeSwipe({super.key, required this.target, required this.down, required this.onSwipe, this.accepts, this.claim = false, this.child});

  /// The `ui.swipe_attempt` target.
  final String target;

  /// Downward (the pull), else upward.
  final bool down;
  final VoidCallback onSwipe;

  /// Whether a stroke that started at this point is this gesture at all
  /// (a pull from the strip's right half only); one that is not is neither
  /// opened nor logged.
  final bool Function(Offset start)? accepts;
  final Widget? child;

  /// Off (an edge): it only listens, so taps and every other gesture under
  /// it are never taken. On (a surface put away by a swipe): it takes the
  /// vertical drags it wins, and only those count, so a list scrolled
  /// inside the surface scrolls and never closes it.
  final bool claim;

  /// How far, in design pixels, opens however slowly.
  static const distance = 96.0;

  @override
  State<EdgeSwipe> createState() => _EdgeSwipeState();
}

class _EdgeSwipeState extends State<EdgeSwipe> {
  int? _pointer;
  Offset _start = Offset.zero;
  Duration _startTime = Duration.zero;

  /// The stroke the last finger made, for a drag won in [EdgeSwipe.claim].
  SwipeRead? _read;

  void _up(PointerEvent e) {
    if (!mounted || e.pointer != _pointer) return;
    _pointer = null;
    final d = e.localPosition - _start;
    final read = SwipeRead(d.dy, d.dx, (e.timeStamp - _startTime).inMicroseconds / 1000);
    if (widget.claim) {
      // The drag's end follows the pointer's up.
      _read = read;
      return;
    }
    _decide(read);
  }

  void _decide(SwipeRead read) {
    if (!read.isStroke || !(widget.accepts?.call(_start) ?? true)) return;
    if (read.reaches(EdgeSwipe.distance, direction: widget.down ? 1 : -1)) {
      widget.onSwipe();
      return;
    }
    logEvent('ui', 'swipe_attempt', {
      'target': widget.target,
      'dy': read.along.round(),
      'ms': read.ms.round(),
      'px_per_s': read.speed.round(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final listener = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (_pointer != null) return;
        _pointer = e.pointer;
        _start = e.localPosition;
        _startTime = e.timeStamp;
        _read = null;
      },
      onPointerUp: _up,
      onPointerCancel: (e) {
        if (!mounted || e.pointer != _pointer) return;
        _pointer = null;
        // Android took the stroke back (2026-11-30: a rider's swipes up
        // opened nothing and left no attempt in the log).
        logEvent('ui', 'swipe_attempt', {
          'target': widget.target,
          'cancelled': true,
          'ms': (e.timeStamp - _startTime).inMilliseconds,
        });
      },
      child: widget.child,
    );
    if (!widget.claim) return listener;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragEnd: (_) {
        final read = _read;
        _read = null;
        if (read != null) _decide(read);
      },
      child: listener,
    );
  }
}
