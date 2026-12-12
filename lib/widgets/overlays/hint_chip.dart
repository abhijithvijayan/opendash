import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../screens/settings/widgets.dart' show PrimaryButton;
import '../../services/analytics_logger.dart';
import '../../state/active_theme.dart';
import '../../state/hints.dart';
import '../../state/prompt_turn.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import 'whats_new_card.dart' show whatsNewReturnAtProvider;

/// A tip (`hintShownProvider`): a line at the theme's `noticeAt` (where
/// What's new's way back goes), on the card family's surface with no scrim
/// and no accent, a Show me where the gesture can be shown, and a close.
/// Like the other cards at a calm stop it may lie over the cluster, never
/// over the strip, the tell-tales or a banner. It goes after [Hints.showFor], at a
/// touch anywhere else, or when the scooter leaves PARK.
class HintChip extends ConsumerStatefulWidget {
  const HintChip({super.key});

  @override
  ConsumerState<HintChip> createState() => _HintChipState();
}

class _HintChipState extends ConsumerState<HintChip> {
  Timer? _timer;
  Hint? _for;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(stopPromptedProvider.notifier).turn(ref.read(promptTurnProvider));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _arm(Hint h) {
    _for = h;
    _timer?.cancel();
    _timer = Timer(Hints.showFor, () => ref.read(hintsProvider.notifier).close('timeout'));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(hintShownProvider) == h) ref.read(hintsProvider.notifier).show(h);
    });
  }

  @override
  Widget build(BuildContext context) {
    // After the flush that moved the turn: the tip it just decided reads
    // [stopPromptedProvider], and a change now rebuilds it twice in one
    // frame (a theme set aside at a stop, 2026-12-13).
    ref.listen(promptTurnProvider, (_, p) => scheduleMicrotask(() {
          if (mounted) ref.read(stopPromptedProvider.notifier).turn(p);
        }));
    final h = ref.watch(hintShownProvider);
    if (h == null) {
      _timer?.cancel();
      _for = null;
      return const SizedBox.shrink();
    }
    if (_for != h) _arm(h);
    final hints = ref.read(hintsProvider.notifier);
    final p = ref.watch(uiThemeProvider);
    final skin = ref.watch(activeSkinProvider);
    final at = ref.watch(whatsNewReturnAtProvider);
    final showMe = h.showMe(skin) != null;
    final chip = TapRegion(
      onTapOutside: (_) => hints.close('touch'),
      child: Container(
        key: const ValueKey('hint-chip'),
        padding: const EdgeInsets.fromLTRB(24, 4, 4, 4),
        decoration: DashModal.card(palette: p),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(h.text(skin),
                  key: const ValueKey('hint-text'), maxLines: 2, overflow: TextOverflow.ellipsis, style: DashText.caption(22, color: p.bone)),
            ),
            if (showMe) ...[
              const SizedBox(width: 16),
              PrimaryButton('Show me', key: const ValueKey('hint-show-me'), onTap: () {
                uiTap('hint-show-me', {'hint': h.name});
                hints.showMe();
              }),
            ],
            const SizedBox(width: 4),
            GestureDetector(
              key: const ValueKey('hint-close'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                uiTap('hint-close', {'hint': h.name});
                hints.close('tap');
              },
              child: SizedBox(
                width: DashTouch.min,
                height: DashTouch.control,
                child: Icon(Icons.close_rounded, size: 28, color: p.ash),
              ),
            ),
          ],
        ),
      ),
    );
    if (at != null) {
      return Positioned(left: at.dx, top: at.dy, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: 1280 - 40 - at.dx), child: chip));
    }
    return Positioned(left: 0, right: 0, top: 124, child: Center(child: chip));
  }
}
