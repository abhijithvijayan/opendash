import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/stock_navigation.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/widgets.dart';

/// Ola Maps' icon, drawn by OpenDash: the app's own is Android's default
/// placeholder (4.2.73 and 7.1.17 ship the template's robot), and no Ola
/// logo is carried (owner, 2026-12-24).
class OlaMapsIcon extends ConsumerWidget {
  const OlaMapsIcon({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    return Container(
      key: const ValueKey('ola-maps-icon'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: theme.ink,
        borderRadius: BorderRadius.circular(DashRadius.button),
        border: Border.all(color: theme.slate, width: 1.5),
      ),
      child: Icon(Icons.map_rounded, color: theme.bone, size: size * 0.55),
    );
  }
}

/// Where Ola Maps opens when nothing runs in it: first and largest, the app
/// itself (no screen asked for), then the screens this scooter's software
/// has, in OpenDash's own words. Over the Apps sheet, on the dash or over
/// another app. A route running, or the app in use, skips this altogether
/// ([StockNavigation.resumes]).
class NavigationPicker extends StatelessWidget {
  const NavigationPicker({super.key, required this.support, required this.onOpen, required this.onPick, required this.onCancel});
  final NavSupport support;
  final VoidCallback onOpen;
  final ValueChanged<NavScreen> onPick;
  final VoidCallback onCancel;

  static const width = 840.0;
  static const _gap = 16.0;

  static IconData iconFor(NavScreen s) => switch (s) {
        NavScreen.search => Icons.search_rounded,
        NavScreen.saved => Icons.bookmark_outline_rounded,
        NavScreen.recents => Icons.history_rounded,
        NavScreen.received => Icons.move_to_inbox_outlined,
        NavScreen.chargers => Icons.ev_station_outlined,
        NavScreen.freeRide => Icons.explore_outlined,
      };

  @override
  Widget build(BuildContext context) {
    const inner = width - 2 * DashSpace.dialogPad;
    const button = (inner - 2 * _gap) / 3;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onCancel,
      child: ColoredBox(
        color: DashModal.scrim(),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              key: const ValueKey('navigation-picker'),
              width: width,
              padding: const EdgeInsets.all(DashSpace.dialogPad),
              decoration: DashModal.card(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const OlaMapsIcon(size: 56),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(support.name,
                            key: const ValueKey('navigation-picker-name'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DashText.title(26, color: DashColors.bone)),
                      ),
                    ],
                  ),
                  const SizedBox(height: _gap),
                  GestureDetector(
                    key: const ValueKey('navigation-open'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      onOpen();
                    },
                    child: Container(
                      width: inner,
                      height: DashTouch.critical,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        color: DashColors.inkLift,
                        borderRadius: BorderRadius.circular(DashRadius.button),
                        border: Border.all(color: DashColors.bone, width: 2),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.map_rounded, size: 40, color: DashColors.bone),
                          const SizedBox(width: 20),
                          Text('Open', style: DashText.title(28, color: DashColors.bone)),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Text('Where you left it',
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.value(20, color: DashColors.ash)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: _gap),
                  Wrap(
                    spacing: _gap,
                    runSpacing: _gap,
                    children: [
                      for (final s in support.screens)
                        GestureDetector(
                          key: ValueKey('navigation-pick-${s.name}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            onPick(s);
                          },
                          child: Container(
                            width: button,
                            height: DashTouch.primary,
                            decoration: BoxDecoration(
                              color: DashColors.ink,
                              borderRadius: BorderRadius.circular(DashRadius.button),
                              border: Border.all(color: DashModal.edge(), width: 1.5),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(iconFor(s), size: 36, color: DashColors.bone),
                                const SizedBox(height: 8),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Text(s.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: DashText.value(22, color: DashColors.bone)),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButtonLink(ConfirmCard.cancelLabel, key: const ValueKey('navigation-picker-cancel'), onTap: onCancel),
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
