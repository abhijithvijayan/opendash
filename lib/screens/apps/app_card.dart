import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/app_catalog.dart';
import '../../state/apps_state.dart';
import '../../state/ota_shield_state.dart';
import '../../state/theme_state.dart';
import '../../theme/colors.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../settings/settings_look.dart';
import 'app_icons.dart';

/// A catalogue app as the Store shows it: what it is, its state, and its
/// one button (install, update, open, cancel, go back).
class AppCard extends ConsumerStatefulWidget {
  const AppCard({
    super.key,
    this.width = AppCard.defaultWidth,
    required this.app,
    required this.status,
    this.onInstall,
    this.onLaunch,
    this.onUpdate,
    this.onCancel,
    this.newerVersion,
    this.onRevoked,
    this.heldVersion,
    this.rollbackVersion,
    this.noFixYet = false,
    this.onRollback,
    this.focused = false,
    this.isNew = false,
    this.failure,
    this.onRetry,
  });

  static const defaultWidth = 560.0;
  static const height = 128.0;

  final double width;

  /// Not seen on Apps before this visit.
  final bool isNew;

  /// The tile Apps was opened on from the dashboard ("GET MAPS").
  final bool focused;
  final CatalogApp app;
  final AppStatus status;
  final VoidCallback? onInstall;
  final VoidCallback? onLaunch;
  final VoidCallback? onUpdate;

  /// Takes the app out of the download queue, or stops its download.
  final VoidCallback? onCancel;

  /// The release an Update would fetch, when there is one.
  final String? newerVersion;

  /// Says why a withdrawn app should go, and leads to removing it.
  final VoidCallback? onRevoked;

  /// The installed version, when the catalogue holds riders off it.
  final String? heldVersion;

  /// The release a bad version can go back to, when one is offered.
  final String? rollbackVersion;

  /// GitHub has answered for the bad version with nothing to go back to.
  final bool noFixYet;
  final void Function(String version)? onRollback;

  /// Why the last download of the app failed this session, for the rider.
  final String? failure;

  /// Downloads it again, without asking first: the rider already said yes.
  final VoidCallback? onRetry;

  @override
  ConsumerState<AppCard> createState() => _AppCardState();
}

class _AppCardState extends ConsumerState<AppCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(uiThemeProvider);
    final app = widget.app;
    final status = widget.status;
    final isBusy = status == AppStatus.queued || status == AppStatus.downloading || status == AppStatus.installing;
    final look = SettingsLook.of(context);
    // Withdrawn from the catalogue, and still on the head unit: the tile
    // leads to removing it, not to opening or updating it.
    final revoked = app.revoked && status.present;
    // A bad version: no update but the way back, when there is one. One
    // with a newer fixed release is updated as usual, under the warning.
    final held = !revoked && widget.heldVersion != null && status.present;
    final goBack = held && status == AppStatus.installed ? widget.rollbackVersion : null;
    final failure = status == AppStatus.notInstalled && !app.comingSoon ? widget.failure : null;

    // One line under the name: what is wrong, or what the app is for.
    final (String line, Color lineColor, Key lineKey) = revoked
        ? ('No longer safe to keep. Tap to remove', DashColors.warning, ValueKey('app-revoked-${app.id}'))
        : failure != null
            ? (failure, DashColors.warning, ValueKey('app-failed-${app.id}'))
            : held
                ? (widget.noFixYet && status == AppStatus.installed ? "This version has problems. A fixed version isn't out yet" : 'This version has problems',
                    DashColors.warning, ValueKey('app-held-${app.id}'))
                : (app.description, theme.ash, ValueKey('app-description-${app.id}'));
    // What to know before installing: shown where the status says nothing.
    final tags = !revoked && !held && failure == null && status == AppStatus.notInstalled
        ? [
            if (widget.isNew) _Tag('New', key: ValueKey('app-new-${app.id}'), color: look.accentColor),
            if (app.recommended) _Tag('Recommended', key: ValueKey('app-recommended-${app.id}'), color: look.accentColor),
            if (app.requiresPhone case final phone?) _Tag(phone, color: theme.ash),
          ]
        : const <Widget>[];
    // "Not installed" beside an Install button says nothing: the line
    // under the name gets two lines instead, unless a tag needs the row.
    final quiet = status == AppStatus.notInstalled && failure == null && !app.comingSoon && !(app.downloadable && !app.pinned);
    // A failure's reason is the status, with Retry beside it: it gets the
    // two lines rather than a "Download failed" that cut it short.
    final statusRow = (!quiet || tags.isNotEmpty) && failure == null;
    final Widget? action = app.comingSoon || revoked
        ? null
        : goBack != null
            ? _PillButton(
                key: ValueKey('app-rollback-${app.id}'),
                // The version is in the confirm.
                label: 'Go back',
                onTap: () => widget.onRollback?.call(goBack),
              )
            : status == AppStatus.queued || status == AppStatus.downloading
                ? _ActionButton(status: status, onCancel: widget.onCancel)
                : isBusy
                    ? SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: theme.ash))
                    : failure != null
                        ? _PillButton(key: ValueKey('app-retry-${app.id}'), label: 'Retry', primary: true, onTap: widget.onRetry)
                        : _ActionButton(status: status, onInstall: widget.onInstall, onLaunch: widget.onLaunch, onUpdate: widget.onUpdate);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: app.comingSoon || isBusy ? null : (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: app.comingSoon || isBusy
          ? null
          : () {
              HapticFeedback.lightImpact();
              // The row does what its button would: open the app (an
              // update waiting does not stop that), or offer to install it.
              if (revoked) {
                widget.onRevoked?.call();
              } else if (status.present) {
                widget.onLaunch?.call();
              } else if (failure != null) {
                widget.onRetry?.call();
              } else {
                widget.onInstall?.call();
              }
            },
      child: AnimatedScale(
        scale: _down ? 0.98 : 1,
        duration: DashMotion.fast,
        child: AnimatedContainer(
          key: widget.focused ? ValueKey('app-focus-${app.id}') : null,
          duration: DashMotion.fast,
          width: widget.width,
          height: AppCard.height,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: theme.inkLift,
            borderRadius: BorderRadius.circular(look.radius ?? DashRadius.card),
            border: Border.all(
              color: widget.focused ? look.accentColor : _down ? theme.bone.withValues(alpha: 0.3) : theme.slate,
              width: widget.focused ? 3 : 1.5,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: theme.ink,
                  borderRadius: BorderRadius.circular((look.radius ?? DashRadius.card) - 2),
                  border: Border.all(color: theme.slate, width: 1),
                ),
                child: Center(child: AppIcon(app: app, color: app.comingSoon ? theme.ash : theme.bone, size: 40)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            app.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: look.label(DashText.value(22, color: app.comingSoon ? theme.ash : theme.bone), 22),
                          ),
                        ),
                        // The app's own name, where the row is named for what it does.
                        if (app.appName.isNotEmpty && !app.comingSoon) ...[
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              app.appName,
                              key: ValueKey('app-name-${app.id}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DashText.caption(DashType.floor, color: theme.ash),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(line,
                        key: lineKey,
                        maxLines: statusRow ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: DashText.caption(DashType.floor, color: lineColor)),
                    if (statusRow) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 30,
                      child: Row(
                        children: [
                          if (!quiet)
                          Flexible(
                            child: _StatusLine(
                              status: status,
                              progress: ref.watch(appDownloadProgressProvider.select((m) => m[app.id])),
                              comingSoon: app.comingSoon,
                              unverified: app.downloadable && !app.pinned && !status.present,
                              newerVersion: widget.newerVersion,
                              shield: app.id == CatalogApp.otaShieldId && status == AppStatus.installed ? ref.watch(otaShieldProvider)?.running : null,
                            ),
                          ),
                          for (final (i, t) in tags.indexed) ...[if (i > 0 || !quiet) const SizedBox(width: 8), Flexible(child: t)],
                        ],
                      ),
                    ),
                    ],
                  ],
                ),
              ),
              if (action != null) ...[const SizedBox(width: 12), action],
            ],
          ),
        ),
      ),
    );
  }
}

/// A short fact on a tile: "Recommended", "Needs an iPhone".
class _Tag extends StatelessWidget {
  const _Tag(this.text, {super.key, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final look = SettingsLook.of(context);
    return Container(
      height: 30,
      constraints: const BoxConstraints(maxWidth: AppCard.defaultWidth - 32),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(look.radius ?? DashRadius.chip),
        border: Border.all(color: color.withValues(alpha: 0.6), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: DashText.caption(DashType.floor, color: color)),
          ),
        ],
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine(
      {required this.status, required this.comingSoon, required this.unverified, this.newerVersion, this.shield, this.progress});
  final AppStatus status;

  /// How far the download has got, 0 to 1, when its size is known.
  final double? progress;

  final bool comingSoon;
  final String? newerVersion;

  /// OTA Shield's block, running or not, once its daemon has been asked.
  final bool? shield;

  /// No signing key on record: `AppManagerNotifier.install` refuses it.
  final bool unverified;

  @override
  Widget build(BuildContext context) {
    if (comingSoon) return Text('Coming soon', style: DashText.caption(DashType.floor, color: DashColors.ash));
    if (unverified) return Text('Unverified', style: DashText.caption(DashType.floor, color: DashColors.warning));
    if (shield case final running?) {
      return Text(running ? 'Blocking updates' : 'Not blocking',
          key: const ValueKey('shield-tile-status'), style: DashText.caption(DashType.floor, color: running ? DashColors.eco : DashColors.warning));
    }
    final (label, color) = switch (status) {
      AppStatus.notInstalled => ('Not installed', DashColors.ash),
      AppStatus.queued => ('Queued', DashColors.ash),
      AppStatus.ready => ('Ready to install', DashColors.eco),
      AppStatus.downloading => (progress == null ? 'Downloading…' : '${(progress! * 100).floor()} %', DashColors.ash),
      AppStatus.installing => ('Installing…', DashColors.ash),
      AppStatus.installed => ('Installed', DashColors.eco),
      AppStatus.updateAvailable => (newerVersion == null ? 'Update available' : 'Update: $newerVersion', DashColors.warning),
    };
    final text = Text(label, key: const ValueKey('app-status-line'), style: DashText.caption(DashType.floor, color: color));
    if (status != AppStatus.downloading || progress == null) return text;
    // Beside Cancel the line is about 180 px: the share and the bar say
    // "downloading" without the word.
    return Row(
      children: [
        text,
        const SizedBox(width: 10),
        Expanded(child: DownloadBar(progress!)),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.status, this.onInstall, this.onLaunch, this.onUpdate, this.onCancel});
  final VoidCallback? onCancel;
  final AppStatus status;
  final VoidCallback? onInstall;
  final VoidCallback? onLaunch;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final (label, onTap, primary) = switch (status) {
      AppStatus.notInstalled || AppStatus.ready => ('Install', onInstall, true),
      AppStatus.queued || AppStatus.downloading => ('Cancel', onCancel, false),
      AppStatus.updateAvailable => ('Update', onUpdate, true),
      AppStatus.installed => ('Open', onLaunch, false),
      _ => (null, null, false),
    };
    if (label == null) return const SizedBox.shrink();
    return _PillButton(label: label, onTap: onTap, primary: primary);
  }
}

/// A row's one button, as the sheet's own: filled for what gets an app
/// (Install, Update, Retry), outlined for the rest.
class _PillButton extends ConsumerWidget {
  const _PillButton({super.key, required this.label, this.onTap, this.primary = false});
  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    final ink = primary ? theme.ink : theme.bone;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap?.call();
      },
      child: Container(
        height: DashTouch.control,
        constraints: const BoxConstraints(minWidth: DashTouch.min + 24),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          color: primary ? theme.bone : theme.ink,
          borderRadius: BorderRadius.circular(DashRadius.button),
          border: primary ? null : Border.all(color: theme.slate, width: 1.5),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(label, maxLines: 1, style: DashText.value(22, color: ink)),
        ),
      ),
    );
  }
}

/// A download's size as a rider reads it: "213 MB", "9.5 MB".
String megabytes(int bytes) {
  final mb = bytes / 1e6;
  return mb >= 10 ? '${mb.round()} MB' : '${mb.toStringAsFixed(1)} MB';
}

/// A download's share, as a thin bar: on a Store card beside "Downloading",
/// and under an app's tile while it updates.
class DownloadBar extends ConsumerWidget {
  const DownloadBar(this.progress, {super.key});
  final double progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(uiThemeProvider);
    return ClipRRect(
      key: const ValueKey('app-download-bar'),
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 6,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: theme.slate),
            FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: progress.clamp(0.0, 1.0), child: ColoredBox(color: theme.bone)),
          ],
        ),
      ),
    );
  }
}
