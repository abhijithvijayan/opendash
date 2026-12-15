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

  /// The low-battery "Got it" the scooter waits for (MoveOS 5 and later).
  lowBatteryAck,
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
  ReleaseNote('g-apps', 'Apps and the Store',
      detail: 'One Apps key at every stop, over every app. The Store puts updates and downloads first, with Update all.',
      kind: NoteKind.improved, showMe: ShowMe.apps),
  ReleaseNote('g-themes', 'Themes from the gallery',
      detail: 'Classic is built in; get more in Themes, or send them and your own photo from the phone app. '
          'Try each for 30 seconds before you keep it.',
      kind: NoteKind.added, showMe: ShowMe.themeList),
  ReleaseNote('g-dash', "Your dashboard's own tour",
      detail: 'Where the swipes, the trip, the pages and the controls are on your theme.',
      kind: NoteKind.added, showMe: ShowMe.themeGuide),
  ReleaseNote('g-quick', 'Quick controls, from the top',
      detail: 'On every theme, pull down from the top for Wi-Fi, Bluetooth, brightness, Lock and more.',
      kind: NoteKind.improved, showMe: ShowMe.quickControls),
  ReleaseNote('g-lock', 'Locking',
      detail: 'Lock works only in Park. On most themes the shortcut key is Lock: tap it, then tap again. '
          'If the handlebar stays free, the lock screen says so.',
      kind: NoteKind.improved, showMe: ShowMe.shortcutKey),
  ReleaseNote('g-updates', 'Updates in the background',
      detail: 'OpenDash downloads its updates by itself and waits in one card until you install. '
          'The phone app can send one over Wi-Fi too.',
      kind: NoteKind.improved),
  ReleaseNote('g-safety', 'Safety you can see',
      detail: 'Shift to Park when the motor is on over an app that is not for riding. Messages sit in the status bar, '
          'and the dash says why the scooter refused something.',
      kind: NoteKind.added),
  ReleaseNote('g-settings', 'Settings, in plain words',
      detail: 'Grouped by what you do. Each rider with their own passcode keeps their own settings.',
      kind: NoteKind.improved, showMe: ShowMe.settings),
  ReleaseNote('g-helper', 'OpenDash Helper',
      detail: "Dashboard and Back over every app, Android's own screens too. The stock dashboard stays in Apps, under System.",
      kind: NoteKind.added, showMe: ShowMe.helper),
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
/// A version with no entry shows the newest entry before it, once.
const releaseNotes = <String, ReleaseNotes>{
  // Stable, for riders on a 0.6 beta: what changed since the betas they had.
  '0.6.0': ReleaseNotes('0.6.0', [
    ReleaseNote('v060-quick', 'Quick controls pull down from the top again, on every theme.',
        kind: NoteKind.improved, showMe: ShowMe.quickControls),
    ReleaseNote('v060-themes', 'Themes come first in Display: yours, more to get, then style and rating.',
        kind: NoteKind.improved, showMe: ShowMe.themeList),
    ReleaseNote('v060-photo', 'Photo themes run smoother, and their glass fits the text it backs.',
        kind: NoteKind.fixed),
    ReleaseNote('v060-charging-photo', 'Your photo shows on the charging screen too.', kind: NoteKind.added),
    ReleaseNote('v060-apps', "Apps over Android's own screens opens on the dash, and Back works.",
        kind: NoteKind.fixed, showMe: ShowMe.apps),
    ReleaseNote('v060-lock', 'Lock needs a real second tap: a quick double tap no longer locks.',
        kind: NoteKind.fixed, showMe: ShowMe.shortcutKey),
    ReleaseNote('v060-tenths', 'Battery tenths while charging are in Settings, General, and match the %.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.29': ReleaseNotes('0.6.0-beta.29', [
    ReleaseNote('smart-park-label', 'Smart park reads SMART PARK in the mode line, shrinking to fit when it must.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.28': ReleaseNotes('0.6.0-beta.28', [
    ReleaseNote('smart-park-mode', 'Smart park shows as Smart park, not as the mode you were in.',
        kind: NoteKind.fixed),
    ReleaseNote('smart-park-reverse', 'Backing up in Smart park shows R, as reverse does.',
        kind: NoteKind.fixed),
    ReleaseNote('smart-park-cruise', 'Holding the button for Smart park or reverse no longer says Cruise can\'t turn on.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.27': ReleaseNotes('0.6.0-beta.27', [
    ReleaseNote('firmware-block', 'Ola\'s firmware updates are kept off, so an update cannot remove OpenDash.',
        kind: NoteKind.added),
    ReleaseNote('cell-firewall', 'Incoming connections over mobile data are blocked, for safety.',
        kind: NoteKind.added),
    ReleaseNote('ota-shield-retired', 'OTA Shield is no longer needed: Apps asks you to remove it if you have it.',
        kind: NoteKind.improved),
    ReleaseNote('helper-shown-on', 'Dashboard and Back over apps no longer show as off while Android has them on.',
        kind: NoteKind.fixed),
    ReleaseNote('helper-turn-on', 'Turn on for Dashboard and Back over apps opens Android\'s page if it cannot do it itself.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.26': ReleaseNotes('0.6.0-beta.26', [
    ReleaseNote('memory-low', 'Low on memory, the island and Apps name the apps using it, with one Close.',
        kind: NoteKind.added),
    ReleaseNote('firefox-focus', 'The browser in Apps is now Firefox Focus: lighter, and updated by Mozilla.',
        kind: NoteKind.added),
    ReleaseNote('two-part-messages', 'Messages at the top read as a headline and what to do, never a squeezed line.',
        kind: NoteKind.improved),
    ReleaseNote('close-all', 'Close and Close all in Apps now fully stop the app, freeing its memory.',
        kind: NoteKind.fixed),
    ReleaseNote('helper-repair', 'Dashboard and Back over apps come back by themselves after a crash.',
        kind: NoteKind.fixed),
    ReleaseNote('unlock-minute', 'Unlocking from the phone app no longer shows Locking at once.',
        kind: NoteKind.fixed),
    ReleaseNote('locking-now', 'The lock countdown\'s last moment now says Locking now.', kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.25': ReleaseNotes('0.6.0-beta.25', [
    ReleaseNote('update-newest', 'Updates go straight to the newest build, never one an even newer release has passed.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.24': ReleaseNotes('0.6.0-beta.24', [
    ReleaseNote('battery-figures', 'The battery page leads with five figures, each saying what it rests on.',
        kind: NoteKind.improved),
    ReleaseNote('battery-temps-rides', 'Temperatures as a compact grid; rides show the distance each percent went.',
        kind: NoteKind.improved),
    ReleaseNote('pack-plain', 'The pack now and the limits it sets, in plain words.',
        kind: NoteKind.improved),
    ReleaseNote('system-memory-storage', 'Memory and storage are drawn: a bar to the restart line and a wear gauge.',
        kind: NoteKind.improved),
    ReleaseNote('overview-heat', 'The motor card shows how near its limit it runs; See goes to what needs a look.',
        kind: NoteKind.added),
    ReleaseNote('live-lights', 'Lights and the stand show as words that light up on Live data.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.23': ReleaseNotes('0.6.0-beta.23', [
    ReleaseNote('settings-search', 'Search Settings by name, or by the words you use; a result opens at its row.',
        kind: NoteKind.added),
    ReleaseNote('diag-overview', 'Diagnostics opens on an overview: all good, or what needs a look.',
        kind: NoteKind.added),
    ReleaseNote('diag-cells', 'Each battery cell against the average, the one that sits low, and a report for a workshop.',
        kind: NoteKind.added),
    ReleaseNote('diag-switch-test', 'Live data tests each handlebar switch: its key lights while you press it.',
        kind: NoteKind.added),
    ReleaseNote('diag-faults', 'Check every module lists the fault codes module by module.',
        kind: NoteKind.improved),
    ReleaseNote('diag-system', 'Connections, memory and storage are one System page.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.22': ReleaseNotes('0.6.0-beta.22', [
    ReleaseNote('picture-sets', 'Photo themes can hold up to eight pictures; each brings its own colours.',
        kind: NoteKind.added),
    ReleaseNote('photo-labels', 'Photo themes keep every label readable and pull down the full quick controls.',
        kind: NoteKind.improved),
    ReleaseNote('tenths-everywhere', 'Battery tenths, when on, show wherever the battery does, at one size.',
        kind: NoteKind.improved),
    ReleaseNote('apps-themes-info', 'Apps has a Themes tile; hold an app for App info or Remove.',
        kind: NoteKind.added),
    ReleaseNote('shortcut-display', 'Choose the shortcut key in Settings, Display again; Lock shows only in Park.',
        kind: NoteKind.fixed),
    ReleaseNote('pin-hold-clear', 'Hold delete on the keypad to clear the whole passcode.',
        kind: NoteKind.added),
    ReleaseNote('apps-over-settings', 'Apps over Android settings closes where you were instead of jumping away.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.21': ReleaseNotes('0.6.0-beta.21', [
    ReleaseNote('wallpaper-auto-choice', 'The photo editor now finds a passing layout and palette for you.',
        kind: NoteKind.improved),
    ReleaseNote('wallpaper-local-glass', 'More photos pass checks while the full wallpaper stays clear.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.20': ReleaseNotes('0.6.0-beta.20', [
    ReleaseNote('wallpaper-pack-preview', 'Preview wallpaper packs on the dashboard before keeping one.',
        kind: NoteKind.improved),
    ReleaseNote('wallpaper-core-controls', 'Wallpaper themes leave speed, mode, battery and Trunk controls clear.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.19': ReleaseNotes('0.6.0-beta.19', [
    ReleaseNote('live-pin-connection', 'PIN entry now waits for a live, fresh scooter connection.',
        kind: NoteKind.fixed),
    ReleaseNote('theme-ratings', 'Rate supported themes in Settings; your vote syncs with Companion after pairing.',
        kind: NoteKind.added),
    ReleaseNote('photo-first-wallpaper', 'Create a separate wallpaper theme; Classic and Apex stay untouched.',
        kind: NoteKind.added),
    ReleaseNote('wallpaper-riding', 'Your wallpaper stays visible while riding and on the awake lock screen.',
        kind: NoteKind.improved),
    ReleaseNote('wallpaper-glass', 'Frosted contrast appears only behind readings that need it.',
        kind: NoteKind.improved),
    ReleaseNote('wallpaper-restore', 'Restore Classic clears old wallpaper overrides and keeps saved pictures.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.18': ReleaseNotes('0.6.0-beta.18', [
    ReleaseNote('companion-theme-inbox', 'Themes and wallpapers sent later from the companion now reach the dashboard.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.17': ReleaseNotes('0.6.0-beta.17', [
    ReleaseNote('classic-system-removal', 'System Classic no longer shows options to remove or set it aside.',
        kind: NoteKind.fixed),
    ReleaseNote('waze-ride-allowlist', 'Waze can now stay open while you ride. OpenDash does not offer it for installation.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.16': ReleaseNotes('0.6.0-beta.16', [
    ReleaseNote('themes-library', 'Themes now have their own screen in Settings, with previews and styles together.',
        kind: NoteKind.improved, showMe: ShowMe.themes),
    ReleaseNote('theme-preview-artwork', 'Classic and Motion themes now show artwork in their thumbnails.',
        kind: NoteKind.fixed),
    ReleaseNote('theme-preview-return', 'Skip a theme preview to return to Themes and try another.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.15': ReleaseNotes('0.6.0-beta.15', [
    ReleaseNote(
      'dim-beam-telltale',
      'The dim-beam telltale now follows the low beam when it is lit.',
      kind: NoteKind.fixed,
    ),
    ReleaseNote(
      'charging-decimal-style',
      'The charging decimal now matches the main battery figure.',
      kind: NoteKind.improved,
    ),
    ReleaseNote(
      'theme-handoff-result',
      'The companion now tells you whether OpenDash accepted a theme or picture.',
      kind: NoteKind.improved,
    ),
  ]),
  '0.6.0-beta.14': ReleaseNotes('0.6.0-beta.14', [
    ReleaseNote(
      'classic-offline',
      'Classic is built into OpenDash and stays ready without Wi-Fi.',
      kind: NoteKind.improved,
    ),
  ]),
  '0.6.0-beta.13': ReleaseNotes('0.6.0-beta.13', [
    ReleaseNote(
      'themes-carry-over',
      'Your themes carry over when OpenDash updates, even without Wi-Fi.',
      kind: NoteKind.improved,
    ),
    ReleaseNote(
      'theme-choices',
      'Each rider keeps their own theme, palette and colours.',
      kind: NoteKind.improved,
    ),
    ReleaseNote(
      'remove-gallery-theme',
      'Remove a gallery theme to return to Classic.',
      kind: NoteKind.added,
    ),
    ReleaseNote(
      'classic-fallback',
      'Classic is ready if a theme is unavailable.',
      kind: NoteKind.improved,
    ),
  ]),
  '0.6.0-beta.12': ReleaseNotes('0.6.0-beta.12', [
    ReleaseNote('apps-front-window', 'Apps opens over the app you were using, unless Android shows its own page.', kind: NoteKind.fixed),
    ReleaseNote('theme-handoff-restart', 'Changing themes from the phone no longer sets the current theme aside.', kind: NoteKind.fixed),
    ReleaseNote('auto-theme-restored', 'Auto appearance restores the right day or night style after a theme change.', kind: NoteKind.fixed),
    ReleaseNote('theme-recovery', 'A theme that repeatedly fails to start returns safely to Classic.', kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.11': ReleaseNotes('0.6.0-beta.11', [
    ReleaseNote('theme-updates', 'Apex, Pulse, Ember, Blades, Ribbon, Terrain and Cockpit can now update from the gallery.',
        kind: NoteKind.added),
    ReleaseNote('theme-update-try', 'A theme update opens for a 30-second try first, and Keep makes it yours.',
        kind: NoteKind.added),
    ReleaseNote('theme-back-to-built-in', 'Long press an updated theme to go back to its built-in version.', kind: NoteKind.added),
    ReleaseNote('cockpit-pack', 'Cockpit is drawn the new way, like Apex: tell us if anything looks off.', kind: NoteKind.improved),
    ReleaseNote('cockpit-charge-light', "While charging, a light runs up Cockpit's band.", kind: NoteKind.improved),
  ]),
  '0.6.0-beta.10': ReleaseNotes('0.6.0-beta.10', [
    ReleaseNote('themes-from-phone', 'Send a theme, or your own picture, to the dash from the OpenDash phone app.',
        kind: NoteKind.added),
    ReleaseNote('bt-dot', 'A dot on the Bluetooth icon shows when a phone is connected.', kind: NoteKind.added),
    ReleaseNote('true-range-rider', "True Range learns from each rider's own rides.", kind: NoteKind.improved),
    ReleaseNote('keys-on-the-move', 'Apps, Settings and the trunk key stay in place while riding, dimmed.',
        kind: NoteKind.fixed),
    ReleaseNote('slider-steps', 'The + and − beside a slider move it one step at a time.', kind: NoteKind.fixed),
    ReleaseNote('settings-crash', 'Settings no longer crashes the dashboard behind it.', kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.9': ReleaseNotes('0.6.0-beta.9', [
    ReleaseNote('update-card', 'Updates download by themselves on Wi-Fi, then a card at a stop offers to install them.',
        kind: NoteKind.added),
    ReleaseNote('update-wifi-nudge', 'After 10 days without checking for updates, the dash asks you to join Wi-Fi.',
        kind: NoteKind.added),
    ReleaseNote('charging-tenth', 'While charging, the battery level shows to a tenth, like 82.4 %.',
        kind: NoteKind.improved),
    ReleaseNote('backup-controls', 'Backup controls in My scooter: turn off the handlebar lock check if your lock is broken.',
        kind: NoteKind.added),
    ReleaseNote('chime-slider', 'The chime slider stays where you drag it, with no popup over Settings.',
        kind: NoteKind.fixed),
    ReleaseNote('wifi-page', 'Wi-Fi asks for your passcode, and on Gen 3 it opens a page that lists networks.',
        kind: NoteKind.fixed),
    ReleaseNote('apps-over-android', "Apps over Android's settings opens on the dash, and the way back always stays.",
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.8': ReleaseNotes('0.6.0-beta.8', [
    ReleaseNote('island-shift-park', 'With the motor on over an app not for riding, the island says Shift to Park.',
        kind: NoteKind.added),
    ReleaseNote('store-needs-you', "The Store puts updates first, with Update all, and shows each download's progress.",
        kind: NoteKind.improved, showMe: ShowMe.apps),
    ReleaseNote('shortcut-lock-default', 'The shortcut key is Lock now. Pick an app for it in Settings, Display.',
        kind: NoteKind.improved),
    // No Show me: the change is seen on the charger, and the Appearance
    // setting it opened said nothing about it (owner, 2026-12-07).
    ReleaseNote('charging-look', 'The charging screen now follows your Light, Dark or Auto setting.',
        kind: NoteKind.improved),
    ReleaseNote('charging-ways-in', 'Apps and Settings are on the charging screen on every theme.',
        kind: NoteKind.fixed),
    ReleaseNote('ring-light', 'The ring light shows in the status bar again, as on the stock dashboard.',
        kind: NoteKind.fixed),
    ReleaseNote('restart-my-scooter', 'Restart scooter is now in Settings, My scooter.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.7': ReleaseNotes('0.6.0-beta.7', [
    ReleaseNote('status-messages', "Messages now show in the status bar, in the clock's place, the same on every theme.",
        kind: NoteKind.improved),
    ReleaseNote('lock-in-park', 'Lock works only in Park now, never with the motor on.',
        kind: NoteKind.fixed),
    ReleaseNote('apps-everywhere', 'One Apps key over every app when stopped, and a Dashboard tile to get back.',
        kind: NoteKind.improved, showMe: ShowMe.apps),
    ReleaseNote('chime-real', 'Lock and unlock sounds now really follow the level you set.',
        kind: NoteKind.fixed),
    ReleaseNote('handlebar-lock', 'If the handlebar stays free after locking, the lock screen says so and can lock it.',
        kind: NoteKind.added),
    ReleaseNote('download-why', 'A failed app download now says why, with Retry on the app.',
        kind: NoteKind.improved),
    ReleaseNote('new-rider', 'Riders you add start with your look but safe settings, and get their own tour.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.6': ReleaseNotes('0.6.0-beta.6', [
    ReleaseNote('settings-regrouped', 'Settings is regrouped into Riding, Safety, Lights, Display and more, in plain words.',
        kind: NoteKind.improved),
    ReleaseNote('dash-tour', 'A dashboard tour and small tips show you the swipes. Find both in Settings, General.',
        kind: NoteKind.added, showMe: ShowMe.themeGuide),
    ReleaseNote('island-hold', 'Hold the island to move it: it fills, then lifts. A bar shows when it will close.',
        kind: NoteKind.improved),
    ReleaseNote('true-range-basis', 'True Range no longer jumps when you park, and judges each riding mode on its own.',
        kind: NoteKind.improved),
    ReleaseNote('chime-level', 'Lock, unlock and trunk sounds now play at the level Settings, Sound shows.',
        kind: NoteKind.fixed),
    ReleaseNote('hazard-confirm', 'If the hazards do not start, the button turns back off and tells you.',
        kind: NoteKind.improved),
    ReleaseNote('shortcut-lock', 'Pick Lock as your shortcut key: tap it, then tap again to lock.',
        kind: NoteKind.added),
  ]),
  '0.6.0-beta.5': ReleaseNotes('0.6.0-beta.5', [
    ReleaseNote('island-pulls', 'Pull the island down for controls and apps, or up to tuck it away.',
        kind: NoteKind.added),
    ReleaseNote('apps-sheet', 'Apps opens over any app without pausing it: tap Apps on the island.',
        kind: NoteKind.added, showMe: ShowMe.apps),
    ReleaseNote('per-rider', 'Each rider with their own passcode keeps their own theme and settings.',
        kind: NoteKind.added),
    ReleaseNote('tyre-alerts', 'Tyre pressure alerts: the dash warns you when a tyre runs low.',
        kind: NoteKind.added),
    ReleaseNote('diy-rename', 'Give your DIY mode a name of your own.',
        kind: NoteKind.added, showMe: ShowMe.customRide, needs: NoteNeed.customRide),
    ReleaseNote('motor-sound', 'Motor sound is one slider. Slide it to 0 to turn it off.',
        kind: NoteKind.improved),
    ReleaseNote('notices', 'When the scooter refuses something, the dash now tells you why.',
        kind: NoteKind.improved),
  ]),
  '0.6.0-beta.4': ReleaseNotes('0.6.0-beta.4', [
    ReleaseNote('trip-this-ride', 'Tap the trip on the dash to switch to this ride and back. Reset the trip with its ↻ key.',
        kind: NoteKind.added),
    ReleaseNote('temps-follow', 'Tap the temperature to see all four. On its own it shows whichever part is heating up.',
        kind: NoteKind.improved),
    ReleaseNote('battery-aside', 'Swipe the right panel to another page: battery and range now stay beside the trip.',
        kind: NoteKind.added, showMe: ShowMe.tripPage),
    ReleaseNote('charging-modes', "Charging: tap the range for the scooter's own figures. Each mode now follows True Range.",
        kind: NoteKind.improved),
    ReleaseNote('phone-update', 'An update sent from the companion app waits on a card. Tap Install now at a stop.',
        kind: NoteKind.added),
    ReleaseNote('warned-apps', 'If an unsafe mod is on the scooter, Apps warns you and offers Remove.',
        kind: NoteKind.added, showMe: ShowMe.apps),
    ReleaseNote('fixes', 'A stuck helper install, a lock sent after a cancel, and the island on small screens.',
        kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.3': ReleaseNotes('0.6.0-beta.3', [
    ReleaseNote('island-position', 'Drag the island once to choose its position in Diagnostics and across apps.', kind: NoteKind.improved),
    ReleaseNote('island-idle-tab', 'Parked controls tuck into the same edge tab after five quiet seconds.', kind: NoteKind.improved),
    ReleaseNote('island-ride-panel', 'Starting a ride closes the menu and shows your speed. Tap to reopen the controls.', kind: NoteKind.improved),
    ReleaseNote('island-dashboard', 'Dashboard returns to the dial. Back stays in the parked menu over other apps.', kind: NoteKind.fixed),
    ReleaseNote('island-hill-hold', 'The island counts down each second as Hill Hold releases.', kind: NoteKind.fixed),
  ]),
  '0.6.0-beta.2': ReleaseNotes('0.6.0-beta.2', [
    ReleaseNote('diagnostics-island', 'The speed and mode island stays visible over Diagnostics while riding.', kind: NoteKind.fixed),
    ReleaseNote('diagnostics-tuck', 'When stopped in Diagnostics, the island tucks to a small edge tab.', kind: NoteKind.improved),
    ReleaseNote('diagnostics-latch', 'The Diagnostics ride indicator works even if created after movement begins.', kind: NoteKind.fixed),
    ReleaseNote('diagnostics-untuck', 'Tap the edge tab to bring the island back over Diagnostics.', kind: NoteKind.improved),
  ]),
  '0.6.0-beta.1': ReleaseNotes('0.6.0-beta.1', [
    ReleaseNote('touch-diagnostics', 'Touch diagnostics now show whether taps reach the dashboard.', kind: NoteKind.improved),
    ReleaseNote('quick-controls-centered', 'The riding quick controls are centered in the pull-down strip.', kind: NoteKind.fixed),
    ReleaseNote('touch-failure-toast', 'A dashboard touch failure now shows a more accurate message.', kind: NoteKind.fixed),
    ReleaseNote('touch-event-tracing', 'Touch diagnostics trace delivery through Android and Flutter.', kind: NoteKind.improved),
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
  '0.5.0-beta.8': ReleaseNotes('0.5.0-beta.8', [
    ReleaseNote('island-controls', 'Dashboard, Back and More stay together in a compact row over other apps.', kind: NoteKind.improved),
    ReleaseNote('island-more', 'Tap More to open the full island over your app.', kind: NoteKind.improved),
    ReleaseNote('lock-stable', 'The Lock control is available in the quick panel on stable builds too.',
        kind: NoteKind.added, showMe: ShowMe.quickControls),
    ReleaseNote('lock-progress', 'A clear progress ring shows while the scooter is locking.', kind: NoteKind.improved),
  ]),
  '0.5.0-beta.7': ReleaseNotes('0.5.0-beta.7', [
    ReleaseNote('lock-phone', 'The Lock control now uses the scooter bus, as the phone app does.', kind: NoteKind.improved),
    ReleaseNote('diagnostics-available', 'Diagnostics only offers actions this scooter supports.', kind: NoteKind.improved),
    ReleaseNote('side-stand-caption', 'Side stand captions and thermal runaway warnings say what to expect.', kind: NoteKind.improved),
    ReleaseNote('text-floor', 'Dashboard text stays above a readable 20 px minimum.', kind: NoteKind.fixed),
  ]),
  '0.5.0-beta.6': ReleaseNotes('0.5.0-beta.6', [
    ReleaseNote('companion-restart', 'The companion app restarts the scooter only when it is parked and unplugged.',
        kind: NoteKind.added),
    ReleaseNote('helper-more', "The helper's More opens the island over parked apps and Android's screens.",
        kind: NoteKind.improved),
    ReleaseNote('helper-update', 'Updates bring the helper along only if you already use it.', kind: NoteKind.improved),
    ReleaseNote('update-retry', 'If an update with the helper fails, OpenDash installs again on its own.',
        kind: NoteKind.fixed),
  ]),
  '0.5.0-beta.5': ReleaseNotes('0.5.0-beta.5', [
    ReleaseNote('helper-updates', 'The dashboard helper offers itself after updates, and again when a newer one is ready.',
        kind: NoteKind.improved),
    ReleaseNote('island', 'The floating island fits its contents and stays together as one clear control.',
        kind: NoteKind.improved),
    ReleaseNote('diagnostics', 'Long labels in Diagnostics stay whole, with every value lined up.', kind: NoteKind.fixed),
    ReleaseNote('style-preview', 'Style previews show their countdown; each tap gets one toast, with text that wraps.',
        kind: NoteKind.improved),
    ReleaseNote('prompts', 'Prompts take turns in a steady order, so one does not cover another.', kind: NoteKind.fixed),
    ReleaseNote('trunk-key', 'The boot key works after unlock even when the scooter reports the boot open.',
        kind: NoteKind.fixed),
  ]),
  '0.5.0-beta.4': ReleaseNotes('0.5.0-beta.4', [
    ReleaseNote('helper', "A Dashboard and a Back button over every app, on Android's own screens too.",
        kind: NoteKind.added),
    ReleaseNote('recovery', 'If the dashboard stops or freezes, one tap opens it again, or the stock dashboard.',
        kind: NoteKind.added),
    ReleaseNote('appearance', 'Light, Dark or Auto, by sunrise and sunset: in Settings → Display and quick controls.',
        kind: NoteKind.added, showMe: ShowMe.appearance),
    ReleaseNote('storage', "Diagnostics → Storage: how worn the scooter's storage is, and which apps write most.",
        kind: NoteKind.added, showMe: ShowMe.storage),
    ReleaseNote('updating', 'While the dashboard updates, the screen says so and the new one opens by itself.',
        kind: NoteKind.improved),
    ReleaseNote('landscape', 'A video leaving full screen no longer turns the screen sideways.', kind: NoteKind.fixed),
    ReleaseNote('boot-key', 'The Trunk key opens the boot right after you unlock, even if it wrongly reads open.',
        kind: NoteKind.fixed),
  ]),
  '0.5.0-beta.3': ReleaseNotes('0.5.0-beta.3', [
    ReleaseNote('new-themes', 'Six new themes from riders, on beta: Cockpit, and five Motion themes with moving art.',
        kind: NoteKind.added, showMe: ShowMe.themes),
    ReleaseNote('theme-cards', 'Each theme shows its own picture in Settings → Display, with BETA on the new ones.',
        kind: NoteKind.improved),
    ReleaseNote('theme-trying', 'Go back from a theme you are trying returns you to the list, to try the next.',
        kind: NoteKind.improved),
    ReleaseNote('entrance', 'The new themes sweep in when you unlock, standing still, and stay calm on the move.',
        kind: NoteKind.added),
  ]),
  '0.5.0-beta.2': ReleaseNotes('0.5.0-beta.2', [
    ReleaseNote('low-battery-card', 'Low battery: Got it now comes up in the middle of the screen, where you see it.',
        kind: NoteKind.improved, needs: NoteNeed.lowBatteryAck),
    ReleaseNote('quieter', 'Fewer pop-ups on the move: battery limit is on the power bar, reduced power up top.',
        kind: NoteKind.improved),
    ReleaseNote('passcode-screen', "The passcode screen has your theme's keys at full size, clear of the dash behind.",
        kind: NoteKind.improved),
    ReleaseNote('dialogs', 'Pop-ups stand out from the dash in light and dark themes.', kind: NoteKind.fixed),
    ReleaseNote('buttons', 'Cancel and the Bluetooth pairing buttons are bigger and easier to hit.', kind: NoteKind.fixed),
  ]),
  '0.5.0-beta.1': ReleaseNotes('0.5.0-beta.1', [
    // No line for the terms: they come up by themselves, before this list.
    ReleaseNote('hotspot', 'A hotspot key beside Wi-Fi and in quick controls: tap to switch it, hold for settings.',
        kind: NoteKind.added, showMe: ShowMe.quickControls),
    ReleaseNote('memory', 'Diagnostics → Memory: what OpenDash uses; it restarts itself, locked, if it stays high.',
        kind: NoteKind.added, showMe: ShowMe.memory),
    ReleaseNote('low-battery-ack', 'Low battery: tap Got it to ride on, as on the stock dashboard.',
        kind: NoteKind.added, needs: NoteNeed.lowBatteryAck),
    ReleaseNote('apex', 'Apex: a larger clock in the middle of its top strip, and pages that go round.',
        kind: NoteKind.improved, showMe: ShowMe.tryTheme, theme: 'apex'),
    ReleaseNote('apps', 'Apps checked by the OpenDash team arrive between updates; a bad version is held back.',
        kind: NoteKind.improved, showMe: ShowMe.apps),
    // No Show me: the passcode and the tell-tales land on no one place.
    ReleaseNote('passcode', 'One right passcode covers two minutes; turn signals green and high beam blue.',
        kind: NoteKind.improved),
    ReleaseNote('fixes', 'The island reads clearly over apps and Back works; slow swipes turn pages; speed fixes.',
        kind: NoteKind.fixed),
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
