import 'package:opendash/themes/engine/core_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/main.dart';
import 'package:opendash/screens/dashboard/dashboard_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/theme_offer.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/widget_panel_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/indicators/telltale_strip.dart';
import 'package:opendash/widgets/status_bar/status_bar.dart';

import 'host_test_themes.dart';

/// Classic's cluster with every other host choice: the quick controls pulled
/// from the top, Apps by a key in the cluster, the tell-tales in the strip.
class _Elsewhere extends DashSkin {
  const _Elsewhere();
  @override
  String get id => 'elsewhere';
  @override
  String get name => 'Elsewhere';
  @override
  List<PaletteSpec> get palettes => classicTheme.palettes;
  @override
  List<ProtectedRegion> get protectedRegions => const [];
  @override
  HostChoices get host => const HostChoices(
    quickControls: QuickControlsPull.topPull,
    appsEntry: {AppsEntry.clusterKey},
    telltales: TelltaleAnchor.inStatus,
  );
  @override
  Widget buildCluster(ClusterKit kit) => Stack(
    children: [
      Positioned.fill(child: classicTheme.buildCluster(kit)),
      Positioned(left: 210, top: 520, child: kit.appsKey()),
    ],
  );
}

Future<ProviderContainer> boot(WidgetTester tester, DashSkin theme) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [chosenSkinProvider.overrideWithValue(theme)],
      child: const OpenDashApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  c.read(vehicleProvider.notifier)
    ..setVehicleState(VehicleState.ready)
    ..setMediaPlaying(true);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  return c;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  group('validation', () {
    test(
      "Classic's choices are valid",
      () => expect(const HostChoices().validate(), isEmpty),
    );

    test('the strip\'s slots, a clear strip and the strip on charging need it at the bottom', () {
      for (final strip in const [
        StripStyle(slots: {StripSlot.leading}),
        StripStyle(clear: true),
        StripStyle(onCharging: true),
      ]) {
        expect(HostChoices(strip: strip).validate(), [StripStyle.needsBottom]);
        expect(
          HostChoices(statusStrip: StripEdge.bottom, strip: strip).validate(),
          isEmpty,
        );
      }
    });

    test('the centred lock keeps its keys in the middle and its face in a band under them', () {
      const lock = LockStyle(
        layout: LockLayout.centre,
        keypadCentreX: 900,
        faceLeft: 300,
      );
      expect(lock.validate(), isEmpty);
      expect(lock.keypadRect.center.dx, 640);
      expect(lock.faceRect, LockStyle.centreFace);
      expect(
        lock.faceRect.top,
        greaterThanOrEqualTo(lock.keypadRect.bottom + 16),
      );
      expect(
        lock.emergencyRoom.right,
        lessThanOrEqualTo(lock.keypadRect.left - 24),
      );
      expect(
        lock.wayOutRoom.left,
        greaterThanOrEqualTo(lock.keypadRect.right + 24),
      );
      expect(lock.emergencyRoom.height, 112);
      expect(const LockStyle().emergencyRoom.top, LockStyle.faceBottom);
    });
    test('no way into Apps is refused', () {
      expect(const HostChoices(appsEntry: {}).validate(), ['no way into Apps']);
    });
    // Core hangs the band or shade under the tell-tale row and draws the
    // tell-tales above it, so a top pull never covers them (conformance
    // lights every one, turning, under a banner, on the move).
    test('a top pull goes with tell-tales under the strip or in it', () {
      expect(
        const HostChoices(quickControls: QuickControlsPull.topPull).validate(),
        isEmpty,
      );
      expect(
        const HostChoices(
          quickControls: QuickControlsPull.topPull,
          shade: ShadeStyle(),
        ).validate(),
        isEmpty,
      );
      expect(
        const HostChoices(
          quickControls: QuickControlsPull.topPull,
          telltales: TelltaleAnchor.inStatus,
        ).validate(),
        isEmpty,
      );
    });
    test('what moved between two themes is exactly what differs', () {
      expect(const _Elsewhere().host.changesFrom(const HostChoices()), [
        HostChange.quickControls,
        HostChange.appsEntry,
      ]);
      expect(const HostChoices().changesFrom(const HostChoices()), isEmpty);
      expect(const BottomStripTheme().host.changesFrom(const HostChoices()), [
        HostChange.statusStrip,
        HostChange.nav,
      ]);
      expect(const HostChoices().changesFrom(const BottomStripTheme().host), [
        HostChange.statusStrip,
        HostChange.nav,
      ]);
      expect(const TopRightPullTheme().host.changesFrom(const HostChoices()), [
        HostChange.quickControls,
      ]);
      expect(
        const TopRightPullTheme().host.changesFrom(const _Elsewhere().host),
        [HostChange.quickControls, HostChange.appsEntry],
      );
    });

    // With the strip at the bottom there is no strip at the top to pull
    // from, and the top corners keep the turn signals.
    test('a pull from the top with a bottom strip is refused', () {
      const refusal =
          'quick controls pulled from the top need the status strip at the top';
      expect(
        const HostChoices(
          statusStrip: StripEdge.bottom,
          quickControls: QuickControlsPull.topRightPull,
        ).validate(),
        [refusal],
      );
      expect(
        const HostChoices(
          statusStrip: StripEdge.bottom,
          quickControls: QuickControlsPull.topPull,
          telltales: TelltaleAnchor.inStatus,
        ).validate(),
        contains(refusal),
      );
    });

    test('tell-tales in a bottom strip are refused: they belong where the rider looks', () {
      expect(
        const HostChoices(
          statusStrip: StripEdge.bottom,
          telltales: TelltaleAnchor.inStatus,
        ).validate(),
        [
          'tell-tales in a bottom strip would sit at the edge furthest from the road',
        ],
      );
    });

    test('a bottom strip takes every other choice', () {
      expect(
        const HostChoices(statusStrip: StripEdge.bottom).validate(),
        isEmpty,
      );
      expect(
        const HostChoices(
          statusStrip: StripEdge.bottom,
          appsEntry: {AppsEntry.clusterKey},
          nav: NavPlacement.cluster,
        ).validate(),
        isEmpty,
      );
    });

    // The panel hangs at the right; the tell-tale row grows from the left
    // and ends far short of it (conformance lights every one).
    test('a top-right pull goes with tell-tales under the strip or in it', () {
      expect(
        const HostChoices(quickControls: QuickControlsPull.topRightPull)
            .validate(),
        isEmpty,
      );
      expect(
        const HostChoices(
          quickControls: QuickControlsPull.topRightPull,
          telltales: TelltaleAnchor.inStatus,
        ).validate(),
        isEmpty,
      );
    });

    test('the guide names each new place', () {
      const bottom = HostChoices(statusStrip: StripEdge.bottom);
      expect(hintFor(HostChange.statusStrip, bottom), contains('bottom'));
      expect(
        hintFor(HostChange.statusStrip, const HostChoices()),
        contains('top'),
      );
      expect(
        hintFor(
          HostChange.quickControls,
          const HostChoices(quickControls: QuickControlsPull.topRightPull),
        ),
        contains('right'),
      );
    });

    // A pull from anywhere on the strip drops the whole shade; the edge
    // panel grows a column of the same cards and brightness at a stop. The
    // top-right panel hangs under the strip with no room for either.
    test('a shade goes with every pull: from the top, the top-right or the right edge', () {
      const shade = ShadeStyle();
      expect(
        const HostChoices(
          quickControls: QuickControlsPull.topPull,
          telltales: TelltaleAnchor.inStatus,
          shade: shade,
        ).validate(),
        isEmpty,
      );
      expect(const HostChoices(shade: shade).validate(), isEmpty);
      expect(
        const HostChoices(
          statusStrip: StripEdge.bottom,
          shade: shade,
        ).validate(),
        isEmpty,
      );
      expect(
        const HostChoices(
          quickControls: QuickControlsPull.topRightPull,
          shade: shade,
        ).validate(),
        isEmpty,
      );
    });

    test('the guide names the cards with the edge panel too', () {
      const edge = HostChoices(shade: ShadeStyle());
      expect(edge.changesFrom(const HostChoices()), [HostChange.quickControls]);
      expect(
        hintFor(HostChange.quickControls, edge),
        allOf(contains('Wi-Fi'), contains('right edge')),
      );
      expect(
        hintFor(HostChange.quickControls, const HostChoices()),
        isNot(contains('Wi-Fi')),
      );
      expect(
        hintFor(HostChange.quickControls, const RightEdgeTheme().host),
        contains('right edge'),
      );
      // Every theme's quick controls are pulled from the top, as Classic's
      // (owner, 2026-12-12): a switch never moves them.
      expect(
        hintFor(HostChange.quickControls, classicTheme.host),
        contains('Pull down from the top'),
      );
      expect(
        themeById('apex').host.quickControls,
        QuickControlsPull.topPull,
      );
      expect(
        themeById('apex').host.changesFrom(classicTheme.host),
        isNot(contains(HostChange.quickControls)),
      );
    });

    test('a volume meter needs a place on the dashboard, under the strip and on the glass', () {
      expect(const HostChoices(volume: VolumeLook()).validate(), isEmpty);
      expect(
        const HostChoices(
          volume: VolumeLook(style: VolumeStyle.meter, at: Offset(676, 172)),
        ).validate(),
        isEmpty,
      );
      expect(
        const HostChoices(volume: VolumeLook(style: VolumeStyle.meter))
            .validate(),
        ['a volume meter needs its place on the dashboard'],
      );
      for (final at in const [
        Offset(676, 20),
        Offset(1200, 172),
        Offset(676, 600),
        Offset(-4, 172),
      ]) {
        expect(
          HostChoices(
            volume: VolumeLook(style: VolumeStyle.meter, at: at),
          ).validate(),
          ['the volume meter must lie on the dashboard, under the status strip'],
          reason: '$at',
        );
      }
    });

    test('a shade where there was a band counts as moved quick controls; the volume look does not', () {
      const band = HostChoices(
        quickControls: QuickControlsPull.topPull,
        telltales: TelltaleAnchor.inStatus,
      );
      const shade = HostChoices(
        quickControls: QuickControlsPull.topPull,
        telltales: TelltaleAnchor.inStatus,
        shade: ShadeStyle(),
      );
      expect(shade.changesFrom(band), [HostChange.quickControls]);
      expect(
        const HostChoices(
          volume: VolumeLook(style: VolumeStyle.meter, at: Offset(676, 172)),
        ).changesFrom(const HostChoices()),
        isEmpty,
      );
      expect(hintFor(HostChange.quickControls, shade), contains('Wi-Fi'));
      expect(hintFor(HostChange.quickControls, band), isNot(contains('Wi-Fi')));
    });

    test('Classic pulls the full shade from the top, in its own look, keeps its tell-tales under the strip and its popup; Apex chooses the shade and the meter', () {
      expect(classicTheme.host.quickControls, QuickControlsPull.topPull);
      expect(classicTheme.host.telltales, TelltaleAnchor.belowStatus);
      final shade = classicTheme.host.shade!;
      expect((shade.radius, shade.fontFamily, shade.accent), (16, null, null));
      expect(classicTheme.host.validate(), isEmpty);
      expect(classicTheme.host.volume.style, VolumeStyle.popup);
      final apex = themeById('apex').host;
      expect(apex.shade, isNotNull);
      expect(apex.volume.style, VolumeStyle.meter);
    });

    test('the test themes are valid', () {
      for (final t in hostTestThemes) {
        expect(t.host.validate(), isEmpty, reason: t.id);
      }
    });
  });

  // Every host feature has a way in, on Classic and with every other choice.
  for (final theme in [classicTheme, const _Elsewhere(), ...hostTestThemes]) {
    group('${theme.id}: every feature has a way in', () {
      testWidgets('quick controls open and close', (tester) async {
        final c = await boot(tester, theme);
        switch (theme.host.quickControls) {
          case QuickControlsPull.rightEdge:
            await tester.tap(find.byKey(const ValueKey('ctl-handle')));
          case QuickControlsPull.topPull:
            await tester.flingFrom(
              const Offset(640, 20),
              const Offset(0, 120),
              1000,
            );
          case QuickControlsPull.topRightPull:
            await tester.flingFrom(
              const Offset(1000, 20),
              const Offset(0, 120),
              1000,
            );
        }
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isTrue);
        expect(find.byKey(const ValueKey('ctl-hazard')), findsOneWidget);
        await tester.tapAt(const Offset(640, 600));
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isFalse);
      });

      testWidgets('Apps opens', (tester) async {
        final c = await boot(tester, theme);
        if (theme.host.appsEntry.contains(AppsEntry.swipeUp)) {
          expect(find.byKey(const ValueKey('apps-key')), findsNothing);
          await tester.flingFrom(
            const Offset(640, 760),
            const Offset(0, -200),
            1500,
          );
        } else {
          expect(find.byKey(const ValueKey('apps-swipe-zone')), findsNothing);
          await tester.tap(find.byKey(const ValueKey('apps-key')));
        }
        await settle(tester);
        expect(c.read(appLauncherOpenProvider), isTrue);
      });

      testWidgets('Settings, the widget pages, the trunk and media are there', (
        tester,
      ) async {
        final c = await boot(tester, theme);
        await tester.tap(find.byKey(const ValueKey('dot-1')));
        await settle(tester);
        expect(c.read(widgetPageProvider), 1);
        expect(find.byKey(const ValueKey('dash-trunk')), findsOneWidget);
        expect(find.byKey(const ValueKey('np-play')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('status-settings')));
        await settle(tester);
        expect(c.read(settingsScreenOpenProvider), isTrue);
      });

      testWidgets('the tell-tales are where the theme said', (tester) async {
        await boot(tester, theme);
        final inStrip = find.descendant(
          of: find.byType(StatusBar),
          matching: find.byType(TelltaleStrip),
        );
        if (theme.host.telltales == TelltaleAnchor.inStatus) {
          expect(inStrip, findsOneWidget);
          expect(find.byKey(const ValueKey('status-clock')), findsNothing);
        } else {
          expect(inStrip, findsNothing);
          expect(
            find.byKey(const ValueKey('telltale-strip-position')),
            findsOneWidget,
          );
          // Near the top of the screen whichever edge the strip is on.
          expect(
            tester
                .getRect(find.byKey(const ValueKey('telltale-strip-position')))
                .top,
            lessThanOrEqualTo(StatusBar.height),
          );
        }
      });

      testWidgets('the turn signals are in the top corners', (tester) async {
        final c = await boot(tester, theme);
        c.read(vehicleProvider.notifier).setTurnLeft(true);
        await settle(tester);
        final left = tester.getRect(find.byKey(const ValueKey('turn-left')));
        final right = tester.getRect(find.byKey(const ValueKey('turn-right')));
        expect(left.top, greaterThanOrEqualTo(0));
        expect(left.bottom, lessThanOrEqualTo(StatusBar.height));
        expect(left.left, lessThan(128));
        expect(right.bottom, lessThanOrEqualTo(StatusBar.height));
        expect(right.right, greaterThan(1280 - 128));
      });
    });
  }

  group('a bottom strip', () {
    Rect strip(WidgetTester tester) => tester.getRect(find.byType(StatusBar));

    testWidgets(
      'lies along the bottom edge, with the turn signals and tell-tales left at the top',
      (tester) async {
        final c = await boot(tester, const BottomStripTheme());
        // A toast at start takes the clock's place while it shows.
        c.read(toastProvider.notifier).dismiss();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          strip(tester),
          const Rect.fromLTWH(
            0,
            768 - StatusBar.height,
            1280,
            StatusBar.height,
          ),
        );
        expect(
          find.descendant(
            of: find.byType(StatusBar),
            matching: find.byKey(const ValueKey('turn-left')),
          ),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('turn-left')), findsOneWidget);
        expect(find.byKey(const ValueKey('turn-right')), findsOneWidget);
        expect(find.byKey(const ValueKey('status-clock')), findsOneWidget);
      },
    );

    testWidgets(
      'the swipe up into Apps starts on the strip at the bottom edge, and its keys still take taps',
      (tester) async {
        final c = await boot(tester, const BottomStripTheme());
        expect(
          find.descendant(
            of: find.byType(DashboardScreen),
            matching: find.byKey(const ValueKey('apps-swipe-zone')),
          ),
          findsNothing,
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('apps-swipe-zone'))),
          strip(tester),
        );
        await tester.tap(find.byKey(const ValueKey('status-apps')));
        await settle(tester);
        expect(c.read(appLauncherOpenProvider), isTrue);
      },
    );

    testWidgets(
      "a full-screen page keeps core's top layout: the strip leaves for the toolbar",
      (tester) async {
        final c = await boot(tester, const BottomStripTheme());
        await tester.tap(find.byKey(const ValueKey('status-settings')));
        await settle(tester);
        expect(c.read(settingsScreenOpenProvider), isTrue);
        expect(strip(tester).bottom, lessThanOrEqualTo(0));
        c.read(settingsScreenOpenProvider.notifier).close();
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        expect(strip(tester).top, 768 - StatusBar.height);
      },
    );

    testWidgets('the charging screen keeps the strip at the top', (
      tester,
    ) async {
      final c = await boot(tester, const BottomStripTheme());
      c.read(vehicleProvider.notifier).setCharging(true);
      await settle(tester);
      await settle(tester);
      expect(strip(tester).top, 0);
    });

    testWidgets('the nav bar sits right above it', (tester) async {
      final c = await boot(
        tester,
        const BottomStripTheme(nav: NavPlacement.bar),
      );
      c
          .read(vehicleProvider.notifier)
          .setNavDirection(
            'Turn right onto Mahatma Gandhi Road',
            distance: '350 m',
          );
      await settle(tester);
      expect(
        tester.getRect(find.byKey(const ValueKey('nav-bar'))).bottom,
        768 - StatusBar.height,
      );
    });

    testWidgets(
      'the volume popup rises above it rather than covering its keys',
      (tester) async {
        final c = await boot(tester, const BottomStripTheme());
        c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
        c.read(volumeOverlayProvider.notifier).open();
        await settle(tester);
        expect(
          tester.getRect(find.byKey(const ValueKey('volume-popup'))).bottom,
          lessThanOrEqualTo(768 - StatusBar.height),
        );
      },
    );

    testWidgets('a safety screen still covers it', (tester) async {
      final c = await boot(tester, const BottomStripTheme());
      expect(
        find.byKey(const ValueKey('status-settings')).hitTestable(),
        findsOneWidget,
      );
      c.read(vehicleProvider.notifier).setAccident(true);
      await settle(tester);
      expect(
        find.byKey(const ValueKey('status-settings')).hitTestable(),
        findsNothing,
      );
    });
  });

  group('a top-right pull', () {
    setUp(AnalyticsLogger.instance.resetForTest);

    testWidgets(
      'opens the full quick shade from the right half of the strip only',
      (tester) async {
        final c = await boot(tester, const TopRightPullTheme());
        await tester.flingFrom(
          const Offset(400, 20),
          const Offset(0, 120),
          1000,
        );
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isFalse);
        await tester.flingFrom(
          const Offset(1100, 20),
          const Offset(0, 120),
          1000,
        );
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isTrue);
        expect(
          AnalyticsLogger.instance.recent('ui', 'swipe').last['data'],
          containsPair('from', 'top-right'),
        );
        // The same shade as every theme pulled from the top, not a band of
        // five keys (owner, 2026-12-13).
        expect(find.byKey(const ValueKey('quick-shade')), findsOneWidget);
        final panel = tester.getRect(find.byKey(const ValueKey('quick-shade')));
        expect(panel.top, greaterThanOrEqualTo(StatusBar.height));
        for (final k in ['ctl-hazard', 'shade-wifi', 'shade-brightness-slider']) {
          expect(
            find.byKey(ValueKey(k)).hitTestable(),
            findsOneWidget,
            reason: k,
          );
        }
      },
    );

    testWidgets('a swipe up on the panel closes it', (tester) async {
      final c = await boot(tester, const TopRightPullTheme());
      c.read(controlPanelOpenProvider.notifier).open();
      await settle(tester);
      final panel = tester.getRect(find.byKey(const ValueKey('quick-shade')));
      await tester.flingFrom(
        panel.bottomCenter - const Offset(0, 8),
        const Offset(0, -120),
        1000,
      );
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isFalse);
      expect(
        find.byKey(const ValueKey('ctl-hazard')).hitTestable(),
        findsNothing,
      );
    });

    testWidgets('closes when the ride starts and at a lock', (tester) async {
      final c = await boot(tester, const TopRightPullTheme());
      c.read(controlPanelOpenProvider.notifier).open();
      await settle(tester);
      c.read(vehicleProvider.notifier)
        ..setSideStand(false)
        ..setSpeed(30);
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isFalse);
      c.read(vehicleProvider.notifier).setSpeed(0);
      await settle(tester);
      await tester.pump(const Duration(seconds: 3));
      c.read(controlPanelOpenProvider.notifier).open();
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isTrue);
      c.read(vehicleProvider.notifier).setLocked(true);
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isFalse);
    });

    testWidgets(
      'drops under an alert banner with its compact keys, and the banner stays on top',
      (tester) async {
        final c = await boot(tester, const TopRightPullTheme());
        c.read(vehicleProvider.notifier)
          ..setFault(true)
          ..setFaultCode('P0A1F');
        await settle(tester);
        c.read(controlPanelOpenProvider.notifier).open();
        await settle(tester);
        final banner = tester.getRect(
          find.byKey(const ValueKey('alert-banner')),
        );
        final panel = tester.getRect(find.byKey(const ValueKey('quick-shade')));
        expect(panel.top, greaterThanOrEqualTo(banner.bottom - 1));
        expect(
          tester.getSize(find.byKey(const ValueKey('ctl-hazard'))).height,
          greaterThanOrEqualTo(DashTouch.min),
        );
        expect(
          find.byKey(const ValueKey('alert-banner')).hitTestable(),
          findsOneWidget,
        );
      },
    );
  });

  test(
    'every registered theme leaves a way into Apps and passes validation',
    () {
      for (final t in themeRegistry) {
        expect(t.host.appsEntry, isNotEmpty, reason: t.id);
        expect(t.host.validate(), isEmpty, reason: t.id);
        for (final id in {?t.host.lock.palette, ?t.host.lock.lightPalette}) {
          expect(
            t.palette(id),
            isNotNull,
            reason: '${t.id}: its lock palette is one of its own',
          );
        }
        // Core's own charging screen keeps its strip at the top.
        if (t.host.strip.onCharging) {
          expect(
            t.buildChargingFace(CoreKit(t.defaultNight.palette)),
            isNotNull,
            reason: t.id,
          );
        }
      }
    },
  );
}
