// Every waiver a bundled pack has from the pack check, in one place: which
// pack, which rule, and that it is needed, used only by a bundled pack, and
// never by an installed one.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme_pack/pack_check.dart';
import 'package:opendash/theme_pack/pack_format.dart';

import '../conformance/support.dart';
import 'gallery_fixtures.dart';

const _motion = {
  PackWaiver.mustHaveInBannerReach,
  PackWaiver.stateWordForUnit,
  PackWaiver.artOwnFields,
  PackWaiver.shrinksToFit,
  PackWaiver.keysToTheAppsHandle,
  PackWaiver.pickerRoom,
};

/// The whole list. A new waiver, or a pack let off one more rule, is
/// written here first.
const listed = <String, Set<PackWaiver>>{
  'apex': {
    PackWaiver.mustHaveInBannerReach,
    PackWaiver.ownWords,
    PackWaiver.pickerRoom,
    PackWaiver.fullFace,
    PackWaiver.shrinksToFit,
    PackWaiver.batteryOnItsPage,
  },
  'pulse': _motion,
  'ember': _motion,
  'blades': _motion,
  'ribbon': _motion,
  'cockpit': {PackWaiver.mustHaveInBannerReach, PackWaiver.shrinksToFit, PackWaiver.keysToTheAppsHandle},
  'terrain': _motion,
};

/// What the check says of the pack when it is let off nothing.
const needed = <PackWaiver, String>{
  PackWaiver.mustHaveInBannerReach: 'a must-have stays in view',
  PackWaiver.stateWordForUnit: 'its unit (hero.unit)',
  PackWaiver.artOwnFields: 'Art keeps every readout clear',
  PackWaiver.shrinksToFit: 'the rect is',
  PackWaiver.keysToTheAppsHandle: 'apps handle',
  PackWaiver.pickerRoom: 'a modePicker takes a touch in at least',
  PackWaiver.fullFace: 'At most 80 elements',
  PackWaiver.ownWords: 'has a digit',
  PackWaiver.batteryOnItsPage: 'the battery (battery.soc)',
};

void main() {
  setUpAll(loadDashFonts);

  test('the waivers are the ones listed, each with its reason', () {
    expect(bundledWaivers, listed);
    for (final w in PackWaiver.values) {
      expect(w.reason, isNotEmpty);
      expect(needed, contains(w));
      expect(listed.values.any((s) => s.contains(w)), isTrue, reason: '${w.name} lets no pack off anything: remove it');
    }
    expect(PackCore.builtInIds.containsAll(listed.keys), isTrue);
  });

  tearDown(() => debugWaivers = null);

  List<String> said(List<int> bytes) {
    final p = parsePack(bytes, fromGallery: true);
    return [for (final r in [...p.refusals, if (p.pack case final pack?) ...checkPack(pack)]) '$r'];
  }

  for (final MapEntry(key: id, value: waivers) in listed.entries) {
    test('$id passes with its waivers, and needs each: without one, the rule it names refuses it', () {
      final bytes = GalleryFixtures.bytes(id);
      expect(said(bytes), isEmpty);
      for (final w in waivers) {
        debugWaivers = {id: waivers.difference({w})};
        expect(said(bytes).join('\n'), contains(needed[w]!), reason: '${w.name} (${w.reason}) lets $id off nothing: remove it');
      }
    });

    test('$id read as an installed pack, under an id of its own, is let off nothing', () {
      final j = jsonDecode(utf8.decode(GalleryFixtures.bytes(id))) as Map<String, dynamic>..['id'] = '$id-copy';
      final p = parsePack(utf8.encode(jsonEncode(j)));
      expect([...p.refusals, if (p.pack case final pack?) ...checkPack(pack)], isNotEmpty);
    });
  }

  test('a pack that is not bundled is let off nothing, whatever its id', () {
    final j = jsonDecode(utf8.decode(GalleryFixtures.bytes('pulse'))) as Map<String, dynamic>;
    // Not from a trusted gallery: the reserved id and art's fields are refused.
    final r = parsePack(utf8.encode(jsonEncode(j))).refusals.join('\n');
    expect(r, contains('is a built-in theme\'s'));
    expect(r, contains('Art keeps every readout clear'));
  });

  test('the gallery\'s copy of a built-in theme takes its waivers; the same file from anywhere else does not', () {
    final bytes = GalleryFixtures.bytes('apex');
    expect(parsePack(bytes, fromGallery: true).pack?.galleryCopy, isTrue);
    expect(parsePack(bytes).pack, isNull, reason: 'a built-in id from a source is refused');
  });
}
