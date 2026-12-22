import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../main.dart' show DesignCanvas;
import '../../services/analytics_logger.dart';
import '../../state/settings_state.dart';
import '../../state/touch_test.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/status_bar/overlay_toolbar.dart';
import 'widgets.dart';

enum _Stage { intro, taps, drag, swipes, scroll, grid, done }

/// Settings → Developer → Touch test: about a minute of asked-for taps,
/// drags, swipes and a scroll, each written to the log as `touch_test.*`
/// with where the finger really went. Stopped only, like every overlay.
class TouchTestScreen extends ConsumerWidget {
  const TouchTestScreen({super.key});

  /// Under the toolbar, whose back arrow has to stay reachable.
  static const area = Size(1280, 768 - OverlayToolbar.height);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(touchTestOpenProvider);
    return AnimatedPositioned(
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      left: open ? 0 : 1280,
      top: OverlayToolbar.height,
      width: area.width,
      height: area.height,
      child: open ? const _Run() : const SizedBox.shrink(),
    );
  }
}

class _Run extends ConsumerStatefulWidget {
  const _Run();

  @override
  ConsumerState<_Run> createState() => _RunState();
}

class _RunState extends ConsumerState<_Run> {
  static const _skip = Rect.fromLTWH(580, 8, 120, DashTouch.control);
  static const _track = 800.0;
  static const _trackLeft = 240.0;
  static const _trackY = 380.0;
  static const _rows = 40;
  static const _rowHeight = 72.0;
  static const _goalRow = 28;
  static const _cols = 16, _lines = 9;

  // The toolbar's back arrow takes touches a little below the toolbar.
  final _plan = tapPlan(
    TouchTestScreen.area,
    keepClear: _skip,
    top: OverlayToolbar.backHit - OverlayToolbar.height,
  );
  var _stage = _Stage.intro;
  var _gloves = false;
  var _index = 0;

  final _taps = <Map<String, Object?>>[];
  final _drags = <Map<String, Object?>>[];
  final _swipes = <Map<String, Object?>>[];
  Map<String, Object?>? _scroll;
  Map<String, Object?>? _summary;

  Stroke? _stroke;
  var _grabbed = false;
  var _grabOff = 0.0;
  late double _knob = dragPlan[0].from * _track;

  final _scrollController = ScrollController();
  var _scrollTouches = 0, _wrongRows = 0, _scrollStart = 0;
  final _touched = <int>{};

  int get _now => AnalyticsLogger.instance.monoMicros;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _go(_Stage stage) {
    setState(() {
      _stage = stage;
      _index = 0;
      _stroke = null;
      if (stage == _Stage.drag) _knob = dragPlan[0].from * _track;
      if (stage == _Stage.scroll) {
        _scrollTouches = _wrongRows = 0;
        _scrollStart = _now;
      }
      if (stage == _Stage.done) {
        _summary = summarise(taps: _taps, drags: _drags, swipes: _swipes, scroll: _scroll);
        final view = WidgetsBinding.instance.platformDispatcher.implicitView;
        logEvent('touch_test', 'summary', {
          ..._summary!,
          'gloves': _gloves,
          'panel': view == null ? null : '${view.physicalSize.width.round()}x${view.physicalSize.height.round()}',
          'dpr': view?.devicePixelRatio,
        });
      }
    });
  }

  void _start() {
    _taps.clear();
    _drags.clear();
    _swipes.clear();
    _scroll = null;
    logEvent('touch_test', 'start', {'gloves': _gloves});
    _go(_Stage.taps);
  }

  void _next(_Stage after, int count) {
    if (_index + 1 >= count) {
      _go(after);
    } else {
      setState(() {
        _index++;
        if (_stage == _Stage.drag) _knob = dragPlan[_index].from * _track;
      });
    }
  }

  void _down(PointerDownEvent e) {
    if (_skip.contains(e.localPosition)) return;
    _stroke = Stroke(e.localPosition, _now);
    if (_stage == _Stage.drag) {
      final knob = Offset(_trackLeft + _knob, _trackY);
      _grabOff = (e.localPosition - knob).distance;
      _grabbed = Rect.fromCenter(center: knob, width: DashTouch.min, height: DashTouch.min).contains(e.localPosition);
    }
  }

  void _move(PointerMoveEvent e) {
    if (!mounted) return;
    final s = _stroke;
    if (s == null) return;
    s.move(e.localPosition, _now);
    if (_stage == _Stage.drag && _grabbed) {
      setState(() => _knob = (e.localPosition.dx - _trackLeft).clamp(0.0, _track));
    }
  }

  void _up(Offset at, {bool cancelled = false}) {
    if (!mounted) return;
    final s = _stroke;
    if (s == null) return;
    _stroke = null;
    s.move(at, _now);
    switch (_stage) {
      case _Stage.taps:
        final r = scoreTap(_plan[_index], s, slop: DesignCanvas.touchSlopDesign, cancelled: cancelled);
        _taps.add(r);
        logEvent('touch_test', 'tap', {...r, 'x': _plan[_index].centre.dx.round(), 'y': _plan[_index].centre.dy.round()});
        _next(_Stage.drag, _plan.length);
      case _Stage.drag:
        final r = scoreDrag(dragPlan[_index], s, track: _track, grabbed: _grabbed, grabOff: _grabOff, knobAt: _knob, cancelled: cancelled);
        _drags.add(r);
        logEvent('touch_test', 'drag', r);
        _next(_Stage.swipes, dragPlan.length);
      case _Stage.swipes:
        final r = scoreSwipe(SwipeDir.values[_index], s, cancelled: cancelled);
        _swipes.add(r);
        logEvent('touch_test', 'swipe', r);
        _next(_Stage.scroll, SwipeDir.values.length);
      default:
    }
  }

  void _rowTapped(int row) {
    if (row != _goalRow) {
      setState(() => _wrongRows++);
      return;
    }
    _scroll = {
      'ms': ((_now - _scrollStart) / 1000).round(),
      'touches': _scrollTouches,
      'wrong_rows': _wrongRows,
      'reached': true,
    };
    logEvent('touch_test', 'scroll', _scroll);
    _go(_Stage.done);
  }

  void _skipStage() {
    uiTap('touch-test-skip', {'stage': _stage.name});
    switch (_stage) {
      case _Stage.taps:
        _go(_Stage.drag);
      case _Stage.drag:
        _go(_Stage.swipes);
      case _Stage.swipes:
        _go(_Stage.scroll);
      case _Stage.scroll:
        _scroll = {'ms': ((_now - _scrollStart) / 1000).round(), 'touches': _scrollTouches, 'wrong_rows': _wrongRows, 'reached': false};
        logEvent('touch_test', 'scroll', _scroll);
        _go(_Stage.done);
      case _Stage.grid:
        final missed = [for (var i = 0; i < _cols * _lines; i++) if (!_touched.contains(i)) i];
        logEvent('touch_test', 'grid', {'cells': _cols * _lines, 'touched': _touched.length, 'untouched': missed.take(40).toList()});
        _go(_Stage.intro);
      default:
    }
  }

  void _gridTouch(Offset at) {
    if (!mounted) return;
    final col = (at.dx / (TouchTestScreen.area.width / _cols)).floor();
    final line = (at.dy / (TouchTestScreen.area.height / _lines)).floor();
    if (col < 0 || col >= _cols || line < 0 || line >= _lines) return;
    if (_touched.add(line * _cols + col)) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey('touch-test-body'),
      color: DashColors.ink,
      child: switch (_stage) {
        _Stage.intro => _intro(),
        _Stage.done => _done(),
        _Stage.scroll => _withSkip(_scrollList(), 'Scroll to the marked row and tap it'),
        _Stage.grid => _withSkip(
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _gridTouch(e.localPosition),
              onPointerMove: (e) => _gridTouch(e.localPosition),
              child: CustomPaint(size: TouchTestScreen.area, painter: _GridPainter(_touched, _cols, _lines)),
            ),
            'Run a finger over the whole screen',
            skip: 'Done',
          ),
        _ => _withSkip(
            Listener(
              key: const ValueKey('touch-test-surface'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: (e) => _up(e.localPosition),
              onPointerCancel: (e) => _up(e.localPosition, cancelled: true),
              child: SizedBox.fromSize(size: TouchTestScreen.area, child: _measured()),
            ),
            switch (_stage) {
              _Stage.taps => 'Tap the circle  ${_index + 1} / ${_plan.length}',
              _Stage.drag => 'Drag the knob onto the mark  ${_index + 1} / ${dragPlan.length}',
              _ => 'Swipe ${SwipeDir.values[_index].name}  ${_index + 1} / ${SwipeDir.values.length}',
            },
          ),
      },
    );
  }

  Widget _withSkip(Widget child, String prompt, {String skip = 'Skip'}) => Stack(
        children: [
          Positioned.fill(child: child),
          Positioned(
            left: 0,
            right: 0,
            top: _skip.bottom + 8,
            child: IgnorePointer(child: Center(child: Text(prompt, style: DashText.caption(22)))),
          ),
          Positioned.fromRect(
            rect: _skip,
            child: GestureDetector(
              key: const ValueKey('touch-test-skip'),
              behavior: HitTestBehavior.opaque,
              onTap: _skipStage,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(DashRadius.button),
                  border: Border.all(color: DashColors.slate, width: 1.5),
                ),
                child: Text(skip, style: DashText.value(20)),
              ),
            ),
          ),
        ],
      );

  Widget _measured() => switch (_stage) {
        _Stage.taps => Stack(
            children: [
              Positioned.fromRect(
                rect: _plan[_index].rect,
                child: DecoratedBox(
                  key: const ValueKey('touch-test-target'),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: DashColors.normal),
                ),
              ),
            ],
          ),
        _Stage.drag => Stack(
            children: [
              Positioned(left: _trackLeft, top: _trackY - 3, width: _track, height: 6, child: ColoredBox(color: DashColors.slate)),
              Positioned(
                left: _trackLeft + dragPlan[_index].to * _track - 2,
                top: _trackY - 48,
                width: 4,
                height: 96,
                child: ColoredBox(color: DashColors.warning),
              ),
              Positioned(
                left: _trackLeft + _knob - 28,
                top: _trackY - 28,
                width: 56,
                height: 56,
                child: DecoratedBox(
                  key: const ValueKey('touch-test-knob'),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: DashColors.bone),
                ),
              ),
            ],
          ),
        _ => Center(
            child: Text(
              switch (SwipeDir.values[_index]) {
                SwipeDir.left => '←',
                SwipeDir.right => '→',
                SwipeDir.up => '↑',
                SwipeDir.down => '↓',
              },
              style: DashText.value(160, color: DashColors.normal),
            ),
          ),
      };

  Widget _scrollList() => Listener(
        onPointerDown: (_) => _scrollTouches++,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(DashSpace.gutter, 112, DashSpace.gutter, 0),
          child: ListView.builder(
            key: const ValueKey('touch-test-list'),
            controller: _scrollController,
            itemCount: _rows,
            itemExtent: _rowHeight,
            itemBuilder: (context, i) => GestureDetector(
              key: ValueKey('touch-test-row-$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _rowTapped(i),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  i == _goalRow ? 'Row ${i + 1}: tap this one' : 'Row ${i + 1}',
                  style: i == _goalRow ? DashText.value(22, color: DashColors.warning) : DashText.caption(20),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _intro() => Padding(
        padding: const EdgeInsets.fromLTRB(DashSpace.gutter, 40, DashSpace.gutter, DashSpace.bodyBottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('How the screen takes your touch', style: DashText.title(28)),
            const SizedBox(height: 12),
            Text(
              'About a minute: twenty taps, four drags, four swipes and one scroll. Sit as you ride and use the '
              'hand you use. Where each touch lands goes into the log, so the sizes of buttons and text can be '
              'set from real fingers. Nothing about you or the scooter is recorded.',
              style: DashText.caption(20).copyWith(height: 1.3),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: 560,
              child: ToggleRow(
                label: 'Wearing gloves',
                value: _gloves,
                onChanged: (on) => setState(() => _gloves = on),
              ),
            ),
            const Spacer(),
            Row(
              children: [
                PrimaryButton('Start', key: const ValueKey('touch-test-start'), onTap: _start),
                const SizedBox(width: 20),
                PrimaryButton(
                  'Find dead spots',
                  key: const ValueKey('touch-test-grid'),
                  onTap: () {
                    _touched.clear();
                    _go(_Stage.grid);
                  },
                ),
              ],
            ),
          ],
        ),
      );

  Widget _done() {
    final s = _summary ?? const {};
    final hits = (s['hits'] as Map?) ?? const {};
    String line(String size) => '${hits[size] ?? '—'} middle, ${hits['${size}_edge'] ?? '—'} corners';
    return Padding(
      padding: const EdgeInsets.fromLTRB(DashSpace.gutter, 40, DashSpace.gutter, DashSpace.bodyBottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Done. It is in the log.', key: const ValueKey('touch-test-done'), style: DashText.title(28)),
          const SizedBox(height: 16),
          for (final size in tapSizes) KeyValueRow('${size.round()} px taps hit', line('${size.round()}')),
          KeyValueRow('Taps land', '${s['lean_dx']} px across, ${s['lean_dy']} px down from the middle'),
          KeyValueRow('Slid too far to count', '${s['slid']} of ${s['taps']}'),
          KeyValueRow('Swipes taken', '${s['swipes_ok']}'),
          KeyValueRow('Longest gap', '${s['max_gap_ms']} ms'),
          const Spacer(),
          Row(
            children: [
              PrimaryButton('Run again', key: const ValueKey('touch-test-again'), onTap: () => _go(_Stage.intro)),
              const SizedBox(width: 20),
              PrimaryButton('Close', key: const ValueKey('touch-test-close'), onTap: ref.read(touchTestOpenProvider.notifier).close),
            ],
          ),
        ],
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter(Set<int> touched, this.cols, this.lines) : touched = {...touched};
  final Set<int> touched;
  final int cols, lines;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / cols, h = size.height / lines;
    final lit = Paint()..color = DashColors.eco.withValues(alpha: 0.5);
    final line = Paint()
      ..color = DashColors.slate
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var i = 0; i < cols * lines; i++) {
      final r = Rect.fromLTWH((i % cols) * w, (i ~/ cols) * h, w, h);
      if (touched.contains(i)) canvas.drawRect(r, lit);
      canvas.drawRect(r, line);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.touched.length != touched.length;
}
