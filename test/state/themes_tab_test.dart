import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/models/release_notes.dart' show ShowMe;
import 'package:opendash/state/gallery_state.dart' show galleryFocusProvider, openThemeListAtGallery;
import 'package:opendash/state/theme_trial.dart';
import 'package:opendash/state/theme_states.dart' show selectableThemesProvider;
import 'package:opendash/state/active_theme.dart' show storedThemeIdProvider;
import 'package:opendash/state/whats_new.dart' show runShowMe;
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/themes_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Runs what app code runs with a [Ref], from a method as the app does.
class _Ref extends Notifier<int> {
  @override
  int build() => 0;
  void run(void Function(Ref) f) => f(ref);
}

final _ref = NotifierProvider<_Ref, int>(_Ref.new);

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

  // The reviewer's finding (2026-12-23): in a fresh process the tab is first
  // built after the page opened and the gallery was asked for.
  test('cold, the gallery entry opens Get themes, and the next plain visit Your themes', () async {
    c.read(_ref.notifier).run(openThemeListAtGallery);
    c.listen(themesTabProvider, (_, _) {});
    expect(c.read(themesTabProvider), ThemesTab.get);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(galleryFocusProvider), isFalse, reason: 'taken once it chose the tab');
    c.read(themeLibraryOpenProvider.notifier).close();
    c.read(themeLibraryOpenProvider.notifier).open();
    expect(c.read(themesTabProvider), ThemesTab.yours);
  });

  test('a gallery entry refused (Settings shut) leaves nothing to land on later', () {
    c.read(settingsScreenOpenProvider.notifier).close();
    c.read(vehicleProvider.notifier).setLocked(true);
    c.read(_ref.notifier).run(openThemeListAtGallery);
    expect(c.read(galleryFocusProvider), isFalse);
  });

  test("the 0.6 guide's gallery Show me and a gallery trial's Go back land on Get themes", () {
    c.listen(themesTabProvider, (_, _) {});
    c.read(_ref.notifier).run((ref) => runShowMe(ref, ShowMe.themeList));
    expect(c.read(themeLibraryOpenProvider), isTrue);
    expect(c.read(themesTabProvider), ThemesTab.get);

    c.read(themesTabProvider.notifier).select(ThemesTab.yours);
    final kept = c.read(storedThemeIdProvider);
    final other = c.read(selectableThemesProvider).firstWhere((t) => t.id != kept).id;
    expect(c.read(themeTrialProvider.notifier).start(other, source: 'gallery'), isTrue);
    c.read(themeTrialProvider.notifier).revert('go_back');
    expect(c.read(themesTabProvider), ThemesTab.get);
  });

  test('leaving Get themes stamps what was on screen, so it never counts as new', () {
    c.listen(themesTabProvider, (_, _) {});
    c.read(themesTabProvider.notifier).select(ThemesTab.get);
    TrustedClock.wall = () => now.add(const Duration(minutes: 5));
    c.read(themesTabProvider.notifier).select(ThemesTab.yours);
    expect(c.read(galleryTabSeenProvider), now.add(const Duration(minutes: 5)).millisecondsSinceEpoch);
  });
}
