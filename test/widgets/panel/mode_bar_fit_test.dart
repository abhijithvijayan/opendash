import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/widgets/panel/trip_stats_page.dart';

import '../../conformance/support.dart';

// 2026-12-05: at the 20 px floor "NORMAL" was cut to "NORMA" in its 80 px slot.
void main() {
  setUpAll(loadDashFonts);

  test('every mode name fits its slot whole at the text floor', () {
    for (final mode in DriveMode.values) {
      final p = TextPainter(text: TextSpan(text: mode.label, style: DashText.caption(20)), textDirection: TextDirection.ltr)..layout();
      expect(p.width, lessThanOrEqualTo(ModeBar.labelWidth), reason: mode.label);
    }
  });
}
