import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/bundled_themes.dart';
import 'package:flutter/services.dart' show AssetBundle, CachingAssetBundle, rootBundle;
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/qr_card.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/accepted_terms.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  // The pictures are the gallery's rendered previews: the release fetches
  // them and refuses to ship without them (release.yml); a CI test run has
  // none, a local build those of its last gallery check.
  test('the build carries the gallery themes, and any picture it brings is one', () async {
    final carried = await loadBundledThemes(rootBundle);
    expect(carried.map((b) => b.id), containsAll(['apex', 'cockpit', 'pulse']));
    for (final b in carried) {
      expect(b.name, isNotEmpty);
      if (b.picture case final png?) {
        expect(png.take(4), [0x89, 0x50, 0x4E, 0x47], reason: '${b.id}\'s picture is no PNG');
      }
    }
  });

  test('a carried theme\'s picture reaches its card', () async {
    final picture = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
    final carried = await loadBundledThemes(_WithPicture(rootBundle, 'apex', picture));
    expect(carried.firstWhere((b) => b.id == 'apex').picture, picture);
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
    // What OpenDash carries is on the Get themes tab.
    c.read(themesTabProvider.notifier).select(ThemesTab.get);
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

    // Under the themes, how to make one: the themes repository's guide.
    c.read(qrCardProvider.notifier).close();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(k('make-theme-how'));
    await tester.pump();
    await tester.tap(k('make-theme-how'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(c.read(qrCardProvider)?.url, 'https://github.com/abhijithvijayan/opendash-themes#adding-a-theme');
  });
}

/// [inner], with [bytes] as [id]'s picture.
class _WithPicture extends CachingAssetBundle {
  _WithPicture(this.inner, this.id, this.bytes);
  final AssetBundle inner;
  final String id;
  final Uint8List bytes;

  @override
  Future<ByteData> load(String key) async =>
      key == 'assets/theme-migrations/$id.png' ? ByteData.sublistView(bytes) : inner.load(key);
}
