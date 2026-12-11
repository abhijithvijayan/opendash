# Wild Mood, as a theme pack (staging)

PR #16's Wild Mood theme rebuilt as a theme pack: no code, only what the pack
format offers. It is **not part of OpenDash** and is not in the APK. It is here
to be sent to the gallery repository (`opendash-themes`) once the gallery takes
packs, and **only with the contributor's consent**: the look and the pictures
are theirs. Until they agree (and choose its licence; GPL-3.0 is written in
`credits.license` because the PR was offered under OpenDash's), it is not
published anywhere.

- `make_pack.py` writes `wild-mood.odtheme` from the layout in it and `pictures/`.
- `make_pictures.sh` makes `pictures/` from the PR's own files, brought inside
  a pack's limits (at most 1280x768).
- The battery, beam, DRL and side-stand icons are credited in
  `credits.thirdParty` as the PR's NOTICE states them (MIT, the SVG Repo
  licence, CC BY 3.0). Only the battery mark is drawn: the lamps are core's.
