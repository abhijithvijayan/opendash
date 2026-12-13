import '../../state/settings_state.dart';

/// One thing a rider can find with Settings search: [title] is the row's own
/// label as the page shows it, so the page can be scrolled to it.
class SettingsEntry {
  const SettingsEntry(this.title, this.section, this.heading, {this.words = '', this.sometimes = false});
  final String title;
  final SettingsSection section;

  /// The heading the row sits under, shown beside the section in a result.
  final String heading;

  /// Other words a rider may type for it.
  final String words;

  /// Shown only on some scooters or in some states, so a page may not have it.
  final bool sometimes;
}

const settingsIndex = <SettingsEntry>[
  // Riding
  SettingsEntry('Speed limit warning', SettingsSection.riding, 'Speed limit', words: 'alert max fast overspeed'),
  SettingsEntry('Speed limit', SettingsSection.riding, 'Speed limit', words: 'max fast overspeed kmh'),
  SettingsEntry('Regenerative braking', SettingsSection.riding, 'Braking', words: 'regen brake energy recovery highway city'),
  SettingsEntry('Hill hold assist', SettingsSection.riding, 'Braking', words: 'slope rollback incline'),
  SettingsEntry('Adaptive power boost', SettingsSection.riding, 'Riding aids', words: 'overtake burst power'),
  SettingsEntry('Smart park', SettingsSection.riding, 'Riding aids', words: 'reverse parking creep'),
  SettingsEntry('True Range', SettingsSection.riding, 'Riding aids', words: 'range estimate battery km left learn'),
  SettingsEntry('DIY mode', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode profile', sometimes: true),
  SettingsEntry('Max power', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode', sometimes: true),
  SettingsEntry('Top speed', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode', sometimes: true),
  SettingsEntry('Start in this mode', SettingsSection.riding, 'DIY mode', words: 'custom ride my mode default', sometimes: true),
  // Safety & security
  SettingsEntry('Side stand sensor', SettingsSection.safety, 'Safety', words: 'kickstand stand bypass'),
  SettingsEntry('Motor cut-off', SettingsSection.safety, 'Safety', words: 'throttle stuck'),
  SettingsEntry('Fall detection', SettingsSection.safety, 'Safety', words: 'crash accident sos'),
  SettingsEntry('Tyre pressure alerts', SettingsSection.safety, 'Safety', words: 'tire tpms flat low'),
  SettingsEntry('Tyre pressure', SettingsSection.safety, 'Safety', words: 'tire tpms flat low psi'),
  SettingsEntry('Tow/tamper detection', SettingsSection.safety, 'Security', words: 'theft alarm towing tilt'),
  SettingsEntry('Sensitivity', SettingsSection.safety, 'Security', words: 'tamper theft alarm', sometimes: true),
  SettingsEntry('Alarm sound', SettingsSection.safety, 'Security', words: 'tamper theft siren', sometimes: true),
  SettingsEntry('Proximity unlock', SettingsSection.safety, 'Security', words: 'phone nearby auto unlock keyless'),
  SettingsEntry('Vacation mode', SettingsSection.safety, 'Security', words: 'storage drain long'),
  SettingsEntry('Passcode to open apps', SettingsSection.safety, 'Security', words: 'pin password lock apps'),
  SettingsEntry('Change passcode ›', SettingsSection.safety, 'Security', words: 'pin password unlock code'),
  // Lights
  SettingsEntry('Smart headlight', SettingsSection.lights, 'Lights', words: 'lamp sunrise sunset day night'),
  SettingsEntry('Auto headlight', SettingsSection.lights, 'Lights', words: 'lamp automatic'),
  SettingsEntry('Daytime running light', SettingsSection.lights, 'Lights', words: 'drl lamp visibility'),
  SettingsEntry('Take-me-home lights', SettingsSection.lights, 'Lights', words: 'follow me home park lamp'),
  SettingsEntry('Auto-cancel indicators', SettingsSection.lights, 'Indicators', words: 'blinker turn signal'),
  // Display
  SettingsEntry('Themes', SettingsSection.display, 'Themes', words: 'look style skin gallery dashboard design'),
  SettingsEntry('Auto brightness', SettingsSection.display, 'Screen', words: 'screen dim sunrise sunset'),
  SettingsEntry('Brightness', SettingsSection.display, 'Screen', words: 'screen dim bright backlight'),
  SettingsEntry('Day brightness', SettingsSection.display, 'Screen', words: 'screen dim', sometimes: true),
  SettingsEntry('Night brightness', SettingsSection.display, 'Screen', words: 'screen dim', sometimes: true),
  SettingsEntry('Appearance', SettingsSection.display, 'Appearance', words: 'dark mode light mode night theme colour color'),
  SettingsEntry('Shortcut key', SettingsSection.display, 'Shortcut key', words: 'button lock app quick'),
  // Sound
  SettingsEntry('Motor sound volume', SettingsSection.sound, 'Motor sound', words: 'hum engine noise mute'),
  SettingsEntry('Motor sound', SettingsSection.sound, 'Motor sound', words: 'bolt vintage eclipse chime style mood'),
  SettingsEntry('Media volume', SettingsSection.sound, 'Volume', words: 'music audio loud mute'),
  SettingsEntry('Chime volume', SettingsSection.sound, 'Volume', words: 'beep alert tone mute'),
  // Connections
  SettingsEntry('Wi-Fi', SettingsSection.connectivity, 'Wi-Fi', words: 'wifi wireless internet network'),
  SettingsEntry('Hotspot', SettingsSection.connectivity, 'Wi-Fi', words: 'tethering share internet password'),
  SettingsEntry('Bluetooth', SettingsSection.connectivity, 'Bluetooth', words: 'phone pair headset devices calls'),
  SettingsEntry('Manage devices ›', SettingsSection.connectivity, 'Bluetooth', words: 'phone pair forget bluetooth'),
  // General
  SettingsEntry('Time format', SettingsSection.general, 'Units & formats', words: 'clock 12 24 hour'),
  SettingsEntry('Lock screen date', SettingsSection.general, 'Units & formats', words: 'day month'),
  SettingsEntry('Distance', SettingsSection.general, 'Units & formats', words: 'km miles mi kilometres units'),
  SettingsEntry('Temperature', SettingsSection.general, 'Units & formats', words: 'celsius fahrenheit units'),
  SettingsEntry('Battery decimal', SettingsSection.general, 'Units & formats', words: 'percent tenths charge'),
  SettingsEntry('Dashboard tour', SettingsSection.general, 'Guides', words: 'help tutorial intro replay'),
  SettingsEntry('Island guide', SettingsSection.general, 'Guides', words: 'help tutorial replay'),
  SettingsEntry('Tips', SettingsSection.general, 'Guides', words: 'hints help'),
  // My scooter
  SettingsEntry('Scooter name', SettingsSection.myScooter, 'Scooter', words: 'model rider owner'),
  SettingsEntry('Battery health', SettingsSection.myScooter, 'Battery and service', words: 'soh degradation'),
  SettingsEntry('VIN', SettingsSection.myScooter, 'Battery and service', words: 'chassis vehicle number'),
  SettingsEntry('SIM card (ICCID)', SettingsSection.myScooter, 'Battery and service', words: 'mobile data'),
  SettingsEntry('Software versions', SettingsSection.myScooter, 'Battery and service', words: 'firmware moveos version build'),
  SettingsEntry('Restart scooter', SettingsSection.myScooter, 'Restart', words: 'reboot power off'),
  SettingsEntry('High beam key', SettingsSection.myScooter, 'Backup controls', words: 'broken switch headlight'),
  SettingsEntry('Handlebar lock check', SettingsSection.myScooter, 'Backup controls', words: 'steering broken'),
  SettingsEntry('Reset my dashboard settings', SettingsSection.myScooter, 'Your settings', words: 'default factory'),
  // Help & updates
  SettingsEntry('Updates ›', SettingsSection.help, 'Updates', words: 'upgrade new version firmware ota helper download'),
  SettingsEntry('Wake display', SettingsSection.help, 'Fix the screen', words: 'dark black screensaver'),
  SettingsEntry('Restart stock dashboard', SettingsSection.help, 'Fix the screen', words: 'white frozen stuck'),
  SettingsEntry('Gestures & shortcuts', SettingsSection.help, 'Gestures & shortcuts', words: 'swipe hold help'),
  SettingsEntry('Permissions', SettingsSection.help, 'Permissions', words: 'allow access'),
  SettingsEntry('Licences', SettingsSection.help, 'About', words: 'licenses open source about'),
  SettingsEntry('Report an issue', SettingsSection.help, 'About', words: 'bug feedback github'),
  // Advanced
  SettingsEntry('Analytics logging', SettingsSection.developer, 'Analytics', words: 'log debug capture bookmark'),
  SettingsEntry('Touch test', SettingsSection.developer, 'Touch', words: 'screen calibration'),
  SettingsEntry('Record raw data (5 min)', SettingsSection.developer, 'Raw recording', words: 'debug capture'),
  SettingsEntry('Bus log', SettingsSection.developer, 'Raw recording', words: 'can debug'),
  SettingsEntry('Check connection', SettingsSection.developer, 'Connection', words: 'network internet github mobile data'),
  SettingsEntry('Stop stock dashboard', SettingsSection.developer, 'Stock dashboard', words: 'kill'),
  SettingsEntry('Open stock dashboard', SettingsSection.developer, 'Stock dashboard', words: 'original ola'),
];

final _split = RegExp(r'[^a-z0-9]+');
List<String> _words(String s) => s.toLowerCase().split(_split).where((w) => w.isNotEmpty).toList();

/// Every word typed must start a word of the entry. Best first: a title that
/// starts with the query, then a title that has every word, then the rest.
List<SettingsEntry> searchSettings(String query) {
  final q = _words(query);
  if (q.isEmpty) return const [];
  final scored = <(int, int, SettingsEntry)>[];
  for (final (i, e) in settingsIndex.indexed) {
    final title = _words(e.title);
    final all = [...title, ..._words(e.section.label), ..._words(e.heading), ..._words(e.words)];
    if (!q.every((t) => all.any((w) => w.startsWith(t)))) continue;
    final rank = e.title.toLowerCase().startsWith(query.trim().toLowerCase())
        ? 0
        : q.every((t) => title.any((w) => w.startsWith(t)))
            ? 1
            : 2;
    scored.add((rank, i, e));
  }
  scored.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final s in scored) s.$3];
}
