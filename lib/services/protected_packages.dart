import '../constants.dart' show openDashProjectionPackages;

/// Packages nothing in OpenDash ever closes or force-stops: OpenDash and
/// anything under its name (the helper, any later one), Ola's services and
/// the scooter's, and Android's
/// core. Close, Close all and the low-memory Close all ask this first.
/// OpenDash's projection apps carry its name but are apps the rider opens,
/// so they close like any other.
const _own = 'in.abhijithvijayan.opendash';
const _exact = {
  'android',
  'com.android.hmiserverapp',
  'com.android.systemui',
  'com.android.phone',
  'com.android.bluetooth',
  'com.android.shell',
  'com.google.android.gms',
  'com.google.android.gsf',
};
const _prefixes = [_own, 'com.olaelectric.', 'com.ola.', 'com.android.providers.'];

bool alwaysProtected(String pkg) =>
    pkg.isEmpty ||
    !openDashProjectionPackages.contains(pkg) && (_exact.contains(pkg) || _prefixes.any(pkg.startsWith));

/// An Android package name, nothing else: no spaces, no flags, no shell.
final _packageName = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$');

bool isPackageName(String pkg) => _packageName.hasMatch(pkg);
