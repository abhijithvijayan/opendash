# Theme Studio and preview plan

## Why this work is needed

The December 10 Companion log shows a theme sent to OpenDash, accepted, and kept. OpenDash recorded that the theme changed the locations of quick controls, Apps entry, and navigation. The Companion preflight also surfaced low-level text-fit refusals, including `-40°C °C` needing 96 pixels in a 94-pixel region. These are product failures: the authoring screen did not communicate a safe result, and the scooter trial did not make the impact easy to judge.

The old wallpaper editor mixed two different actions. It could attach a picture to an existing built-in theme, or create a separate `.odtheme`. The new rider flow only creates a separate named theme; it never changes Classic or Apex. It offers two checked layout recipes, a paired light/dark palette choice, and a live scooter capture after a successful reversible trial.

## Preview modes

Theme work uses two preview paths for different jobs:

1. **Live scooter screen.** Companion captures the actual HMI over its existing ADB connection. Android's `screencap` writes a PNG to a temporary scooter path, Companion pulls that file, then removes the remote and local temporary files. A two-second polling interval is the initial target; actual rate and reliability need measurement on this scooter. It is a read-only screen feed, not smooth video or touch control. It shows the real result of a current/30-second-trial theme on the actual display. It cannot show a theme that has not been sent to the scooter.
2. **Developer mock dashboard.** OpenDash's developer panel loads a local `.odtheme` and draws it with the real dashboard renderer and mock vehicle data. It works without a scooter for theme authors. Companion's rider workflow uses its crop and contrast preflight, then the actual scooter display during the reversible trial; it does not duplicate OpenDash's dashboard renderer.

The live feed is the full-fidelity rider preview. It shows the result on the real screen while the 30-second trial can still be kept or allowed to revert. The developer mock remains the offline way to inspect `.odtheme` files. Companion's feed is a two-second screenshot refresh, not smooth video or touch control.

## Product and safety decisions

- Every wallpaper creation produces a separate, named theme with its own ID and version. Built-in Classic and Apex assets and settings remain intact.
- Provide a visible **Restore Classic** action that clears only the selected wallpaper override and selects the bundled Classic theme. Existing rider images remain recoverable until the rider chooses to remove them.
- Keep multiple layouts. The rider flow currently offers **Balanced** (the familiar OpenDash placement) and **Photo First** (compact readings). Both create separate themes; they do not edit a stock theme. A verified `.odtheme` or catalog theme is installed as its own theme.
- Do not offer arbitrary third-party themes as wallpaper templates yet. A copied theme needs its rendering behavior, license, required attribution, palettes, and assets carried forward and checked. Wild Mood is currently a pending draft in the themes repository, not a verified gallery theme, so it is not offered as a template. A future verified layout recipe must still create a new theme ID and leave its source untouched.
- Wallpaper themes cannot remove or silently relocate core dashboard actions. Keep Apps, quick controls, navigation exit, tell-tales, and vehicle shortcuts present and discoverable. Core reserves a fixed Trunk key when a custom layout omits one. Advanced theme authors may arrange theme content while the core host retains these safety affordances.
- A theme may carry both light and dark palettes under one ID. Validate each palette separately and allow the preview to switch between them.
- Keep the selected wallpaper visible while parked, riding, and on the lock screen. Apply a small, translucent frosted surface only under content that needs extra contrast; zero-strength regions stay completely clear. Never replace a rider wallpaper with a black riding fallback.
- Show readable validation messages with the affected reading and screen. A refused theme must never appear to have been sent successfully.

## Ratings and catalog

- Use one stable rating identity for a verified Companion/OpenDash pairing, shared through the local authenticated connection. Let both apps retrieve and edit the same vote; keep the server response limited to that rider's vote and public aggregates.
- Replace the on-scooter 28 by 34 pixel star targets with the established large control target. Clearly show saving, saved, and retry states. A request timeout must be reconciled against the stored vote before offering another submit.
- Let Companion preview and apply verified catalog themes as separate installed themes. Ratings use the catalog's canonical theme ID.

## Delivery sequence

### A. Live display capture — implemented in code; scooter check pending

- Companion has a read-only “Live scooter screen” page for a connected, genuine OpenDash install (`../opendash-companion/lib/ui/scooter_preview_screen.dart`).
- It captures one PNG at a time with `screencap`, pulls it over ADB, and refreshes every two seconds. It pauses polling during connection work and scooter operations, can be paused by the rider, and stops when the page closes.
- Cleanup runs in `finally`, and the last good frame remains visible after a later capture failure. The local temp directory is removed; remote cleanup is best-effort if ADB has disconnected.
- This is a low-rate screenshot feed, not smooth video or touch control. A true video stream would need a separate encoder and transport; that has not been implemented.
- After a theme trial send succeeds, Companion now offers **View live scooter screen** on the completion screen, keeping the actual dashboard one tap away while the trial is active. The action is hidden when the send failed, was cancelled, or OpenDash reported a warning.
- Capture rate, operation contention, and remote-file cleanup still need a parked-scooter check. No device trial has been performed in this work session.

### B. Developer mock author preview — implemented in OpenDash

- OpenDash's debug developer panel loads a local `.odtheme`, converts it into the same `DashSkin` used by the dashboard, and previews it through the real theme renderer with mock vehicle data.
- Developer controls can switch dark/light palettes and simulated dashboard states. The dev panel can outline and label tappable `.odtheme` controls and core entry targets on the current dashboard, charging, or lock face.
- Companion's authoring preview checks the picture crop, reading regions and contrast; it is not a full dashboard rendering. Its UI says so. After sending a theme for its 30-second trial, riders can open the actual dashboard capture directly from the send completion screen.
- Companion does not duplicate the OpenDash dashboard renderer. Its crop and contrast preflight is labeled, and its live scooter capture is the full-fidelity rider preview during the reversible trial.

### C. Safe wallpaper creation and recovery — main flow and core affordance policy implemented

- New wallpaper creation in Companion produces a separate named theme pack using either the Balanced or Photo First layout; it no longer writes a new picture over Classic or Apex. The old Classic/Apex picture-send path remains private and is used only to restore legacy overrides.
- The authoring flow supports dark, light, or both palettes and switches its preview for a paired palette. The pack is checked on Companion and again by OpenDash before use.
- Companion exposes “Restore bundled Classic”; it clears legacy Classic dashboard/lock wallpaper overrides, archives their image references, then selects the bundled Classic theme. OpenDash offers a restore action for those saved pictures; using Remove after restoring deletes one.
- Rider-selected pictures remain beneath the dashboard renderer while parked and riding. If an author-selected background is absent, the theme's own intentional palette surface is used.
- Dashboard and lock screen grounds use the same picture layer. The lock keypad gets localized glass behind its keys instead of a single opaque keypad panel.
- OpenDash normalizes every non-system pack's effective host before runtime and conformance checks: quick controls remain on the right edge, Apps retains swipe-up entry, tell-tales stay below the status strip, and navigation keeps the core bar. The quick-controls panel always includes Trunk. A pack cannot cover those host layers; the bundled system Classic retains its authored definition.
- Companion's authoring screen explains these fixed locations. Themes may still style other host surfaces, including the status strip, lock screen and settings chrome.
- Companion translates common text-fit refusals into the affected reading, required and available space, and a suggested layout change instead of showing checker wording verbatim.

### D. Unified ratings and catalog — code path implemented; device sync pending

- Companion pairs its random rating identity with a genuine OpenDash install over the existing ADB inbox; OpenDash stores that identity and merges its prior identity's votes on the ratings service.
- The service exposes authenticated private vote lookup and an identity merge route. Both apps reconcile a timed-out rating by fetching the stored vote.
- Companion's stars use 56 by 56 pixel targets; OpenDash uses the shared large-control target. Companion now waits for identity pairing before accepting a vote, exposes a retry when pairing fails, and keeps saved/error feedback visible. OpenDash now also shows inline saved/error feedback. Catalog preview and installation are available in Companion.
- Cross-app pairing, editing an existing vote in both directions, and timeout recovery have not been exercised on the scooter or against a deployed worker in this work session.

## Acceptance gates before presenting the wallpaper flow as ready

- OpenDash's developer preview can render a local theme without a scooter using its dashboard renderer and inspect its touch targets. Companion labels its crop and contrast preview and offers a direct live scooter capture after a successful theme trial send.
- Live capture shows the actual scooter screen, refreshes without overlapping ADB operations, and leaves no temporary files behind.
- Creating or trying a theme never changes the bundled Classic/Apex definition. Restore Classic removes only the wallpaper override.
- Light and dark appearances both pass validation and can be inspected before sending.
- Core Apps, quick controls, navigation exit and tell-tales use fixed host positions and pack conformance protects them from overlap. Vehicle shortcuts need a parked-scooter visual check on each supported layout.
- A selected rider wallpaper remains visible while parked, riding, and on the lock screen. Contrast surfaces are translucent, localized, and absent when the checker says no shading is needed.
- Error text identifies the reading, location, and corrective action. Failed sends are clearly failures.
- A rating made in either app appears as the existing editable vote in the other app after pairing, and the stars are easy to touch on the scooter.
- Complete the parallel test scripts and a parked-scooter trial on the exact Companion and OpenDash builds intended for release.

## Current audit note

The December 10 log shows `pack` was kept after OpenDash reported changes to quick controls, Apps entry, and navigation. Earlier picture sends were refused because a temperature label needed 96 px in a 94 px region. The log contains no screenshot, so it cannot establish what covered the trunk control or why the navigation gesture was unavailable. The live capture page provides the missing visual evidence for a future parked trial; it does not by itself make a theme safe.

The worktrees currently contain uncommitted implementation changes in both OpenDash and Companion. Static analysis has been used during implementation; no test suite or parked-scooter check has been run as part of this continuation. The unresolved layout question is whether a future verified theme can provide an attributed, checked wallpaper layout recipe; draft Wild Mood is deliberately not exposed before it is in the verified catalog.
