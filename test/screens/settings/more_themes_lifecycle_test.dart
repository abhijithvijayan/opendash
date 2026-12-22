import 'dart:typed_data';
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
  _HeldGallery(this.finished, {this.entry = _entry});

  final Completer<void> finished;
  final GalleryEntry entry;

  @override
  GalleryView build() => GalleryView(
    index: GalleryIndex(
      format: 1,
      name: 'Test',
      issued: 1,
      packs: [entry],
    ),
  );

  @override
  bool get configured => true;

  @override
  List<GalleryEntry> get offered => [entry];

  @override
  void opened() {}

  @override
  int? galleryThemeVersion(GalleryEntry e) => null;

  @override
  StoredPack? installed(GalleryEntry e) => null;

  int gets = 0;

  @override
  Future<void> get(GalleryEntry e) {
    gets++;
    return finished.future;
  }

  int refreshes = 0;

  @override
  Future<void> refresh() async => refreshes++;

  /// A preview still on its way, when a test sets one.
  Completer<Uint8List?>? previewComing;

  @override
  Future<Uint8List?> preview(GalleryEntry e) => previewComing?.future ?? super.preview(e);

  void look(bool on) => state = state.copyWith(looking: on);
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
          child: SettingsLook(style: SettingsStyle(), child: SingleChildScrollView(child: MoreThemes())),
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

  testWidgets('a tap on the picture gets the theme, as Get does', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final gallery = _HeldGallery(Completer<void>());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          galleryConfigProvider.overrideWithValue((url: 'https://example.test', key: 'test')),
          galleryReachableProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => gallery),
          galleryDotProvider.overrideWith(_NoGalleryDot.new),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SettingsLook(style: SettingsStyle(), child: SingleChildScrollView(child: MoreThemes())),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('gallery-thumb-dusk')));
    await tester.pump();
    expect(gallery.gets, 1);
  });

  testWidgets('a theme for a newer OpenDash says so on its card, with no Get', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const tooNew = GalleryEntry(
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
      minOpenDash: 999999,
      kind: 'hosted',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          galleryConfigProvider.overrideWithValue((url: 'https://example.test', key: 'test')),
          galleryReachableProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => _HeldGallery(Completer<void>(), entry: tooNew)),
          galleryDotProvider.overrideWith(_NoGalleryDot.new),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SettingsLook(style: SettingsStyle(), child: SingleChildScrollView(child: MoreThemes())),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('gallery-get-dusk')), findsNothing);
    expect(find.byKey(const ValueKey('gallery-too-new-dusk')), findsOneWidget);
  });

  testWidgets('a picture set says how many pictures on its card; one picture says nothing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Future<void> card(GalleryEntry e) => tester.pumpWidget(
      ProviderScope(
        key: ValueKey(e.pictures),
        overrides: [
          galleryConfigProvider.overrideWithValue((url: 'https://example.test', key: 'test')),
          galleryReachableProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => _HeldGallery(Completer<void>(), entry: e)),
          galleryDotProvider.overrideWith(_NoGalleryDot.new),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SettingsLook(style: SettingsStyle(), child: SingleChildScrollView(child: MoreThemes())),
        ),
      ),
    );
    GalleryEntry withPictures(int n) => GalleryEntry(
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
      pictures: n,
    );
    await card(withPictures(6));
    await tester.pump();
    expect(find.textContaining('6 pictures'), findsOneWidget);
    await card(withPictures(1));
    await tester.pump();
    expect(find.textContaining('pictures'), findsNothing);
  });

  // The owner, 2026-12-21: no way to ask the gallery again, and nothing
  // said whether it had answered.
  testWidgets('Refresh asks the gallery again and the line says what it has', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final gallery = _HeldGallery(Completer<void>());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          galleryConfigProvider.overrideWithValue((url: 'https://example.test', key: 'test')),
          galleryReachableProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => gallery),
          galleryDotProvider.overrideWith(_NoGalleryDot.new),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SettingsLook(style: SettingsStyle(), child: SingleChildScrollView(child: MoreThemes())),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('The gallery has 1 themes.'), findsNothing);
    expect(find.text('The gallery has 1 theme.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('more-themes-refresh')));
    await tester.pump();
    expect(gallery.refreshes, 1);
    expect(find.byKey(const ValueKey('gallery-card-dusk')), findsOneWidget);
  });

  // Riders took slow previews for missing ones (2026-12).
  testWidgets('a preview on its way and a gallery being asked each show a spinner, which goes when they end', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final gallery = _HeldGallery(Completer<void>())..previewComing = Completer<Uint8List?>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          galleryConfigProvider.overrideWithValue((url: 'https://example.test', key: 'test')),
          galleryReachableProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => gallery),
          galleryDotProvider.overrideWith(_NoGalleryDot.new),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SettingsLook(style: SettingsStyle(), child: SingleChildScrollView(child: MoreThemes())),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('gallery-preview-loading-dusk')), findsOneWidget);
    expect(find.byKey(const ValueKey('more-themes-syncing')), findsNothing);
    gallery.look(true);
    await tester.pump();
    expect(find.text('Asking the gallery…'), findsOneWidget);
    expect(find.byKey(const ValueKey('more-themes-syncing')), findsNothing, reason: 'not the rider\'s look');
    gallery.look(false);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('more-themes-refresh')));
    gallery.look(true);
    await tester.pump();
    expect(find.byKey(const ValueKey('more-themes-syncing')), findsOneWidget);
    gallery.look(false);
    gallery.previewComing!.complete(null);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('more-themes-syncing')), findsNothing);
    expect(find.byKey(const ValueKey('gallery-preview-loading-dusk')), findsNothing);
    expect(find.textContaining('Preview not loaded'), findsOneWidget);
  });
}
