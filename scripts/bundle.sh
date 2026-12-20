#!/bin/zsh
# Builds release binaries and assembles signed build/RemoteHost.app and build/RemoteClient.app.
# Usage: SIGN_IDENTITY="Apple Development: Name (TEAMID)" scripts/bundle.sh
set -euo pipefail

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  echo "error: SIGN_IDENTITY is not set." >&2
  echo "Pick one from: security find-identity -v -p codesigning" >&2
  echo "The permissions macOS grants (Screen Recording, Accessibility) are tied to the signature," >&2
  echo "so an unsigned build would lose them on every rebuild." >&2
  exit 1
fi

cd "$(dirname "$0")/.."
swift build -c release
BIN="$(swift build -c release --show-bin-path)"

bundle() {
  local exe="$1" plist="$2"
  local app="build/$exe.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$BIN/$exe" "$app/Contents/MacOS/$exe"
  cp "scripts/$plist" "$app/Contents/Info.plist"
  cp scripts/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
  codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$app"
  codesign --verify --strict "$app"
  echo "built $app"
}

bundle RemoteHost Host-Info.plist
bundle RemoteClient Client-Info.plist
