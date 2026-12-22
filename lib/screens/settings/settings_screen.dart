import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/gallery_state.dart' show galleryDotProvider;
import '../../state/theme_offer.dart';

import '../../state/crash_recovery.dart';
import '../../state/firmware_state.dart';
import '../../state/ota_state.dart';
import '../../state/recovery_panel.dart';
import '../../state/rider_state.dart';
import '../../state/riding_settings.dart';
import '../../state/settings_state.dart';
import '../../state/view_keep.dart';
import '../../theme/colors.dart';
import '../../widgets/overlays/alert_overlay.dart';
import '../../widgets/overlays/call_overlay.dart';
import '../../theme/tokens.dart';
import 'change_passcode_screen.dart';
import 'sections/general_section.dart';
import 'sections/help_section.dart';
import 'sections/connectivity_section.dart';
import 'sections/developer_section.dart';
import 'sections/display_section.dart';
import 'sections/riding_section.dart';
import 'sections/sound_section.dart';
import 'sections/vehicle_info_section.dart';
import 'settings_index.dart';
import 'settings_look.dart';
import 'widgets.dart';
import '../../theme/typography.dart';
import '../../services/analytics_logger.dart';

/// Full-screen settings overlay: sidebar on the left, scrolling content on
/// the right. Slides in from the right under the overlay toolbar, which
/// carries the title and the back arrow.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const sidebarWidth = 320.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(settingsScreenOpenProvider);
    final section = ref.watch(settingsSectionProvider);
    final shift = ref.watch(alertBannerShiftProvider) + ref.watch(callBarShiftProvider);
    return AnimatedPositioned(
      duration: DashMotion.normal,
      curve: Curves.easeOutCubic,
      left: open ? 0 : 1280,
      top: shift,
      width: 1280,
      height: 768 - shift,
      child: ViewKeep(id: 'settings', reset: (open, section), child: open ? const _Body() : const SizedBox.shrink()),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body();

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  final _pane = GlobalKey();
  Rect? _flash;
  Timer? _flashOff;

  @override
  void dispose() {
    _flashOff?.cancel();
    _query.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _clearSearch() {
    if (_flash != null) setState(() => _flash = null);
    if (_query.text.isEmpty) return;
    _query.clear();
    _searchFocus.unfocus();
    setState(() {});
  }

  void _open(SettingsEntry e, int rank) {
    uiTap('settings-search', {'item': e.title, 'section': e.section.name, 'rank': rank, 'typed': _query.text.trim().length});
    _query.clear();
    _searchFocus.unfocus();
    ref.read(changePasscodeOpenProvider.notifier).close();
    ref.read(settingsSectionProvider.notifier).set(e.section);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(e));
  }

  /// Scrolls the page to the row whose label is [e]'s title, and lights it
  /// for a moment so the eye lands on it.
  Future<void> _jumpTo(SettingsEntry e) async {
    final pane = _pane.currentContext;
    if (pane == null) return;
    Element? page;
    void findPage(Element el) {
      if (page != null) return;
      if (el.widget is SingleChildScrollView && el.widget.key == ValueKey(e.section)) {
        page = el;
        return;
      }
      el.visitChildElements(findPage);
    }
    (pane as Element).visitChildElements(findPage);
    if (page == null) return;
    final want = e.title.toLowerCase();
    Element? label;
    void findLabel(Element el) {
      if (label != null) return;
      final w = el.widget;
      if (w is Text && (w.data ?? w.textSpan?.toPlainText())?.toLowerCase() == want) {
        label = el;
        return;
      }
      el.visitChildElements(findLabel);
    }
    page!.visitChildElements(findLabel);
    if (label == null) return;
    // The row is a known row around the label, or else the largest box
    // around it no taller than a card: the card, a button with its
    // description, not the section.
    Element? known;
    label!.visitAncestorElements((a) {
      if (identical(a, page)) return false;
      if (a.widget is ToggleRow || a.widget is SliderRow || a.widget is FoldRow || a.widget is SectionHeader) known = a;
      return known == null;
    });
    var row = known ?? label!;
    if (known == null) {
      label!.visitAncestorElements((a) {
        if (identical(a, page)) return false;
        final box = a.renderObject;
        if (box is RenderBox && box.hasSize && box.size.height > 160) return false;
        if (box is RenderBox && box.hasSize) row = a;
        return true;
      });
    }
    await Scrollable.ensureVisible(row, alignment: 0.25, duration: DashMotion.normal, curve: Curves.easeOutCubic);
    if (!mounted || !row.mounted) return;
    final box = row.renderObject as RenderBox?;
    final paneBox = _pane.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || paneBox == null || !box.attached) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: paneBox);
    // Across the page, whatever the row's own width: a heading is as wide
    // as its word, and the light must not reach into the row below it.
    final r = topLeft & box.size;
    setState(() => _flash = Rect.fromLTRB(48 - 12, r.top - 4, paneBox.size.width - 72 + 12, r.bottom + 4));
    _flashOff?.cancel();
    _flashOff = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(settingsSearchFocusProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _searchFocus.requestFocus();
        ref.read(settingsSearchFocusProvider.notifier).done();
      });
    }
    final searching = _query.text.trim().isNotEmpty;
    final section = ref.watch(settingsSectionProvider);
    final prompt = ref.watch(ridingSettingsProvider.select((s) => s.hillHoldPrompt));
    final standPrompt = ref.watch(ridingSettingsProvider.select((s) => s.standBypassPrompt));
    final vacationPrompt = ref.watch(ridingSettingsProvider.select((s) => s.vacationPrompt));
    final offPrompt = ref.watch(ridingSettingsProvider.select((s) => s.offPrompt));
    final riding = ref.read(ridingSettingsProvider.notifier);
    final updateAvailable = ref.watch(otaProvider.select((o) => o.bell));
    final firmwareNews = ref.watch(firmwareProvider.select((f) => f.bell));
    final themeDot = ref.watch(themeDotProvider);
    // New gallery themes: until More themes has been looked at.
    final galleryDot = ref.watch(galleryDotProvider);
    // The theme list is on the Display page: open, it has been seen.
    if (themeDot && section == SettingsSection.display) {
      Future.microtask(() {
        if (context.mounted) ref.read(themeDotProvider.notifier).seen();
      });
    }

    Widget item(SettingsSection s) => SettingsRailItem(
          key: ValueKey('section-${s.name}'),
          label: s.label,
          active: s == section && !searching,
          // A theme offered and put off: here until it is looked at.
          badge: (s == SettingsSection.display && (themeDot || galleryDot)) || (s == SettingsSection.help && (updateAvailable || firmwareNews)),
          badgeKey: s == SettingsSection.display ? 'display-badge' : 'updates-badge',
          onTap: () {
            uiTap('settings-nav', {'section': s.name});
            _clearSearch();
            ref.read(changePasscodeOpenProvider.notifier).close();
            ref.read(settingsSectionProvider.notifier).set(s);
          },
        );

    return ColoredBox(
      key: const ValueKey('settings-body'),
      color: DashColors.ink,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: DashSpace.overlayTop,
            bottom: 0,
            width: SettingsScreen.sidebarWidth,
            // Scrolls so the list never overflows when an alert banner
            // shortens the screen.
            child: SingleChildScrollView(
              key: const PageStorageKey('settings-rail'),
              physics: const ClampingScrollPhysics(),
              child: Column(
                children: [
                  _SearchField(
                    controller: _query,
                    focusNode: _searchFocus,
                    onChanged: () => setState(() {}),
                    onClear: _clearSearch,
                  ),
                  for (final s in SettingsSection.values)
                    if (s != SettingsSection.developer) item(s),
                  Padding(
                    padding: EdgeInsets.fromLTRB(DashSpace.gutter, 6, 24, 6),
                    child: Divider(color: DashColors.slate, height: 1, thickness: 1),
                  ),
                  // Opens a screen of its own, so the › tells it from the
                  // entries that swap the pane.
                  SettingsRailItem(
                    key: const ValueKey('section-diagnostics'),
                    label: 'Diagnostics ›',
                    active: false,
                    onTap: () {
                      uiTap('settings-nav', {'section': 'diagnostics'});
                      _clearSearch();
                      ref.read(diagnosticsOpenProvider.notifier).open();
                    },
                  ),
                  item(SettingsSection.developer),
                ],
              ),
            ),
          ),
          Positioned(
            left: SettingsScreen.sidebarWidth,
            top: DashSpace.overlayTop,
            bottom: 24,
            child: VerticalDivider(color: DashColors.slate, width: 1, thickness: 1),
          ),
          Positioned(
            left: SettingsScreen.sidebarWidth,
            top: DashSpace.overlayTop,
            right: 0,
            bottom: 0,
            // One key for every section: the bucket is renewed at a switch.
            child: ClipRect(
              key: const PageStorageKey('settings-section'),
              child: Stack(
                key: _pane,
                children: [
                  if (searching)
                    _SearchResults(query: _query.text, onOpen: _open)
                  else
                  AnimatedSwitcher(
                    duration: DashMotion.fast,
                    switchInCurve: Curves.linear,
                    switchOutCurve: Curves.linear,
                    transitionBuilder: DashMotion.fadeThrough,
                    child: SingleChildScrollView(
                      key: ValueKey(section),
                      padding: const EdgeInsets.fromLTRB(48, 16, 72, 48),
                      child: switch (section) {
                        SettingsSection.riding => const RidingSection(),
                        SettingsSection.safety => const SafetySection(),
                        SettingsSection.lights => const LightsSection(),
                        SettingsSection.display => const DisplaySection(),
                        SettingsSection.sound => const SoundSection(),
                        SettingsSection.connectivity => const ConnectivitySection(),
                        SettingsSection.general => const GeneralSection(),
                        SettingsSection.myScooter => const MyScooterSection(),
                        SettingsSection.help => const HelpSection(),
                        SettingsSection.developer => const DeveloperSection(),
                      },
                    ),
                  ),
                  if (_flash case final r? when !searching)
                    Positioned.fromRect(
                      rect: r,
                      child: IgnorePointer(
                        child: Container(
                          key: const ValueKey('settings-search-flash'),
                          decoration: BoxDecoration(
                            color: SettingsLook.of(context).accentColor.withValues(alpha: 0.12),
                            border: Border.all(color: SettingsLook.of(context).accentColor, width: 2),
                            borderRadius: BorderRadius.circular(DashRadius.card),
                          ),
                        ),
                      ),
                    ),
                  const ChangePasscodeScreen(),
                ],
              ),
            ),
          ),
          if (prompt)
            Positioned.fill(
              child: ConfirmCard(
                title: 'Hill hold assist',
                titleColor: DashColors.warning,
                body: 'Hill hold may not prevent rollback on steep grades. Always use the brakes.',
                primaryLabel: 'I understand',
                onPrimary: riding.acknowledgeHillHold,
                secondaryLabel: 'Cancel',
                onSecondary: riding.dismissHillHoldPrompt,
              ),
            ),
          if (standPrompt)
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('stand-bypass-prompt'),
                title: 'Disable side stand sensor?',
                titleColor: DashColors.warning,
                body: 'Disabling the side stand sensor means the scooter will not auto-park when the stand is deployed. You must park manually. Continue?',
                primaryLabel: 'Disable',
                primaryColor: DashColors.warning,
                onPrimary: riding.confirmStandBypass,
                secondaryLabel: 'Cancel',
                onSecondary: riding.dismissStandBypassPrompt,
              ),
            ),
          if (ref.watch(recoveryPanelProvider) case final ask?)
            Positioned.fill(
              child: switch (ask) {
                RecoveryAsk.restart => ConfirmCard(
                    key: const ValueKey('recovery-restart-stock-confirm'),
                    width: 520,
                    title: 'Restart stock dashboard?',
                    body: 'Stops the original stock dashboard, starts it again and leaves it in front.\n\n'
                        'To return to OpenDash: tap "← OpenDash" at the top of the screen. '
                        'If it is not there, open stock Settings → Reboot Scooter.',
                    primaryLabel: 'Restart stock',
                    onPrimary: ref.read(recoveryPanelProvider.notifier).confirm,
                    secondaryLabel: ConfirmCard.cancelLabel,
                    onSecondary: ref.read(recoveryPanelProvider.notifier).cancel,
                  ),
                RecoveryAsk.stop => ConfirmCard(
                    key: const ValueKey('recovery-stop-stock-confirm'),
                    width: 520,
                    title: 'Stop stock dashboard?',
                    body: 'Closes the stock dashboard if it is still running behind OpenDash. OpenDash stays on screen.',
                    primaryLabel: 'Stop it',
                    onPrimary: ref.read(recoveryPanelProvider.notifier).confirm,
                    secondaryLabel: ConfirmCard.cancelLabel,
                    onSecondary: ref.read(recoveryPanelProvider.notifier).cancel,
                  ),
                RecoveryAsk.open => ConfirmCard(
                    key: const ValueKey('recovery-open-stock-confirm'),
                    width: 520,
                    title: 'Open stock dashboard?',
                    body: 'Puts the stock dashboard in front of OpenDash.\n\n'
                        'To return to OpenDash: tap "← OpenDash" at the top of the screen. '
                        'If it is not there, open stock Settings → Reboot Scooter.',
                    primaryLabel: 'Open it',
                    onPrimary: ref.read(recoveryPanelProvider.notifier).confirm,
                    secondaryLabel: ConfirmCard.cancelLabel,
                    onSecondary: ref.read(recoveryPanelProvider.notifier).cancel,
                  ),
              },
            ),
          if (offPrompt != null)
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('feature-off-prompt'),
                title: 'Turn off ${offPrompt.label.toLowerCase()}?',
                titleColor: DashColors.warning,
                body: offPromptBody(offPrompt),
                primaryLabel: 'Turn off',
                width: 520,
                primaryColor: DashColors.warning,
                onPrimary: riding.confirmOff,
                secondaryLabel: 'Keep it on',
                onSecondary: riding.dismissOffPrompt,
                onDismiss: riding.dismissOffPrompt,
              ),
            ),
          if (ref.watch(riderResetPromptProvider))
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('rider-reset-confirm'),
                width: 520,
                title: 'Reset your dashboard settings?',
                body: 'Your theme, brightness, sounds, units, shortcut key and tips go back to how OpenDash came, '
                    'and the tour shows again. Other riders, your apps, the passcode and the scooter\'s own settings stay.',
                primaryLabel: 'Reset',
                onPrimary: ref.read(riderResetPromptProvider.notifier).confirm,
                secondaryLabel: ConfirmCard.cancelLabel,
                onSecondary: ref.read(riderResetPromptProvider.notifier).cancel,
              ),
            ),
          if (vacationPrompt)
            Positioned.fill(
              child: ConfirmCard(
                key: const ValueKey('vacation-prompt'),
                title: 'Turn on vacation mode?',
                titleColor: DashColors.warning,
                body: 'Once locked, the scooter shuts down and stays in vacation mode until it is unlocked again.\n\n'
                    'First unplug the charger, park, and put the side stand down.',
                primaryLabel: 'Lock now',
                width: 560,
                primaryColor: DashColors.warning,
                onPrimary: riding.confirmVacation,
                secondaryLabel: 'Cancel',
                onSecondary: riding.dismissVacationPrompt,
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.focusNode, required this.onChanged, required this.onClear});
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final s = SettingsLook.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 0, 20, 8),
      child: ListenableBuilder(
        listenable: focusNode,
        builder: (context, _) => Container(
        key: const ValueKey('settings-search'),
        height: DashTouch.control,
        padding: const EdgeInsets.only(left: 16),
        decoration: BoxDecoration(
          color: DashColors.inkLift,
          borderRadius: BorderRadius.circular(s.radius ?? DashRadius.button),
          border: Border.all(color: focusNode.hasFocus ? s.accentColor : DashColors.slate, width: 1.5),
        ),
        child: Row(
          children: [
            Icon(Icons.search_rounded, size: 26, color: DashColors.ash),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                key: const ValueKey('settings-search-field'),
                controller: controller,
                focusNode: focusNode,
                // On touch Flutter keeps the field focused when the finger
                // lands elsewhere, and the keyboard stays over the page.
                onTapOutside: (_) => focusNode.unfocus(),
                onChanged: (_) => onChanged(),
                textInputAction: TextInputAction.search,
                style: DashText.value(22, color: DashColors.bone),
                cursorColor: DashColors.bone,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: 'Search settings',
                  hintStyle: DashText.caption(22, color: DashColors.ash),
                ),
              ),
            ),
            if (controller.text.isNotEmpty)
              GestureDetector(
                key: const ValueKey('settings-search-clear'),
                behavior: HitTestBehavior.opaque,
                onTap: onClear,
                child: SizedBox(
                  width: 56,
                  height: DashTouch.control,
                  child: Icon(Icons.close_rounded, size: 26, color: DashColors.ash),
                ),
              )
            else
              const SizedBox(width: 16),
          ],
        ),
      ),
      ),
    );
  }
}

class _SearchResults extends StatelessWidget {
  const _SearchResults({required this.query, required this.onOpen});
  final String query;
  final void Function(SettingsEntry e, int rank) onOpen;

  @override
  Widget build(BuildContext context) {
    final results = searchSettings(query);
    return SingleChildScrollView(
      key: const ValueKey('settings-search-results'),
      // The keyboard covers the lower results: a drag puts it away.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(48, 16, 72, 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(results.isEmpty ? 'Search' : '${results.length} found'),
          if (results.isEmpty)
            Text('Nothing in Settings matches "${query.trim()}".', style: DashText.caption(22))
          else
            for (final (i, e) in results.indexed)
              GestureDetector(
                key: ValueKey('settings-result-${e.title}'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onOpen(e, i);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: DashTouch.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(e.title.replaceAll(' ›', ''), style: DashText.caption(22, color: DashColors.bone)),
                              const SizedBox(height: 4),
                              Text(
                                {e.title.replaceAll(' ›', ''), e.section.label}.contains(e.heading) ? e.section.label : '${e.section.label} · ${e.heading}',
                                style: DashText.caption(20),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, size: 28, color: DashColors.ash),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
