#!/bin/zsh
# Renders background.html into background.tiff (normal and Retina in one file) with headless Chrome.
# Only needed after editing background.html; the rendered file is committed.
set -euo pipefail
cd "$(dirname "$0")"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
for scale in 1 2; do
  "$chrome" --headless --disable-gpu --hide-scrollbars --window-size=720,500 --force-device-scale-factor=$scale \
    --virtual-time-budget=6000 --screenshot="$tmp/bg$scale.png" "file://$PWD/background.html" >/dev/null 2>&1
done
tiffutil -cathidpicheck "$tmp/bg1.png" "$tmp/bg2.png" -out background.tiff >/dev/null
cp "$tmp/bg2.png" "${1:-/dev/null}" 2>/dev/null || true
echo "rendered scripts/dmg/background.tiff"
