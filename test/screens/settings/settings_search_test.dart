import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/settings_index.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/settings_state.dart';

void main() {
  late ProviderContainer container;
  Finder k(String id) => find.byKey(ValueKey(id));

  setUp(AnalyticsLogger.instance.resetForTest);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    container.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    container.read(settingsScreenOpenProvider.notifier).open();
    await settle(tester);
  }

  String textOf(Element e) {
    final t = e.widget as Text;
    return (t.data ?? t.textSpan?.toPlainText() ?? '').toLowerCase();
  }

  group('matching', () {
    List<String> titles(String q) => [for (final e in searchSettings(q)) e.title];

    test('the row a word names comes first', () {
      expect(titles('regen').first, 'Regenerative braking');
      expect(titles('Brightness').first, 'Brightness');
      expect(titles('hill').first, 'Hill hold assist');
      expect(titles('wifi').first, 'Wi-Fi');
    });

    test('the words riders use find the row named otherwise', () {
      expect(titles('dark mode'), contains('Appearance'));
      expect(titles('miles'), contains('Distance'));
      expect(titles('pin'), contains('Change passcode ›'));
      expect(titles('reboot'), contains('Restart scooter'));
      expect(titles('firmware'), contains('Software versions'));
    });

    test('a description, a choice or part of a word finds its row', () {
      expect(titles('rollback'), contains('Hill hold assist'));
      expect(titles('throttle'), contains('Motor cut-off'));
      expect(titles('screensaver'), contains('Wake display'));
      expect(titles('bolt'), ['Motor sound']);
      expect(titles('12-hour'), ['Time format']);
      expect(titles('fahrenheit'), ['Temperature']);
      expect(titles('highway'), ['Regenerative braking']);
      expect(titles('light'), containsAll(['Smart headlight', 'Auto headlight']), reason: 'light is inside headlight');
    });

    test('a slip of a key is forgiven, only when nothing matches as typed', () {
      expect(titles('brigtness').first, 'Brightness');
      expect(titles('bluetoth'), contains('Bluetooth'));
      expect(titles('vacaton'), ['Vacation mode']);
      expect(titles('regenerativ brakng').first, 'Regenerative braking');
      expect(titles('dark'), isNot(contains('Smart park')), reason: 'dark matches as typed');
      expect(titles('with'), isNot(anyOf(contains('Side stand sensor'), contains('Tyre pressure'))), reason: 'the filler of a description finds nothing');
      expect(titles('the'), containsAll(['Themes', 'Tow/tamper detection']), reason: 'but a word it starts still does');
    });

    test('every word must match; blank finds nothing', () {
      expect(titles('motor volume'), ['Motor sound volume']);
      expect(titles('xyzzy'), isEmpty);
      expect(titles('   '), isEmpty);
    });
  });

  testWidgets('the index and the pages agree', (tester) async {
    await pumpSettings(tester);
    for (final s in SettingsSection.values) {
      container.read(settingsSectionProvider.notifier).set(s);
      await settle(tester);
      final page = find.byKey(ValueKey(s));
      final shown = find.descendant(of: page, matching: find.byType(Text)).evaluate().map(textOf).toSet();
      final entries = settingsIndex.where((e) => e.section == s);
      for (final e in entries.where((e) => !e.sometimes)) {
        expect(shown, contains(e.title.toLowerCase()), reason: '"${e.title}" is indexed under ${s.label} but not on it');
      }
      for (final e in entries.where((e) => !e.sometimes)) {
        if (e.about.isNotEmpty) {
          expect(shown.any((t) => t.contains(e.about.toLowerCase())), isTrue, reason: 'the description of "${e.title}" is not on ${s.label}');
        }
        for (final o in e.options) {
          expect(shown, contains(o.toLowerCase()), reason: 'the choice "$o" of "${e.title}" is not on ${s.label}');
        }
      }
      final known = {for (final e in entries) ...[e.title.toLowerCase(), e.heading.toLowerCase()]};
      final rows = <String>[
        for (final w in tester.widgetList(find.descendant(of: page, matching: find.byWidgetPredicate((w) => w is ToggleRow || w is SliderRow || w is FoldRow || w is SectionHeader))))
          switch (w) {
            ToggleRow r => r.label,
            SliderRow r => r.label,
            FoldRow r => r.label,
            SectionHeader h => h.text,
            _ => '',
          },
      ];
      for (final r in rows) {
        if (r == 'Details') continue;
        expect(known, contains(r.toLowerCase()), reason: '"$r" on ${s.label} cannot be found by search');
      }
    }
  });

  testWidgets('type, tap a result: its page opens at the row, lit for a moment', (tester) async {
    await pumpSettings(tester);
    expect(container.read(settingsSectionProvider), SettingsSection.display);
    await tester.enterText(k('settings-search-field'), 'hill');
    await settle(tester);
    expect(k('settings-search-results'), findsOneWidget);
    expect(k('settings-result-Hill hold assist'), findsOneWidget);

    await tester.tap(k('settings-result-Hill hold assist'));
    await settle(tester);
    await settle(tester);
    expect(container.read(settingsSectionProvider), SettingsSection.riding);
    expect(k('settings-search-results'), findsNothing);
    expect(tester.widget<TextField>(k('settings-search-field')).controller!.text, isEmpty);
    expect(k('settings-search-flash'), findsOneWidget);
    final row = find.ancestor(of: find.text('Hill hold assist'), matching: find.byType(ToggleRow));
    final flash = tester.getRect(k('settings-search-flash'));
    expect(flash.contains(tester.getCenter(row)), isTrue, reason: 'the light sits on the row');
    expect(AnalyticsLogger.instance.recent('ui', 'tap').last['data'], containsPair('target', 'settings-search'));

    await tester.pump(const Duration(seconds: 2));
    expect(k('settings-search-flash'), findsNothing);
  });

  testWidgets('every row found by its name opens at that row, lit', (tester) async {
    await pumpSettings(tester);
    final missed = <String>[];
    for (final e in settingsIndex.where((e) => !e.sometimes)) {
      await tester.enterText(k('settings-search-field'), e.title.replaceAll(' ›', ''));
      await settle(tester);
      expect(searchSettings(e.title).first.title, e.title, reason: 'the first answer to its own name');
      await tester.tap(k('settings-result-${e.title}'));
      await settle(tester);
      await settle(tester);
      expect(container.read(settingsSectionProvider), e.section, reason: e.title);
      final page = find.byKey(ValueKey(e.section));
      final label = find.descendant(of: page, matching: find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText())?.toLowerCase() == e.title.toLowerCase()));
      final flash = k('settings-search-flash');
      if (flash.evaluate().isEmpty || label.evaluate().isEmpty) {
        missed.add('${e.title}: no light');
        continue;
      }
      final r = tester.getRect(flash);
      final l = tester.getRect(label.first);
      if (!r.contains(l.center)) missed.add('${e.title}: light at $r, row at $l');
      if (l.top < 72 || l.bottom > 768) missed.add('${e.title}: row off screen at $l');
      await tester.pump(const Duration(seconds: 2));
    }
    expect(missed, isEmpty);
  });

  testWidgets('nothing found says so; the cross and a rail page clear the search', (tester) async {
    await pumpSettings(tester);
    await tester.enterText(k('settings-search-field'), 'xyzzy');
    await settle(tester);
    expect(find.text('Nothing in Settings matches "xyzzy".'), findsOneWidget);
    await tester.tap(k('settings-search-clear'));
    await settle(tester);
    expect(k('settings-search-results'), findsNothing);

    await tester.enterText(k('settings-search-field'), 'daytime');
    await settle(tester);
    expect(find.descendant(of: k('settings-result-Daytime running light'), matching: find.text('Lights')), findsOneWidget,
        reason: 'a heading that repeats the page is not said twice');

    await tester.enterText(k('settings-search-field'), 'volume');
    await settle(tester);
    expect(k('settings-search-results'), findsOneWidget);
    await tester.tap(k('section-sound'));
    await settle(tester);
    expect(k('settings-search-results'), findsNothing);
    expect(container.read(settingsSectionProvider), SettingsSection.sound);
  });
}
