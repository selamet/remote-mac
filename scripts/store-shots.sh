#!/bin/zsh
# Takes the App Store pictures in every language, from simulators at the sizes the store asks for
# (iPhone 6.9" and iPad 13"). The app runs in its debug-only demo mode, so nothing real is shown.
#
#   PHONE=<udid> PAD=<udid> scripts/store-shots.sh home      # simulators held upright
#   PHONE=<udid> PAD=<udid> scripts/store-shots.sh session   # simulators turned on their side first
#
# simctl cannot turn a simulator, so the two passes are run apart. Both simulators must be booted and
# have a Debug build of the app installed. Pictures land in store/screenshots/<locale>/.
set -euo pipefail
cd "$(dirname "$0")/.."

pass="${1:?home or session}"
: "${PHONE:?udid of an iPhone 6.9\" simulator}" "${PAD:?udid of an iPad 13\" simulator}"
bundle=com.selametsamli.remotemac.ios
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# App language → the store's name for it.
typeset -A locale=(en en-US tr tr de de-DE es es-ES fr fr-FR it it pt-BR pt-BR ru ru ja ja ko ko zh-Hans zh-Hans)

if [[ $pass == session ]]; then
  # The stand-in for the Mac's screen, drawn at each device's own shape.
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
    --window-size=1434,660 --screenshot="$work/phone.png" "file://$PWD/store/demo/desktop.html" 2>/dev/null
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
    --window-size=1376,1032 --screenshot="$work/pad.png" "file://$PWD/store/demo/desktop.html" 2>/dev/null
fi

shot() {  # device kind language name args...
  local device="$1" kind="$2" language="$3" name="$4"; shift 4
  xcrun simctl terminate "$device" $bundle 2>/dev/null || true
  xcrun simctl launch "$device" $bundle -language "$language" "$@" >/dev/null
  sleep "${WAIT:-9}"  # the opening animation has to finish
  local out="store/screenshots/${locale[$language]}"
  mkdir -p "$out"
  xcrun simctl io "$device" screenshot --type=png "$out/$kind-$name.png" 2>/dev/null
}

for device in "$PHONE" "$PAD"; do
  xcrun simctl status_bar "$device" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
done

for language in ${(k)locale}; do
  if [[ $pass == home ]]; then
    shot "$PHONE" iphone "$language" 1-home -demo home
    shot "$PAD" ipad "$language" 1-home -demo home
  else
    WAIT=4 shot "$PHONE" iphone "$language" 2-session -demo session -demoPicture "$work/phone.png"
    WAIT=4 shot "$PAD" ipad "$language" 2-session -demo session -demoPicture "$work/pad.png"
    WAIT=5 shot "$PAD" ipad "$language" 3-keys -demo keys -demoPicture "$work/pad.png"
  fi
  echo "captured $language"
done
