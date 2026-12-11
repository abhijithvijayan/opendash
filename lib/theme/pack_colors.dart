import '../theme_pack/palette_check.dart';
import 'dash_theme.dart';

DashTheme dashThemeOf(String name, PackColors c) => DashTheme(
      name: name,
      ink: c.ink,
      inkLift: c.inkLift,
      bone: c.bone,
      ash: c.ash,
      slate: c.slate,
      eco: c.eco,
      normal: c.normal,
      sport: c.sport,
      hyper: c.hyper,
      charging: c.charging,
      parked: c.parked,
      critical: c.critical,
      warning: c.warning,
      brand: c.brand,
      diyColor: c.diyColor,
    );

PackColors packColorsOf(DashTheme t) => PackColors(
      light: t.isLight,
      ink: t.ink,
      inkLift: t.inkLift,
      bone: t.bone,
      ash: t.ash,
      slate: t.slate,
      eco: t.eco,
      normal: t.normal,
      sport: t.sport,
      hyper: t.hyper,
      charging: t.charging,
      parked: t.parked,
      critical: t.critical,
      warning: t.warning,
      brand: t.brand,
      diyColor: t.diyColor,
    );
