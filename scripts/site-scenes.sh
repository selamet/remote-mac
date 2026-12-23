#!/bin/zsh
# Draws the devices the site shows from store/mock/index.html, on a transparent ground: the site has its own colours
# and writes the headlines as text, in every language. Pictures land in site/shots/<code>/scenes/; other languages use the English ones.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v cwebp >/dev/null || { echo "error: cwebp is needed (brew install webp)." >&2; exit 1; }
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

draw() {  # language shot width height
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$work/$1$2" \
    --default-background-color=00000000 --window-size=$3,$4 --virtual-time-budget=6000 --screenshot="$work/$1-$2.png" \
    "file://$PWD/store/mock/index.html?shot=$2&lang=$1&device=iphone&bare=1" 2>/dev/null
  mkdir -p "site/shots/$1/scenes"
  cwebp -quiet -q 84 "$work/$1-$2.png" -o "site/shots/$1/scenes/$2.webp"
}

draw en hero 2480 1480 & draw tr hero 2480 1480 &
for shot in 1 2 3 4 5 6; do
  draw en $shot 880 1512 & draw tr $shot 880 1512 &
  (( shot % 2 )) || wait
done
