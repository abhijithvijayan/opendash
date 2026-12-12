import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/release_notes.dart';
import '../../providers/mock_provider.dart';
import '../../services/analytics_logger.dart';
import '../../state/active_theme.dart';
import '../../themes/engine/theme_api.dart' show NavPlacement;
import '../indicators/trip_strip.dart';
import 'nav_bar.dart';
import '../../state/theme_state.dart';
import '../../state/whats_new.dart';
import '../../state/view_keep.dart';
import '../../theme_pack/core_data.dart';
import '../../theme/dash_theme.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../follow_codes.dart';
import '../../screens/settings/widgets.dart' show PrimaryButton;
import '../../themes/pack/pack_theme.dart';
import 'card_actions.dart';

/// A line's tag: the word, outlined, in the palette's own text colours. The
/// word says the kind; a colour per kind (or the mode's) made the card the
/// loudest thing on the dash (UX audit 2026-12-06, C2).
Widget _tag(DashTheme p, Key key, String word, {double? width}) => Container(
  key: key,
  width: width,
  padding: const EdgeInsets.symmetric(horizontal: _tagPad, vertical: 4),
  decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(DashRadius.chip),
    border: Border.all(color: p.ash, width: _tagBorder),
  ),
  child: Text(
    word,
    textAlign: TextAlign.center,
    maxLines: 1,
    style: _tagStyle(p),
  ),
);

const _tagPad = 10.0;
const _tagBorder = 1.5;

TextStyle _tagStyle(DashTheme p) =>
    DashText.title(20, color: p.bone).copyWith(letterSpacing: 1);

/// One width for every kind's tag, the widest word's in the theme's own
/// type, so every line's text starts at the same x.
double _tagWidth(DashTheme p, TextScaler scaler) {
  var widest = 0.0;
  for (final k in NoteKind.values) {
    final tp = TextPainter(
      text: TextSpan(text: k.word, style: _tagStyle(p)),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    if (tp.width > widest) widest = tp.width;
    tp.dispose();
  }
  return (widest + 2 * (_tagPad + _tagBorder)).ceilToDouble();
}

/// A line's Show me: outlined in the card's own edge; a tick once opened.
Widget _showKey(
  DashTheme p,
  String id,
  String label,
  VoidCallback onTap, {
  bool seen = false,
}) => GestureDetector(
  key: ValueKey(id),
  behavior: HitTestBehavior.opaque,
  onTap: () {
    HapticFeedback.lightImpact();
    uiTap(id);
    onTap();
  },
  child: Container(
    constraints: const BoxConstraints(
      minWidth: 160,
      minHeight: DashTouch.control,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 24),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: seen ? p.slate : null,
      borderRadius: BorderRadius.circular(DashRadius.button),
      border: seen ? null : Border.all(color: DashModal.edge(p), width: 2),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (seen) ...[
          Icon(Icons.check_rounded, size: 24, color: p.bone),
          const SizedBox(width: 8),
        ],
        Text(label, style: DashText.value(20, color: p.bone)),
      ],
    ),
  ),
);

/// An update's notes: a card at a stop on the dash, the list it opens
/// (also opened from Settings → About), and the way back to the list after
/// a Show me.
class WhatsNewOverlay extends ConsumerWidget {
  const WhatsNewOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(whatsNewListProvider);
    return ViewKeep(id: 'whats-new', reset: open, child: _shown(ref, open));
  }

  Widget _shown(WidgetRef ref, ReleaseNotes? open) {
    if (open != null) return open.guide ? _Guide(open) : _List(open);
    if (!ref.watch(whatsNewTurnProvider)) return const SizedBox.shrink();
    if (ref.watch(whatsNewReturnProvider) case final visit?)
      return _Return(visit.notes);
    final card = ref.watch(whatsNewCardProvider);
    if (card == null) return const SizedBox.shrink();
    return _Card(card);
  }
}

class _Card extends ConsumerStatefulWidget {
  const _Card(this.notes);
  final ReleaseNotes notes;

  @override
  ConsumerState<_Card> createState() => _CardState();
}

class _CardState extends ConsumerState<_Card> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(whatsNewPendingProvider.notifier).cardShown();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(uiThemeProvider);
    final notes = ref.watch(whatsNewPendingProvider);
    if (notes == null) return const SizedBox.shrink();
    final lines = ref.watch(whatsNewLinesProvider(notes));
    return Positioned(
      left: 200,
      right: 200,
      top: 150,
      child: Container(
        key: const ValueKey('whats-new-card'),
        padding: const EdgeInsets.all(DashSpace.dialogPad),
        decoration: DashModal.card(palette: p),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    notes.guide
                        ? "What's changed since 0.5"
                        : 'Updated to ${notes.version}',
                    key: const ValueKey('whats-new-title'),
                    style: DashText.value(28, color: p.bone),
                  ),
                  const SizedBox(height: 10),
                  if (notes.guide)
                    Text(
                      '${notes.items.length} short pages: the island, Apps, themes, safety and more, at your pace.',
                      key: const ValueKey('whats-new-guide-note'),
                      style: DashText.caption(22, color: p.ash),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final k in NoteKind.values)
                          if (lines.where((n) => n.kind == k).length
                              case final n when n > 0)
                            _tag(
                              p,
                              ValueKey('whats-new-count-${k.name}'),
                              '$n ${k.word}',
                            ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            CardActions(
              links: [
                (
                  id: 'whats-new-dismiss',
                  label: notes.guide ? 'Skip' : 'Got it',
                  onTap: ref.read(whatsNewPendingProvider.notifier).dismiss,
                ),
              ],
              primary: (
                id: 'whats-new-open',
                label: notes.guide ? 'Show me around' : "What's new",
                onTap: () =>
                    ref.read(whatsNewListProvider.notifier).open(via: 'list'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where "Back to What's new" sits: the theme's `HostChoices.noticeAt`
/// (Classic: the way back to a projection app's slot, under the trunk;
/// Apex: left of the hero), or the top of the dash, centred, where the
/// theme names none or core's nav bar is up over its place.
final whatsNewReturnAtProvider = Provider<Offset?>((ref) {
  final skin = ref.watch(activeSkinProvider);
  final host = ref.watch(activeSkinProvider.select((t) => t.host));
  final at = host.noticeAt;
  if (at == null) return null;
  final navActive = ref.watch(vehicleProvider.select((v) => v.navActive));
  final fallbackTrunk =
      skin is PackTheme &&
      skin.layout != null &&
      !skin.layout!.hasDashboardTrunk &&
      (!skin.layout!.hasNavIdleDashboardTrunk || navActive);
  if (fallbackTrunk &&
      at.dx < PackCore.trunkKeyRect.right + 8 &&
      at.dy < PackCore.trunkKeyRect.bottom &&
      at.dy + DashTouch.primary > PackCore.trunkKeyRect.top) {
    return Offset(PackCore.trunkKeyRect.right + 8, at.dy);
  }
  final navBar =
      host.nav == NavPlacement.bar &&
      ref.watch(vehicleProvider.select((v) => v.navActive));
  return navBar &&
          at.dy + DashTouch.control > 768 - TripStrip.height - NavBar.height
      ? null
      : at;
});

/// "Back to What's new": one key at a calm stop, where [whatsNewReturnAtProvider]
/// puts it (held apart from the cluster in `test/conformance`). It stays
/// until the list is closed, for [WhatsNewVisits.stopCap] stops or one ride.
class _Return extends ConsumerWidget {
  const _Return(this.notes);
  final ReleaseNotes notes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final left = ref.watch(whatsNewLeftProvider(notes));
    final at = ref.watch(whatsNewReturnAtProvider);
    final name = notes.guide ? 'the guide' : "What's new";
    final key = PrimaryButton(
      left > 0 ? 'Back to $name · $left to see' : 'Back to $name',
      key: const ValueKey('whats-new-return'),
      onTap: () {
        uiTap('whats-new-return');
        ref.read(whatsNewListProvider.notifier).reopen();
      },
    );
    if (at != null) return Positioned(left: at.dx, top: at.dy, child: key);
    final navActive = ref.watch(vehicleProvider.select((v) => v.navActive));
    return Positioned(
      left: 0,
      right: 0,
      top: navActive ? 108 : 116,
      child: Center(child: key),
    );
  }
}

class _List extends ConsumerWidget {
  const _List(this.notes);
  final ReleaseNotes notes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final list = ref.read(whatsNewListProvider.notifier);
    final lines = ref.watch(whatsNewLinesProvider(notes));
    final here = ref.watch(showMeHereProvider);
    final visited =
        ref.watch(whatsNewVisitProvider)?.of(notes) ?? const <String>{};
    final left = ref.watch(whatsNewLeftProvider(notes));
    final tagWidth = _tagWidth(p, MediaQuery.textScalerOf(context));
    return Positioned.fill(
      child: GestureDetector(
        // Taps outside the card are swallowed, not taken as a close.
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ColoredBox(
          color: DashModal.scrim(p),
          child: Center(
            child: Container(
              key: const ValueKey('whats-new-list'),
              width: 1040,
              constraints: const BoxConstraints(maxHeight: 700),
              padding: const EdgeInsets.all(28),
              decoration: DashModal.card(palette: p),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          "What's new in ${notes.version}",
                          key: const ValueKey('whats-new-heading'),
                          style: DashText.value(30, color: p.bone),
                        ),
                      ),
                      if (visited.isNotEmpty) ...[
                        Text(
                          left > 0 ? '$left to see' : 'All seen',
                          key: const ValueKey('whats-new-left'),
                          style: DashText.caption(22, color: p.ash),
                        ),
                        const SizedBox(width: 24),
                      ],
                      CardActions(
                        primary: (
                          id: 'whats-new-close',
                          label: 'Close',
                          onTap: list.close,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      key: const PageStorageKey('whats-new-notes'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, n) in lines.indexed)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: DashTouch.control,
                                ),
                                child: Row(
                                  children: [
                                    _tag(
                                      p,
                                      ValueKey('whats-new-kind-$i'),
                                      n.kind.word,
                                      width: tagWidth,
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Text(
                                        n.text,
                                        key: ValueKey('whats-new-line-$i'),
                                        style: DashText.caption(
                                          22,
                                          color: p.bone,
                                        ),
                                      ),
                                    ),
                                    if (showMeLabel(n, here)
                                        case final label?) ...[
                                      const SizedBox(width: 16),
                                      // Opened already: a tick and a word, not a colour; it still goes there again.
                                      _showKey(
                                        p,
                                        'whats-new-show-$i',
                                        visited.contains(n.id) ? 'Seen' : label,
                                        () => list.act(n),
                                        seen: visited.contains(n.id),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Quiet, under the notes: where the changes are shown in video.
                  Row(
                    key: const ValueKey('whats-new-follow'),
                    children: [
                      Expanded(
                        child: Text(
                          'Follow OpenDash: scan a code with your phone camera for news, ride videos and what is coming next.',
                          key: const ValueKey('whats-new-follow-text'),
                          style: DashText.caption(20, color: p.ash),
                        ),
                      ),
                      const SizedBox(width: 24),
                      FollowCodes(
                        from: 'whats_new',
                        size: 120,
                        text: p.bone,
                        muted: p.ash,
                        handles: false,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [ReleaseNotes.guide]: a page at a time, "3 of 9", the page's title and
/// two lines, its Show me where it lands on what the page says, and Back,
/// Next, then Done. Close is always there; it ends the guide as Done does.
class _Guide extends ConsumerWidget {
  const _Guide(this.notes);
  final ReleaseNotes notes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(uiThemeProvider);
    final list = ref.read(whatsNewListProvider.notifier);
    final pages = ref.watch(whatsNewLinesProvider(notes));
    final here = ref.watch(showMeHereProvider);
    final visited =
        ref.watch(whatsNewVisitProvider)?.of(notes) ?? const <String>{};
    final at = ref.watch(guidePageProvider).clamp(0, pages.length - 1);
    final page = ref.read(guidePageProvider.notifier);
    final n = pages[at];
    final last = at == pages.length - 1;
    final label = showMeLabel(n, here);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ColoredBox(
          color: DashModal.scrim(p),
          child: Center(
            child: Container(
              key: const ValueKey('whats-new-guide'),
              width: 1040,
              padding: const EdgeInsets.all(28),
              decoration: DashModal.card(palette: p),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          "What's changed since 0.5",
                          key: const ValueKey('whats-new-heading'),
                          style: DashText.value(30, color: p.bone),
                        ),
                      ),
                      Text(
                        '${at + 1} of ${pages.length}',
                        key: const ValueKey('whats-new-guide-page'),
                        style: DashText.caption(22, color: p.ash),
                      ),
                      const SizedBox(width: 24),
                      CardActions(
                        primary: (
                          id: 'whats-new-close',
                          label: 'Close',
                          onTap: list.close,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    height: 220,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          n.text,
                          key: const ValueKey('whats-new-guide-title'),
                          style: DashText.value(34, color: p.bone),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          n.detail ?? '',
                          key: const ValueKey('whats-new-guide-detail'),
                          style: DashText.caption(24, color: p.bone),
                        ),
                        const Spacer(),
                        if (label != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _showKey(
                              p,
                              'whats-new-show-$at',
                              visited.contains(n.id) ? 'Seen' : label,
                              () => list.act(n),
                              seen: visited.contains(n.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      for (var i = 0; i < pages.length; i++)
                        Container(
                          width: i == at ? 28 : 10,
                          height: 10,
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: i == at ? p.bone : p.slate,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      const Spacer(),
                      if (at > 0) ...[
                        _showKey(
                          p,
                          'whats-new-guide-back',
                          'Back',
                          () => page.set(at - 1),
                        ),
                        const SizedBox(width: 16),
                      ],
                      CardActions(
                        primary: last
                            ? (
                                id: 'whats-new-guide-done',
                                label: 'Done',
                                onTap: list.close,
                              )
                            : (
                                id: 'whats-new-guide-next',
                                label: 'Next',
                                onTap: () => page.set(at + 1),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
