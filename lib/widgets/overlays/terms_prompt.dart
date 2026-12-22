import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../screens/settings/widgets.dart';
import '../../services/analytics_logger.dart';
import '../../state/crash_recovery.dart';
import '../../state/prompt_surface.dart';
import '../../state/prompt_turn.dart';
import '../../state/riding_lockout.dart';
import '../../state/screen_state.dart';
import '../../state/terms.dart';
import '../../state/view_keep.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../theme/modal.dart';

/// The terms, until accepted here or in the companion app
/// (`termsPendingProvider`). Parked (or charging) only, never in READY: a
/// rider who updated and rode off is not stopped at a red light by it, and
/// the speedometer is never covered. Back once parked again. "I accept" works only once the
/// whole text has been scrolled through; "Decline" asks first, saying the
/// stock dashboard will open, so a slip of the finger can still go back.
class TermsPrompt extends ConsumerWidget {
  const TermsPrompt({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(termsPendingProvider);
    final screen = ref.watch(screenStateProvider);
    final visible = ref.watch(promptTurnProvider) == DashPrompt.terms &&
        ref.watch(ownScreenVisibleProvider) &&
        !ref.watch(ridingLockoutProvider) &&
        (screen == ScreenState.parked || screen == ScreenState.charging);
    final shown = pending && visible;
    return ViewKeep(
      id: 'terms',
      reset: shown,
      child: shown ? const Positioned.fill(key: ValueKey('terms-prompt'), child: _Card()) : const SizedBox.shrink(),
    );
  }
}

class _Card extends ConsumerStatefulWidget {
  const _Card();

  @override
  ConsumerState<_Card> createState() => _CardState();
}

class _CardState extends ConsumerState<_Card> {
  late bool _read = PageStorage.maybeOf(context)?.readState(context, identifier: 'terms-read') == true;
  bool _confirming = false;

  bool _check(ScrollMetrics m) {
    if (!_read && m.pixels >= m.maxScrollExtent - 8) {
      setState(() => _read = true);
      PageStorage.maybeOf(context)?.writeState(context, true, identifier: 'terms-read');
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // Opaque all over: nothing under the prompt answers a tap, and a tap
    // beside the card does not dismiss it.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: ColoredBox(
        color: DashModal.scrim(),
        child: Center(
          child: Container(
            width: 860,
            padding: const EdgeInsets.all(DashSpace.dialogPad),
            decoration: DashModal.card(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _confirming ? _confirm() : _terms(),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _confirm() => [
        Text('Decline the terms?', style: DashText.title(22, color: DashColors.bone)),
        const SizedBox(height: 12),
        Text(
          'OpenDash can\'t be used without accepting them. The stock dashboard will open instead, and OpenDash will ask again the next time it is on screen.',
          style: DashText.caption(DashType.floor, color: DashColors.bone),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButtonLink(
              'Open stock dashboard',
              key: const ValueKey('terms-decline-confirm'),
              onTap: () {
                uiTap('terms-decline-confirm');
                setState(() => _confirming = false);
                ref.read(termsPendingProvider.notifier).decline();
                ref.read(crashRecoveryProvider.notifier).launchStockApp();
              },
            ),
            PrimaryButton(
              'Back to the terms',
              key: const ValueKey('terms-decline-back'),
              onTap: () {
                uiTap('terms-decline-back');
                setState(() => _confirming = false);
              },
            ),
          ],
          ),
        ),
      ];

  List<Widget> _terms() => [
                Text(termsTitle, style: DashText.title(22, color: DashColors.bone)),
                const SizedBox(height: 8),
                Text(termsSummary, key: const ValueKey('terms-summary'), style: DashText.value(20, color: DashColors.bone)),
                const SizedBox(height: 12),
                ConstrainedBox(
                  key: const PageStorageKey('terms'),
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (n) => _check(n.metrics),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (n) => _check(n.metrics),
                      child: SingleChildScrollView(
                        key: const ValueKey('terms-text'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final p in termsText)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: Text(p, style: DashText.caption(DashType.floor, color: DashColors.bone)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // Wraps rather than overflows when a label runs long.
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButtonLink(
                      'Decline',
                      key: const ValueKey('terms-decline'),
                      onTap: () {
                        uiTap('terms-decline');
                        setState(() => _confirming = true);
                      },
                    ),
                            PrimaryButton(
                      _read ? 'I accept' : 'Scroll to read all',
                      key: const ValueKey('terms-accept'),
                      onTap: () {
                        uiTap('terms-accept', {'read': _read});
                        if (_read) ref.read(termsPendingProvider.notifier).accept();
                      },
                    ),
                  ],
                  ),
                ),
              ];
}
