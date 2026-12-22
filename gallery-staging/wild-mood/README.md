# Wild Mood, as a theme pack (staging)

PR #16's Wild Mood theme rebuilt as a theme pack: no code, only what the pack
format offers. It is **not part of OpenDash** and is not in the APK. It is here
kept beside the gallery repository (`opendash-themes`), where it is published
on the beta channel with the contributor's consent, so that OpenDash's own
tests hold the check to it. The look and the pictures are theirs, under
GPL-3.0 as the PR was offered.

Version 7, the same pack as the gallery's `packs/wild-mood/` (merged there
on 2026-12-12), from the PR's latest design (a0ae1dc).

- `make_pack.py` writes `wild-mood.odtheme` from the layout in it and `pictures/`.
- `make_pictures.sh` makes `pictures/` from the PR's own files, brought inside
  a pack's limits (at most 1280x768).
- Every picture is the contributor's own generated artwork (the foliage
  carries C2PA data naming ChatGPT). No icon files: each mark is drawn from
  shapes, so the SVG Repo and Noun Project credits of earlier versions are gone.
