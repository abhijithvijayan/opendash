import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/scooter_model.dart';
import '../providers/mock_provider.dart';
import 'scooter_capabilities.dart';

class UserProfile {
  const UserProfile({
    this.name = 'Owner',
    this.scooterName = 'My S1 Pro',
    this.vehicleModel = 'S1 Pro',
  });

  final String name;
  final String scooterName;
  final String vehicleModel;
}

final profileProvider = NotifierProvider<ProfileNotifier, UserProfile>(ProfileNotifier.new);

/// Only the two names HHMIS sends are real (`STR_PROFILE_USER_NAME`,
/// `STR_PROFILE_SCOOTER_NAME`); the mock build shows demo names. Registration,
/// purchase date and the owner flag arrive in stock through callback TX 5
/// `onNewProfileDetailFetched`, which no log has captured yet, so they are
/// not shown.
// TODO(profile-details): registration, purchase date and the owner flag wait until a log captures
// callback TX 5 (onNewProfileDetailFetched) and its layout is read.
class ProfileNotifier extends Notifier<UserProfile> {
  @override
  UserProfile build() {
    if (!useAidlVehicle) return const UserProfile();
    final (name, scooter, type) = ref.watch(vehicleProvider.select((v) => (v.profileUserName, v.scooterBtName, v.vehicleType)));
    return UserProfile(
      name: name,
      scooterName: scooter,
      vehicleModel: ScooterModel.label(type, ref.watch(scooterCapabilitiesProvider).software),
    );
  }
}
