import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/mock_provider.dart';
import '../../../state/sound_settings.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

class SoundSection extends ConsumerStatefulWidget {
  const SoundSection({super.key});

  static IconData iconFor(SoundPreset p) => switch (p) {
        SoundPreset.bolt => Icons.bolt_rounded,
        SoundPreset.vintage => Icons.speed_rounded,
        SoundPreset.eclipse => Icons.nightlight_round,
      };

  @override
  ConsumerState<SoundSection> createState() => _SoundSectionState();
}

class _SoundSectionState extends ConsumerState<SoundSection> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(soundSettingsProvider.notifier).readStreams();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(soundSettingsProvider);
    final media = ref.watch(vehicleProvider.select((v) => v.volume));
    final n = ref.read(soundSettingsProvider.notifier);
    bool picked(SoundPreset p) => !s.care && s.preset == p;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Motor sound'),
        // Stock's only engine-sound control: every HHMIS mutes the sound at
        // motor volume 0 and plays it above (its Engine Sound switch reaches
        // nothing), so the slider is the switch and 0 reads Off.
        SliderRow(
          key: const ValueKey('motor-sound'),
          label: 'Motor sound volume',
          value: s.motorVolume.toDouble(),
          display: s.motorSoundOn ? '${s.motorVolume}%' : 'Off',
          onChanged: (x) => n.setMotorVolume(x.round()),
        ),
        Text(
          'The motor hum while riding. Slide it all the way down to turn it off',
          key: const ValueKey('motor-sound-note'),
          style: DashText.caption(20),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final p in SoundPreset.values) ...[
              Expanded(
                child: SettingsCard(
                  key: ValueKey('preset-${p.name}'),
                  height: 136,
                  selected: picked(p),
                  background: picked(p) ? DashColors.bone.withValues(alpha: 0.06) : DashColors.inkLift,
                  onTap: () => n.setPreset(p),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(SoundSection.iconFor(p), size: 28, color: picked(p) ? DashColors.bone : DashColors.ash),
                      const Spacer(),
                      Text(p.label, style: DashText.value(20)),
                      const SizedBox(height: 4),
                      Text(p.tagline, style: DashText.caption(20), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ),
              if (p != SoundPreset.values.last) const SizedBox(width: 16),
            ],
          ],
        ),
        if (s.care) ...[
          const SizedBox(height: 12),
          Text(
            'The scooter is in Care, set on the stock dashboard. Pick one above to change it',
            key: const ValueKey('sound-care-note'),
            style: DashText.caption(20),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Also sets the chime style, and the mood the stock dashboard opens in.',
          key: const ValueKey('sound-mood-note'),
          style: DashText.caption(20),
        ),
        const SettingsDivider(),
        const SectionHeader('Volume'),
        // Stock's Sounds page has it; the same level as the volume popup.
        SliderRow(
          key: const ValueKey('media-volume'),
          label: 'Media volume',
          value: media.toDouble(),
          display: '$media%',
          onChanged: (x) => ref.read(vehicleProvider.notifier).setVolume(x.round(), announce: false),
        ),
        SliderRow(
          label: 'Chime volume',
          value: s.chimeShown.toDouble(),
          display: '${s.chimeShown}%',
          min: SoundSettingsNotifier.chimeLowest.toDouble(),
          divisions: 7 - SoundSettingsNotifier.chimeLowestStep,
          onChanged: (x) => n.setChimeVolume(SoundSettingsNotifier.chimeStepPercent(x)),
        ),
        if (s.chimeStuck)
          Text(
            "The scooter's sounds are at ${s.chimeShown} %. OpenDash could not change them.",
            key: const ValueKey('chime-stuck-note'),
            style: DashText.caption(20),
          )
        else if (s.chimeShown <= SoundSettingsNotifier.chimeLowest)
          Text(
            "The lowest the scooter's lock and unlock sounds go, as on the stock dashboard",
            key: const ValueKey('chime-floor-note'),
            style: DashText.caption(20),
          ),
      ],
    );
  }
}
