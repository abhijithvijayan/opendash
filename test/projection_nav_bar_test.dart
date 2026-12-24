import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/nav_notifications.dart';
import 'package:opendash/state/projection_link.dart';
import 'package:opendash/state/projection_nav.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart';

import 'state/nav_notifications_test.dart' show FakeNavNotificationBridge;
import 'state/projection_link_test.dart' show FakeProjectionBridge;

void main() {
  late ProviderContainer container;
  final bridge = FakeProjectionBridge();
  final notifications = FakeNavNotificationBridge();
  VehicleNotifier v() => container.read(vehicleProvider.notifier);
  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectionBridgeProvider.overrideWithValue(bridge),
          navNotificationBridgeProvider.overrideWithValue(notifications),
        ],
        child: const OpenDashApp(),
      ),
    );
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    v().setLocked(false);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('the bar shows the phone\'s guidance on the dashboard and closes it', (tester) async {
    await pumpApp(tester);
    AnimatedPositioned bar() => tester.widget<AnimatedPositioned>(
          find.ancestor(of: k('nav-bar'), matching: find.byType(AnimatedPositioned)).first,
        );
    expect(bar().bottom, 72 - NavBar.height);

    bridge.emit('hello', {'app': 'android_auto', 'version': 1, 'build': 1});
    bridge.emit('session', {'app': 'android_auto', 'session': 'projecting'});
    bridge.emit('nav', {
      'app': 'android_auto',
      'maneuver': 'u_turn',
      'instruction': 'Make a U-turn',
      'turn_m': 250,
      'remaining_m': 3200,
      'remaining_s': 600,
    });
    await settle(tester);
    expect(bar().bottom, 72);
    expect(find.text('Make a U-turn'), findsOneWidget);
    expect(find.text('250 m'), findsOneWidget);
    expect(find.text('3.2 km · 10 min'), findsOneWidget);
    expect(tester.widget<TurnIcon>(find.byType(TurnIcon)).kind, TurnKind.uTurn);

    await tester.tap(k('nav-close'));
    await settle(tester);
    expect(bar().bottom, 72 - NavBar.height);
    expect(container.read(projectionNavProvider).dismissed, isTrue);
    expect(find.text(ProjectionNavNotifier.hiddenForTripText), findsOneWidget);

    bridge.emit('gone', {'app': 'android_auto', 'why': 'unbound'});
    await settle(tester);
  });

  testWidgets('a maps app\'s own arrow is drawn, tinted to the theme when it is one colour', (tester) async {
    await pumpApp(tester);
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    notifications.emit('posted', {
      'package': 'com.google.android.apps.maps',
      'key': 'gm',
      'category': 'navigation',
      'ongoing': true,
      'title': '300 m',
      'text': 'Turn left onto Church Street',
      'subText': '12 min · 4.1 km',
      'icon': png,
      'iconMono': true,
    });
    await settle(tester);
    expect(find.text('Turn left onto Church Street'), findsOneWidget);
    expect(find.text('300 m'), findsOneWidget);
    expect(find.text('4.1 km · 12 min'), findsOneWidget);
    final image = tester.widget<Image>(k('nav-turn-image'));
    expect(image.color, container.read(uiThemeProvider).bone);
    expect(image.colorBlendMode, BlendMode.srcIn);
    expect(find.descendant(of: k('nav-bar'), matching: find.byType(TurnIcon)), findsNothing);

    notifications.emit('posted', {
      'package': 'com.google.android.apps.maps',
      'key': 'gm',
      'category': 'navigation',
      'ongoing': true,
      'title': '200 m',
      'text': 'Turn left onto Church Street',
      'icon': png,
      'iconMono': false,
    });
    await settle(tester);
    expect(tester.widget<Image>(k('nav-turn-image')).color, isNull);

    await tester.tap(k('nav-close'));
    await settle(tester);
    expect(container.read(phoneNavProvider).dismissed, isTrue);
    notifications.emit('removed', {'package': 'com.google.android.apps.maps', 'key': 'gm'});
    await settle(tester);
  });
}
