import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/official_build.dart';

ApkInfo _signed(String? signer, [List<String> signers = const []]) =>
    ApkInfo(package: 'in.abhijithvijayan.opendash', versionCode: 1, versionName: '1', signer: signer, signers: signers);

void main() {
  // A clone under OpenDash's package, signed with its machine's debug key
  // (RITDASH HMI 1.0.0-beta.0, 2026-12-22).
  const debugKey = 'ffa13a4d470a86cad4320ead503fa1c17c014228afcf6e34ff4e3cb5a077eb0c';

  test("a release build is unofficial unless OpenDash's key signed it", () {
    expect(unofficialBuild(release: true, own: _signed(debugKey)), isTrue);
    expect(unofficialBuild(release: true, own: _signed(kReleaseCertSha256)), isFalse);
    expect(unofficialBuild(release: true, own: _signed(kReleaseCertSha256.toUpperCase())), isFalse);
    expect(unofficialBuild(release: true, own: _signed(debugKey, [kReleaseCertSha256])), isFalse, reason: 'a rotated key');
  });

  test('a debug build, or a signer that was not read, is never called unofficial', () {
    expect(unofficialBuild(release: false, own: _signed(debugKey)), isFalse);
    expect(unofficialBuild(release: true, own: null), isFalse);
    expect(unofficialBuild(release: true, own: _signed(null)), isFalse);
  });

  test('the provider asks Android for this app, in a release build only', () async {
    addTearDown(() => OfficialBuild.release = false);
    OfficialBuild.release = true;
    final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(MockPlatformService())]);
    addTearDown(c.dispose);
    expect(await c.read(unofficialBuildProvider.future), isTrue, reason: "the mock's own signer is not OpenDash's");
  });
}
