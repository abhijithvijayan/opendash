import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../state/catalog_state.dart';
import '../theme/colors.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../state/qr_card.dart';
import 'overlays/qr_card_dialog.dart' show QrPainter;

/// Where the project is found, as a QR code a phone can scan: drawn where
/// the rider is already reading about OpenDash (Settings → About), never
/// brought up by itself. One code at a time: the community first where the
/// catalogue names it, the others a tap away, so three places never mean
/// three codes side by side. Core's; no theme reads it.
class FollowCodes extends ConsumerStatefulWidget {
  const FollowCodes({super.key, required this.from, required this.size, required this.text, required this.muted, this.handles = true});

  /// For the log: `about` or `whats_new`.
  final String from;

  /// The side of each code, its white margin included, in design pixels.
  final double size;

  final Color text;
  final Color muted;

  /// The short name under each label (`@PracticalOverkill`).
  final bool handles;

  /// Under an update's notes (What's new): one line to where the codes are.
  static const communityLine = 'Join the OpenDash community for help and news: Settings, About.';
  static const followLine = 'Follow OpenDash for news and ride videos: Settings, About.';

  /// The community's code on a card of its own, for a card that only has
  /// room for a line about it (the cards that ask for Wi-Fi).
  static QrCard communityCard(String url) => QrCard(
        id: 'community',
        title: 'OpenDash community',
        caption: 'Scan with your phone to join on Telegram.',
        url: url,
        shown: url.replaceFirst(RegExp(r'^https://'), ''),
      );

  /// The short name on each chip.
  static String label(String name) => switch (name) {
        'telegram' => 'Community',
        'youtube' => 'YouTube',
        'instagram' => 'Instagram',
        _ => name,
      };

  /// Beside the code: what it is.
  static String title(String name) => switch (name) {
        'telegram' => 'OpenDash community on Telegram',
        'youtube' => 'OpenDash on YouTube',
        'instagram' => 'OpenDash on Instagram',
        _ => name,
      };

  /// And what a rider finds there.
  static String blurb(String name) => switch (name) {
        'telegram' => 'Help, themes, beta builds and news, with other riders.',
        'youtube' => 'Ride videos and walkthroughs of new features.',
        'instagram' => 'Short clips and what is being built next.',
        _ => '',
      };

  /// `@name` from a page's address: its last path segment.
  static String handle(String url) {
    final seg = Uri.parse(url).pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? Uri.parse(url).host;
    return seg.startsWith('@') ? seg : '@$seg';
  }

  /// Built once per address: the code does not change while it is shown.
  static final _painters = <String, QrPainter>{};
  static QrPainter painter(String url) => _painters[url] ??= QrPainter(url);

  @override
  ConsumerState<FollowCodes> createState() => _FollowCodesState();
}

class _FollowCodesState extends ConsumerState<FollowCodes> {
  /// The code shown; null is the first the catalogue names.
  String? _on;

  @override
  void initState() {
    super.initState();
    // Once per visit to the page it is on.
    final links = ref.read(followLinksProvider);
    logEvent('follow', 'shown', {'from': widget.from, 'codes': links.keys.toList()});
  }

  @override
  Widget build(BuildContext context) {
    final links = ref.watch(followLinksProvider);
    if (links.isEmpty) return const SizedBox.shrink();
    final name = links.containsKey(_on) ? _on! : links.keys.first;
    final url = links[name]!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          key: ValueKey('follow-${widget.from}-$name'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            RepaintBoundary(
              child: Container(
                key: ValueKey('follow-${widget.from}-$name-code'),
                width: widget.size,
                height: widget.size,
                padding: EdgeInsets.all(widget.size * 0.08),
                decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(DashRadius.card)),
                child: CustomPaint(painter: FollowCodes.painter(url)),
              ),
            ),
            const SizedBox(width: 28),
            SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(FollowCodes.title(name), key: ValueKey('follow-${widget.from}-title'), style: DashText.value(24, color: widget.text)),
                  const SizedBox(height: 6),
                  Text(FollowCodes.blurb(name), key: ValueKey('follow-${widget.from}-blurb'), style: DashText.caption(20, color: widget.text)),
                  if (widget.handles) ...[
                    const SizedBox(height: 6),
                    Text(FollowCodes.handle(url), style: DashText.caption(20, color: widget.muted)),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (links.length > 1) ...[
          const SizedBox(height: 16),
          FollowChips(
            from: widget.from,
            names: links.keys.toList(),
            on: name,
            text: widget.text,
            muted: widget.muted,
            onPick: (other) => setState(() => _on = other),
          ),
        ],
      ],
    );
  }
}

/// The places the project is found, one key each, the one whose code is on
/// screen filled in: under [FollowCodes], and on the community's own card
/// (`NoticeCard`), so the same three keys mean the same thing in both.
class FollowChips extends StatelessWidget {
  const FollowChips({super.key, required this.from, required this.names, required this.on, required this.text, required this.muted, required this.onPick});

  /// For the log: `about` or `notice`.
  final String from;
  final List<String> names;
  final String on;
  final Color text;
  final Color muted;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, other) in names.indexed) ...[
          if (i > 0) const SizedBox(width: 12),
          GestureDetector(
            key: ValueKey('follow-$from-$other-label'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              uiTap('follow-chip', {'from': from, 'code': other});
              onPick(other);
            },
            child: Container(
              height: DashTouch.control,
              padding: const EdgeInsets.symmetric(horizontal: 26),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: other == on ? text : null,
                border: Border.all(color: other == on ? text : muted),
                borderRadius: BorderRadius.circular(DashRadius.button),
              ),
              child: Text(
                FollowCodes.label(other),
                style: DashText.value(20, color: other == on ? DashColors.ink : text),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
