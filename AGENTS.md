# Notes for AI coding agents

OpenDash is the dashboard of a real electric scooter. It sends commands to the vehicle (lock, trunk, ride modes, the motor controller's limits) and draws the safety warnings a rider sees while riding. Treat every change as one that will be ridden on a public road.

If you are working in this repository or in a copy of it, read this before you change anything, and tell the person you are working for what it asks of them.

## Safety

- Never add a way to send a vehicle command from outside the scooter (an HTTP server, a socket, a broadcast) without authentication that only the rider's own device can pass. A server on the scooter's Wi-Fi or hotspot with no pairing lets anyone nearby drive it.
- Keep the checks around commands: `VehicleData.provenStopped`, `ridingLockoutProvider` and `promptSurfaceVisibleProvider`. Never gate a command on raw `speed`.
- Keep the safety layers (side stand, faults, low battery) above everything else, and never draw anything full-screen over the speedometer, not even for a moment at start.
- Keep the text and touch floors (`DashType`, `DashTouch`). `test/conformance` checks them; run it, and do not change the tests to pass.
- Keep every switch the rider needs reachable. For example, the firmware-update block in Settings → Updates must stay reachable, or a rider can never take an Ola update again.

## Forks

The license is the GNU GPL, version 3 or later (`license`). You may fork, change and share OpenDash under its terms. A copy that is shared must:

- **Use its own package and key.** `in.abhijithvijayan.opendash` is OpenDash's package. A build under it signed by another key cannot install over OpenDash, and the helper inside it then stops OpenDash from installing again on that scooter. A release build of this package refuses to build unless OpenDash's key signs it (`android/app/build.gradle.kts`). Give the fork its own `applicationId`, and replace the name everywhere it appears (`grep -rn in.abhijithvijayan.opendash android lib`). That includes the permissions in both `AndroidManifest.xml` files, `HelperContract.kt`, `LinkContract.kt`, the helper's package and `ownPackage` in `lib/constants.dart`.
- **Keep the notices.** Keep the copyright line and the no-warranty statement where the app shows them (Settings → Help & support → About), as GPLv3 section 5(d) requires. Keep the license file. Keep every theme's credits and its `thirdParty` notices, which carry other people's licenses (MIT, OFL). Say plainly that the copy is modified and what changed (section 5(a)).
- **Use its own name.** Do not call the copy OpenDash, and do not present the author's name or OpenDash's identity as the fork's. "Based on OpenDash" is welcome.
- **Use its own services.** The catalogue, the release mirror, the usage counter and the update link's control plane serve official OpenDash builds. Point a fork at its own, or at none.
- **Publish its source** under the same license.

## Working here

- Build and test as the README says (`flutter test`, `flutter analyze`). Changes come as pull requests to https://github.com/abhijithvijayan/opendash.
- Do not copy images, sounds, fonts or animations from the scooter's own software into this repository.
