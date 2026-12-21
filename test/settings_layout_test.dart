import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/sections/riding_section.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/theme/colors.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/widgets/panel/widget_panel.dart';

void main() {
  late ProviderContainer container;
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenDashApp()));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    await settle(tester);
  }

  Future<void> pumpWidget(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: Scaffold(body: SizedBox(width: 600, child: child))),
    ));
    await tester.pump();
  }

  double sizeOf(WidgetTester tester, Finder f) => tester.widget<Text>(f).style!.fontSize!;

  group('settings text sizes', () {
    testWidgets('headers, rows, captions and values grew by two', (tester) async {
      await pumpWidget(
        tester,
        Column(
          children: [
            const SectionHeader('Head'),
            ToggleRow(label: 'Toggle', caption: 'Caption', value: true, onChanged: (_) {}),
            KeyValueRow('Key', 'Value'),
            SliderRow(label: 'Slide', value: 5, display: '5 u', onChanged: (_) {}),
            ChipRow<int>(options: const [1, 2], value: 1, label: (i) => 'chip$i', onSelected: (_) {}),
            PrimaryButton('Go', onTap: () {}),
            TextButtonLink('Link', onTap: () {}),
          ],
        ),
      );
      expect(sizeOf(tester, find.text('HEAD')), DashType.floor);
      expect(sizeOf(tester, find.text('Toggle')), 22, reason: 'a label reads above its caption by size, not only colour');
      expect(sizeOf(tester, find.text('Caption')), DashType.floor);
      expect(sizeOf(tester, find.text('Key')), 20);
      expect(sizeOf(tester, find.text('Value')), 20);
      expect(sizeOf(tester, find.text('Slide')), 22);
      expect(sizeOf(tester, find.text('5 u')), 20);
      expect(sizeOf(tester, find.text('chip1')), DashType.floor);
      expect(sizeOf(tester, find.text('Go')), 20);
      expect(sizeOf(tester, find.text('Link')), 20);
    });

    testWidgets('chips stand 16 apart, at least a touch wide, the chosen one ticked; an off switch has an ash edge', (tester) async {
      await pumpWidget(
        tester,
        Column(
          children: [
            ChipRow<int>(options: const [1, 2], value: 2, label: (i) => i == 1 ? 'C' : 'chip$i', onSelected: (_) {}),
            DashSwitch(value: false, onChanged: (_) {}),
          ],
        ),
      );
      final first = tester.getRect(find.ancestor(of: find.text('C'), matching: find.byType(AnimatedContainer)).first);
      final second = tester.getRect(find.ancestor(of: find.text('chip2'), matching: find.byType(AnimatedContainer)).first);
      expect(first.width, greaterThanOrEqualTo(DashTouch.min));
      expect(second.left - first.right, 16);
      expect(find.descendant(of: find.byType(ChipRow<int>), matching: find.byKey(const ValueKey('chip-chosen'))), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('chip-chosen'))).left, greaterThan(second.left), reason: 'the tick is in the chosen chip');
      final track = tester.widget<AnimatedContainer>(find.descendant(of: find.byType(DashSwitch), matching: find.byType(AnimatedContainer)));
      expect(((track.decoration! as BoxDecoration).border! as Border).top.color, DashColors.ash);
    });

    testWidgets('data card label and unit grew too', (tester) async {
      await pumpWidget(tester, const DataCard(label: 'Torque', value: 12, unit: 'Nm'));
      expect(sizeOf(tester, find.text('Torque')), DashType.floor);
      expect(sizeOf(tester, find.text('Nm')), DashType.floor);
    });
  });

  group('back arrow', () {
    testWidgets('is a 36px icon on a circle inside a 56px target', (tester) async {
      await pumpWidget(tester, BackArrow(key: const ValueKey('ba'), onTap: () {}));
      final size = tester.getSize(k('ba'));
      expect(size.width, greaterThanOrEqualTo(DashTouch.min));
      expect(size.height, greaterThanOrEqualTo(DashTouch.min));
      expect(tester.widget<Icon>(find.descendant(of: k('ba'), matching: find.byIcon(Icons.arrow_back_rounded))).size, 36);
      final circle = find.descendant(
        of: k('ba'),
        matching: find.byWidgetPredicate((w) => w is Container && (w.decoration as BoxDecoration?)?.shape == BoxShape.circle),
      );
      expect(circle, findsOneWidget);
    });

    testWidgets('the change passcode screen uses it', (tester) async {
      await pumpApp(tester);
      container.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      await tester.tap(k('section-safety'));
      await settle(tester);
      await tester.ensureVisible(k('safety-change-passcode'));
      await settle(tester);
      await tester.tap(k('safety-change-passcode'));
      await settle(tester);
      expect(k('passcode-back'), findsNothing, reason: 'the toolbar arrow is the only one');
      expect(find.descendant(of: k('toolbar-back'), matching: find.byType(BackArrow), matchRoot: true), findsOneWidget);
      await tester.tap(k('toolbar-back'));
      await settle(tester);
      expect(container.read(changePasscodeOpenProvider), isFalse);
      expect(container.read(settingsScreenOpenProvider), isTrue, reason: 'back leaves the sub-screen, not settings');
    });
  });

  group('riding settings across Riding, Safety & security and Lights', () {
    Future<List<String>> textsOf(WidgetTester tester, SettingsSection section, Type page) async {
      container.read(settingsSectionProvider.notifier).set(section);
      await settle(tester);
      expect(find.byType(page), findsOneWidget);
      return find
          .descendant(of: find.byType(page), matching: find.byType(Text), skipOffstage: false)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .toList();
    }

    testWidgets('each page keeps its features in the spec order', (tester) async {
      await pumpApp(tester);
      container.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      var texts = <String>[];
      int at(String t) {
        final i = texts.indexOf(t);
        expect(i, greaterThanOrEqualTo(0), reason: '$t present');
        return i;
      }

      texts = await textsOf(tester, SettingsSection.riding, RidingSection);
      expect(at('Speed limit warning'), lessThan(at('BRAKING')));
      expect(at('BRAKING'), lessThan(at('Regenerative braking')));
      expect(at('Regenerative braking'), lessThan(at('Hill hold assist')));
      expect(at('Hill hold assist'), lessThan(at('RIDING AIDS')));
      expect(at('RIDING AIDS'), lessThan(at('Adaptive power boost')));
      expect(at('Smart park'), lessThan(at('True Range')));

      texts = await textsOf(tester, SettingsSection.safety, SafetySection);
      expect(at('SAFETY'), lessThan(at('Side stand sensor')));
      expect(at('Side stand sensor'), lessThan(at('Motor cut-off')));
      expect(at('Motor cut-off'), lessThan(at('Fall detection')));
      expect(at('Fall detection'), lessThan(at('SECURITY')));
      expect(at('SECURITY'), lessThan(at('Tow/tamper detection')));
      // Tow/tamper detection carries its alarm sound chips; they stay with it.
      expect(at('Tow/tamper detection'), lessThan(at('Alarm sound')));
      expect(at('Alarm sound'), lessThan(at('Proximity unlock')));
      expect(at('Proximity unlock'), lessThan(at('Vacation mode')));
      expect(at('Vacation mode'), lessThan(at('Change passcode ›')));

      texts = await textsOf(tester, SettingsSection.lights, LightsSection);
      expect(at('LIGHTS'), lessThan(at('Smart headlight')));
      expect(at('Smart headlight'), lessThan(at('Daytime running light')));
      expect(at('Take-me-home lights'), lessThan(at('INDICATORS')));
      expect(at('INDICATORS'), lessThan(at('Auto-cancel indicators')));
      expect(texts, isNot(contains('BACKUP CONTROLS')), reason: 'in My scooter: a broken part is the scooter\'s, not a light\'s');
    });

    testWidgets('every riding feature is on one of the three pages, auto brightness on Display', (tester) async {
      await pumpApp(tester);
      container.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      final seen = <RidingFeature, int>{};
      for (final section in [SettingsSection.riding, SettingsSection.safety, SettingsSection.lights, SettingsSection.display]) {
        container.read(settingsSectionProvider.notifier).set(section);
        await settle(tester);
        for (final f in RidingFeature.values) {
          if (find.byKey(ValueKey('riding-${f.name}'), skipOffstage: false).evaluate().isNotEmpty) seen[f] = (seen[f] ?? 0) + 1;
        }
      }
      for (final f in RidingFeature.values) {
        expect(seen[f], f == RidingFeature.autoBrightness ? isNull : 1, reason: f.name);
      }
    });
  });
}
