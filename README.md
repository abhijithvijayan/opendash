<p align="center">
  <img src="assets/icon.svg" width="96" height="96" alt="OpenDash icon" />
</p>
<h1 align="center">OpenDash</h1>
<p align="center">An open-source replacement dashboard for Ola S1 electric scooters</p>
<div align="center">
  <a href="https://github.com/abhijithvijayan/opendash/blob/main/license">
    <img src="https://img.shields.io/github/license/abhijithvijayan/opendash.svg" alt="LICENSE" />
  </a>
  <a href="https://github.com/abhijithvijayan/opendash/releases/latest">
    <img src="https://img.shields.io/github/v/release/abhijithvijayan/opendash.svg" alt="RELEASE" />
  </a>
  <a href="https://github.com/abhijithvijayan/opendash/actions/workflows/ci.yml">
    <img src="https://github.com/abhijithvijayan/opendash/actions/workflows/ci.yml/badge.svg" alt="CI" />
  </a>
  <a href="https://twitter.com/intent/tweet?text=Check%20out%20OpenDash%21%20by%20%40_abhijithv%0A%0AAn%20open-source%20dashboard%20for%20Ola%20S1%20scooters%0Ahttps%3A%2F%2Fgithub.com%2Fabhijithvijayan%2Fopendash%0A%0A%23OlaS1Pro%20%23EV%20%23Flutter">
     <img src="https://img.shields.io/twitter/url/http/shields.io.svg?style=social" alt="TWEET" />
  </a>
</div>
<h3 align="center">Made by <a href="https://twitter.com/_abhijithv">@abhijithvijayan</a></h3>
<p align="center">
  Donate:
  <a href="https://www.paypal.me/iamabhijithvijayan" target='_blank'><i><b>PayPal</b></i></a>,
  <a href="https://www.patreon.com/abhijithvijayan" target='_blank'><i><b>Patreon</b></i></a>
</p>
<p align="center">
  <a href='https://www.buymeacoffee.com/abhijithvijayan' target='_blank'>
    <img height='36' style='border:0px;height:36px;' src='https://bmc-cdn.nyc3.digitaloceanspaces.com/BMC-button-images/custom_images/orange_img.png' border='0' alt='Buy Me a Coffee' />
  </a>
</p>
<hr />

<p align="center">
  <img src="screenshots/riding.png" width="840" alt="OpenDash riding screen in the Classic theme, Hyper mode: speed, power, battery and range" />
</p>

> **OpenDash is an independent community project. It is not made, endorsed or supported by Ola Electric.** Read the [disclaimer](#disclaimer) before you install it.

## Table of Contents

- [What This Is](#what-this-is)
- [Features](#features)
- [Screenshots](#screenshots)
- [Themes](#themes)
- [Supported Scooters](#supported-scooters)
- [Safety First](#safety-first)
- [Before You Install](#before-you-install)
- [Installing](#installing)
- [Updating](#updating)
- [Scooter Firmware Updates](#scooter-firmware-updates)
- [Incoming Connections over Mobile Data](#incoming-connections-over-mobile-data)
- [Going Back to the Stock Dashboard](#going-back-to-the-stock-dashboard)
- [Pulling Logs for a Bug Report](#pulling-logs-for-a-bug-report)
- [Privacy](#privacy)
- [Building from Source](#building-from-source)
- [Related Projects](#related-projects)
- [Credits](#credits)
- [Issues](#issues)
- [Disclaimer](#disclaimer)
- [Trademarks](#trademarks)
- [License](#license)

## What This Is

Ola S1 scooters with a touchscreen dashboard run Android on it. OpenDash is an Android app that runs on that screen in place of the stock dashboard: a fast, clean, animated instrument cluster with light and dark themes, built with Flutter.

OpenDash is only a screen. It shows what the scooter reports and asks the scooter's own software to do things, the same way the stock dashboard does. The motor, brakes, battery management and locking stay with the scooter's own controllers, which OpenDash does not change.

## Features

- **Riding screen**: speed, drive mode, battery and range, power and regen, odometer and trip, tell-tales and turn signals, cruise and hill-hold state, reverse, km or miles
- **Drive modes look different**: the accent colour changes with the mode
- **Lock screen**: passcode keypad, lockout after wrong attempts, passcode change, handlebar-lock prompts
- **Safety screens**: side stand, fall, accident prompt, alarm, tow and tamper, emergency sheet, and on MoveOS 5 the low-battery notices the scooter waits for a **Got it** on before it rides on. They always draw on top, even over another app
- **Charging**: time to full, charger type, charging power, energy added, charge history
- **Settings**: riding features, sounds, display, formats, vehicle information
- **Themes**: Classic built in with nine palettes, more designs from the [theme gallery](https://github.com/abhijithvijayan/opendash-themes), light by day and dark by night, custom accents, automatic brightness. See [Themes](#themes)
- **Bluetooth, media and calls**: pair a phone, now-playing controls, incoming and active call screens
- **Control panel**: quick actions, trip statistics, a performance page; pull down from the top for lights, brightness, Wi-Fi, hotspot and Bluetooth, and a hotspot key beside Wi-Fi in the status bar
- **Diagnostics**: live battery cells and temperatures, fault flags, stored trouble codes (read only, never cleared), and OpenDash's and the head unit's memory use
- **Battery health**: state of health, measured capacity, weak-cell warning, a range learned from your own rides
- **Apps**: an app launcher, phone projection apps, and a small "dash island" that keeps speed and warnings visible over another app
- **Self-update**: checks this repository's releases and installs through Android's own installer, with its confirmation screen. Turn on **Beta updates** in Settings → Updates to get test builds early (they may have bugs); a beta rider still gets every newer stable release, and turning it off never moves you back to an older build
- **Recovery**: safe mode after repeated crashes, a restart when OpenDash's own memory stays too high (only parked and locked, with a countdown you can stop by touching the screen), and a way back to the stock dashboard

Some stock features are not there yet, and some are built but not yet proven on a scooter. See the [issues](https://github.com/abhijithvijayan/opendash/issues) for what is known.

## Screenshots

Rendered from the app's own code at the scooter's 1280×768 screen size, with the app's built-in demo data (see [Making the Screenshots](#making-the-screenshots) to make them again).

| | |
|:---:|:---:|
| <img src="screenshots/light-theme.png" width="420" alt="Classic theme, Light palette, riding in Normal mode" /><br />Light by day, dark by night | <img src="screenshots/cruise.png" width="420" alt="Cruise control engaged at 48 km/h" /><br />Cruise, reverse and hill hold on the dial |
| <img src="screenshots/performance.png" width="420" alt="Sport mode with the motor page: rpm, power, torque and temperatures" /><br />Performance page | <img src="screenshots/charging.png" width="420" alt="Charging screen with charging power, range per mode and time to full" /><br />Charging: power, energy, time to full |
| <img src="screenshots/diagnostics.png" width="420" alt="Diagnostics overview: battery cells, motor and controller temperature, faults, switches and connections" /><br />Diagnostics at a glance, down to each cell | <img src="screenshots/control-panel.png" width="420" alt="Quick controls panel: hazard, Wi-Fi, hotspot, Bluetooth, brightness" /><br />Quick controls |
| <img src="screenshots/apps.png" width="420" alt="Apps screen: recent apps, Android Auto, maps, music and a store" /><br />Apps, CarPlay and Android Auto | <img src="screenshots/lock.png" width="420" alt="Lock screen with passcode keypad" /><br />Lock screen and passcode |

## Themes

A theme is a whole dashboard design: where the speed, battery and controls sit and how they are drawn. Each theme comes in palettes, its colours. Pick both on the scooter in **Settings → Display**, or pick the theme from [OpenDash Companion](#with-your-phone-recommended) when you install. By default OpenDash wears a light palette by day and your dark one at night. A new theme is tried for 30 seconds first and kept only if you keep it. Safety screens, the lock screen and every control work the same in every theme.

### Classic

Minimal, the dashboard you know: a round speed dial, the drive modes beside it and the battery ring on the right. The default, and the fallback if anything goes wrong with another theme.

| | | |
|:---:|:---:|:---:|
| <img src="screenshots/themes/classic-dark.png" width="280" alt="Classic theme, Dark palette" /><br />Dark | <img src="screenshots/themes/classic-midnight.png" width="280" alt="Classic theme, Midnight palette" /><br />Midnight | <img src="screenshots/themes/classic-ember.png" width="280" alt="Classic theme, Ember palette" /><br />Ember |
| <img src="screenshots/themes/classic-carbon-gt.png" width="280" alt="Classic theme, Carbon GT palette" /><br />Carbon GT | <img src="screenshots/themes/classic-neon-pulse.png" width="280" alt="Classic theme, Neon Pulse palette" /><br />Neon Pulse | <img src="screenshots/themes/classic-emerald-stealth.png" width="280" alt="Classic theme, Emerald Stealth palette" /><br />Emerald Stealth |
| <img src="screenshots/themes/classic-crimson-track.png" width="280" alt="Classic theme, Crimson Track palette" /><br />Crimson Track | <img src="screenshots/themes/classic-light.png" width="280" alt="Classic theme, Light palette" /><br />Light | <img src="screenshots/themes/classic-glacier-light.png" width="280" alt="Classic theme, Glacier Light palette" /><br />Glacier Light |

### More themes

Every other theme lives in the [OpenDash theme gallery](https://github.com/abhijithvijayan/opendash-themes#themes), with pictures of each: Apex, Cockpit, Pulse, Ember, Blades, Ribbon, Terrain, Wild Mood, Paper, Chrono, Segment and Nocturne, by their authors. Browse and get them on the scooter in **Settings → Display → Themes**, or from [OpenDash Companion](#with-your-phone-recommended). Anyone can make one: the gallery's guide starts from an empty folder.

New themes can arrive between updates, from OpenDash's signed list of apps and themes.

## Supported Scooters

OpenDash is not written for one scooter. It reads what it needs from the stock software installed on the scooter it runs on, so it is meant for any Ola S1 with a touchscreen dashboard. It was built on an S1 Pro Gen 1 and beta tested on Gen 1, Gen 2 and Gen 3 scooters. A build counts as **checked** only after OpenDash has been ridden on exactly that build and the app has been marked to trust it.

| Scooter | Software | Status |
|---|---|---|
| S1 Pro Gen 1 | MoveOS 4 | **Checked.** In daily use |
| S1 Pro Gen 1 | MoveOS 5 | Beta tested |
| S1 Gen 2 | MoveOS 5 | Beta tested |
| S1 Pro Gen 3 | MoveOS 5 | Beta tested |
| Other S1 models and builds | | Not tested. Unknown |

Beta tested builds have been ridden by testers, but only Gen 1 on MoveOS 4 is marked checked in the app. On every other build, OpenDash shows the scooter's data but holds back every command to the scooter until you allow it on screen. Expect missing messages and settings there.

On a model other than the S1 Pro, OpenDash says so once. Some things are still set up for the S1 Pro and may be wrong there: the battery cell and temperature details, the power reading, the speed dial (up to 120 km/h) and the four drive modes. A log from your scooter (see [Pulling Logs](#pulling-logs-for-a-bug-report)) is how support for it gets added.

Thanks to Sid, the first and most thorough tester, to Jacob ([pitzel](https://codeberg.org/pitzel)), and to every beta tester after them.

## Safety First

OpenDash was built so that a mistake in the dashboard cannot make the scooter less safe to ride:

- Safety screens (side stand, faults, low battery, fall, alarm) always draw on top of everything else.
- Commands that change the scooter's state are only sent when the scooter has proven it is stopped, never on a speed reading alone.
- Commands are held back on software builds nobody has ridden yet.
- OpenDash never downloads, installs or accepts a scooter firmware update. It only tells you that one is waiting.
- OpenDash updates itself only through Android's installer, with its confirmation screen. Nothing is installed silently.
- If OpenDash keeps crashing, or keeps restarting to free memory, it starts in a safe mode and offers the way back to the stock dashboard.

Ride as you would with the stock dashboard. If anything on screen looks wrong, stop somewhere safe and switch back to the stock dashboard.

## Before You Install

- **You need adb access to the scooter's head unit.** The scooter does not offer this out of the box. How to get it on a Gen 1 is described in [ola-s1-pro-gen1](https://github.com/abhijithvijayan/ola-s1-pro-gen1#getting-access). [OpenDash Companion](#with-your-phone-recommended) shows the phone's adb key to add once you have it. Only do this on a scooter you own.
- **The stock dashboard stops while OpenDash is the home screen.** On Gen 1, a few stock services are started only by the stock dashboard and do not run under OpenDash: cloud notifications, AI range, AI indicator auto-off, group rides and the built-in navigation.
- **Everything behind the dashboard keeps running as before**, with one exception below: the scooter's telemetry and its uploads to the manufacturer, remote commands from the phone app, the motor sound and chimes. The scooter's firmware updater runs too, but OpenDash keeps it from installing updates by default; see [Scooter Firmware Updates](#scooter-firmware-updates).
- **One recording for the manufacturer is off by default.** Its software saves to the head unit's storage ten times a second, even while locked, to keep a detailed recording of the moments around a fault, and that wears the storage out. OpenDash turns this off where the scooter allows it, whether or not firmware updates are blocked, and restarts that one service once, while parked, so that it counts at once. Faults, location and ordinary telemetry are still sent; a service centre will not have that recording. Turn it back on in **Diagnostics → Storage**.
- **It may affect your warranty.** Read the [disclaimer](#disclaimer).

## Installing

### With your phone (recommended)

[**OpenDash Companion**](https://github.com/abhijithvijayan/opendash-companion) is an Android app that installs OpenDash over the scooter's own network. No computer, no command line.

1. **Get the app, once.** OpenDash Companion isn't on the Play Store: on an Android phone (Android 10 or later), open [apps.opendash.abhijithvijayan.in](https://apps.opendash.abhijithvijayan.in) and download the Companion, or take `opendash-companion-<version>.apk` from [its latest release](https://github.com/abhijithvijayan/opendash-companion/releases/latest), and install it. From then on it updates itself.
2. Put the phone on the same Wi-Fi as the scooter, on the scooter's hotspot, or share the phone's hotspot with the scooter.
3. Open the app, tap **Scan** (or type the scooter's address) and connect. If the scooter doesn't accept the phone yet, the app shows the phone's adb key to add (see [Before You Install](#before-you-install)).
4. With the scooter parked, tap **Install OpenDash**. You don't download OpenDash yourself: the app fetches the latest release, checks it against OpenDash's release key (below), installs it, turns off the screensaver, makes OpenDash the home screen and starts it. It also puts back the scooter's own display density if an earlier install changed it.

The same app tells you when a new OpenDash is out and installs it, installs a build from a file, removes OpenDash and puts the stock dashboard back, and lets you remove other apps installed on the scooter.

<p align="center">
  <img src="https://raw.githubusercontent.com/abhijithvijayan/opendash-companion/main/screenshots/scooter.png" width="240" alt="OpenDash Companion: the scooter screen with Install OpenDash" />
  <img src="https://raw.githubusercontent.com/abhijithvijayan/opendash-companion/main/screenshots/done.png" width="240" alt="OpenDash Companion: every install step checked off" />
</p>

### With a computer

For developers, and for anyone who'd rather use adb and the scripts in this repository.

#### 1. Get the tools

| Tool | What it's for | macOS | Windows | Linux |
|------|--------------|-------|---------|-------|
| **Git** | Clone this repo | `brew install git` | [git-scm.com](https://git-scm.com/download/win) | `sudo apt install git` |
| **ADB** | Install the app on the scooter | `brew install android-platform-tools` | [SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools) (add to PATH) | `sudo apt install android-tools-adb` |

On Windows, run the scripts from Git Bash or WSL.

#### 2. Connect to the scooter

Your computer and the scooter must be on the **same Wi-Fi network**. Find the scooter's IP address in your router's list of connected devices, or with a network scanner app such as [Fing](https://www.fing.com/products/fing-app).

Authorise adb on the scooter (see [Before You Install](#before-you-install)), then check that it answers:

```bash
adb connect <scooter-ip>:5555
adb -s <scooter-ip>:5555 shell echo ok
```

#### 3. Download OpenDash

Download the latest `opendash-<version>.apk` from [Releases](https://github.com/abhijithvijayan/opendash/releases/latest) into a folder.

#### 4. Check the download (recommended)

Every official release is signed with one key. The SHA-256 fingerprint of its certificate is:

```
25:F0:12:A3:3B:86:AB:23:65:B4:80:B5:94:99:8A:13:1F:A8:E0:ED:C3:76:8C:9E:25:84:40:F9:8D:4B:A7:EE
```

Check an APK against it with `apksigner` (in the Android SDK build-tools):

```bash
apksigner verify --print-certs opendash-<version>.apk | grep SHA-256
```

The package name is `in.abhijithvijayan.opendash`. An APK with that name signed by any other key is not an official build. Android also refuses to install an update signed by a different key over an installed one.

Community forks and rebuilds of OpenDash exist. A build that is not signed with this key — one you built yourself, or one downloaded from a fork — is not an official release, is not supported here, and may differ from what this repository documents. Install an unofficial build only if you trust its source.

#### 5. Install

```bash
git clone https://github.com/abhijithvijayan/opendash.git
cd opendash
bash scripts/install.sh <scooter-ip> <folder-with-the-apk>
```

The script installs the newest OpenDash APK in that folder, turns off the screensaver, makes OpenDash the home screen and starts it. Pass `--no-home` to install without making it the home screen.

<details>
<summary>Installing by hand, without the script</summary>

```bash
adb -s <scooter-ip>:5555 shell settings put secure screensaver_enabled 0
adb -s <scooter-ip>:5555 install -r -g opendash-<version>.apk
adb -s <scooter-ip>:5555 shell cmd package set-home-activity in.abhijithvijayan.opendash/.MainActivity
adb -s <scooter-ip>:5555 shell am start -n in.abhijithvijayan.opendash/.MainActivity
```

</details>

### Or install from your phone with Axiom

[Axiom](https://codeberg.org/pitzel/axiom), an Android app by Jacob, one of OpenDash's beta testers, can also install an OpenDash APK you downloaded straight from your phone, with no computer. It connects to the scooter over your phone's hotspot. See its README for what it needs and which scooters it works with. OpenDash Companion and the install script also turn off the screensaver and make OpenDash the home screen, so make sure those are done too.

### The first start

On its first start OpenDash shows its terms of use, once the scooter is parked. Read them to the end and tap **I accept** to use OpenDash. **Decline** opens the stock dashboard, and the terms come back the next time OpenDash does. If you installed with OpenDash Companion and accepted the same terms there, OpenDash does not ask again.

## Updating

OpenDash checks this repository's releases by itself. When a new version is out, it offers it in **Settings → Updates**, downloads it, and hands it to Android's installer, which asks you to confirm. Updates are offered only while the scooter is parked.

After an update, **What's new** lists what changed. If the terms of use changed, OpenDash asks you to accept them again at the next stop: updating from 0.4.0 or earlier, you are asked once.

Apps and themes can also arrive between updates, from OpenDash's signed list: new ones are marked **New** on Apps. If an app version turns out to have problems, OpenDash stops offering it and, where an older one works, offers **Go back** to it.

OpenDash Companion also tells you when a new version is out, each time you open it, and installs it from your phone. From a computer, install a newer APK with `scripts/install.sh` as above, at any time.

## Scooter Firmware Updates

OpenDash never downloads, installs or accepts a firmware update for the scooter, and by default it **keeps the manufacturer's firmware updates off the scooter**: an update can put the stock dashboard back and remove OpenDash for good.

How: the scooter's own updater only downloads and installs by itself when the battery charge is between two numbers in its settings file. OpenDash sets both to 101, which no charge reaches, and locks the file so the manufacturer's cloud cannot change it back. Nothing else in the file changes, the original is kept beside it, and turning the block off puts the file back exactly as it was. OpenDash checks it every hour.

- **It holds back every firmware update**, including ones that fix safety problems or that the manufacturer sends as part of a recall. Keep an eye on the manufacturer's notices and recalls.
- **To install an update** from the manufacturer: **Settings → Updates**, turn **Block firmware updates** off (it asks for the passcode), then follow the update notice to the stock dashboard. Turn the block on again afterwards.
- It needs the scooter's diagnostics service to run commands; where it cannot, **Settings → Updates** says so and nothing is changed.
- **Uninstall OpenDash** in OpenDash Companion takes the block off first. If OpenDash is removed another way, the block stays until it is installed again and turned off.

OTA Shield, a separate app some riders used for this, is no longer maintained; OpenDash asks riders who have it to remove it.

## Incoming Connections over Mobile Data

The scooter's mobile data (its eSIM) gives it an address on the mobile network, and the head unit answers some connections there, among them its debugging port (adb, 5555) and its diagnostics service (50005). By default **OpenDash blocks every incoming connection over mobile data**.

- **What still works**: everything the scooter starts itself (the manufacturer's cloud, the phone app, downloads), Wi-Fi, the scooter's own hotspot and USB. Only connections that arrive unasked over mobile data are refused.
- **To turn it off**, for example to reach the scooter over the mobile network for a project: **Settings → Connections → Mobile data**, **Off** (it asks for the passcode). Turn it on again afterwards.
- It needs the scooter's diagnostics service to run commands; where it cannot, that page says so and nothing is changed.
- How: OpenDash adds a firewall chain of its own for the mobile data interfaces (Qualcomm `rmnet` and MediaTek `ccmni`, their IPv4 translation links, and any other name Android gives a mobile data network; never Wi-Fi, hotspot, USB or Ethernet), through the scooter's own diagnostics service. Turning it off removes only that chain and its rules; Android's rules and other tools' rules are left alone.
- OpenDash puts it back when the scooter starts, after OpenDash is updated, and checks it every minute. Until it has started after a power-on there is a short gap. If OpenDash is force-stopped or removed, the rules stay until the scooter restarts and are then gone; turn it off first to remove them at once.

## Going Back to the Stock Dashboard

In OpenDash Companion, tap **Uninstall OpenDash**. It gives the home screen back to the stock dashboard and resets the display density.

From a computer, to make the stock dashboard the home screen again and remove OpenDash:

```bash
bash scripts/uninstall.sh <scooter-ip>
```

To keep OpenDash installed but switch the home screen back to stock:

```bash
adb -s <scooter-ip>:5555 shell cmd package set-home-activity com.olaelectric.hmiclient/.MainActivity
```

OpenDash can also open the stock dashboard from **Settings → Developer**.

## Android Auto troubleshooting

- If Android Auto connects while the scooter is locked, open the head unit app's Wi-Fi settings and set **Server Mode** to **Manual**. After unlocking, select the phone from the network list or enter its address. In Auto mode the head unit searches for the phone's server whenever they share a network.
- If apps immediately close in **Map & Media**, try **150 DPI** in the head unit's display settings. On an S1 Pro Gen 1 running MoveOS 5.0.0, the rider saw this at 165 DPI and confirmed that 150 DPI worked. Compact and One App also worked on that scooter. [Issue #15](https://github.com/abhijithvijayan/opendash/issues/15)

## Pulling Logs for a Bug Report

OpenDash keeps a local log of what happened on the scooter, to make bugs easier to find. Nothing is uploaded.

**From your phone:** in OpenDash Companion, connect to the scooter and tap **Share logs**. Pick OpenDash's log, the app's own log and, for a wrong reading or a fault, the CAN bus recordings; it zips them and opens the share sheet, so you can save it or attach it to an issue. **Report a problem** opens a new issue with the versions filled in.

**From a computer:**

```bash
bash scripts/pull-logs.sh <scooter-ip>
```

The logs land in `logs/logs-<date-time>/`. Attach them to an [issue](https://github.com/abhijithvijayan/opendash/issues/new) along with what you were doing and roughly when.

For a missed drag, the app log includes `touch.window_input` (Android) and `touch.canvas_input` (Flutter). Each summarizes two seconds of input starting with the first event and includes event timestamps in milliseconds of device uptime. Compare their time ranges with `ui.swipe_attempt`. Android and Flutter can batch movement differently.

To also capture what the touchscreen driver reports, start this on a computer with an active ADB connection before trying the drag. The trace records contact changes and position-update flags with device uptime in seconds. Press Ctrl-C to finish. If the touchscreen disconnects and reconnects during a lock or wake, restart the trace to select the current input device.

```bash
bash scripts/trace-touch.sh <scooter-ip>:5555 > touch-driver.log
```

The log is written so that it can be shared: identifiers such as the VIN, serial numbers, phone names and network names are left out or masked before anything is written. Still, read it before you post it publicly. The log can be turned off in **Settings → Developer**.

## Privacy

- OpenDash has no account and no analytics service. The install-count message below is the only report OpenDash itself sends automatically, whether from the scooter or, through OpenDash Companion, from your phone. Theme ratings are optional and separate from install counts. A rating sends the theme ID, stars and a random app ID so that one vote can be edited; it sends no scooter details. See the [Companion privacy notes](https://github.com/abhijithvijayan/opendash-companion#privacy) for the shared rating service.
- **Anonymous install count.** So we know how many scooters run OpenDash and which versions are still in use, OpenDash sends one small message at most once a week to a server of ours ([`server/usage`](server/usage)). If OpenDash was installed from OpenDash Companion, the companion can send the first message over the phone's connection when the scooter cannot reach the server. This follows the same **Count this install** setting and uses the same request as the scooter, so a later retry cannot count it twice. This is the whole message:

  ```json
  {"v":2,"week":"2026-W48","new":false,"wcode":"3f9c0a…(32 hex)","app":"0.3.5","build":30500,"gen":"1","model":"S1 Pro","moveos":"4.6.14","stock":"4.6.14","android":"10","theme":"classic",
   "screen":"1280x768","density":"236","density_default":"480","maker":"…","device":"…","board":"…","soc":"…","abi":"arm64-v8a","ram_gb":"4","fw":"…","patch":"2021-10-05",
   "emmc_chip":"GX6BAB","emmc_year":"2023","emmc_life":"11","emmc_eol":"1",
   "fw_block":"locked","cell_fw":"on","upd_src":"gh","link":"wifi","lte":"clear"}
  ```

  `new` is true only on the first message after an install. `wcode` is a random code OpenDash makes afresh for each week, on the scooter, from the system's secure random source and from nothing about you or the scooter; it is kept only until the week ends and never used for another week. If OpenDash or the scooter's software is updated later in the same week, OpenDash sends the same message again with the new versions, the same `wcode` and `new` false, at most three times a week, and the server updates that week's entry instead of counting the scooter twice. So the server can tell that one install changed version within a week; it cannot link one week to another. `theme` is the dashboard theme in use, by its short name from OpenDash's own list (`classic`, `apex`): never free text, never your colours or accents, and the same for everyone who picked that theme, so it shows how many riders use each theme and nothing about who they are. The second line describes the head unit: its screen, its make, board and chip as Android reports them, memory rounded to whole gigabytes, and its firmware build and security patch. These are the same on every head unit of one model and firmware, so they show when a new variant appears and nothing about which scooter sent them. The third line is the head unit's storage chip as it reports itself: its model, the year it was made (never the month or a serial), how much of its rated life it says it has used (1 to 10 in tenths, 11 past it) and how many of its spare blocks are left (1 normal, 2 warning, 3 urgent). It shows whether scooters of one age wear out their storage alike. The fourth line says, one word each, whether the protections OpenDash keeps on hold: `fw_block` for the [firmware block](#scooter-firmware-updates) (`locked`; `unlocked` where the head unit cannot lock the setting; or `off`, `waiting`, `unreadable`, `unavailable`, `failed`, `unknown`) and `cell_fw` for the block on incoming mobile-data connections (`on`, `off`, `unavailable`, `failed`, `unknown`). They are the same on every scooter in the same state, and show whether the protections work on every model. No VIN, serial number, MAC address or other per-unit value is read. The app also attaches a few seconds' worth of proof of work to each message, so that faking many messages costs real computing time. For these install-count pings, there is no lasting ID: apart from that week's corrections, two pings cannot be told to come from the same scooter. The server keeps the country the message arrived from and does not keep the IP address; when the companion sends the message, that is the country of the phone's connection, and the message is the same one, with nothing about the phone in it. Turn it off in **Settings → Updates → Count this install**; once off, neither app sends this message. `upd_src` is which of OpenDash's update sources last answered a check, as a short label (`gh`, `mirror1`, `ip1`, `none`): never an address. `link` is how far over-the-air updates got in the week, in one word: `off`, `none` (on, not connected yet), `wifi` (connected, only with Wi-Fi there), `m-fail` (tried on the scooter's mobile data and could not connect), or connected on mobile data (`m-udp`, `m-port`, `m-tcp`, `m-up`, by the kind of connection). It says nothing of where the scooter is, which network it is on or any address, and it is the same for every scooter the same thing happened to; it shows whether updates reach scooters on mobile data. `lte` is whether Ola's software was switching mobile data off for rides after a 12 V dip, in one word: `off` (you turned "Keep mobile data while riding" off), `none` (could not be read), `clear` (it was not), `held` (it was not, and is set so a dip cannot turn it on), `fixed` (found on this week and turned back off) or `stuck` (found on and still on); it shows how many scooters have that fault and whether the fix works. When it moves on within the week, the week's entry is updated as above.
- Apart from that message, OpenDash only talks to GitHub (to check for its own updates and those of the apps it offers, and to fetch its signed list of apps from GitHub Pages, `abhijithvijayan.github.io`) and uses Cloudflare's public DNS to look up addresses when the mobile network's own DNS fails. None of these requests carries anything about the rider or the scooter.
- **What gets through on mobile data.** On some SIMs an update never arrives over the scooter's own mobile data, and "timed out" is all a check can say. So that a log you share can say where it stops, OpenDash measures it: at most once a day, parked and on mobile data alone, it asks the places it already gets its updates from (GitHub, the project's mirror below, and the page of its signed list of apps) for the first 256 KB of a file each, with the same plain request as an update check, and writes how far each got to its own log on the scooter. That is about 0.6 MB a day at the very most. Nothing of it is sent anywhere.
- **Whether an update exists, on mobile data.** An update cannot arrive over the scooter's own mobile data, but a version number can. Off Wi-Fi, at most once in six hours, OpenDash asks the project's mirror (below) for the newest release in a few bytes (its version and build number, nothing else), with the same plain request as an update check and nothing about you or the scooter. When that is newer than what runs, a card asks you for Wi-Fi or a hotspot.
- **Update mirror.** OpenDash may also send its update check and its request for the signed list of apps to the project's mirror ([`server/mirror`](server/mirror), `opendash-releases.abhijithvijayan.workers.dev`): the same request it sends GitHub for its newest release, with the same three headers (`User-Agent: OpenDash`, `Accept`, and the answer's `ETag` it already has), no query beyond the page size and nothing about you or the scooter, then the release file and the APK from the addresses the answer gives, and the same signed list of apps. The mirror keeps no addresses and no logs. The signed list may name other places to ask in the same form, some reached by address with their certificate fixed in that list. Wherever an update comes from, OpenDash installs it only if it is signed with OpenDash's own key, and only through Android's confirmation screen; the list of apps is used only if its signature checks out.
- **A phone on the same network.** While the scooter is parked or locked, on Wi-Fi or with its hotspot on, and **Automatically** is chosen in Settings → Updates, OpenDash listens on the local network for OpenDash Companion offering an update (`_opendash-update._tcp`) and fetches it from the phone directly. It announces nothing itself, opens no port, and checks the file as it checks any update.
- The stock software behind the dashboard keeps reporting to the manufacturer as it does with the stock dashboard, except for the detailed recording around a fault, which OpenDash turns off by default to spare the head unit's storage ([Before You Install](#before-you-install)). OpenDash adds nothing to those reports and blocks nothing else in them; it also keeps firmware updates from installing ([Scooter Firmware Updates](#scooter-firmware-updates)).

## Building from Source

OpenDash is a Flutter app. You do not need a scooter to work on the interface: without one, it runs on mock data, with a developer panel (bottom right) to drive speed, modes, charging and more.

```bash
flutter pub get
flutter run -d chrome     # the dashboard in a browser, on mock data
flutter test
flutter analyze
```

For a local parallel test run:

```bash
bash scripts/test-parallel.sh
```

The script defaults to two shards and adjusts test concurrency to the available
CPUs. Set `OPENDASH_TEST_SHARDS=4` to use CI's shard count. Pass a test path or
other `flutter test` arguments after the script to narrow the run, for example
`bash scripts/test-parallel.sh test/state/`.

To build and install your own build on a scooter (adb authorised as above):

```bash
bash scripts/deploy.sh <scooter-ip>
```

A build signed with your own key cannot be installed over a release build, and the reverse. Uninstall first when switching between them.

A release build of OpenDash's package is refused unless OpenDash's key signs it. For a release-mode build for your own scooter, set `OPENDASH_UNOFFICIAL_RELEASE=1`; it calls itself unofficial on the scooter. To share a fork, give it its own package and name first: see [AGENTS.md](AGENTS.md), which AI coding agents should also read.

### Making the Screenshots

The screenshots in this README are drawn by the app itself, from its demo data, with no scooter or emulator needed:

```bash
flutter test tool/screenshots/render_test.dart --dart-define=OPENDASH_NO_DEV_PANEL=true
cp build/screenshots/{riding,light-theme,cruise,performance,control-panel,diagnostics,charging,lock}.png screenshots/
cp build/screenshots/apps-sheet-full.png screenshots/apps.png
cp build/screenshots/themes/classic-*.png screenshots/themes/
```

A new Classic palette gets its shot in `build/screenshots/themes/` without a change to the tool; add it to [Themes](#themes). Gallery themes are pictured in the gallery, from its own check. For every screen on both panel sizes, as a check before a release, use `tool/display_review/render_test.dart`.

## Related Projects

- [**OpenDash Companion**](https://github.com/abhijithvijayan/opendash-companion): the Android phone app that installs, updates and removes OpenDash
- [**ola-s1-pro-gen1**](https://github.com/abhijithvijayan/ola-s1-pro-gen1): research notes and access tools for the Gen 1 head unit
- [**OlaMate**](https://github.com/abhijithvijayan/olamate): battery health and ride telemetry logger
- [**Axiom**](https://codeberg.org/pitzel/axiom): CAN telemetry, fault reader and system tool for Ola scooters, an Android app that can also install OpenDash

## Credits

- The **Carbon GT**, **Neon Pulse**, **Emerald Stealth**, **Crimson Track** and **Glacier Light** themes were adapted from a community theme patch by [@jbadboy007](https://github.com/jbadboy007).
- Blocking incoming connections over mobile data was written by [@abhinavm24](https://github.com/abhinavm24).
- Keeping mobile data on while riding comes from [@iLagTooMuch](https://github.com/iLagTooMuch), who found that one 12 V dip makes Ola's software switch it off for every ride ([ola-s1-drive-lte-fix](https://github.com/iLagTooMuch/ola-s1-drive-lte-fix)).
- Opening the scooter's navigation app with a working search comes from [@iLagTooMuch](https://github.com/iLagTooMuch), who found that the app fetches its maps token only once its navigation service is bound, as the stock dashboard does ([ola-s1-evnavwrapper](https://github.com/iLagTooMuch/ola-s1-evnavwrapper)).
- Turning off the constant storage writes of Ola's data aggregator was first pointed out by [@iLagTooMuch](https://github.com/iLagTooMuch). OpenDash's own fix was worked out separately, from Ola's software.

## Issues

_Looking to contribute? Look for the [Good First Issue](https://github.com/abhijithvijayan/opendash/issues?q=is%3Aissue+is%3Aopen+sort%3Aupdated-desc+label%3A%22good+first+issue%22) label._

### 🐛 Bugs

Please file an issue [here](https://github.com/abhijithvijayan/opendash/issues/new) for bugs, missing documentation, or unexpected behavior. Say which scooter and software version you have (shown in Settings), and attach logs if you can.

[**See Bugs**](https://github.com/abhijithvijayan/opendash/issues?q=is%3Aissue+is%3Aopen+sort%3Aupdated-desc+label%3Abug)

## Disclaimer

OpenDash is provided **as is**, without warranty of any kind, and you use it **entirely at your own risk**.

- It is an independent, free and open-source community project. It is not made, endorsed, sponsored or supported by Ola Electric Mobility Ltd. or any of its affiliates.
- Installing it requires access to your scooter's head unit that the manufacturer does not offer. Doing so, or running a third-party dashboard, may void your warranty, and the manufacturer or its service centres may refuse support while it is installed.
- A manufacturer software update may change or remove OpenDash, or stop it from working.
- OpenDash's firmware block also holds back safety fixes and recall updates. Turning it off to install them is your choice and your responsibility.
- A dashboard shows information that matters while riding. OpenDash may show something wrong or miss something the stock dashboard would show. Do not rely on it alone, keep your eyes on the road, and follow the traffic laws where you ride.
- Use it only on a scooter you own, or with the owner's permission.
- The authors and contributors are not liable for any damage to your scooter, injury, loss, fine, or any other consequence of using it.

**What is in this repository.** OpenDash is original work. It contains no code, firmware, images, sounds or fonts from Ola Electric or from the scooter's software, and no part of the stock software is redistributed here or in the app. To work together with the scooter, OpenDash uses facts about it that were learned by studying a scooter the authors own, for the sole purpose of interoperability, with help from owners who tested beta builds on their own scooters: the names of the messages it exchanges with the scooter's software, and, for the Diagnostics screen, the scooter's fault codes, the names of its fault flags and short descriptions of what each code means, taken from the diagnostic definitions found on the scooter. Where it can, the app reads what it needs from the software already installed on each scooter. The font used is [Archivo](https://fonts.google.com/specimen/Archivo), under the SIL Open Font License.

## Trademarks

Ola, Ola Electric, S1, S1 Pro and MoveOS are trademarks of their respective owners. They are used here only to say which scooters OpenDash works with. That use does not imply any affiliation with or endorsement by them.

Android, Android Auto and Flutter are trademarks of Google LLC. CarPlay is a trademark of Apple Inc.

## License

Copyright © Abhijith Vijayan

OpenDash is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

OpenDash is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the [GNU General Public License](license) for more details.

If you share a modified build of OpenDash, the license requires you to publish its source under the same terms, so riders can see what it does to their scooter.
