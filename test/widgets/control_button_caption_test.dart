import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/widgets/controls/control_panel.dart';

import '../conformance/support.dart';

/// Every caption a quick key can carry (`quickKeys`).
const captions = ['HAZ', 'AUTO', 'HIGH', 'LOW', 'PAUSED', 'OFF', 'MEDIUM', '100%', 'SET', 'LOCK', 'LOCK?', 'LOCKING', 'RESTART'];

void main() {
  setUpAll(loadDashFonts);

  // The compact shade cut RESTART to "RESTAR" (e2e on api29, 2026-12-13).
  testWidgets('every quick key caption is whole, at the type floor, within half the gap either side of its key', (tester) async {
    for (final caption in captions) {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ControlButton(
            active: false,
            activeColor: const Color(0xFFFFFFFF),
            onTap: () {},
            caption: caption,
            child: const SizedBox(),
          ),
        ),
      ));
      final text = find.text(caption);
      final paragraph = tester.renderObject<RenderParagraph>(text);
      expect(paragraph.text.style!.fontSize, greaterThanOrEqualTo(DashType.floor), reason: caption);
      expect(paragraph.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(paragraph.size.width), reason: '$caption fits whole');
      final key = tester.getRect(find.byType(ControlButton));
      final slot = key.inflate(ControlPanel.columnGap / 2);
      final drawn = tester.getRect(text);
      expect(drawn.left, greaterThanOrEqualTo(slot.left - 0.01), reason: caption);
      expect(drawn.right, lessThanOrEqualTo(slot.right + 0.01), reason: caption);
      expect(key.width, ControlPanel.buttonSize, reason: 'the caption does not widen the key');
    }
  });
}
