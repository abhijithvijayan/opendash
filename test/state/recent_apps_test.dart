import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/recent_apps.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<Map<Object?, Object?>> _logged(String cat, String evt) => [
  for (final e in AnalyticsLogger.instance.recent(cat, evt)) e['data']! as Map,
];

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  String pkg(String id) => appCatalog.firstWhere((a) => a.id == id).package;

  test('the never-close list holds every protected package and the front app', () {
    bool nc(String p) => neverClose(p,
        front: 'org.front', ime: 'com.google.android.inputmethod.latin', launcher: 'in.abhijithvijayan.opendash', catalog: appCatalog);
    for (final p in [
      'in.abhijithvijayan.opendash',
      'in.abhijithvijayan.opendash.helper',
      'com.olaelectric.hmiclient',
      'com.olaelectric.anything',
      'com.android.hmiserverapp',
      'com.ola.x',
      'com.google.android.inputmethod.latin',
      'com.android.systemui',
      'org.front',
      pkg('android-auto'),
      pkg('carplay'),
      pkg('maps'),
    ]) {
      expect(nc(p), isTrue, reason: p);
    }
    expect(nc('org.videolan.vlc'), isFalse);
  });

  late MockPlatformService platform;
  late ProviderContainer c;
  setUp(() {
    platform = MockPlatformService()
      ..recent = RecentRead(apps: [
        const RecentApp('org.videolan.vlc', 30),
        RecentApp(pkg('android-auto'), 20),
        RecentApp(pkg('weather'), 10),
      ]);
    c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
  });

  test('Recent lists newest first without protected apps', () async {
    await c.read(recentAppsProvider.notifier).refresh();
    expect(c.read(recentAppsProvider)!.map((a) => a.package), ['org.videolan.vlc', pkg('weather')]);
    expect(_logged('apps', 'recent').single, {'n': 2});
  });

  // Owner, 2026-12-22: Close all is the rider closing things on purpose.
  test('apps for the ride that have been in front are listed beside Recent, and Close all closes them too', () async {
    final n = c.read(recentAppsProvider.notifier);
    expect(n.kept, isEmpty);
    await n.refresh();
    expect(n.kept.map((a) => a.package), [pkg('android-auto')]);
    await n.closeAll();
    expect(platform.closed, containsAll([pkg('android-auto'), 'org.videolan.vlc', pkg('weather')]));
    expect(n.kept, isEmpty);
  });

  test('the rider\'s own Close on an app for the ride closes it, and it is off the row until opened again', () async {
    final n = c.read(recentAppsProvider.notifier);
    await n.refresh();
    await n.close(pkg('android-auto'));
    expect(platform.closed, [pkg('android-auto')]);
    expect(_logged('apps', 'clear').single, {'count': 1});
    expect(n.kept, isEmpty);
    await n.refresh();
    expect(n.kept, isEmpty);
    platform.recent = RecentRead(apps: [RecentApp(pkg('android-auto'), 40)]);
    await n.refresh();
    expect(n.kept.map((a) => a.package), [pkg('android-auto')]);
  });

  test('an app for the ride in front is closed by its own Close; any other app in front is left', () async {
    final n = c.read(recentAppsProvider.notifier);
    await n.refresh();
    platform.frontPackage = 'org.videolan.vlc';
    await n.close('org.videolan.vlc');
    expect(platform.closed, isEmpty);
    platform.frontPackage = pkg('android-auto');
    await n.close(pkg('android-auto'));
    expect(platform.closed, [pkg('android-auto')]);
  });

  test('a closed app is no longer the dashboard\'s way back', () async {
    final maps = appCatalog.firstWhere((a) => a.id == 'maps');
    platform.recent = RecentRead(apps: [RecentApp(maps.package, 20), RecentApp(pkg('weather'), 10)]);
    final n = c.read(recentAppsProvider.notifier);
    await n.refresh();
    c.read(projectionResumeProvider.notifier).offer(maps);
    await n.close(pkg('weather'));
    expect(c.read(projectionResumeProvider), maps);
    await n.close(maps.package);
    expect(c.read(projectionResumeProvider), isNull);
  });

  test('without usage access there is no Recent row', () async {
    platform.recent = null;
    await c.read(recentAppsProvider.notifier).refresh();
    expect(c.read(recentAppsProvider), isNull);
  });

  test('Close calls the polite close and hides the entry until the app is next opened', () async {
    await c.read(recentAppsProvider.notifier).refresh();
    await c.read(recentAppsProvider.notifier).close('org.videolan.vlc');
    expect(platform.closed, ['org.videolan.vlc']);
    expect(c.read(recentAppsProvider)!.map((a) => a.package), isNot(contains('org.videolan.vlc')));
    await c.read(recentAppsProvider.notifier).refresh();
    expect(c.read(recentAppsProvider)!.map((a) => a.package), isNot(contains('org.videolan.vlc')));
    platform.recent = RecentRead(apps: [const RecentApp('org.videolan.vlc', 40)]);
    await c.read(recentAppsProvider.notifier).refresh();
    expect(c.read(recentAppsProvider)!.first.package, 'org.videolan.vlc');
  });

  test('Close all logs only a count', () async {
    await c.read(recentAppsProvider.notifier).refresh();
    await c.read(recentAppsProvider.notifier).closeAll();
    expect(platform.closed, ['org.videolan.vlc', pkg('weather'), pkg('android-auto')]);
    expect(_logged('apps', 'clear').single, {'count': 3});
    expect(c.read(recentAppsProvider), isEmpty);
  });

  test('nothing protected is ever closed, even if asked', () async {
    await c.read(recentAppsProvider.notifier).refresh();
    platform.recent = RecentRead(apps: platform.recent!.apps, ime: 'com.example.keys', launcher: 'com.example.home');
    await c.read(recentAppsProvider.notifier).refresh();
    for (final p in ['com.olaelectric.hmiclient', 'in.abhijithvijayan.opendash.helper', 'com.example.keys', 'com.example.home']) {
      await c.read(recentAppsProvider.notifier).close(p);
    }
    expect(platform.closed, isEmpty);
  });

  test('top gives the newest few', () async {
    await c.read(recentAppsProvider.notifier).refresh();
    expect(c.read(recentAppsProvider.notifier).top(1).map((a) => a.package), ['org.videolan.vlc']);
  });

  test('no launcher, nothing without a launcher entry: Android\'s own pages stay out of Recent', () async {
    platform.recent = RecentRead(
      apps: [
        const RecentApp('com.android.launcher3', 50),
        const RecentApp('com.android.permissioncontroller', 40, launchable: false),
        const RecentApp('org.videolan.vlc', 30),
      ],
      homes: const {'com.android.launcher3', 'in.abhijithvijayan.opendash'},
    );
    await c.read(recentAppsProvider.notifier).refresh();
    expect(c.read(recentAppsProvider)!.map((a) => a.package), ['org.videolan.vlc']);
    await c.read(recentAppsProvider.notifier).close('com.android.launcher3');
    expect(platform.closed, isEmpty);
  });

  group('closed entries kept across a restart of OpenDash', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
    });
    tearDown(PrefsService.resetForTest);

    RecentRead read(int boot, int vlcAt) => RecentRead(apps: [RecentApp('org.videolan.vlc', vlcAt), RecentApp(pkg('weather'), 10)], boot: boot);

    test('stay hidden in the same boot, until the app is next opened', () async {
      platform.recent = read(7, 30);
      await c.read(recentAppsProvider.notifier).refresh();
      await c.read(recentAppsProvider.notifier).close('org.videolan.vlc');
      final again = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
      addTearDown(again.dispose);
      await again.read(recentAppsProvider.notifier).refresh();
      expect(again.read(recentAppsProvider)!.map((a) => a.package), [pkg('weather')]);
      platform.recent = read(7, 60);
      await again.read(recentAppsProvider.notifier).refresh();
      expect(again.read(recentAppsProvider)!.first.package, 'org.videolan.vlc');
    });

    test('forgotten after a reboot', () async {
      platform.recent = read(7, 30);
      await c.read(recentAppsProvider.notifier).refresh();
      await c.read(recentAppsProvider.notifier).close('org.videolan.vlc');
      platform.recent = read(8, 5);
      final again = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
      addTearDown(again.dispose);
      await again.read(recentAppsProvider.notifier).refresh();
      expect(again.read(recentAppsProvider)!.map((a) => a.package), contains('org.videolan.vlc'));
    });
  });
}
