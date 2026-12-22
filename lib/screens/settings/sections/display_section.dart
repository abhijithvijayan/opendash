import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/active_theme.dart';


import '../../../providers/mock_provider.dart';
import '../../../state/format_settings.dart';
import '../../../state/settings_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';
import 'general_section.dart' show ShortcutChoiceSection;
import '../../../theme/tokens.dart';
import '../theme_library_screen.dart';
import '../../../state/theme_state.dart';
import '../../../state/auto_brightness.dart';
import '../../../state/riding_settings.dart';
import '../../../state/sun_times.dart';

class DisplaySection extends ConsumerWidget {
  const DisplaySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = ref.watch(brightnessProvider);
    final autoBrightnessOn = ref.watch(ridingSettingsProvider.select((r) => r.isOn(RidingFeature.autoBrightness)));
    final levels = ref.watch(autoBrightnessProvider);
    final sensorDrives = ref.watch(vehicleProvider.select((v) => v.ambientReading != null));
    final auto = ref.watch(autoDarkModeProvider);
    final appearance = ref.watch(appearanceProvider);
    final bounds = AutoThemeScheduler.bounds(auto, ref.watch(sunTimesProvider));
    final schedule = auto.mode == AutoThemeMode.ambientSensor
        ? _Schedule.sensor
        : auto.followSun
        ? _Schedule.sun
        : _Schedule.custom;
    final skin = ref.watch(activeSkinProvider);
    final use24 = ref.watch(use24HourProvider);
    String time(TimeOfDay t) => formatTime(t, use24Hour: use24);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // First: what riders come to Display for, and the way to more themes.
        const ThemeLibraryLink(),
        const SizedBox(height: 24),
        const SectionHeader('Screen'),
        ToggleRow(
          key: const ValueKey('display-autoBrightness'),
          label: RidingFeature.autoBrightness.label,
          // What it does; the level now is said once, under the sliders.
          caption: RidingFeature.autoBrightness.caption,
          value: autoBrightnessOn,
          onChanged: (on) => ref.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.autoBrightness, on),
        ),
        const SizedBox(height: 8),
        if (!autoBrightnessOn)
          SliderRow(
            label: 'Brightness',
            value: brightness.toDouble(),
            display: '$brightness%',
            onChanged: (x) => ref.read(brightnessProvider.notifier).set(x.round(), persist: false),
            onChangeEnd: (x) => ref.read(brightnessProvider.notifier).set(x.round()),
          )
        else if (!sensorDrives) ...[
          SliderRow(
            key: const ValueKey('auto-brightness-day'),
            label: 'Day brightness',
            value: levels.day.toDouble(),
            display: '${levels.day}%',
            onChanged: (x) => ref.read(autoBrightnessProvider.notifier).setDay(x.round(), commit: false),
            onChangeEnd: (x) => ref.read(autoBrightnessProvider.notifier).setDay(x.round()),
          ),
          SliderRow(
            key: const ValueKey('auto-brightness-night'),
            label: 'Night brightness',
            value: levels.night.toDouble(),
            display: '${levels.night}%',
            onChanged: (x) => ref.read(autoBrightnessProvider.notifier).setNight(x.round(), commit: false),
            onChangeEnd: (x) => ref.read(autoBrightnessProvider.notifier).setNight(x.round()),
          ),
          _BrightnessNote('Now $brightness%. The screen moves between the two around sunrise and in the hour before sunset.'),
        ],
        const SettingsDivider(),
        // How the dash looks first, as phones have it: the one switch, then
        // the theme, then its light and dark styles right under it. The
        // light styles used to sit three sections down, under the shortcut
        // key, and the theme grid showed only dark ones at night (owner,
        // 2026-12-01).
        const SectionHeader('Appearance'),
        ChipRow<Appearance>(
          key: const ValueKey('appearance'),
          options: Appearance.values,
          value: appearance,
          label: (a) => a.label,
          onSelected: (a) => ref.read(dayNightStylesProvider.notifier).setAppearance(a, source: 'settings'),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Text(
            // A theme made for one side keeps it: say so, so the switch never looks broken.
            skin.onlySide != null
                ? '${skin.name} is ${skin.onlySide} only: it looks the same by day and by night.'
                : switch (appearance) {
              Appearance.light => 'The light style, day and night.',
              Appearance.dark => 'The dark style, day and night.',
              Appearance.auto => switch (schedule) {
                  _Schedule.sun => 'Light from sunrise (${time(bounds.light)}), dark from sunset (${time(bounds.dark)}).',
                  _Schedule.custom => 'Light from ${time(auto.lightAfter)}, dark from ${time(auto.darkAfter)}.',
                  _Schedule.sensor => "The scooter's light sensor decides: light in daylight, dark when it gets dark.",
                },
            },
            key: const ValueKey('appearance-description'),
            style: DashText.caption(20, color: DashColors.ash),
          ),
        ),
        AnimatedSize(
          duration: DashMotion.fast,
          curve: DashMotion.valueCurve,
          alignment: Alignment.topLeft,
          child: appearance != Appearance.auto
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ChipRow<_Schedule>(
                        key: const ValueKey('auto-theme-schedule'),
                        options: [
                          _Schedule.sun,
                          _Schedule.custom,
                          if (AutoThemeMode.offered.contains(AutoThemeMode.ambientSensor)) _Schedule.sensor,
                        ],
                        value: schedule,
                        label: (k) => k.label,
                        onSelected: (k) {
                          final n = ref.read(autoDarkModeProvider.notifier);
                          n.setMode(k == _Schedule.sensor ? AutoThemeMode.ambientSensor : AutoThemeMode.timeBased, toast: false);
                          if (k != _Schedule.sensor) n.setFollowSun(k == _Schedule.sun);
                        },
                      ),
                      if (schedule == _Schedule.custom)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Row(
                            children: [
                              TimeStepField(
                                label: 'Light after',
                                value: auto.lightAfter,
                                onChanged: ref.read(autoDarkModeProvider.notifier).setLightAfter,
                              ),
                              const SizedBox(width: 24),
                              TimeStepField(
                                label: 'Dark after',
                                value: auto.darkAfter,
                                onChanged: ref.read(autoDarkModeProvider.notifier).setDarkAfter,
                              ),
                            ],
                          ),
                        ),
                      if (schedule == _Schedule.sensor && !ref.watch(vehicleProvider.select((v) => v.ambientUsable)))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            "This scooter's light sensor hasn't shown usable readings yet. Sunset to sunrise decides instead.",
                            key: const ValueKey('auto-theme-sensor-note'),
                            style: DashText.caption(20, color: DashColors.warning),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 24),

        const SectionHeader('Shortcut key'),
        const ShortcutChoiceSection(),
      ],
    );
  }
}

class _BrightnessNote extends StatelessWidget {
  const _BrightnessNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        key: const ValueKey('auto-brightness-note'),
        padding: const EdgeInsets.only(top: 6),
        child: Text(text, style: DashText.caption(20, color: DashColors.ash)),
      );
}

/// How auto appearance decides.
enum _Schedule {
  sun('Sunset to sunrise'),
  custom('Custom'),
  sensor('Light sensor');

  const _Schedule(this.label);
  final String label;
}

