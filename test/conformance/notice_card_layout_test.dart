import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/greeting_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/registry.dart';

import 'dashboard_layout_test.dart' show wcag;
import 'support.dart';

/// The catalogue's notice card, at its longest (a 60-character title, a
/// 280-character text, a 24-character button beside Later), over every
/// theme on its night and its day palette, on both panels: on the glass,
/// nothing under the text floor, buttons at the touch floor, its words
/// readable on its card.
const noticeRegions = ['notice-kind', 'notice-title', 'notice-body', 'notice-dismiss', 'notice-action'];
// Labelled keys: DashTouch.control tall, at least DashTouch.min wide.
const noticeTaps = {'notice-dismiss': (DashTouch.min, DashTouch.control), 'notice-action': (DashTouch.min, DashTouch.control)};

void main() {
  setUpAll(loadDashFonts);

  // Wide letters, so the longest a notice may be is as wide as it gets.
  final longest = <String, Object?>{
    'id': 'longest',
    'kind': 'critical',
    'title': ('Wide ' * 12).trim().padRight(kNoticeTitleMax, 'W'),
    'body': ('Mmm wide words ' * 20).substring(0, kNoticeBodyMax),
    'action': {'type': 'link', 'label': 'W' * kNoticeLabelMax, 'url': 'https://example.org/x'},
    'repeat': 'untilVersion',
    'fixedIn': '99.0.0',
  };
  // And with its own code: the longest address, the longest caption.
  final withQr = {
    ...longest,
    'qr': {'url': 'https://example.org/'.padRight(kNoticeUrlMax, 'q'), 'caption': ('Wm ' * 8).trim().padRight(kNoticeLabelMax, 'W')},
  };
  // And when that code is the community's: the other places it posts are
  // a key away, under the text.
  const community = 'https://t.me/opendash_official';
  final withPlaces = {
    ...longest,
    'qr': {'url': community, 'caption': ('Wm ' * 8).trim().padRight(kNoticeLabelMax, 'W')},
  };
  const placeRegions = ['notice-places-text', 'follow-notice-telegram-label', 'follow-notice-youtube-label', 'follow-notice-instagram-label'];
  String catalog(Map<String, Object?> notice) {
    final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
    return jsonEncode({
      ...doc,
      'links': {'telegram': community, 'youtube': 'https://www.youtube.com/@PracticalOverkill', 'instagram': 'https://www.instagram.com/practical.overkill'},
      'notices': [notice],
    });
  }

  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      for (final profile in profiles) {
        for (final (name, notice, regions) in [
          ('the longest notice', longest, noticeRegions),
          ('the longest notice with a code', withQr, [...noticeRegions, 'notice-qr', 'notice-qr-caption']),
          ('the longest notice with the community code', withPlaces, [...noticeRegions, 'notice-qr', 'notice-qr-caption', ...placeRegions]),
        ]) {
          testWidgets('${theme.id}: $name at ${profile.name} on ${palette.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme, overrides: [bundledCatalogProvider.overrideWithValue(catalog(notice))]);
            d.container.read(themeProvider.notifier).setTheme(palette.palette);
            d.vehicle.setVehicleState(VehicleState.parked);
            await tester.pump(GreetingNotifier.showFor);
            await d.settle();
            expect(tester.takeException(), isNull);
            for (final id in regions) {
              expect(d.rect(id), isNotNull, reason: id);
            }
            expect(d.overlaps(regions), isEmpty);
            expect(d.offCanvas([...regions, 'notice-card']), isEmpty);
            final small = [
              for (final t in find.descendant(of: find.byKey(const ValueKey('notice-card')), matching: find.byType(RichText)).evaluate())
                if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.floor) (t.widget as RichText).text.toPlainText(),
            ];
            expect(small, isEmpty);
            for (final MapEntry(key: id, value: (w, h)) in noticeTaps.entries) {
              final r = d.rect(id)!;
              expect(r.width, greaterThanOrEqualTo(w - 1), reason: '$id width');
              expect(r.height, greaterThanOrEqualTo(h - 1), reason: '$id height');
              expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget, reason: id);
            }
            if (regions.contains('notice-qr')) {
              final r = d.rect('notice-qr')!;
              expect(r.width, greaterThanOrEqualTo(140 - 0.5), reason: 'scans from the glass');
              expect(r.height, greaterThanOrEqualTo(140 - 0.5));
              expect(d.rect('notice-qr-caption')!.top, greaterThanOrEqualTo(r.bottom), reason: 'under its code');
              expect(d.rect('notice-qr')!.left, greaterThan(d.rect('notice-body')!.right), reason: 'beside the text');
            }
            // Nothing cut short: every line of its words is drawn.
            for (final id in [for (final id in ['notice-title', 'notice-body', 'notice-qr-caption']) if (regions.contains(id)) id]) {
              final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(RichText)));
              expect(p.didExceedMaxLines, isFalse, reason: id);
            }
            if (regions.contains('notice-places-text')) {
              // Each place is a key at the touch floor, and picking one puts
              // its code and its name beside the text.
              for (final id in placeRegions.skip(1)) {
                expect(d.rect(id)!.height, greaterThanOrEqualTo(DashTouch.control - 1), reason: id);
                expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget, reason: id);
              }
              await tester.tap(find.byKey(const ValueKey('follow-notice-youtube-label')));
              await tester.pump();
              expect(tester.widget<Text>(find.byKey(const ValueKey('notice-qr-caption'))).data, 'OpenDash on YouTube');
              expect(d.offCanvas([...regions, 'notice-card']), isEmpty);
            }
            final card = d.container.read(uiThemeProvider);
            expect(wcag(card.bone, card.inkLift), greaterThanOrEqualTo(4.5), reason: 'its words on its card');
            expect(wcag(card.bone, card.slate), greaterThanOrEqualTo(4.5), reason: 'the main button');
            expect(wcag(card.bone, card.slate), greaterThanOrEqualTo(4.5), reason: 'the other button');
          });
        }
      }
    }
  }

  // Follow updates: the two codes in Settings → About and under What's new,
  // on every theme's night and day palette, both panels.
  final follow = <String, (String, Future<void> Function(Dash))>{
    'Settings → About': (
      'about',
      (d) async {
        d.container.read(settingsScreenOpenProvider.notifier).open();
        await d.settle();
        d.container.read(settingsSectionProvider.notifier).set(SettingsSection.help);
        await d.settle();
        await d.tester.ensureVisible(find.byKey(const ValueKey('about-follow')));
        await d.settle();
      },
    ),
    "What's new": ('whats_new', (d) async => d.container.read(whatsNewListProvider.notifier).open(via: 'about')),
  };
  for (final theme in themeRegistry) {
    for (final palette in [theme.defaultNight, theme.defaultDay!]) {
      for (final profile in profiles) {
        for (final MapEntry(key: name, value: (from, open)) in follow.entries) {
          testWidgets('${theme.id}: follow codes in $name at ${profile.name} on ${palette.id}', (tester) async {
            final d = await Dash.boot(tester, profile, theme: theme);
            d.container.read(themeProvider.notifier).setTheme(palette.palette);
            d.vehicle.setVehicleState(VehicleState.parked);
            await tester.pump(GreetingNotifier.showFor);
            await d.settle();
            await open(d);
            await d.settle();
            expect(tester.takeException(), isNull);
            final shownNames = d.container.read(followLinksProvider).keys.toList();
            final ids = [
              // One code at a time in About (the first the list names) with
              // a chip per place; What's new is one line.
              if (from == 'whats_new')
                'whats-new-follow-text'
              else ...[
                'follow-$from-${shownNames.first}-code',
                for (final n in shownNames) 'follow-$from-$n-label',
                'follow-$from-title',
                'follow-$from-blurb',
                'about-follow-title',
                'about-follow-text',
              ],
            ];
            for (final id in ids) {
              expect(d.rect(id), isNotNull, reason: id);
            }
            expect(d.overlaps(ids), isEmpty);
            expect(d.offCanvas(ids), isEmpty);
            if (from == 'about') {
              final r = d.rect('follow-$from-${shownNames.first}-code')!;
              expect(r.width, greaterThanOrEqualTo(120 - 0.5), reason: 'scans from the glass');
              expect(r.bottom, lessThanOrEqualTo(768), reason: 'on screen without scrolling further');
            }
            final scope = from == 'about' ? find.byKey(const ValueKey('about-follow')) : find.byKey(const ValueKey('whats-new-follow'));
            final small = [
              for (final t in find.descendant(of: scope, matching: find.byType(RichText)).evaluate())
                if (((t.widget as RichText).text.style?.fontSize ?? 0) < DashType.floor) (t.widget as RichText).text.toPlainText(),
            ];
            expect(small, isEmpty);
            final p = d.container.read(uiThemeProvider);
            for (final ground in [p.ink, p.inkLift]) {
              expect(wcag(p.bone, ground), greaterThanOrEqualTo(4.5), reason: 'labels');
              expect(wcag(p.ash, ground), greaterThanOrEqualTo(4.5), reason: 'handles and the footer line');
            }
          });
        }
      }
    }
  }
}
