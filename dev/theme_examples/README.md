# Theme author preview

`photo-first.odtheme` is a local example built from the wallpaper pack used in
the dashboard design discussion. It moves the speed, mode, battery, range and
power into a compact layout over the image. The image stays visible between
those readouts; the automatic contrast check only adds the smallest scrims the
readouts need. This is an example pack, not a published gallery theme.

For any pack, run the Flutter mock in Chrome and open the bottom-right tune
panel. Choose **Load .odtheme**. OpenDash checks the pack and paints its actual
layout on the mock. The panel's vehicle-state buttons switch between parked,
riding, charging and locked screens so authors can inspect the whole pack.

To derive another photo-first example from a photo-backed pack:

```sh
python3 dev/theme_examples/make_photo_first.py input.odtheme output.odtheme
```

Packs can define their own dashboard, charging and lock layouts; the preview
does not convert them to a shared design. Use `research/design/theme-pack-format-1.md`
for the pack format and its supported elements.
