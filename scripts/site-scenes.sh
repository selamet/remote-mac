#!/bin/zsh
# Draws the phone scenes the site shows from store/mock/index.html, without their headlines: the site writes those
# as text, in every language. Pictures land in site/shots/<code>/scenes/; other languages use the English ones.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v cwebp >/dev/null || { echo "error: cwebp is needed (brew install webp)." >&2; exit 1; }
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

draw() {  # language shot
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$work/$1$2" \
    --window-size=880,1912 --virtual-time-budget=6000 --screenshot="$work/$1-$2.png" \
    "file://$PWD/store/mock/index.html?shot=$2&lang=$1&device=iphone&bare=1" 2>/dev/null
  mkdir -p "site/shots/$1/scenes"
  cwebp -quiet -q 82 "$work/$1-$2.png" -o "site/shots/$1/scenes/$2.webp"
}

for shot in 1 2 3 4 5 6; do
  draw en $shot & draw tr $shot &
  (( shot % 2 )) || wait
done
