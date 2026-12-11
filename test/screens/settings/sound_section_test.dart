import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/settings/sections/sound_section.dart';
import 'package:opendash/screens/settings/widgets.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/sound_settings.dart';

void main() {
  Future<void> pump(WidgetTester tester, {MockPlatformService? platform}) async {
    tester.view.physicalSize = const Size(1280, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [if (platform != null) platformServiceProvider.overrideWithValue(platform)],
      child: MaterialApp(
        home: Material(child: SingleChildScrollView(child: const SoundSection())),
      ),
    ));
    await tester.pump();
  }

  testWidgets('only what HHMIS carries is shown', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('preset-bolt')), findsOneWidget);
    expect(find.byKey(const ValueKey('preset-eclipse')), findsOneWidget);
    expect(find.text('Media volume'), findsOneWidget, reason: 'music and calls, as stock\'s Sounds page');
    expect(find.text('Motor sound volume'), findsOneWidget);
    expect(find.text('Motor Volume'), findsNothing);
    expect(find.text('Chime volume'), findsOneWidget);
    expect(find.byKey(const ValueKey('sound-mood-note')), findsOneWidget);
    expect(find.text('Sound volume'), findsNothing);
    expect(find.text('System sound'), findsNothing);
    expect(find.byKey(const ValueKey('param-bolt-0')), findsNothing);
    expect(find.byKey(const ValueKey('sound-reset')), findsNothing);
    expect(find.text('MOTOR SOUND'), findsOneWidget);
    expect(find.text('50%'), findsWidgets, reason: 'volumes carry their unit');
    expect(find.byKey(const ValueKey('engine-sound-switch')), findsNothing, reason: 'stock\'s switch reaches nothing; the slider is the switch');
  });

  testWidgets('Motor Sound reads Off at 0 and at a level the scooter hears as 0', (tester) async {
    await pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(SoundSection)));
    final n = container.read(soundSettingsProvider.notifier);
    n.setMotorVolume(0);
    await tester.pump();
    SliderRow slider() => tester.widget<SliderRow>(find.byKey(const ValueKey('motor-sound')));
    expect(slider().display, 'Off');
    n.setMotorVolume(3);
    await tester.pump();
    expect(slider().display, 'Off');
    n.setMotorVolume(50);
    await tester.pump();
    expect(slider().display, '50%');
    expect(slider().value, 50);
  });

  testWidgets('the chime slider shows the stream, and says so when Android will not move it', (tester) async {
    SoundSettingsNotifier.verifyDelay = Duration.zero;
    final platform = MockPlatformService()
      ..streams = {'chime': 7, 'chime_max': 7}
      ..chimeStreamRefused = true;
    await pump(tester, platform: platform);
    final container = ProviderScope.containerOf(tester.element(find.byType(SoundSection)));
    container.read(vehicleProvider.notifier).setLocked(false);
    container.read(soundSettingsProvider.notifier).readStreams();
    await tester.pump();
    SliderRow slider() => tester.widget<SliderRow>(find.widgetWithText(SliderRow, 'Chime volume'));
    expect(slider().display, '100%');
    expect(platform.chimeStreamSets, [4], reason: 'the saved 60 %');
    expect(find.text("The scooter's sounds are at 100 %. OpenDash could not change them."), findsOneWidget);
  });

  testWidgets('the chime\'s + and − move one of the scooter\'s steps, as the slider does', (tester) async {
    await pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(SoundSection)));
    container.read(vehicleProvider.notifier).setLocked(false);
    container.read(soundSettingsProvider.notifier).setChimeVolume(57);
    await tester.pump();
    int shown() => container.read(soundSettingsProvider).chimeShown;
    expect(shown(), 57);
    await tester.tap(find.byKey(const ValueKey('slider-plus-Chime volume')));
    await tester.pump();
    expect(shown(), 71, reason: 'one percent rounded back to the same step: + did nothing');
    await tester.tap(find.byKey(const ValueKey('slider-minus-Chime volume')));
    await tester.pump();
    expect(shown(), 57);
    await tester.tap(find.byKey(const ValueKey('slider-minus-Chime volume')));
    await tester.pump();
    expect(shown(), SoundSettingsNotifier.chimeLowest);
    await tester.tap(find.byKey(const ValueKey('slider-minus-Chime volume')));
    await tester.pump();
    expect(shown(), SoundSettingsNotifier.chimeLowest, reason: 'the lowest the scooter has');
  });

  test('the chime stops only on the levels the scooter has, 43 % at the lowest', () {
    expect(SoundSettingsNotifier.chimeLowest, 43);
    expect([for (final x in [0.0, 40.0, 43.0, 50.0, 57.25, 64.0, 71.5, 85.75, 100.0]) SoundSettingsNotifier.chimeStepPercent(x)],
        [43, 43, 43, 57, 57, 57, 71, 86, 100]);
    for (final p in [43, 57, 71, 86, 100]) {
      expect(SoundSettingsNotifier.percentOfStored((SoundSettingsNotifier.vehicleLevel(p) / 2).round()), p, reason: '$p % is stored as itself');
    }
  });

  testWidgets('at the lowest level the slider says why it goes no lower', (tester) async {
    final platform = MockPlatformService()..streams = {'chime': 3, 'chime_max': 7};
    await pump(tester, platform: platform);
    final container = ProviderScope.containerOf(tester.element(find.byType(SoundSection)));
    container.read(vehicleProvider.notifier).setLocked(false);
    container.read(soundSettingsProvider.notifier).readStreams();
    await tester.pump();
    SliderRow slider() => tester.widget<SliderRow>(find.widgetWithText(SliderRow, 'Chime volume'));
    expect(slider().min, 43);
    expect(slider().divisions, 4);
    expect(slider().display, '43%');
    expect(find.byKey(const ValueKey('chime-floor-note')), findsOneWidget);
  });
}
