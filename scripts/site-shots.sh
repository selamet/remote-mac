#!/bin/zsh
# Takes the pictures the site shows, in every language: the Mac app's two tabs and the iPad home screen.
# The Mac app runs in its demo mode, so no key, account or address of this Mac ends up in a picture.
#
#   scripts/bundle.sh && scripts/site-shots.sh            # Mac pictures only
#   SIMULATOR=<udid> scripts/site-shots.sh                # also the iPad, from a booted simulator
#                                                         # that has the app installed
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/RemoteMac.app
binary="$PWD/$app/Contents/MacOS/RemoteMac"
[[ -d $app ]] || { echo "error: $app is missing; run scripts/bundle.sh first." >&2; exit 1; }
command -v cwebp >/dev/null || { echo "error: cwebp is needed (brew install webp)." >&2; exit 1; }
if pgrep -f "$binary" >/dev/null; then
  echo "error: Remote Mac is running; quit it first so the demo copy is the one captured." >&2; exit 1
fi

languages=(en tr de es fr it pt-BR ru ja ko zh-Hans)
work="$(mktemp -d)"
trap 'pkill -f "$binary" 2>/dev/null; rm -rf "$work"' EXIT

mac_shot() {  # language tab name
  open -n "$app" --args -demo YES -language "$1" -tab "$2"
  sleep 5
  local pid id
  pid="$(pgrep -f "$binary" | head -1)"
  for id in $(swift scripts/window-id.swift "$pid"); do
    screencapture -x -o -l "$id" "$work/try.png"
    # The app also owns an empty helper window; the real one is far larger on disk.
    if [[ $(stat -f%z "$work/try.png") -gt 300000 ]]; then
      mkdir -p "site/shots/$1"
      cwebp -quiet -q 82 -resize 1600 0 "$work/try.png" -o "site/shots/$1/$3.webp"
    fi
  done
  pkill -f "$binary"; sleep 1
}

for language in $languages; do
  mac_shot "$language" share mac-share
  mac_shot "$language" connect mac-connect
  if [[ -n "${SIMULATOR:-}" ]]; then
    xcrun simctl terminate "$SIMULATOR" com.selametsamli.remotemac.ios 2>/dev/null || true
    xcrun simctl launch "$SIMULATOR" com.selametsamli.remotemac.ios -language "$language" >/dev/null
    sleep 9  # the opening animation has to finish
    xcrun simctl io "$SIMULATOR" screenshot "$work/ipad.png" 2>/dev/null
    cwebp -quiet -q 82 -resize 1000 0 "$work/ipad.png" -o "site/shots/$language/ipad-home.webp"
  fi
  echo "captured $language"
done
