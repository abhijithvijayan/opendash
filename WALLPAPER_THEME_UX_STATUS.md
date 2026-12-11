# Wallpaper theme UX status

Updated 2026-12-11.

## Remaining

Nothing. The wallpaper theme work is committed, the test suites pass, and the Chrome flow has been reviewed.

## Verification

- OpenDash: 11,308 tests passed; focused picture/OTA checks and gallery staging checks passed.
- Companion: 797 tests passed.
- Themes: 27 tests passed; assembly and the full gallery render/check passed.
- Chrome at 1280×768: loaded the Photo First pack, changed the mock from Parked to Riding, and confirmed the foliage wallpaper, speed, mode, battery, range, power, and Trunk control remain readable in the ride state.

## Latest commits

- OpenDash: `cae30eb` synced the Wild Mood staging pack; `9936ecb` aligned wallpaper contrast tests.
- Themes: `40ff676` moved Wild Mood controls above the core navigation and gave the mode badge a readable surface.
- Companion: latest feature commit `f822925`.

The app remains running at `http://127.0.0.1:8097` with Chrome open on the Photo First riding preview.

