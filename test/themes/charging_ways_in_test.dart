import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/charging/charging_screen.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/themes/registry.dart';

import '../conformance/support.dart';

Finder k(String key) => find.byKey(ValueKey(key));

/// The strip leaves Apps and Settings to a theme that draws its own keys.
/// While charging the theme's charging face (or Classic's screen) is up
/// instead of its cluster, so either the face or the strip must still
/// carry each way in.
void main() {
  setUpAll(loadDashFonts);

  bool shown(String key) =>
      k(key).evaluate().isNotEmpty &&
      find
          .ancestor(
            of: k(key),
            matching: find.byWidgetPredicate((w) => (w is Offstage && w.offstage) || (w is Visibility && !w.visible) || (w is Opacity && w.opacity == 0)),
          )
          .evaluate()
          .isEmpty;

  for (final theme in themeRegistry) {
    for (final pluggedFirst in [false, true]) {
      testWidgets('${theme.id}: Apps and Settings once each while charging${pluggedFirst ? ', plugged in before the unlock' : ''}', (t) async {
        t.view.physicalSize = const Size(1280, 768);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(ProviderScope(overrides: [chosenSkinProvider.overrideWithValue(theme)], child: const OpenDashApp()));
        final c = ProviderScope.containerOf(t.element(find.byType(OpenDashApp)));
        await t.pump(const Duration(seconds: 3));
        final v = c.read(vehicleProvider.notifier);
        if (pluggedFirst) {
          v
            ..setVehicleState(VehicleState.parked)
            ..setCharging(true)
            ..setLocked(false);
        } else {
          v.setLocked(false);
          await t.pump(const Duration(seconds: 6));
          v
            ..setVehicleState(VehicleState.parked)
            ..setCharging(true);
        }
        await t.pump(const Duration(seconds: 2));
        // The dashboard fades out under the charging screen from the frame
        // after it is up: let the fade finish, or its keys are still found.
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(ChargingScreen), findsOneWidget);
        expect(find.byKey(const ValueKey('dashboard')), findsNothing);
        expect(shown('status-apps') != shown('apps-key'), isTrue, reason: 'one way into Apps, not none or two');
        expect(shown('status-settings') != shown('settings-key'), isTrue, reason: 'one way into Settings, not none or two');
      });
    }
  }
}
