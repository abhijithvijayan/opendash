import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/bundled_themes.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/accepted_terms.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  test('the build carries the gallery themes, each with its picture', () async {
    final carried = await loadBundledThemes(rootBundle);
    expect(carried.map((b) => b.id), containsAll(['apex', 'cockpit', 'pulse']));
    for (final b in carried) {
      expect(b.name, isNotEmpty);
      expect(b.picture, isNotNull, reason: '${b.id} has no picture');
    }
  });

  testWidgets('offline, the themes OpenDash carries are offered to add', (tester) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 3));
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
    c.read(vehicleProvider.notifier).setWifi(false);
    c.read(settingsScreenOpenProvider.notifier).open();
    await tester.pump();
    c.read(settingsSectionProvider.notifier).set(SettingsSection.display);
    c.read(themeLibraryOpenProvider.notifier).open();
    await tester.pump(const Duration(milliseconds: 600));
    Finder k(String id) => find.byKey(ValueKey(id));
    for (var i = 0; i < 40 && k('bundled-card-apex').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(k('more-themes-offline'), findsOneWidget);
    expect(find.textContaining('Connect to Wi-Fi to download themes'), findsOneWidget);
    expect(k('bundled-card-apex'), findsOneWidget);
    expect(k('bundled-add-apex'), findsOneWidget);

    // A photo theme is offered beside them, made in the companion app.
    expect(k('photo-theme-card'), findsOneWidget);
    await tester.ensureVisible(k('photo-theme-how'));
    await tester.pump();
    await tester.tap(k('photo-theme-how'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(c.read(qrCardProvider)?.id, 'photo-theme');
  });
}
