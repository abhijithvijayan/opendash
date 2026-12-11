#!/bin/bash
# Deploy OpenDash to the scooter and make it the HOME launcher.
#
# Usage: scripts/deploy.sh <scooter-ip> [--no-home]
#
# Requires flutter and adb, with adb already authorised on the scooter
# (README, "Installing").
set -euo pipefail

SCOOTER_IP="${1:?Usage: deploy.sh <scooter-ip> [--no-home]}"
SET_HOME=1
[[ "${2:-}" == "--no-home" ]] && SET_HOME=0
DEV="$SCOOTER_IP:5555"
APK="build/app/outputs/flutter-apk/app-release.apk"

cd "$(dirname "$0")/.."

echo "=== Connecting ADB ==="
# The state of the link, without waiting: "device", "unauthorized" or "".
adb_state() { adb devices | tr -d "\r" | awk -v d="$DEV" "\$1 == d { print \$2 }"; }
adb connect "$DEV" >/dev/null || true
sleep 2
STATE="$(adb_state)"
# Refused: try Ola's factory adb key, which a Gen 1's stock adbd trusts
# (OLA_ADB_KEY to use another file). The adb server reads ADB_VENDOR_KEYS
# only when it starts, so it is restarted with it, and only here: a
# restart drops every other adb link (an emulator) for a moment.
OLA_KEY="${OLA_ADB_KEY:-$HOME/.android/ola-adbkey}"
if [[ "$STATE" == "unauthorized" && -f "$OLA_KEY" && "${ADB_VENDOR_KEYS:-}" != *"$OLA_KEY"* ]]; then
  echo "Refused; trying Ola's factory adb key ($OLA_KEY)"
  export ADB_VENDOR_KEYS="${ADB_VENDOR_KEYS:+$ADB_VENDOR_KEYS:}$OLA_KEY"
  adb kill-server >/dev/null 2>&1 || true
  adb start-server >/dev/null 2>&1
  adb connect "$DEV" >/dev/null || true
  sleep 3
  STATE="$(adb_state)"
fi
if [[ "$STATE" != "device" ]]; then
  echo "The scooter does not accept this laptop's adb (state: ${STATE:-no answer})."
  if [[ "$STATE" == "unauthorized" ]]; then
    echo "  - An injected adb key does not survive a restart of the scooter: inject it again"
    echo "    (SCOOTER_IP=$SCOOTER_IP bash scripts/inject-adb-key.sh, in the research repo), then deploy."
    echo "  - Or look at the scooter's screen for Android's debugging prompt and allow this computer."
  else
    echo "  - Check that the scooter is on and on the same network, and that adb is on port 5555."
  fi
  exit 1
fi

echo "=== Building release APK ==="
# Classic and the migration packs are generated from the themes repo. The
# release embeds them so Classic and upgrades work offline.
scripts/prepare-theme-migrations.sh
# The SHA lands in every log's app.start event, so a pulled log names its build.
GIT_SHA="$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- lib android || echo -dirty)"
# The build number comes from pubspec.yaml's version (scripts/build-number.sh):
# a flashed build is above the release of its version, so it installs over
# it (Android refuses a lower one over a higher one) and is not offered it.
VERSION="$(sed -n 's/^version: *\([0-9A-Za-z.-]*\).*/\1/p' pubspec.yaml | head -1)"
BUILD="$(scripts/build-number.sh "$VERSION" dev)"
flutter build apk --release --build-number="$BUILD" --dart-define=GIT_SHA="$GIT_SHA"

# The display density is left alone. The stock software sets it for the
# scooter's screen (236 on a Gen 1) and puts it back at every boot; OpenDash
# draws the same at any density. `wm density reset`, which this script used
# to run, does not go back to that: it drops to the panel's raw 480, and
# every other app and Android's own screens come up twice the size until
# the next restart (2026-11-28, the owner's scooter after two installs).

echo "=== Disabling screensaver ==="
adb -s "$DEV" shell settings put secure screensaver_enabled 0

echo "=== Installing OpenDash Helper ==="
# The helper rides inside the APK. It goes first, so the one that says
# "Updating the dashboard" while OpenDash is replaced is the new one; then
# its service is added to Android's list (never replacing it: another app's
# service may be on it). A failure here does not stop the deploy: OpenDash
# offers the helper itself at its next start.
HELPER_TMP="$(mktemp -d)"
HELPER=in.abhijithvijayan.opendash.helper/in.abhijithvijayan.opendash.helper.HelperService
if unzip -q -o "$APK" assets/helper/helper.apk -d "$HELPER_TMP" 2>/dev/null; then
  adb -s "$DEV" install -r "$HELPER_TMP/assets/helper/helper.apk" || echo "Helper install failed; OpenDash will offer it."
  CURRENT="$(adb -s "$DEV" shell settings get secure enabled_accessibility_services | tr -d '\r')"
  if [[ "$CURRENT" != *HelperService* ]]; then
    if [[ -z "$CURRENT" || "$CURRENT" == "null" ]]; then NEXT="$HELPER"; else NEXT="$CURRENT:$HELPER"; fi
    adb -s "$DEV" shell settings put secure enabled_accessibility_services "$NEXT"
  fi
  adb -s "$DEV" shell settings put secure accessibility_enabled 1
else
  echo "This APK carries no helper; skipping."
fi
rm -rf "$HELPER_TMP"

echo "=== Installing APK ==="
# The helper shows "Updating the dashboard" while OpenDash is gone, and
# opens it again if nothing else does (HelperContract.ACTION_UPDATING).
adb -s "$DEV" shell am broadcast -a in.abhijithvijayan.opendash.helper.UPDATING \
  -n in.abhijithvijayan.opendash.helper/.UpdateReceiver --es phase start --el expect_ms 120000 >/dev/null 2>&1 || true
# Stop the running app first: installing over a live instance can leave it on
# a blank white screen from a stale render cache. A clean stop + cold start
# avoids it.
adb -s "$DEV" shell am force-stop in.abhijithvijayan.opendash || true
if ! adb -s "$DEV" install -r -g "$APK"; then
  adb -s "$DEV" shell am broadcast -a in.abhijithvijayan.opendash.helper.UPDATING \
    -n in.abhijithvijayan.opendash.helper/.UpdateReceiver --es phase failed >/dev/null 2>&1 || true
  echo "Install failed; the scooter offers the dashboard it had, or the stock one."
  exit 1
fi

if [[ "$SET_HOME" == 1 ]]; then
  echo "=== Setting OpenDash as the HOME launcher ==="
  adb -s "$DEV" shell cmd package set-home-activity in.abhijithvijayan.opendash/.MainActivity || \
    echo "set-home-activity refused; pick OpenDash from the launcher chooser instead"
fi

echo "=== Launching (cold start) ==="
adb -s "$DEV" shell am start -n in.abhijithvijayan.opendash/.MainActivity

echo "=== Done ==="
echo "Logs:   adb -s $DEV logcat -s HhmisService HhmisCallback flutter"
echo "Revert: adb -s $DEV shell cmd package set-home-activity com.olaelectric.hmiclient/.MainActivity"
