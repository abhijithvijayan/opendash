import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/widgets/overlays/toast_overlay.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import '../conformance/support.dart';

/// 2026-12-01: "Light style: Glacier Light. Auto brings Dark back in a
/// moment" ran out of the pill and the rider never read the end of it.
/// Since 2026-12-06 a toast sits in the strip's middle: the longest
/// messages OpenDash shows still have every word on screen there.
void main() {
  setUpAll(loadDashFonts);

  ToastData toast(String message) => ToastData(id: 0, message: message, type: ToastType.info, duration: const Duration(seconds: 3));

  Future<RenderParagraph> pill(WidgetTester tester, String message) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: ToastPill(toast: toast(message))),
      ),
    ));
    return tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('toast-text')));
  }

  testWidgets('a long toast in a pill wraps, every word on screen', (tester) async {
    const long = 'Light style: Glacier Light. Auto brings Dark back in a moment, once the preview has run its course';
    final text = await pill(tester, long);
    final widget = tester.widget<Text>(find.byKey(const ValueKey('toast-text')));
    expect(widget.maxLines, isNull);
    expect(text.didExceedMaxLines, isFalse);
    expect(text.size.height, greaterThan(40), reason: 'more than one line');
    expect(tester.getSize(find.byType(ToastPill)).width, lessThanOrEqualTo(600));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short toast in a pill keeps its one-line height', (tester) async {
    await pill(tester, 'Style: Midnight');
    expect(tester.getSize(find.byType(ToastPill)).height, 52);
  });

  Future<(RenderParagraph, Text)> capsule(WidgetTester tester, String message,
      {required double room, CapsuleGrowth? growth = CapsuleGrowth.down, ToastType type = ToastType.info, String? detail}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room, maxHeight: StatusBar.height),
            child: MessageCapsule(
              message: ToastData(id: 0, message: message, detail: detail, type: type, duration: const Duration(seconds: 3)),
              size: DashType.ridingValue,
              floor: DashType.ridingValue,
              height: StatusBar.capsuleHeight,
              growth: growth,
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    final key = find.byKey(const ValueKey('toast-text'));
    return (tester.renderObject<RenderParagraph>(key), tester.widget<Text>(key));
  }

  // The room between the strip's groups, parked (Apps and Settings in the
  // right group) with no lamp lit: 1280 - 96 - 5 x 64 - 4 - (128 + 16).
  const stripRoom = 716.0;

  testWidgets('a message is a capsule on one line at the riding floor, corners half its height, clear of the strip\'s edges', (tester) async {
    final (p, w) = await capsule(tester, 'Side stand bypass not allowed: sensor back on', room: stripRoom, type: ToastType.warning);
    expect(w.style!.fontSize, DashType.ridingValue);
    expect(w.maxLines, 1);
    expect(p.didExceedMaxLines, isFalse);
    final box = tester.getSize(find.byKey(const ValueKey('toast')));
    expect(box.height, StatusBar.capsuleHeight);
    expect(box.width, lessThanOrEqualTo(stripRoom - 2 * MessageCapsule.clearance));
    final d = tester.widget<Container>(find.byKey(const ValueKey('toast'))).decoration! as BoxDecoration;
    expect(d.borderRadius, BorderRadius.circular(StatusBar.capsuleHeight / 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the last resort: two lines growing below, or cut when it may not grow', (tester) async {
    var (p, w) = await capsule(tester, 'word ' * 20, room: 500);
    expect(w.maxLines, 2);
    expect(tester.getSize(find.byKey(const ValueKey('toast'))).height, greaterThan(StatusBar.capsuleHeight));
    (p, w) = await capsule(tester, 'word ' * 20, room: 500, growth: null);
    expect(w.maxLines, 1);
    expect(w.overflow, TextOverflow.ellipsis);
    expect(p.didExceedMaxLines, isTrue);
    expect(tester.takeException(), isNull);
  });

  // 2026-12-14, the owner on the emulator: "Memory low · Calendar 1.2 GB" over
  // "close it in Apps", centred and squeezed, read as a run-on. A headline
  // with a detail is one line when both fit, otherwise a card.
  group('a headline with a detail', () {
    Text detailOf(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('toast-detail')));

    testWidgets('both fit: one line, the detail quieter beside the headline', (tester) async {
      final (p, w) = await capsule(tester, 'Locking in 12 s', detail: 'Touch to stay unlocked', room: stripRoom, type: ToastType.warning);
      expect(tester.getSize(find.byKey(const ValueKey('toast'))).height, StatusBar.capsuleHeight);
      expect(p.didExceedMaxLines, isFalse);
      final d = detailOf(tester);
      expect(d.style!.color, isNot(w.style!.color), reason: 'the headline in the mark, the detail quieter');
      expect(d.style!.fontSize, DashType.ridingValue);
      expect(tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('toast-detail'))).didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no room on one line: a card, the headline over the detail from the left, nothing smaller than the floor', (tester) async {
      final (p, w) = await capsule(tester, 'Memory low', detail: 'Breezy Weather is using 1.2 GB. Close it in Apps', room: 520, type: ToastType.warning);
      await tester.pump(const Duration(seconds: 1));
      final box = tester.getRect(find.byKey(const ValueKey('toast')));
      expect(box.height, greaterThan(StatusBar.capsuleHeight));
      expect(w.textAlign, TextAlign.left);
      expect(w.style!.fontSize, DashType.ridingValue);
      expect(detailOf(tester).style!.fontSize, greaterThanOrEqualTo(DashType.ridingValue));
      expect(p.didExceedMaxLines, isFalse);
      expect(tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('toast-detail'))).didExceedMaxLines, isFalse);
      final head = tester.getRect(find.byKey(const ValueKey('toast-text')));
      final detail = tester.getRect(find.byKey(const ValueKey('toast-detail')));
      expect(detail.top, greaterThanOrEqualTo(head.bottom), reason: 'under it');
      expect((detail.left - head.left).abs(), lessThan(1), reason: 'from the same left edge');
      expect(box.contains(detail.bottomRight - const Offset(1, 1)), isTrue, reason: 'inside the card');
      expect(tester.takeException(), isNull);
    });

    testWidgets('where it may not grow, the detail gives way and the headline stays whole', (tester) async {
      final (p, _) = await capsule(tester, 'Memory low', detail: 'Breezy Weather is using 1.2 GB. Close it in Apps', room: 520, growth: null, type: ToastType.warning);
      expect(tester.getSize(find.byKey(const ValueKey('toast'))).height, StatusBar.capsuleHeight);
      expect(p.didExceedMaxLines, isFalse);
      expect(detailOf(tester).overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });
  });
}
