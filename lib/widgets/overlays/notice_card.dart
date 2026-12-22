import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/catalog_format.dart';
import '../../services/analytics_logger.dart';
import '../../state/catalog_state.dart';
import '../../state/notices_state.dart';
import '../../state/theme_state.dart';
import '../../theme/dash_theme.dart';
import '../../theme/modal.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../follow_codes.dart';
import 'card_actions.dart';
import 'qr_card_dialog.dart' show QrPainter;

/// A notice from the project (`noticeShownProvider`), on its turn: who it
/// is from and how much it matters, its title and text as plain text, and
/// its button. Core draws it; no theme reads it.
class NoticeCard extends ConsumerStatefulWidget {
  const NoticeCard({super.key});

  /// The words over the title, by kind: the project's own wording.
  static String kindLabel(String kind) => switch (kind) {
        'critical' => 'Important',
        'update' => 'Update',
        'warning' => 'Heads up',
        'support' => 'Support OpenDash',
        _ => 'News',
      };

  static Color kindColor(String kind, DashPalette p) => switch (kind) {
        'critical' => p.critical,
        'update' => p.normal,
        'warning' => p.warning,
        'support' => p.charging,
        _ => p.ash,
      };

  /// The side of the notice's own code, its white margin included, in
  /// design pixels: a 300-character address still scans from the glass of
  /// either panel.
  static const qrSize = 180.0;

  /// Built once per address: the code does not change while it is shown.
  static final _painters = <String, QrPainter>{};
  static QrPainter painter(String url) => _painters[url] ??= QrPainter(url);

  @override
  ConsumerState<NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends ConsumerState<NoticeCard> {
  /// On the community's card: the place whose code is shown; null is the
  /// notice's own.
  String? _on;

  @override
  void initState() {
    super.initState();
    // Once each time a notice comes up, never per frame.
    ref.listenManual<CatalogNotice?>(noticeShownProvider, (was, now) {
      if (now?.id != was?.id) _on = null;
      if (now != null && now.id != was?.id) logEvent('notices', 'shown', {'id': now.id, 'surface': 'dash', if (now.qr != null) 'qr': true});
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    final n = ref.watch(noticeShownProvider);
    if (n == null) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final notices = ref.read(noticesProvider.notifier);
    final action = n.button;
    final qr = n.qr;
    // The notice whose code is the community's is the project saying where
    // it is found: the other places it posts are a key away, as in Settings
    // → About, and the code beside them is the one picked.
    final links = ref.watch(followLinksProvider);
    final places = qr != null && links.length > 1 && links[kCommunityLink] == qr.url ? links.keys.toList() : const <String>[];
    final on = places.contains(_on) ? _on! : kCommunityLink;
    final picked = places.isNotEmpty && on != kCommunityLink;
    final codeUrl = picked ? links[on]! : qr?.url;
    final codeCaption = picked ? FollowCodes.title(on) : qr?.caption;
    final words = [
      Text(n.title, key: const ValueKey('notice-title'), style: DashText.value(30, color: p.bone)),
      const SizedBox(height: 10),
      Text(n.body, key: const ValueKey('notice-body'), style: DashText.caption(22, color: p.bone)),
      if (places.isNotEmpty) ...[
        const SizedBox(height: 20),
        Text('Also on YouTube and Instagram. Tap for its code.', key: const ValueKey('notice-places-text'), style: DashText.caption(20, color: p.ash)),
        const SizedBox(height: 10),
        FollowChips(
          from: 'notice',
          names: places,
          on: on,
          text: p.bone,
          muted: p.ash,
          onPick: (name) => setState(() => _on = name),
        ),
      ],
    ];

    return Positioned(
      left: 180,
      right: 180,
      top: 110,
      child: Container(
        key: const ValueKey('notice-card'),
        padding: const EdgeInsets.all(28),
        decoration: DashModal.card(palette: p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(key: const ValueKey('notice-kind'), mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: NoticeCard.kindColor(n.kind, p), shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text('From the OpenDash project · ${NoticeCard.kindLabel(n.kind)}', style: DashText.caption(20, color: p.bone)),
              ),
            ]),
            const SizedBox(height: 12),
            if (qr == null)
              ...words
            else
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: words)),
                const SizedBox(width: 24),
                SizedBox(
                  width: NoticeCard.qrSize,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    // Dark on white in both styles: phone scanners read that best.
                    RepaintBoundary(
                      child: Container(
                        key: const ValueKey('notice-qr'),
                        width: NoticeCard.qrSize,
                        height: NoticeCard.qrSize,
                        padding: const EdgeInsets.all(NoticeCard.qrSize * 0.08),
                        decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(DashRadius.card)),
                        child: CustomPaint(painter: NoticeCard.painter(codeUrl!)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(codeCaption!, key: const ValueKey('notice-qr-caption'), textAlign: TextAlign.center, style: DashText.caption(DashType.floor, color: p.bone)),
                  ]),
                ),
              ]),
            const SizedBox(height: 20),
            CardActions(
              log: {'id': n.id},
              links: [if (action != null) (id: 'notice-dismiss', label: n.once ? 'Got it' : 'Not now', onTap: () => notices.dismiss(n))],
              primary: action == null
                  ? (id: 'notice-dismiss', label: n.once ? 'Got it' : 'Not now', onTap: () => notices.dismiss(n))
                  : (id: 'notice-action', label: action.label, onTap: () => notices.act(n)),
            ),
          ],
        ),
      ),
    );
  }
}
