import '../../state/settings_state.dart';

/// One thing a rider can find with Settings search: [title] is the row's own
/// label as the page shows it, so the page can be scrolled to it.
class SettingsEntry {
  const SettingsEntry(
    this.title,
    this.section,
    this.heading, {
    this.about = '',
    this.options = const [],
    this.words = '',
    this.sometimes = false,
  });
  final String title;
  final SettingsSection section;

  /// The heading the row sits under, shown beside the section in a result.
  final String heading;

  /// The row's description, as the page shows it.
  final String about;

  /// The choices the row offers, as the page shows them.
  final List<String> options;

  /// Other words a rider may type for it.
  final String words;

  /// Shown only on some scooters or in some states, so a page may not have it.
  final bool sometimes;
}

const settingsIndex = <SettingsEntry>[
  // Riding
  SettingsEntry('Speed limit warning', SettingsSection.riding, 'Speed limit',
      about: 'A warning on the dash above your limit. It does not slow the scooter.', words: 'alert max fast overspeed'),
  SettingsEntry('Speed limit', SettingsSection.riding, 'Speed limit', words: 'max fast overspeed kmh'),
  SettingsEntry('Regenerative braking', SettingsSection.riding, 'Braking',
      about: 'How much the motor slows the scooter when you let go of the throttle.',
      options: ['Off', 'Highway (light)', 'Default', 'City (strong)'],
      words: 'regen brake energy recovery'),
  SettingsEntry('Hill hold assist', SettingsSection.riding, 'Braking',
      about: "Holds the brake on slopes so you don't roll back", words: 'rollback incline'),
  SettingsEntry('Adaptive power boost', SettingsSection.riding, 'Riding aids',
      about: 'A burst of extra power for overtaking. Off by itself on a fault.'),
  SettingsEntry('Smart park', SettingsSection.riding, 'Riding aids',
      about: 'Hold the brake and press reverse to creep into a parking spot'),
  SettingsEntry('True Range', SettingsSection.riding, 'Riding aids',
      about: 'Learns your riding style to show a more accurate range estimate', words: 'battery km left'),
  SettingsEntry('DIY mode', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode profile', sometimes: true),
  SettingsEntry('Max power', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode', sometimes: true),
  SettingsEntry('Top speed', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode', sometimes: true),
  SettingsEntry('Start in this mode', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode default', sometimes: true),
  // Safety & security
  SettingsEntry('Side stand sensor', SettingsSection.safety, 'Safety',
      about: "On: the scooter won't ride with the stand down. Turn off only if the stand sensor is broken.",
      words: 'kickstand bypass'),
  SettingsEntry('Motor cut-off', SettingsSection.safety, 'Safety', about: 'Cuts motor power if the throttle is stuck open'),
  SettingsEntry('Fall detection', SettingsSection.safety, 'Safety', about: 'Detects a fall and triggers an alert', words: 'crash accident sos'),
  SettingsEntry('Tyre pressure alerts', SettingsSection.safety, 'Safety',
      about: 'A notice when the scooter thinks a tyre is low', words: 'tire tpms flat'),
  SettingsEntry('Tyre pressure', SettingsSection.safety, 'Safety',
      about: 'Estimated from the ride, with no pressure sensor: check with a gauge when it says low.', words: 'tire tpms flat psi'),
  SettingsEntry('Tow/tamper detection', SettingsSection.safety, 'Security',
      about: 'Alerts if the scooter is moved or tilted while locked', words: 'theft alarm towing'),
  SettingsEntry('Sensitivity', SettingsSection.safety, 'Security', options: ['Low', 'High'], words: 'tamper theft alarm', sometimes: true),
  SettingsEntry('Alarm sound', SettingsSection.safety, 'Security', options: ['Alert 1', 'Alert 2'], words: 'tamper theft siren', sometimes: true),
  SettingsEntry('Proximity unlock', SettingsSection.safety, 'Security',
      about: 'Unlocks automatically when your phone is nearby', words: 'keyless'),
  SettingsEntry('Vacation mode', SettingsSection.safety, 'Security',
      about: 'Reduces battery drain during long periods of no use', words: 'storage'),
  SettingsEntry('Passcode to open apps', SettingsSection.safety, 'Security',
      about: "For Files, Terminal and Android's own settings. Changing this asks for the passcode.", words: 'pin password lock'),
  SettingsEntry('Change passcode ›', SettingsSection.safety, 'Security', words: 'pin password unlock code'),
  // Lights
  SettingsEntry('Smart headlight', SettingsSection.lights, 'Lights',
      about: 'Sets the headlight for day or night at local sunrise and sunset', words: 'lamp'),
  SettingsEntry('Auto headlight', SettingsSection.lights, 'Lights', about: 'Turns the headlight on automatically when riding', words: 'lamp'),
  SettingsEntry('Daytime running light', SettingsSection.lights, 'Lights',
      about: 'Keeps the daytime running light on for visibility', words: 'drl lamp'),
  SettingsEntry('Take-me-home lights', SettingsSection.lights, 'Lights',
      about: 'Keeps the headlight on for a while after you park', words: 'follow me home lamp'),
  SettingsEntry('Auto-cancel indicators', SettingsSection.lights, 'Indicators',
      about: 'Turns the indicators off by themselves after a while', words: 'blinker turn signal'),
  // Display
  SettingsEntry('Themes', SettingsSection.display, 'Themes',
      about: 'Browse, preview and adjust themes', words: 'look style skin gallery dashboard design'),
  SettingsEntry('Auto brightness', SettingsSection.display, 'Screen',
      about: 'Sets screen brightness for day and night around sunrise and sunset', words: 'dim'),
  SettingsEntry('Brightness', SettingsSection.display, 'Screen', words: 'screen dim bright backlight'),
  SettingsEntry('Day brightness', SettingsSection.display, 'Screen', words: 'screen dim', sometimes: true),
  SettingsEntry('Night brightness', SettingsSection.display, 'Screen', words: 'screen dim', sometimes: true),
  SettingsEntry('Appearance', SettingsSection.display, 'Appearance',
      options: ['Light', 'Dark', 'Auto'], words: 'dark mode light mode night theme colour color'),
  SettingsEntry('Shortcut key', SettingsSection.display, 'Shortcut key',
      about: 'One tap on the dashboard, beside the trunk.', options: ['Lock', 'None'], words: 'button app quick'),
  // Sound
  SettingsEntry('Motor sound volume', SettingsSection.sound, 'Motor sound',
      about: 'The motor hum while riding. Slide it all the way down to turn it off', words: 'engine noise mute'),
  SettingsEntry('Motor sound', SettingsSection.sound, 'Motor sound',
      about: 'Also sets the chime style, and the mood the stock dashboard opens in.',
      options: ['Bolt', 'Vintage', 'Eclipse'], words: 'engine noise'),
  SettingsEntry('Media volume', SettingsSection.sound, 'Volume', words: 'music audio loud mute'),
  SettingsEntry('Chime volume', SettingsSection.sound, 'Volume', words: 'beep alert tone mute'),
  // Connections
  SettingsEntry('Wi-Fi', SettingsSection.connectivity, 'Wi-Fi', about: 'Choose a Wi-Fi network', words: 'wifi wireless internet'),
  SettingsEntry('Hotspot', SettingsSection.connectivity, 'Wi-Fi',
      about: "The scooter's own hotspot: switch it on or off and set its password.", words: 'tethering share internet'),
  SettingsEntry('Block incoming connections over mobile data', SettingsSection.connectivity, 'Mobile data',
      options: ['On', 'Off'], words: 'firewall esim cellular sim adb remote access security network'),
  SettingsEntry('Bluetooth', SettingsSection.connectivity, 'Bluetooth', words: 'phone pair headset devices calls'),
  SettingsEntry('Manage devices ›', SettingsSection.connectivity, 'Bluetooth', words: 'phone pair forget bluetooth'),
  // General
  SettingsEntry('Time format', SettingsSection.general, 'Units & formats', options: ['12-hour', '24-hour'], words: 'clock'),
  SettingsEntry('Lock screen date', SettingsSection.general, 'Units & formats', words: 'day month'),
  SettingsEntry('Distance', SettingsSection.general, 'Units & formats', options: ['km', 'mi'], words: 'miles kilometres kilometers units'),
  SettingsEntry('Temperature', SettingsSection.general, 'Units & formats', options: ['°C', '°F'], words: 'celsius fahrenheit units'),
  SettingsEntry('Battery decimal', SettingsSection.general, 'Units & formats',
      about: 'Show tenths of a percent, like 84.7%, wherever the battery is shown.', words: 'charge'),
  SettingsEntry('Dashboard tour', SettingsSection.general, 'Guides', words: 'help tutorial intro replay'),
  SettingsEntry('What changed in 0.6', SettingsSection.general, 'Guides', words: 'help upgrade new features replay'),
  SettingsEntry('Island guide', SettingsSection.general, 'Guides', words: 'help tutorial replay'),
  SettingsEntry('Tips', SettingsSection.general, 'Guides',
      about: 'Now and then at a stop, one line about a swipe or a hold. One a day at most.', words: 'hints help'),
  // My scooter
  SettingsEntry('Scooter name', SettingsSection.myScooter, 'Scooter', about: 'Names are set in the Ola app.', words: 'model owner'),
  SettingsEntry('Battery health', SettingsSection.myScooter, 'Battery and service', words: 'soh degradation'),
  SettingsEntry('VIN', SettingsSection.myScooter, 'Battery and service', words: 'chassis vehicle number'),
  SettingsEntry('SIM card (ICCID)', SettingsSection.myScooter, 'Battery and service', words: 'mobile data'),
  SettingsEntry('Software versions', SettingsSection.myScooter, 'Battery and service', words: 'firmware moveos version build'),
  SettingsEntry('Restart scooter', SettingsSection.myScooter, 'Restart',
      about: 'For when the scooter misbehaves. Parked and unplugged only. Asks for the passcode. Takes about a minute.',
      words: 'reboot power'),
  SettingsEntry('High beam key', SettingsSection.myScooter, 'Backup controls',
      about: 'For a broken beam switch: adds a high beam key to the island and the quick controls.', words: 'headlight'),
  SettingsEntry('Handlebar lock check', SettingsSection.myScooter, 'Backup controls',
      about: "Says when the handlebar didn't lock, with a key to try again.", words: 'steering'),
  SettingsEntry('Reset my dashboard settings', SettingsSection.myScooter, 'Your settings',
      about: 'Your theme, brightness, sounds, units, shortcut key and tips go back to how OpenDash came.', words: 'default factory'),
  // Help & updates
  SettingsEntry('Updates ›', SettingsSection.help, 'Updates',
      about: "OpenDash, OpenDash Helper and the scooter's own software.", words: 'upgrade new version firmware ota download over-the-air link vpn mobile data'),
  SettingsEntry('Wake display', SettingsSection.help, 'Fix the screen',
      about: 'Wakes the screen and turns the screensaver off until the next restart.', words: 'dark black'),
  SettingsEntry('Restart stock dashboard', SettingsSection.help, 'Fix the screen',
      about: 'Stops the stock dashboard and starts it again, for when it comes up white or frozen.', words: 'stuck'),
  SettingsEntry('Gestures & shortcuts', SettingsSection.help, 'Gestures & shortcuts', words: 'swipe hold help'),
  SettingsEntry('Permissions', SettingsSection.help, 'Permissions', words: 'allow access'),
  SettingsEntry('Licences', SettingsSection.help, 'About', words: 'licenses open source about'),
  SettingsEntry('Report an issue', SettingsSection.help, 'About', words: 'bug feedback github'),
  // Advanced
  SettingsEntry('Analytics logging', SettingsSection.developer, 'Analytics',
      about: 'Writes session events to a file on the head unit. Nothing leaves the scooter.', words: 'log debug capture bookmark'),
  SettingsEntry('Touch test', SettingsSection.developer, 'Touch', words: 'screen calibration'),
  SettingsEntry('Record raw data (5 min)', SettingsSection.developer, 'Raw recording', words: 'debug capture'),
  SettingsEntry('Bus log', SettingsSection.developer, 'Raw recording', words: 'can debug'),
  SettingsEntry('Check connection', SettingsSection.developer, 'Connection', words: 'network internet github mobile data'),
  SettingsEntry('Stop stock dashboard', SettingsSection.developer, 'Stock dashboard',
      about: 'Force-stops the stock dashboard if it is still running behind OpenDash.', words: 'kill'),
  SettingsEntry('Open stock dashboard', SettingsSection.developer, 'Stock dashboard', words: 'original ola'),
];

final _split = RegExp(r'[^a-z0-9°]+');
List<String> _words(String s) => s.toLowerCase().replaceAll("'", '').split(_split).where((w) => w.isNotEmpty).toList();

/// Words a description is full of that say nothing about the setting.
const _filler = {
  'a', 'about', 'after', 'all', 'an', 'and', 'are', 'as', 'at', 'be', 'by', 'came', 'down', 'for', 'from', 'go', 'has', //
  'how', 'if', 'in', 'is', 'it', 'its', 'like', 'more', 'no', 'not', 'of', 'on', 'one', 'only', 'or', 'own', 'so', 'the', //
  'this', 'to', 'up', 'way', 'when', 'while', 'with', 'you', 'your', 'dont', 'wont', 'didnt', 'does', 'there',
};

/// How far a typed word may be from a word of the entry: a slip of one key
/// in a word of four or more letters, two in one of eight or more.
int _slips(String typed) => typed.length >= 8 ? 2 : (typed.length >= 4 ? 1 : 0);

/// Edit distance (with swapped neighbours) between [a] and the closest start
/// of [b], so a half-typed word with a slip still matches.
int _prefixDistance(String a, String b) {
  final rows = List.generate(a.length + 1, (i) => List.filled(b.length + 1, 0));
  for (var i = 0; i <= a.length; i++) {
    rows[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    rows[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var d = [rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + cost].reduce((x, y) => x < y ? x : y);
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d = d < rows[i - 2][j - 2] + 1 ? d : rows[i - 2][j - 2] + 1;
      rows[i][j] = d;
    }
  }
  var best = rows[a.length][0];
  for (var j = 1; j <= b.length; j++) {
    if (rows[a.length][j] < best) best = rows[a.length][j];
  }
  return best;
}

/// How well [typed] matches [word]: 0 the word starts with it, 1 it is inside
/// the word (headlight for light), 2 a slip away; null no match.
int? _match(String typed, String word) {
  if (word.startsWith(typed)) return 0;
  if (typed.length >= 3 && word.contains(typed)) return 1;
  final slips = _slips(typed);
  if (slips > 0 && _prefixDistance(typed, word) <= slips) return 2;
  return null;
}

/// Every word typed must match a word of the entry: its name, its page and
/// heading, its choices, the words riders use for it, or its description.
/// A match in the name counts most, then a whole word before a part of one
/// or a slip; a name that starts with what was typed comes first of all.
/// Words a key away match only when nothing matches as typed.
List<SettingsEntry> searchSettings(String query) {
  final q = _words(query);
  if (q.isEmpty) return const [];
  final scored = <(int, int, SettingsEntry, bool)>[];
  for (final (i, e) in settingsIndex.indexed) {
    final fields = [
      _words(e.title),
      [..._words(e.heading), ..._words(e.section.label), for (final o in e.options) ..._words(o), ..._words(e.words)],
      [for (final w in _words(e.about)) if (!_filler.contains(w)) w],
    ];
    var score = 0;
    var slipped = false;
    for (final t in q) {
      int? best;
      for (final (f, words) in fields.indexed) {
        for (final w in words) {
          final m = _match(t, w);
          if (m != null && (best == null || m * 3 + f < best)) best = m * 3 + f;
        }
      }
      if (best == null) {
        score = -1;
        break;
      }
      score += best;
      if (best >= 6) slipped = true;
    }
    if (score < 0) continue;
    if (e.title.toLowerCase().startsWith(query.trim().toLowerCase())) score -= 100;
    scored.add((score, i, e, slipped));
  }
  // A slip is forgiven only when nothing matches as typed: "dark" is not
  // also "park".
  final exact = scored.any((s) => !s.$4);
  // At a tie the shorter name is the closer one: Speed limit before Speed
  // limit warning.
  scored.sort((a, b) => a.$1 != b.$1
      ? a.$1 - b.$1
      : a.$3.title.length != b.$3.title.length
          ? a.$3.title.length - b.$3.title.length
          : a.$2 - b.$2);
  return [for (final s in scored) if (!exact || !s.$4) s.$3];
}
