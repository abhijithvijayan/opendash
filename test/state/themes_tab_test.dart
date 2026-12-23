import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/gallery_state.dart' show galleryFocusProvider;
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Themes page's two tabs and the Get themes badge (owner, 2026-12-23).
void main() {
  late ProviderContainer c;
  final now = DateTime(2026, 12, 23, 10);
  setUp(() async {
    TrustedClock.resetForTest();
    TrustedClock.wall = () => now;
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    c = ProviderContainer();
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(settingsScreenOpenProvider.notifier).open();
    expect(c.read(settingsScreenOpenProvider), isTrue);
  });
  tearDown(() {
    c.dispose();
    TrustedClock.resetForTest();
  });

  test('opens on Your themes, and on Get themes from the gallery entry', () {
    // Watched, as the page watches it: a provider no one listens to is paused.
    c.listen(themesTabProvider, (_, _) {});
    c.read(themeLibraryOpenProvider.notifier).open();
    expect(c.read(themeLibraryOpenProvider), isTrue);
    expect(c.read(themesTabProvider), ThemesTab.yours);
    c.read(themesTabProvider.notifier).select(ThemesTab.get);
    c.read(themeLibraryOpenProvider.notifier).close();
    c.read(themeLibraryOpenProvider.notifier).open();
    expect(c.read(themesTabProvider), ThemesTab.yours, reason: 'each visit starts at the theme on the dash');
    c.read(galleryFocusProvider.notifier).request();
    expect(c.read(themesTabProvider), ThemesTab.get);
  });

  test('the badge counts new uninstalled themes seen since the tab was last opened, and clears when it is opened', () {
    final at = now.millisecondsSinceEpoch;
    final newAt = {'paper': at - 1000, 'segment': at - 2000, 'chrono': at - 3000};
    expect(galleryBadgeCount(offered: {'paper', 'segment', 'chrono', 'apex'}, isNew: {'paper', 'segment', 'chrono'}, newAt: newAt, seenAt: 0), 3);
    expect(galleryBadgeCount(offered: {'paper', 'apex'}, isNew: {'paper', 'segment', 'chrono'}, newAt: newAt, seenAt: 0), 1, reason: 'installed ones are not offered');
    expect(galleryBadgeCount(offered: {'paper', 'segment', 'chrono'}, isNew: {'paper', 'segment', 'chrono'}, newAt: newAt, seenAt: at - 1500), 1, reason: 'only those first seen after the last visit');

    c.read(themesTabProvider.notifier).select(ThemesTab.get);
    expect(PrefsService.getInt(PrefsKeys.galleryTabSeenAt, 0), at);
    expect(c.read(galleryTabSeenProvider), at);
  });
}
