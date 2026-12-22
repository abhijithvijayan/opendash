import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/gallery_state.dart';
import 'package:opendash/widgets/overlays/theme_offer_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

void main() {
  tearDown(PrefsService.resetForTest);

  Future<String> title(WidgetTester t, {required String seen}) async {
    SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.themeSeen: seen});
    await PrefsService.init();
    await t.pumpWidget(ProviderScope(
      overrides: [galleryOfferShownProvider.overrideWithValue(const ['pulse', 'ember'])],
      child: const MaterialApp(home: SizedBox(width: 1280, height: 768, child: Stack(children: [GalleryOfferCard()]))),
    ));
    return t.widget<Text>(find.byKey(const ValueKey('gallery-offer-title'))).data!;
  }

  // A 0.5 rider had Pulse and Ember built in; "new" told them nothing true
  // (upgrade from 0.5.0 on api29_test, 2026-12-12).
  testWidgets('themes the rider had built in are said to have moved, not to be new', (t) async {
    expect(await title(t, seen: 'classic,apex,pulse,ember'), '2 of your themes are in the gallery now');
    expect(find.textContaining('no longer built in'), findsOneWidget);
  });

  testWidgets('themes the rider never had are new', (t) async {
    expect(await title(t, seen: 'classic,apex'), '2 new themes in the gallery');
  });

  testWidgets('a mixed batch counts and names only the ones the rider never had', (t) async {
    expect(await title(t, seen: 'classic,apex,pulse'), 'A new theme in the gallery');
    expect(find.textContaining('ember'), findsOneWidget);
    expect(find.textContaining('pulse'), findsNothing);
  });
}
