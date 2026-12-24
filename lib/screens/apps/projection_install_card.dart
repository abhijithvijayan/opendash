import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/app_catalog.dart';
import '../../state/theme_state.dart';
import '../../theme/modal.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import 'app_card.dart';
import 'app_icons.dart';
import 'replaced_app_card.dart';

/// What the tile of one of OpenDash's own projection apps opens while it is
/// not installed (`offeredFromTile`): what it does, whose it is, the older
/// copy it replaces, and Install / Not now. Install is the one confirmation
/// before Android's own: the download's size and license are said here.
class ProjectionInstallCard extends ConsumerWidget {
  const ProjectionInstallCard({
    super.key,
    required this.app,
    required this.onInstall,
    required this.onNotNow,
    this.older,
    this.size,
    this.wifi = true,
  });

  final CatalogApp app;

  /// The name of an older copy on the scooter that this one replaces.
  final String? older;

  /// The download's size in bytes, once looked up.
  final int? size;
  final bool wifi;
  final VoidCallback onInstall, onNotNow;

  static const width = 720.0;

  /// "Android Auto (OpenAuto)", as the replaced card names it.
  static String title(CatalogApp a) => a.appName.isEmpty || a.appName == a.name ? a.name : '${a.name} (${a.appName})';

  static String does(CatalogApp a) {
    final d = a.description.trim();
    return d.isEmpty || d.endsWith('.') ? d : '$d.';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final terms = [
      if (app.license.isNotEmpty) 'Free and open source (${app.license}).',
      if (size != null) 'The download is ${megabytes(size!)}.',
      if (!wifi) 'Not on Wi-Fi: it may fail on mobile data.',
    ].join(' ');
    return GestureDetector(
      key: const ValueKey('projection-card'),
      behavior: HitTestBehavior.opaque,
      onTap: onNotNow,
      child: ColoredBox(
        color: DashModal.scrim(theme),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: width,
              padding: const EdgeInsets.all(DashSpace.dialogPad),
              decoration: DashModal.card(palette: theme),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: theme.ink,
                          borderRadius: BorderRadius.circular(DashRadius.button),
                          border: Border.all(color: theme.slate, width: 1.5),
                        ),
                        child: Center(child: AppIcon(app: app, color: theme.bone, size: 40)),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Text(title(app),
                            key: const ValueKey('projection-title'), maxLines: 2, style: DashText.title(28, color: theme.bone)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(does(app), key: const ValueKey('projection-does'), style: DashText.caption(22, color: theme.bone)),
                  const SizedBox(height: 8),
                  Text('Made for this scooter by the developer behind OpenDash.',
                      key: const ValueKey('projection-whose'), style: DashText.caption(22, color: theme.bone)),
                  if (older != null) ...[
                    const SizedBox(height: 8),
                    Text("It replaces $older; you can keep both until you've tried it.",
                        key: const ValueKey('projection-older'), style: DashText.caption(22, color: theme.ash)),
                  ],
                  if (terms.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(terms, key: const ValueKey('projection-terms'), style: DashText.caption(20, color: theme.ash)),
                  ],
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      Expanded(child: CardButton(key: const ValueKey('projection-not-now'), label: 'Not now', onTap: onNotNow)),
                      const SizedBox(width: 16),
                      Expanded(child: CardButton(key: const ValueKey('projection-install'), label: 'Install', filled: true, onTap: onInstall)),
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
