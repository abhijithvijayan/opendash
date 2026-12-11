#!/bin/sh
# The pictures of pictures/, from PR #16's own files (assets/themes/wild/),
# brought inside a pack's limits (at most 1280x768): the foliage cropped to
# cover the canvas, the wreaths fitted. Run from a folder holding the PR's
# foliage.png, ride.webp, charge.webp and battery.png.
set -e
out="$(cd "$(dirname "$0")" && pwd)/pictures"
mkdir -p "$out"
magick foliage.png -resize 1280x768^ -gravity center -extent 1280x768 -quality 82 "$out/foliage.jpg"
magick ride.webp -resize 840x768 -quality 85 "$out/ride.webp"
magick charge.webp -resize 768x768 -quality 85 "$out/charge.webp"
cp battery.png "$out/battery.png"
