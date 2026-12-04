import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/active_theme.dart';
import '../../../state/apps_state.dart';
import '../../../state/custom_background.dart';
import '../../../state/shortcut_key.dart';
import '../../../state/theme_offer.dart';

import '../../../providers/mock_provider.dart';
import '../../../state/format_settings.dart';
import '../../../state/settings_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';
import '../../../theme/tokens.dart';
import 'theme_picker.dart';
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
    final chosen = ref.watch(themeProvider);
    final styles = ref.watch(dayNightStylesProvider);
    final skin = ref.watch(activeSkinProvider);
    final use24 = ref.watch(use24HourProvider);
    final dateOrder = ref.watch(dateOrderProvider);
    final useMiles = ref.watch(useMilesProvider);
    final useF = ref.watch(useFahrenheitProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Screen'),
        ToggleRow(
          key: const ValueKey('display-autoBrightness'),
          label: RidingFeature.autoBrightness.label,
          // Keep the current behavior with the feature description in one line.
          caption: autoBrightnessCaption(on: autoBrightnessOn, level: brightness),
          value: autoBrightnessOn,
          onChanged: (on) => ref.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.autoBrightness, on),
        ),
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
            switch (appearance) {
              Appearance.light => skin.hasDay ? 'The light style, day and night.' : '${skin.name} has no light style: it looks the same either way.',
              Appearance.dark => 'The dark style, day and night.',
              Appearance.auto => switch (schedule) {
                  _Schedule.sun => 'Light from sunrise (${_hhmm(bounds.light)}), dark from sunset (${_hhmm(bounds.dark)}).',
                  _Schedule.custom => 'Light from ${_hhmm(auto.lightAfter)}, dark from ${_hhmm(auto.darkAfter)}.',
                  _Schedule.sensor => "The scooter's light sensor decides: light in daylight, dark when it gets dark.",
                },
            },
            key: const ValueKey('appearance-description'),
            style: DashText.caption(18, color: DashColors.ash),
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
                            style: DashText.caption(18, color: DashColors.warning),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 24),
        // Its heading inside: the list scrolls into view with it.
        const ThemeList(),
        const SizedBox(height: 24),
        if (!skin.hasDay) ...[
          const SectionHeader('Style'),
          StyleCards(
            key: const ValueKey('styles-all'),
            styles: [for (final p in skin.palettes) p.palette],
            selected: chosen.name,
            onPick: ref.read(themeProvider.notifier).setTheme,
          ),
        ] else ...[
          // Both sides always: the one not on screen is a tap away, and a
          // tap on it shows it (for a moment, while auto decides).
          const SectionHeader('Light style'),
          StyleCards(
            key: const ValueKey('styles-day'),
            styles: [for (final p in skin.palettes) if (p.palette.isLight) p.palette],
            selected: styles.day.name,
            onScreen: chosen.isLight ? chosen.name : null,
            onPick: ref.read(dayNightStylesProvider.notifier).setDay,
          ),
          const SizedBox(height: 24),
          const SectionHeader('Dark style'),
          StyleCards(
            key: const ValueKey('styles-night'),
            styles: [for (final p in skin.palettes) if (!p.palette.isLight) p.palette],
            selected: styles.night.name,
            onScreen: chosen.isLight ? null : chosen.name,
            onPick: ref.read(dayNightStylesProvider.notifier).setNight,
          ),
        ],
        const SizedBox(height: 24),
        _AuraBackgroundSection(isAuraActive: skin.id == 'aura'),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: GestureDetector(
            key: const ValueKey('theme-guide-replay'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              ref.read(settingsScreenOpenProvider.notifier).close();
              ref.read(themeGuideProvider.notifier).replay();
            },
            child: SizedBox(
              height: DashTouch.row,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Show where things are on ${skin.name}', style: DashText.value(20, color: DashColors.bone)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        const SectionHeader('Shortcut key'),
        const _ShortcutChoice(),
        const SizedBox(height: 24),
        const SectionHeader('Custom accents'),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text('For the style on screen now.', style: DashText.caption(18, color: DashColors.ash)),
        ),
        const AccentPicker(),
        // Set once and left alone, so they sit under the theme, which the
        // rider comes here to change.
        const SettingsDivider(),
        const SectionHeader('Formats'),
        Text('Time format', style: DashText.caption(18)),
        const SizedBox(height: 8),
        ChipRow<bool>(
          key: const ValueKey('time-format'),
          options: const [false, true],
          value: use24,
          label: (v) => v ? '24-hour' : '12-hour',
          onSelected: ref.read(use24HourProvider.notifier).set,
        ),
        const SizedBox(height: 16),
        Text('Lock screen date', style: DashText.caption(18)),
        const SizedBox(height: 8),
        ChipRow<DateOrder>(
          key: const ValueKey('date-format'),
          options: DateOrder.values,
          value: dateOrder,
          label: (o) => o.label,
          onSelected: ref.read(dateOrderProvider.notifier).set,
        ),
        const SizedBox(height: 16),
        Text('Distance', style: DashText.caption(18)),
        const SizedBox(height: 8),
        ChipRow<bool>(
          key: const ValueKey('distance-unit'),
          options: const [false, true],
          value: useMiles,
          label: distanceUnit,
          onSelected: ref.read(useMilesProvider.notifier).set,
        ),
        const SizedBox(height: 16),
        Text('Temperature', style: DashText.caption(18)),
        const SizedBox(height: 8),
        ChipRow<bool>(
          key: const ValueKey('temp-unit'),
          options: const [false, true],
          value: useF,
          label: tempUnit,
          onSelected: ref.read(useFahrenheitProvider.notifier).set,
        ),
      ],
    );
  }
}

/// The app on the dashboard's shortcut key, each choice saying whether it is
/// on the head unit; one that is not may still be chosen (the key offers to
/// get it).
class _ShortcutChoice extends ConsumerWidget {
  const _ShortcutChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(shortcutAppProvider);
    final status = ref.watch(appManagerProvider);
    final choices = ref.watch(shortcutChoicesProvider);
    final skin = ref.watch(activeSkinProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChipRow<String>(
          key: const ValueKey('shortcut-key-choice'),
          options: [for (final a in choices) a.id, shortcutNone],
          value: shown?.id ?? shortcutNone,
          label: (id) {
            if (id == shortcutNone) return 'None';
            final a = choices.firstWhere((a) => a.id == id);
            // Two apps can share a plain name (Brave and DuckDuckGo are both
            // "Browser"): the picker says which.
            final twin = choices.where((o) => o.name == a.name).length > 1;
            final name = twin ? '${a.name} (${a.appName})' : a.name;
            return (status[id]?.present ?? false) ? name : '$name, not installed';
          },
          onSelected: ref.read(shortcutChoiceProvider.notifier).choose,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Text(
            'One tap on the dashboard, ${skin.id == 'classic' ? 'beside the trunk' : 'in the bottom row'}. '
            '${_andList([for (final a in choices) if (a.usableWhileRiding) a.name])} open on the move too, the others when stopped.',
            key: const ValueKey('shortcut-key-description'),
            style: DashText.caption(18, color: DashColors.ash),
          ),
        ),
      ],
    );
  }
}

String _andList(List<String> names) =>
    names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

class _BrightnessNote extends StatelessWidget {
  const _BrightnessNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        key: const ValueKey('auto-brightness-note'),
        padding: const EdgeInsets.only(top: 6),
        child: Text(text, style: DashText.caption(18, color: DashColors.ash)),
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

String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _AuraBackgroundSection extends ConsumerWidget {
  const _AuraBackgroundSection({required this.isAuraActive});
  final bool isAuraActive;

  Future<void> _pickPathDialog(
    BuildContext context,
    WidgetRef ref,
    String? currentPath, {
    required bool forLockScreen,
  }) async {
    final controller = TextEditingController(text: currentPath ?? '');
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: DashColors.inkLift,
        title: Text(
          forLockScreen ? 'Lock screen image path' : 'Background image path',
          style: DashText.value(22, color: DashColors.bone),
        ),
        content: TextField(
          controller: controller,
          style: DashText.value(18, color: DashColors.bone),
          decoration: InputDecoration(
            hintText: '/sdcard/Pictures/wallpaper.jpg',
            hintStyle: DashText.caption(16, color: DashColors.ash),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: DashText.value(18, color: DashColors.ash)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text('Apply', style: DashText.value(18, color: DashColors.bone)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (chosen != null && chosen.isNotEmpty) {
      final notifier = ref.read(customBackgroundProvider.notifier);
      if (forLockScreen) {
        await notifier.setLockImagePath(chosen);
      } else {
        await notifier.setImagePath(chosen);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    final adaptive = bg.adaptive;
    final opacityPct = (bg.scrimOpacity * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Custom Background'),
        if (!isAuraActive)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Select Aura Dual theme to display custom backgrounds on the dashboard and lock screen.',
                    style: DashText.caption(16, color: DashColors.warning),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: () {
                    ref.read(storedThemeIdProvider.notifier).set('aura');
                  },
                  child: const Text('Use Aura Dual'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            bg.hasImage
                ? 'Dashboard: ${bg.imagePath}'
                : 'Set an image file path; Aura Dual adapts card tint & border automatically.',
            style: DashText.caption(18, color: DashColors.ash),
          ),
        ),
        Row(
          children: [
            ElevatedButton(
              onPressed: () => _pickPathDialog(context, ref, bg.imagePath, forLockScreen: false),
              child: Text(bg.hasImage ? 'Change URL / path' : 'Set URL / path'),
            ),
            if (bg.hasImage) ...[
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: () => ref.read(customBackgroundProvider.notifier).clearImage(),
                child: const Text('Clear'),
              ),
              if (adaptive != null) ...[
                const SizedBox(width: 16),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: adaptive.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: DashColors.bone, width: 1.5),
                  ),
                ),
                const SizedBox(width: 8),
                Text('Adaptive tint', style: DashText.caption(16, color: DashColors.ash)),
              ],
            ],
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in AuraPresetWallpaper.values)
              ChoiceChip(
                label: Text(preset.label),
                selected: bg.imagePath == preset.id,
                onSelected: (_) => ref.read(customBackgroundProvider.notifier).setImagePath(preset.id),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            bg.hasLockImage
                ? 'Lock screen: ${bg.lockImagePath}'
                : 'Lock screen: uses dashboard image unless a custom one is set.',
            style: DashText.caption(16, color: DashColors.ash),
          ),
        ),
        Row(
          children: [
            ElevatedButton(
              onPressed: () => _pickPathDialog(context, ref, bg.lockImagePath, forLockScreen: true),
              child: Text(bg.hasLockImage ? 'Change lock URL / path' : 'Set lock URL / path'),
            ),
            if (bg.hasLockImage) ...[
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: () => ref.read(customBackgroundProvider.notifier).clearLockImage(),
                child: const Text('Use dashboard'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in AuraPresetWallpaper.values)
              ChoiceChip(
                label: Text('Lock: ${preset.label}'),
                selected: bg.lockImagePath == preset.id,
                onSelected: (_) => ref.read(customBackgroundProvider.notifier).setLockImagePath(preset.id),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SliderRow(
          label: 'Card scrim opacity',
          min: 45,
          max: 95,
          value: opacityPct.toDouble(),
          display: '$opacityPct%',
          onChanged: (v) => ref.read(customBackgroundProvider.notifier).setScrimOpacity(v / 100.0),
          onChangeEnd: (v) => ref.read(customBackgroundProvider.notifier).setScrimOpacity(v / 100.0),
        ),
      ],
    );
  }
}
