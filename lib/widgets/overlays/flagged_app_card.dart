import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../screens/settings/widgets.dart' show PrimaryButton, TextButtonLink;
import '../../services/analytics_logger.dart';
import '../../state/flagged_prompt.dart';
import '../../state/outside_apps.dart';
import '../../state/prompt_surface.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';

/// An installed app the catalogue flags, put to a rider who may never open
/// Apps (`flaggedCardShownProvider`): the catalogue's own reason, a
/// one-tap Remove through Android's dialog, Not now, and Keep it. It
/// informs and makes removal easy; the words that accuse are the
/// catalogue's, never the card's.
class FlaggedAppCard extends ConsumerStatefulWidget {
  const FlaggedAppCard({super.key});

  /// Keep it waits this long, so it is not tapped by reflex before the
  /// reason is read; longer where the catalogue says the app should go.
  static const keepHoldWarn = Duration(seconds: 5);
  static const keepHoldRemove = Duration(seconds: 10);
  static const entrance = DashMotion.normal;

  static Duration keepHold(List<WarnedApp> apps) => apps.any((w) => w.severity == 'remove') ? keepHoldRemove : keepHoldWarn;

  static String title(List<WarnedApp> apps) => apps.length == 1 ? 'Remove ${apps.single.name}?' : 'Remove ${apps.length} flagged apps?';

  static String body(List<WarnedApp> apps) {
    if (apps.length == 1) {
      final reason = apps.single.reason;
      return reason.contains('rely on it') ? reason : '$reason Keep it only if you rely on it.';
    }
    final labels = [for (final w in apps.take(3)) w.app.label.length > 24 ? '${w.app.label.substring(0, 23)}…' : w.app.label];
    final more = apps.length > 3 ? ' and ${apps.length - 3} more' : '';
    final named = apps.length <= 3 ? '${labels.take(labels.length - 1).join(', ')} and ${labels.last}' : '${labels.join(', ')}$more';
    final reasons = {for (final w in apps) w.reason};
    final why = reasons.length == 1 ? reasons.single : "Each can change how your scooter works, out of OpenDash's sight.";
    return 'OpenDash flags $named. $why Review them in Apps. Keep them only if you rely on them.';
  }

  @override
  ConsumerState<FlaggedAppCard> createState() => _FlaggedAppCardState();
}

class _FlaggedAppCardState extends ConsumerState<FlaggedAppCard> {
  ProviderSubscription<List<WarnedApp>?>? _shown;
  ProviderSubscription<bool>? _surface;
  Timer? _wait;
  Timer? _tick;
  bool _counting = false;
  int _left = 0;
  int _total = 1;
  String? _showing;

  @override
  void initState() {
    super.initState();
    _shown = ref.listenManual(flaggedCardShownProvider, (_, _) => _sync());
    _surface = ref.listenManual(promptSurfaceVisibleProvider, (_, _) => _sync());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void dispose() {
    _shown?.close();
    _surface?.close();
    _wait?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  /// The countdown runs from the end of the card's entrance while the card
  /// is up and the rider can see it; anything else starts it over.
  void _sync() {
    final apps = ref.read(flaggedCardShownProvider);
    final key = apps?.map((w) => w.app.package).join(',');
    if (key != _showing) {
      _showing = key;
      if (apps != null) ref.read(flaggedPromptProvider.notifier).shown(apps);
    }
    final active = apps != null && ref.read(promptSurfaceVisibleProvider);
    if (active == _counting) return;
    _wait?.cancel();
    _tick?.cancel();
    _counting = active;
    if (!active) return;
    _total = FlaggedAppCard.keepHold(apps).inSeconds;
    setState(() => _left = _total);
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _wait = Timer(still ? Duration.zero : FlaggedAppCard.entrance, () {
      _tick = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return t.cancel();
        setState(() => _left--);
        if (_left <= 0) t.cancel();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final apps = ref.watch(flaggedCardShownProvider);
    if (apps == null) return const SizedBox.shrink();
    final p = ref.watch(uiThemeProvider);
    final prompt = ref.read(flaggedPromptProvider.notifier);
    final one = apps.length == 1;
    final ready = _counting && _left <= 0;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final log = {'id': apps.first.id, 'count': apps.length};
    VoidCallback tap(String id, VoidCallback f) => () {
          uiTap(id, log);
          f();
        };

    return Positioned(
      left: 200,
      right: 200,
      top: 110,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(_showing),
        tween: Tween(begin: still ? 1 : 0, end: 1),
        duration: still ? Duration.zero : FlaggedAppCard.entrance,
        builder: (context, v, child) => Opacity(opacity: v, child: child),
        child: Container(
          key: const ValueKey('flagged-card'),
          padding: const EdgeInsets.all(28),
          decoration: DashModal.card(palette: p),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(FlaggedAppCard.title(apps), key: const ValueKey('flagged-card-title'), style: DashText.value(30, color: p.bone)),
              const SizedBox(height: 10),
              Text(FlaggedAppCard.body(apps), key: const ValueKey('flagged-card-body'), style: DashText.caption(20, color: p.bone)),
              if (one && apps.single.leavesChanged != null) ...[
                const SizedBox(height: 8),
                Text(apps.single.leavesChanged!, key: const ValueKey('flagged-card-leaves'), style: DashText.caption(20, color: p.bone)),
              ],
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButtonLink('Not now', key: const ValueKey('flagged-card-not-now'), onTap: tap('flagged-card-not-now', prompt.notNow)),
                      const SizedBox(width: 8),
                      if (one) ...[
                        TextButtonLink('See in Apps', key: const ValueKey('flagged-card-see'), onTap: tap('flagged-card-see', prompt.review)),
                        const SizedBox(width: 8),
                      ],
                      Stack(
                        children: [
                          TextButtonLink(
                            ready ? 'Keep it' : 'Keep it · ${_left.clamp(1, _total)}',
                            key: const ValueKey('flagged-card-keep'),
                            color: ready ? p.bone : p.ash,
                            onTap: ready
                                ? tap('flagged-card-keep', prompt.keep)
                                : () => logEvent('flagged', 'keep_early', {'id': apps.first.id, 'left': _left}),
                          ),
                          if (!ready)
                            Positioned(
                              left: 12,
                              right: 12,
                              bottom: 6,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: AnimatedFractionallySizedBox(
                                  key: const ValueKey('flagged-card-keep-bar'),
                                  duration: still ? Duration.zero : const Duration(seconds: 1),
                                  curve: Curves.linear,
                                  widthFactor: (_left / _total).clamp(0.0, 1.0),
                                  child: Container(height: 3, color: p.ash),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      if (one)
                        PrimaryButton('Remove', key: const ValueKey('flagged-card-remove'), onTap: tap('flagged-card-remove', prompt.remove))
                      else
                        PrimaryButton('Review', key: const ValueKey('flagged-card-review'), onTap: tap('flagged-card-review', prompt.review)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
