/// What a line's "Show me" shows. A line gets one only where tapping it
/// lands on exactly what the line says, on the theme and scooter in use
/// (`showMeLabel`, `test/state/whats_new_show_me_test.dart`).
enum ShowMe {
  /// The theme's trial, from a theme the rider has not kept.
  tryTheme,

  /// Settings → Display at the theme list: several new themes to look at.
  themes,

  /// The Themes page, whatever is installed: it also offers the gallery.
  themeList,

  /// The Themes page at the theme on the dash: its rating and Customise.
  themePage,

  /// The gesture and control guide for the rider's current theme.
  themeGuide,

  /// OpenDash Helper's status and setup in Settings → Updates.
  helper,

  /// The theme's page with this ride and today's figures
  /// (`ThemeTour.panel.trip`).
  tripPage,

  /// True Range's figures in Diagnostics → Battery, while it is on.
  trueRange,

  /// DIY mode's card in Settings → Riding, once the scooter has sent it.
  customRide,

  /// The quick controls, opened as a pull from the top opens them.
  quickControls,

  /// Settings → Connectivity.
  connectivity,

  /// Settings → Display, whose Appearance switch is near the top.
  appearance,

  /// Diagnostics, on its overview.
  diagnostics,

  /// Settings → Updates, at Ola's firmware and the switch that blocks it.
  firmware,

  /// Diagnostics → Memory.
  memory,

  /// Diagnostics → Storage.
  storage,

  /// Apps, as the swipe up opens it.
  apps,

  /// Settings, on the page it opens on.
  settings,

  /// Settings → Display, where the shortcut key is chosen.
  shortcutKey,

  /// Apps on its Store list: what can be added, and what has an update.
  store,

  /// The companion phone app's code to scan.
  companion,

  /// Settings → Updates, at OpenDash's own.
  updates,

  /// Settings with the cursor in its search box.
  search,
}

/// What a line is, shown as a tag of its own colour before it.
enum NoteKind {
  added('NEW'),
  improved('IMPROVED'),
  fixed('FIXED');

  const NoteKind(this.word);
  final String word;
}

/// What a line needs of the scooter: one that lacks it is not told.
enum NoteNeed {
  /// The rider's own ride mode, DIY or My Mode (MoveOS 5 and later).
  customRide,
}

class ReleaseNote {
  const ReleaseNote(this.id, this.text, {required this.kind, this.showMe, this.theme, this.needs, this.detail});

  /// A guide page's two lines under [text] ([ReleaseNotes.guide]).
  final String? detail;

  /// Logged with `whats_new.action`; stable across text edits.
  final String id;
  final String text;
  final NoteKind kind;
  final ShowMe? showMe;

  /// For [ShowMe.tryTheme]: the registered theme id.
  final String? theme;

  final NoteNeed? needs;
}

class ReleaseNotes {
  const ReleaseNotes(this.version, this.items, {this.guide = false});
  final String version;
  final List<ReleaseNote> items;

  /// Shown a page at a time, [ReleaseNote.text] as the title and
  /// [ReleaseNote.detail] under it ([upgradeGuide]).
  final bool guide;
}

/// Riders who last saw the notes of a stable release before 0.6 (0.4.x,
/// 0.5.x) missed most of what 0.6 changed: one update's short list would
/// not tell them. They get this guide in its place, a page per change,
/// each Show me landing on it ([upgradeGuideFor]).
const upgradeGuide = ReleaseNotes('0.6.0-guide', guide: true, [
  ReleaseNote('g-island', 'The island, over every app',
      detail: 'Tap it for hazard and quick keys, pull it down for all your apps, push it up to tuck it away, hold it to move it. '
          'It shows you how the first time.',
      kind: NoteKind.improved),
  // The Store had no way in from the guide (owner, 2026-12-22).
  ReleaseNote('g-apps', 'Apps and the Store',
      detail: 'One Apps key at every stop. Recent shows what is open, each with a Close. '
          'The Store has navigation, music and more, and app updates first.',
      kind: NoteKind.improved, showMe: ShowMe.store),
  ReleaseNote('g-themes', 'Themes from the gallery',
      detail: 'The theme you use came along. Get new ones in Themes, and try each for 30 seconds before you keep it. '
          'The phone app makes one from your photos.',
      kind: NoteKind.added, showMe: ShowMe.themeList),
  ReleaseNote('g-dash', "Your dashboard's own tour",
      detail: 'Where the swipes, the trip and the pages are on your theme.',
      kind: NoteKind.added, showMe: ShowMe.themeGuide),
  ReleaseNote('g-quick', 'Quick controls and Lock',
      detail: 'Pull down from the top for Wi-Fi, Bluetooth, brightness and Lock. '
          'Lock works only in Park, and asks for a second tap.',
      kind: NoteKind.improved, showMe: ShowMe.quickControls),
  ReleaseNote('g-updates', 'Updates that come to you',
      detail: 'OpenDash downloads its updates by itself and waits in one card until you install. '
          "Ola's firmware updates are kept off, where your scooter allows it.",
      kind: NoteKind.improved, showMe: ShowMe.updates),
  ReleaseNote('g-phone', 'The phone app',
      detail: 'OpenDash Companion installs and updates OpenDash, makes a theme from your photos, '
          'and shares logs when something is wrong.',
      kind: NoteKind.added, showMe: ShowMe.companion),
  ReleaseNote('g-safety', 'Safety you can see',
      detail: 'Tyre pressure warnings. Shift to Park when the motor is on over an app that is not for riding. '
          'And the dash says why the scooter refused something.',
      kind: NoteKind.added),
  ReleaseNote('g-settings', 'Settings you can search',
      detail: 'Type a word to find a setting. Each rider with their own passcode keeps their own settings.',
      kind: NoteKind.improved, showMe: ShowMe.search),
  ReleaseNote('g-diagnostics', 'Diagnostics at a glance',
      detail: 'All good, or what needs a look. Each battery cell against the average, a test for each handlebar switch, '
          'and a report for a workshop.',
      kind: NoteKind.improved, showMe: ShowMe.diagnostics),
  ReleaseNote('g-helper', 'OpenDash Helper',
      detail: "Dashboard and Back over every app, Android's own screens too. The stock dashboard stays in Apps, under System.",
      kind: NoteKind.added, showMe: ShowMe.helper),
  // Last, and only where the scooter has it: the pages before keep their place.
  ReleaseNote('g-ride-mode', 'Your own ride mode',
      detail: 'Set its power, top speed, throttle and regen in Settings, Riding, within what your scooter allows.',
      kind: NoteKind.added, showMe: ShowMe.customRide, needs: NoteNeed.customRide),
]);

/// The first release [upgradeGuide] covers.
const upgradeGuideSince = '0.6.0-beta.1';

/// The first release that carries [upgradeGuide]: the beta before the 0.6
/// stable release. Earlier versions show their own notes, as they did.
const upgradeGuideFirst = '0.6.0-beta.9';

/// [upgradeGuide], for a rider who last saw notes before [upgradeGuideSince]
/// (or none, "0") and now runs [upgradeGuideFirst] or later; null otherwise.
ReleaseNotes? upgradeGuideFor(String seen, String version) =>
    compareVersions(seen, upgradeGuideSince) < 0 && compareVersions(version, upgradeGuideFirst) >= 0 ? upgradeGuide : null;

/// What a rider sees after an update, one short list per version, read on
/// a 7-inch screen at a stop: up to 7 plain lines, each at most 90 letters.
/// A version with no entry shows the newest entry before it, once. Betas'
/// entries go when their stable release is made: its own says it all.
const releaseNotes = <String, ReleaseNotes>{
  // Also the release's text on the update screen of the build before it
  // (`scripts/rider_notes.dart`): it says what 0.6 is to a 0.5 rider, not
  // what changed since the last beta.
  // What changed since 0.6.3, for a rider already on 0.6. One coming from
  // 0.4 or 0.5 gets [upgradeGuide] instead (`upgradeGuideFor`).
  '0.6.4': ReleaseNotes('0.6.4', [
    ReleaseNote('v064-projection', "OpenAuto and OpenPlay: OpenDash's own Android Auto and CarPlay. Tap in Apps to install.",
        kind: NoteKind.added),
    ReleaseNote('v064-turns', 'Turns from Ola Maps, Google Maps, Waze, OpenAuto and OpenPlay show on the dash.',
        kind: NoteKind.added),
    ReleaseNote('v064-get-more', 'All ends with Get more apps, which opens the Store.',
        kind: NoteKind.added),
    ReleaseNote('v064-navigation', 'Ola Maps in Apps opens as on the stock dash, and comes back to your route.',
        kind: NoteKind.improved),
    ReleaseNote('v064-replaced', 'Headunit Revived, DiPlay and Brave say Replaced; untrusted apps say Not trusted.',
        kind: NoteKind.improved),
    ReleaseNote('v064-island', 'The island stays open when you move off or stop, and no longer flickers on Gen 3.',
        kind: NoteKind.fixed),
    ReleaseNote('v064-storage', "Less storage wear: Ola's ten saves a second are off from the next head unit restart.",
        kind: NoteKind.fixed, showMe: ShowMe.storage),
  ]),
  // What changed since 0.6.2, for a rider already on 0.6. One coming from
  // 0.4 or 0.5 gets [upgradeGuide] instead (`upgradeGuideFor`).
  '0.6.3': ReleaseNotes('0.6.3', [
    ReleaseNote('v063-themes', 'Themes opens on the theme on your dash: rate it and customise it in one place.',
        kind: NoteKind.improved, showMe: ShowMe.themePage),
    ReleaseNote('v063-new', 'Get themes says how many gallery themes are new since you last looked.',
        kind: NoteKind.improved),
    ReleaseNote('v063-rate', 'Themes you added from the gallery can be rated now.',
        kind: NoteKind.fixed),
    ReleaseNote('v063-ask', 'After a few days with a theme, a card asks how you like it. You can say Not now.',
        kind: NoteKind.added),
    ReleaseNote('v063-asks', 'Fewer prompts: at most one optional ask a day.',
        kind: NoteKind.improved),
    ReleaseNote('v063-makers', 'Build your own theme: a guide for designers and developers, at the end of Get themes.',
        kind: NoteKind.added),
  ]),
  '0.6.0': ReleaseNotes('0.6.0', [
    ReleaseNote('v060-themes', 'A theme gallery: get new themes, or make one from your photos in the phone app.',
        kind: NoteKind.added, showMe: ShowMe.themeList),
    ReleaseNote('v060-apps', 'Apps opens over any app: pull the island down, or swipe up on the dash.',
        kind: NoteKind.added, showMe: ShowMe.apps),
    ReleaseNote('v060-firmware', "Ola's firmware updates are kept off, where your scooter allows it, so OpenDash stays.",
        kind: NoteKind.added, showMe: ShowMe.firmware),
    ReleaseNote('v060-safety', 'Tyre pressure warnings, and Shift to Park over an app that is not for riding.',
        kind: NoteKind.added),
    ReleaseNote('v060-settings', 'Settings is grouped in plain words, and you can search it.',
        kind: NoteKind.improved, showMe: ShowMe.settings),
    ReleaseNote('v060-diagnostics', 'Diagnostics says all good or what needs a look, down to each battery cell.',
        kind: NoteKind.improved, showMe: ShowMe.diagnostics),
    ReleaseNote('v060-lock', 'Lock works only in Park, and needs a second tap.',
        kind: NoteKind.improved, showMe: ShowMe.shortcutKey),
  ]),
  '0.5.0': ReleaseNotes('0.5.0', [
    ReleaseNote('v060-themes', 'Try Cockpit, Pulse, Ember, Blades, Ribbon and Terrain in Settings → Display.',
        kind: NoteKind.added, showMe: ShowMe.themes),
    ReleaseNote('theme-guide', 'See where to find apps, quick controls and ride information on your theme.',
        kind: NoteKind.improved, showMe: ShowMe.themeGuide),
    ReleaseNote('helper-setup', 'OpenDash Helper keeps Dashboard and Back over other apps. Set it up in Settings → Updates.',
        kind: NoteKind.added, showMe: ShowMe.helper),
    ReleaseNote('hotspot', 'Open quick controls to switch the hotspot on or lock the parked scooter.',
        kind: NoteKind.added, showMe: ShowMe.quickControls),
    ReleaseNote('appearance', 'Choose day and night styles and switch them automatically at sunrise and sunset.',
        kind: NoteKind.added, showMe: ShowMe.appearance),
    ReleaseNote('memory', 'See how much memory OpenDash is using in Diagnostics → Memory.',
        kind: NoteKind.added, showMe: ShowMe.memory),
    ReleaseNote('storage', 'Check storage wear and see which apps write the most in Diagnostics → Storage.',
        kind: NoteKind.added, showMe: ShowMe.storage),
  ]),
  '0.4.0': ReleaseNotes('0.4.0', [
    ReleaseNote('themes', 'Themes. Try Apex, light by day and dark at night, before you keep it.',
        kind: NoteKind.added, showMe: ShowMe.tryTheme, theme: 'apex'),
    // Apex calls its page Today, Classic Trip: the line names neither.
    ReleaseNote('trip', 'Trip figures: regen shown as km of range, and This ride and Today kept apart.',
        kind: NoteKind.improved, showMe: ShowMe.tripPage),
    ReleaseNote('true-range', "True Range learns from the scooter's own range for each mode.",
        kind: NoteKind.improved, showMe: ShowMe.trueRange),
    ReleaseNote('my-mode', 'DIY mode (My Mode): switch it on and tune it where your scooter allows; it stays set.',
        kind: NoteKind.improved, showMe: ShowMe.customRide, needs: NoteNeed.customRide),
    // Two lines, so each Show me opens its own place: the shade for the
    // pull, Settings for the network's name and Bluetooth.
    ReleaseNote('quick-controls', 'Pull down from the top for quick controls: lights, brightness, Wi-Fi, Bluetooth.',
        kind: NoteKind.improved, showMe: ShowMe.quickControls),
    ReleaseNote('connectivity', "Wi-Fi shows the network's name in Settings; Bluetooth works on Gen 3.",
        kind: NoteKind.improved, showMe: ShowMe.connectivity),
    // No Show me: no one place shows a fix.
    ReleaseNote('fixes', 'The lock screen always comes first; also a trunk shown open, cell colours and more.',
        kind: NoteKind.fixed),
  ]),
};

/// The newest notes written for [version] or a version before it.
/// The heading of [notes]: a stable release's notes as "What's new in 0.6".
/// A fix release with no notes of its own shows the stable's, and 0.6.1 said
/// "What's new in 0.6.0" under its own version (owner, 2026-12-22); the
/// minor version is true of every release that shows them. Others, betas
/// and patches that wrote their own, keep their whole version.
String whatsNewTitle(ReleaseNotes notes) {
  final m = RegExp(r'^(\d+)\.(\d+)\.0$').firstMatch(notes.version);
  return "What's new in ${m == null ? notes.version : '${m.group(1)}.${m.group(2)}'}";
}

ReleaseNotes? notesFor(String version) {
  ReleaseNotes? best;
  for (final n in releaseNotes.values) {
    if (compareVersions(n.version, version) > 0) continue;
    if (best == null || compareVersions(n.version, best.version) > 0) best = n;
  }
  return best;
}

/// Semantic version order: numbers by value, and `1.0.0-beta.2` before
/// `1.0.0`. A missing part counts as 0.
int compareVersions(String a, String b) {
  final (ac, ap) = _split(a);
  final (bc, bp) = _split(b);
  for (var i = 0; i < 3; i++) {
    final d = ac[i].compareTo(bc[i]);
    if (d != 0) return d;
  }
  if (ap.isEmpty || bp.isEmpty) return ap.isEmpty == bp.isEmpty ? 0 : (ap.isEmpty ? 1 : -1);
  for (var i = 0; i < ap.length && i < bp.length; i++) {
    final x = int.tryParse(ap[i]), y = int.tryParse(bp[i]);
    final d = x != null && y != null
        ? x.compareTo(y)
        : x != null
            ? -1
            : y != null
                ? 1
                : ap[i].compareTo(bp[i]);
    if (d != 0) return d;
  }
  return ap.length.compareTo(bp.length);
}

(List<int>, List<String>) _split(String v) {
  final s = v.split('+').first;
  final dash = s.indexOf('-');
  final core = (dash < 0 ? s : s.substring(0, dash)).split('.').map((p) => int.tryParse(p) ?? 0).toList();
  while (core.length < 3) {
    core.add(0);
  }
  return (core, dash < 0 ? const <String>[] : s.substring(dash + 1).split('.'));
}
