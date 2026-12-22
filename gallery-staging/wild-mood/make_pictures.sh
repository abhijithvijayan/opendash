#!/bin/sh
# The pictures of pictures/ for Wild Mood 7, from PR #16's own files
# (assets/themes/wild/ at a0ae1dc), brought inside a pack's limits (at most
# 1280x768). Run from a folder holding the PR's foliage.png and ride.webp.
# charge.webp is not made here: it is a still of the PR's charging art (its
# woven branch with the kingfisher and the macaque, drawn by the PR's own
# charging layout, without the vine ring that grows with the charge), kept
# as made in the gallery's packs/wild-mood/.
set -e
out="$(cd "$(dirname "$0")" && pwd)/pictures"
mkdir -p "$out"
magick foliage.png -resize 1280x768^ -gravity center -extent 1280x768 -quality 82 "$out/foliage.webp"
# The PR's day wash (0xD7EEF6E8 over the foliage: 84.3 % of #EEF6E8), laid on here.
magick foliage.png -resize 1280x768^ -gravity center -extent 1280x768 \
  -fill '#EEF6E8' -colorize 84.3 -quality 82 "$out/foliage-day.webp"
magick ride.webp -resize 825x768 -quality 85 "$out/ride.webp"
