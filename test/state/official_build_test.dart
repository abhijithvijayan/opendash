import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/official_build.dart';

class _Throws extends MockPlatformService {
  @override
  Future<ApkInfo?> installedInfo(String packageName) async => throw StateError('no PackageManager');
}

class _Signed extends MockPlatformService {
  _Signed(this.info);
  final ApkInfo? info;
  @override
  Future<ApkInfo?> installedInfo(String packageName) async => info;
}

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

  group("OpenDash's app list and gallery (catalogWithheldProvider)", () {
    setUp(AnalyticsLogger.instance.resetForTest);
    tearDown(() => OfficialBuild.release = false);

    Future<bool> withheld(MockPlatformService p, {bool release = true}) async {
      OfficialBuild.release = release;
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
      addTearDown(c.dispose);
      await c.read(unofficialBuildProvider.future);
      return c.read(catalogWithheldProvider);
    }

    test("withheld only from a release build positively signed by another key, logged once with the key's first 8 digits", () async {
      expect(await withheld(_Signed(_signed(kReleaseCertSha256))), isFalse, reason: 'official');
      expect(AnalyticsLogger.instance.recent('catalog', 'unofficial'), isEmpty);
      expect(await withheld(_Signed(_signed(debugKey))), isTrue, reason: 'another signer');
      expect(AnalyticsLogger.instance.recent('catalog', 'unofficial').map((e) => e['data']), [
        {'reason': 'signer', 'signer': 'ffa13a4d'},
      ]);
    });

    test('a debug or test build is never withheld, whatever signed it: the default in tests', () async {
      expect(OfficialBuild.release, isFalse);
      expect(await withheld(_Signed(_signed(debugKey)), release: false), isFalse);
    });

    test('an official build that cannot read its own signer is never locked out', () async {
      expect(await withheld(_Throws()), isFalse, reason: 'the read threw');
      expect(await withheld(_Signed(null)), isFalse, reason: 'Android had no answer');
      expect(await withheld(_Signed(_signed(null))), isFalse, reason: 'no signer in the answer');
      expect(AnalyticsLogger.instance.recent('catalog', 'unofficial'), isEmpty);
    });

    test('a test can say unofficial', () async {
      final c = ProviderContainer(overrides: [unofficialBuildProvider.overrideWith((ref) async => true)]);
      addTearDown(c.dispose);
      await c.read(unofficialBuildProvider.future);
      expect(c.read(catalogWithheldProvider), isTrue);
    });
  });
}
