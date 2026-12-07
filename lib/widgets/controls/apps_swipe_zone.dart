import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/mock_provider.dart';
import '../../state/apps_state.dart';
import '../../state/hints.dart';
import '../../state/riding_lockout.dart';
import '../../state/theme_state.dart';
import '../../theme/tokens.dart';
import '../indicators/trip_strip.dart';
import 'edge_handle.dart';
import 'edge_swipe.dart';

/// The dashboard's bottom edge: a swipe up opens Apps, as the bottom edge
/// opens the app drawer on a phone. A drag of [EdgeSwipe.distance] opens
/// it however slowly, and so does a flick; taps on the trip strip
/// underneath (its reset button) still land. Apps refuses the swipe while
/// riding or locked, as it refuses its icon, and says so on the move. The
/// handle shows whenever the swipe would open Apps (but over the media
/// bar), as a phone's home bar stays: hidden after the first few swipes, the owner lost track of the
/// gesture. The whole band takes the swipe, not only the handle.
class AppsSwipeZone extends ConsumerWidget {
  const AppsSwipeZone({super.key, this.showHint = true});

  final bool showHint;

  /// The whole trip strip: taps pass through to it. The 28 px it used to be
  /// was 3 mm of glass.
  static const height = TripStrip.height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    // Not over the media bar, as the trip hint gives way to it: with a long
    // strip its times reach under the middle of the edge.
    final hint =
        !ref.watch(ridingLockoutProvider) &&
        !ref.watch(vehicleProvider.select((v) => v.locked || v.mediaVisible));
    return SizedBox(
      key: const ValueKey('apps-swipe-zone'),
      height: height,
      child: EdgeSwipe(
        target: 'apps-swipe-up',
        down: false,
        onSwipe: () {
          HapticFeedback.lightImpact();
          ref.read(appLauncherOpenProvider.notifier).openBySwipe();
          if (ref.read(appLauncherOpenProvider)) hintUsed(ref, Hint.appsSheet);
        },
        child: showHint ? Align(
          alignment: Alignment.bottomCenter,
          child: IgnorePointer(
            child: AnimatedOpacity(
              duration: DashMotion.normal,
              opacity: hint ? 1 : 0,
              child: Padding(
                padding: const EdgeInsets.only(bottom: EdgeHandle.inset),
                child: EdgeHandle(key: const ValueKey('apps-handle'), light: theme.isLight),
              ),
            ),
          ),
        ) : const SizedBox.expand(),
      ),
    );
  }
}
