import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/app_icon_cache.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';

import '../helpers/test_icons.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockPlatformService platform;
  late ProviderContainer c;
  setUp(() {
    platform = MockPlatformService();
    c = ProviderContainer(overrides: [
      platformServiceProvider.overrideWithValue(platform),
      appIconDecoderProvider.overrideWithValue(testIconDecoder),
    ]);
    addTearDown(c.dispose);
  });

  test('an icon is fetched once and kept in memory', () async {
    final cache = c.read(appIconCacheProvider);
    await cache.load('org.videolan.vlc');
    await cache.load('org.videolan.vlc');
    expect(platform.iconCalls, ['org.videolan.vlc']);
    expect(cache.peek('org.videolan.vlc'), isNotNull);
    expect(cache.count, 1);
  });

  test('a replaced package reloads its icon; a removed one drops it', () async {
    final cache = c.read(appIconCacheProvider);
    await cache.load('org.videolan.vlc');
    platform.emitPackage('org.videolan.vlc', 'replaced');
    await pumpEventQueue();
    await cache.pending;
    expect(platform.iconCalls, ['org.videolan.vlc', 'org.videolan.vlc']);
    expect(cache.peek('org.videolan.vlc'), isNotNull);
    platform.emitPackage('org.videolan.vlc', 'removed');
    await pumpEventQueue();
    expect(cache.peek('org.videolan.vlc'), isNull);
  });

  test('a replaced package never loaded is not loaded for it', () async {
    c.read(appIconCacheProvider);
    platform.emitPackage('org.other', 'replaced');
    await pumpEventQueue();
    expect(platform.iconCalls, isEmpty);
  });

  test('an unloaded icon is a placeholder, never a wait', () {
    expect(c.read(appIconCacheProvider).peek('com.unknown'), isNull);
  });

  test('nothing is written to disk', () {
    expect(File('lib/services/app_icon_cache.dart').readAsStringSync(), isNot(contains('dart:io')));
  });
}
