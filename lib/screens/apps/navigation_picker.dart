import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/stock_navigation.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/dash_theme.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// Ola Maps' icon, drawn by OpenDash: the app's own is Android's default
/// placeholder (4.2.73 and 7.1.17 ship the template's robot), and no Ola
/// logo is carried (owner, 2026-12-24). A pin on a road, on the palette's
/// Normal colour, so it sits among real app icons in every theme.
class OlaMapsIcon extends ConsumerWidget {
  const OlaMapsIcon({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    return SizedBox(
      key: const ValueKey('ola-maps-icon'),
      width: size,
      height: size,
      child: CustomPaint(painter: _MapMarkPainter(theme)),
    );
  }
}

class _MapMarkPainter extends CustomPainter {
  _MapMarkPainter(this.p);
  final DashTheme p;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final r = RRect.fromRectAndRadius(Offset.zero & Size.square(s), Radius.circular(s * 0.26));
    final base = p.normal;
    final hi = Color.lerp(base, const Color(0xFFFFFFFF), 0.18)!;
    final lo = Color.lerp(base, const Color(0xFF000000), 0.22)!;
    canvas.drawRRect(
      r,
      Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [hi, lo]).createShader(r.outerRect),
    );
    // Whichever of the palette's two text colours stands off the tile best.
    final glyph = DashModal.contrastOf(p.ink, base) >= DashModal.contrastOf(p.bone, base) ? p.ink : p.bone;
    canvas.save();
    canvas.clipRRect(r);

    // The road: a soft S from the bottom-left corner up to the pin.
    final road = Path()
      ..moveTo(s * 0.08, s * 1.02)
      ..cubicTo(s * 0.30, s * 0.78, s * 0.12, s * 0.62, s * 0.40, s * 0.62)
      ..cubicTo(s * 0.62, s * 0.62, s * 0.62, s * 0.76, s * 0.88, s * 0.70);
    canvas.drawPath(
      road,
      Paint()
        ..color = glyph.withValues(alpha: 0.32)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.10
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();

    // The pin, its point on the road.
    final cx = s * 0.60, top = s * 0.16, w = s * 0.38;
    final rad = w / 2;
    final cy = top + rad;
    final tip = Offset(cx, s * 0.70);
    final a = math.asin(rad / (tip.dy - cy));
    final pin = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(cx - rad * math.cos(a), cy + rad * math.sin(a))
      ..arcTo(Rect.fromCircle(center: Offset(cx, cy), radius: rad), math.pi - a, math.pi + 2 * a, false)
      ..close();
    canvas.drawPath(pin, Paint()..color = glyph);
    canvas.drawCircle(Offset(cx, cy), rad * 0.42, Paint()..color = base);
  }

  @override
  bool shouldRepaint(_MapMarkPainter old) => old.p != p;
}

/// Where Ola Maps opens when nothing runs in it: first and largest, the app
/// itself (no screen asked for), then the screens this scooter's software
/// has, in OpenDash's own words. Over the Apps sheet, on the dash or over
/// another app. A route running, or the app in use, skips this altogether
/// ([StockNavigation.resumes]).
class NavigationPicker extends StatelessWidget {
  const NavigationPicker({super.key, required this.support, required this.onOpen, required this.onPick, required this.onCancel});
  final NavSupport support;
  final VoidCallback onOpen;
  final ValueChanged<NavScreen> onPick;
  final VoidCallback onCancel;

  static const width = 880.0;
  static const _gap = 16.0;
  static const _tileHeight = 120.0;
  // Inside the card's padding and its 1.5 edge: the old grid lost its third
  // column to that edge.
  static const _inner = width - 2 * DashSpace.dialogPad - 3;

  static IconData iconFor(NavScreen s) => switch (s) {
        NavScreen.search => Icons.search_rounded,
        NavScreen.saved => Icons.bookmark_rounded,
        NavScreen.recents => Icons.history_rounded,
        NavScreen.received => Icons.send_to_mobile_rounded,
        NavScreen.chargers => Icons.ev_station_rounded,
        NavScreen.freeRide => Icons.explore_rounded,
      };

  /// Three across at most; four as two pairs, so no row is left with one.
  static int columnsFor(int n) => n <= 3 ? math.max(n, 1) : (n == 4 ? 2 : 3);

  @override
  Widget build(BuildContext context) {
    final screens = support.screens;
    final columns = columnsFor(screens.length);
    final tile = (_inner - (columns - 1) * _gap) / columns;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onCancel,
      child: ColoredBox(
        color: DashModal.scrim(),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              key: const ValueKey('navigation-picker'),
              width: width,
              padding: const EdgeInsets.fromLTRB(DashSpace.dialogPad, 24, DashSpace.dialogPad, DashSpace.dialogPad),
              decoration: DashModal.card(radius: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const OlaMapsIcon(size: 64),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(support.name,
                                key: const ValueKey('navigation-picker-name'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DashText.title(30, color: DashColors.bone)),
                            const SizedBox(height: 6),
                            Text('Navigation', maxLines: 1, style: DashText.caption(20, color: DashColors.ash)),
                          ],
                        ),
                      ),
                      _Close(onTap: onCancel),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _OpenButton(name: support.name, width: _inner, onTap: onOpen),
                  if (screens.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Text('Go straight to', style: DashText.caption(20, color: DashColors.ash)),
                    const SizedBox(height: 14),
                    for (var row = 0; row * columns < screens.length; row++) ...[
                      if (row > 0) const SizedBox(height: _gap),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final (i, s) in screens.skip(row * columns).take(columns).indexed) ...[
                            if (i > 0) const SizedBox(width: _gap),
                            _ScreenTile(screen: s, width: tile, height: _tileHeight, onTap: () => onPick(s)),
                          ],
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The way out, drawn as Apps' own Close.
class _Close extends StatelessWidget {
  const _Close({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: const ValueKey('navigation-picker-cancel'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: DashTouch.min,
          child: Center(
            widthFactor: 1,
            child: Container(
              height: DashTouch.control,
              padding: const EdgeInsets.only(left: 20, right: 26),
              decoration: BoxDecoration(
                color: DashColors.ink,
                borderRadius: BorderRadius.circular(DashTouch.control / 2),
                border: Border.all(color: DashModal.edge(), width: 1.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.close_rounded, size: 26, color: DashColors.bone),
                  const SizedBox(width: 10),
                  Text('Close', style: DashText.value(20, color: DashColors.bone)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// The app where it was: the one filled control, so it reads first.
class _OpenButton extends StatelessWidget {
  const _OpenButton({required this.name, required this.width, required this.onTap});
  final String name;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fill = DashColors.bone, on = DashColors.ink;
    return GestureDetector(
      key: const ValueKey('navigation-open'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        width: width,
        height: DashTouch.critical,
        padding: const EdgeInsets.only(left: 32, right: 24),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(DashTouch.critical / 2)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Open $name', maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.title(28, color: on)),
                  const SizedBox(height: 8),
                  Text('Where you left it', maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(20, color: on)),
                ],
              ),
            ),
            Container(
              width: DashTouch.control,
              height: DashTouch.control,
              decoration: BoxDecoration(color: on, shape: BoxShape.circle),
              child: Icon(Icons.arrow_forward_rounded, size: 32, color: fill),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScreenTile extends StatelessWidget {
  const _ScreenTile({required this.screen, required this.width, required this.height, required this.onTap});
  final NavScreen screen;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: ValueKey('navigation-pick-${screen.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        child: Container(
          width: width,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: DashColors.ink,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: DashModal.edge(), width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: DashColors.normal.withValues(alpha: 0.22), shape: BoxShape.circle),
                child: Icon(NavigationPicker.iconFor(screen), size: 30, color: DashColors.bone),
              ),
              const SizedBox(height: 12),
              Text(screen.label,
                  maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: DashText.value(22, color: DashColors.bone)),
            ],
          ),
        ),
      );
}
