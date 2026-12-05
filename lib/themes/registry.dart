import 'apex/apex_theme.dart';
import 'aura/aura_theme.dart';
import 'classic/classic_theme.dart';
import 'cockpit/cockpit_theme.dart';
import 'engine/theme_api.dart';
import 'motion/blades.dart';
import 'motion/ember.dart';
import 'motion/pulse.dart';
import 'motion/ribbon.dart';
import 'motion/terrain.dart';
import 'panda/panda_theme.dart';

/// Every theme a rider can choose. Classic is first and is the fallback.
/// A theme whose host choices do not validate is refused here; the rest of
/// what it must meet is `test/conformance`.
final List<DashSkin> themeRegistry = _checked(const [
  ClassicTheme(),
  ApexTheme(),
  AuraTheme(),
  PandaTheme(),
  PulseTheme(),
  EmberTheme(),
  BladesTheme(),
  RibbonTheme(),
  TerrainTheme(),
  CockpitTheme(),
]);

DashSkin get classicTheme => themeRegistry.first;

DashSkin themeById(String id) => themeRegistry.firstWhere((t) => t.id == id, orElse: () => classicTheme);

List<DashSkin> _checked(List<DashSkin> themes) {
  final ids = <String>{};
  for (final t in themes) {
    final problems = t.host.validate();
    if (problems.isNotEmpty) throw StateError('theme ${t.id}: ${problems.join('; ')}');
    if (!ids.add(t.id)) throw StateError('theme ${t.id} registered twice');
    if (t.palettes.isEmpty) throw StateError('theme ${t.id} has no palette');
  }
  return themes;
}
