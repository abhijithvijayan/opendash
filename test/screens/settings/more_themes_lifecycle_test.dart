import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/screens/settings/sections/more_themes.dart';
import 'package:opendash/screens/settings/settings_look.dart';
import 'package:opendash/state/gallery_state.dart';
import 'package:opendash/state/pack_store.dart';
import 'package:opendash/theme_pack/gallery_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _entry = GalleryEntry(
  id: 'dusk',
  version: 1,
  name: 'Dusk',
  blurb: 'A quiet theme',
  author: 'OpenDash',
  appearance: 'dark',
  sha256: 'a',
  bytes: 2048,
  url: 'packs/dusk.odtheme',
  preview: null,
  minOpenDash: 0,
  kind: 'hosted',
);

class _HeldGallery extends GalleryNotifier {
  _HeldGallery(this.finished);

  final Completer<void> finished;

  @override
  GalleryView build() => GalleryView(
    index: const GalleryIndex(
      format: 1,
      name: 'Test',
      issued: 1,
      packs: [_entry],
    ),
  );

  @override
  bool get configured => true;

  @override
  List<GalleryEntry> get offered => const [_entry];

  @override
  void opened() {}

  @override
  int? galleryThemeVersion(GalleryEntry e) => null;

  @override
  StoredPack? installed(GalleryEntry e) => null;

  @override
  Future<void> get(GalleryEntry e) => finished.future;
}

class _NoGalleryDot extends GalleryDot {
  @override
  bool build() => false;
}

void main() {
  testWidgets('a gallery Get that finishes after its card unmounts is safe', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final finished = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          galleryConfigProvider.overrideWithValue((
            url: 'https://example.test',
            key: 'test',
          )),
          galleryReachableProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => _HeldGallery(finished)),
          galleryDotProvider.overrideWith(_NoGalleryDot.new),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SettingsLook(style: SettingsStyle(), child: MoreThemes()),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('gallery-get-dusk')));
    await tester.pump();

    // A first Get starts a trial and closes Settings. Let its card disappear
    // before another in-flight Get completes, as happened on the scooter.
    await tester.pumpWidget(const SizedBox.shrink());
    finished.complete();
    await tester.pump();
    await tester.pump();
  });
}
