#!/bin/zsh
# Draws the App Store pictures from store/mock/index.html, in English and Turkish, at the sizes the store asks
# for (iPhone 6.9" and 6.3", iPad 13"). Pictures land in store/screenshots/<locale>/mock/.
#
#   scripts/store-mocks.sh            # all of them
#   scripts/store-mocks.sh 2 3        # only these shots
set -euo pipefail
cd "$(dirname "$0")/.."
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
names=(connect control keys apps anywhere allow)
shots=(${@:-1 2 3 4 5 6}); shots=(${=shots})

draw() {  # language locale device width height scale shot
  local out="store/screenshots/$2/mock/$3-$7-$names[$7].png"
  mkdir -p "${out:h}"
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$work/$1$3$7" \
    --force-device-scale-factor=$6 --window-size=$4,$5 --virtual-time-budget=6000 --screenshot="$PWD/$out" \
    "file://$PWD/store/mock/index.html?shot=$7&lang=$1&device=$3" 2>/dev/null
}

for shot in $shots; do
  draw en en-US iphone 880 1912 1.5 $shot &
  draw tr tr iphone 880 1912 1.5 $shot &
  draw en en-US ipad 1032 1376 2 $shot &
  draw tr tr ipad 1032 1376 2 $shot &
  wait
  # The store wants 6.3" as well; the shape is the same, so it is the large picture made smaller.
  for locale in en-US tr; do
    sips -z 2622 1206 "store/screenshots/$locale/mock/iphone-$shot-$names[$shot].png" \
      --out "store/screenshots/$locale/mock/iphone63-$shot-$names[$shot].png" >/dev/null
  done
done
