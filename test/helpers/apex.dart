// Apex is a gallery pack: tests use the installed theme while checking the
// values the old code theme held.
import 'package:flutter/painting.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

DashSkin get apexTheme => themeById('apex');
DashPalette get apexNight => apexTheme.palette('apex')!.palette;
DashPalette get apexDay => apexTheme.palette('apex-light')!.palette;

/// Apex's orange, and its darker orange by day.
const apexBrand = Color(0xFFFF6600);
const apexBrandDay = Color(0xFFA54700);
Color apexBrandIn(DashPalette p) =>
    p.brand ?? (p.isLight ? apexBrandDay : apexBrand);

const apexFamily = 'Barlow Condensed';

/// The id of Apex's side panel of pages.
const apexPanelId = 'apex-panel';

/// Where Apex lays things out on the 1280x768 canvas, as its code had it
/// and its gallery pack keeps it.
abstract final class ApexLayout {
  static const left = 40.0;
  static const leftWidth = 720.0;
  static const right = 820.0;
  static const rightWidth = 420.0;
  static const heroTop = 188.0;
  static const rowHeight = 96.0;
}
