import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/profile_state.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

class ProfileSection extends ConsumerWidget {
  const ProfileSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Profile(ref.watch(profileProvider));
}

/// What HHMIS sent (the mock's demo names in the browser), nothing editable
/// (the names are set in the Ola app) and no invented riders.
class _Profile extends StatelessWidget {
  const _Profile(this.p);
  final UserProfile p;

  @override
  Widget build(BuildContext context) => Column(
        key: const ValueKey('profile-live'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The name never came on any of six scooters (logs read
          // 2026-11-29): an avatar over nothing reads as a broken page.
          if (p.name.isNotEmpty) ...[
            Center(
              child: Column(
                children: [
                  Container(
                    key: const ValueKey('profile-avatar'),
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: DashColors.slate),
                    child: Icon(Icons.person_rounded, size: 36, color: DashColors.ash),
                  ),
                  const SizedBox(height: 12),
                  Text(p.name, key: const ValueKey('profile-name'), style: DashText.value(24)),
                ],
              ),
            ),
            const SettingsDivider(),
          ],
          const SectionHeader('Scooter'),
          if (p.scooterName.isNotEmpty) KeyValueRow('Scooter name', p.scooterName),
          if (p.vehicleModel.isNotEmpty) KeyValueRow('Model', p.vehicleModel),
          const SizedBox(height: 8),
          Text('Names are set in the Ola app.', style: DashText.caption(20, color: DashColors.ash)),
          const SizedBox(height: 8),
          Text(
            'Each rider who unlocks with their own passcode keeps their own look, units, sound, riding settings and range estimate here.',
            key: const ValueKey('profile-per-rider'),
            style: DashText.caption(20, color: DashColors.ash),
          ),
        ],
      );
}
