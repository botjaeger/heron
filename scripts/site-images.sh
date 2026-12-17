#!/bin/sh
# Copies the website's real renders from a heron-snap folder into site/img, as WebP: the overview
# popover and each card's panel, one image per frame of the page's loop (popover-<n>,
# panel-<card>-<n>), the AI usage card (cut from the first popover frame) and cards.json (each
# card's frame in the popover, in points, and the readings each frame shows).
# Usage: swift run heron-snap /tmp/snaps && scripts/site-images.sh /tmp/snaps
set -eu
src=${1:?usage: scripts/site-images.sh <heron-snap folder>}
dst=$(cd "$(dirname "$0")/.." && pwd)/site/img
frames=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["frames"])' "$src/site-cards.json")
rm -f "$dst"/popover*.png "$dst"/panel-*.png "$dst"/popover-*.webp "$dst"/panel-*.webp
n=0
while [ "$n" -lt "$frames" ]; do
  cwebp -quiet -q 82 "$src/site-popover-$n-light.png" -o "$dst/popover-$n.webp"
  for part in cpu gpu memory network disk ai sensors battery; do
    cwebp -quiet -q 82 "$src/site-panel-$part-$n-light.png" -o "$dst/panel-$part-$n.webp"
  done
  n=$((n + 1))
done
cp "$src/site-cards.json" "$dst/cards.json"
# The AI card: its frame in points, the render at 2x.
set -- $(python3 -c 'import json,sys; x,y,w,h=json.load(open(sys.argv[1]))["ai"]; print(int(y*2), int(x*2), int(h*2), int(w*2))' "$src/site-cards.json")
rm -f "$dst/ai-card.png"
cp "$src/site-popover-0-light.png" "$dst/ai-card.png"
sips --cropOffset "$1" "$2" -c "$3" "$4" "$dst/ai-card.png" >/dev/null
cwebp -quiet -q 82 "$dst/ai-card.png" -o "$dst/ai-card.webp" && rm "$dst/ai-card.png"
echo "site/img: $frames frames of the popover and 8 panels, ai-card, cards.json"
