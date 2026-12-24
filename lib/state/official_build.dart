import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';

/// The SHA-256 of OpenDash's release certificate, lowercase hex: what every
/// official build is signed with. Public, and the companion pins the same.
const kReleaseCertSha256 = '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee';

/// Whether [own], this app as Android has it installed, is an unofficial
/// build: a release-mode build signed by any key but OpenDash's. A copy
/// published under OpenDash's package with its own key (2026-12-22) reads
/// as OpenDash to Android; riders are told here. A debug or profile build,
/// or a signer that could not be read, is never called unofficial.
bool unofficialBuild({required bool release, required ApkInfo? own}) {
  if (!release || own == null) return false;
  final certs = {?own.signer?.toLowerCase(), for (final s in own.signers) s.toLowerCase()};
  return certs.isNotEmpty && !certs.contains(kReleaseCertSha256);
}

abstract final class OfficialBuild {
  /// [kReleaseMode], which a test cannot change.
  @visibleForTesting
  static bool release = kReleaseMode;
}

/// [unofficialBuild] for this app; false on the web and while unread.
final unofficialBuildProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb) return false;
  ApkInfo? own;
  try {
    own = await ref.read(platformServiceProvider).installedInfo(ownPackage);
  } catch (_) {}
  final unofficial = unofficialBuild(release: OfficialBuild.release, own: own);
  if (unofficial) {
    logEvent('build', 'unofficial', const {});
    final signer = own!.signer ?? own.signers.firstOrNull ?? '';
    logEvent('catalog', 'unofficial', {'reason': 'signer', 'signer': signer.length > 8 ? signer.substring(0, 8) : signer});
  }
  return unofficial;
});

/// Whether OpenDash's app list and theme gallery are withheld: only in an
/// unofficial build, so a copy published under OpenDash's package sets up
/// its own instead of riding on OpenDash's. A deliberate speed bump, not a
/// lock: a fork can take it out. Notices, flagged-app warnings, installed
/// apps and OpenDash's own update are never withheld, and an official build
/// whose signer could not be read is never called unofficial. The catalogue
/// itself is untouched: older builds and the companion read it as before.
final catalogWithheldProvider = Provider<bool>((ref) => ref.watch(unofficialBuildProvider).value ?? false);

/// [catalogWithheldProvider] once the signer has been read, for a step that
/// is about to fetch. False when the read failed.
Future<bool> catalogWithheld(Ref ref) async {
  try {
    return await ref.read(unofficialBuildProvider.future);
  } catch (_) {
    return false;
  }
}

/// What an unofficial build says where the app list or gallery would be.
const kCatalogWithheldText =
    "This isn't an official OpenDash build, so it can't use OpenDash's app list. "
    'Get the official OpenDash from the OpenDash Companion.';
