#!/bin/zsh
# Builds the release binary and assembles the signed build/RemoteMac.app.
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
  # The texts in every language the app speaks.
  cp -R Localization/*.lproj "$app/Contents/Resources/"
  # The remote-mac command lives next to the app's own executable; Homebrew links it onto the PATH.
  cp "$BIN/remote-mac" "$app/Contents/MacOS/remote-mac"
  # Tab completion for its shells, written by the command itself; Homebrew and install.sh put them in place.
  mkdir -p "$app/Contents/Resources/completions"
  "$BIN/remote-mac" completion zsh > "$app/Contents/Resources/completions/_remote-mac"
  "$BIN/remote-mac" completion bash > "$app/Contents/Resources/completions/remote-mac.bash"
  "$BIN/remote-mac" completion fish > "$app/Contents/Resources/completions/remote-mac.fish"
  codesign --force --options runtime --timestamp=none --identifier com.selametsamli.remotemac.cli --sign "$SIGN_IDENTITY" "$app/Contents/MacOS/remote-mac"
  # Sign in with Apple needs a profile that grants it. With one in signing/ (scripts/fetch-signing-profiles.sh gets them) the app
  # is signed with that capability; without one it is signed as before and does not offer the button.
  local profile="signing/$exe.provisionprofile"
  if [[ -f "$profile" ]]; then
    local decoded entitlements team bundle
    decoded="$(mktemp)"; entitlements="$(mktemp)"
    security cms -D -i "$profile" -o "$decoded" 2>/dev/null
    team="$(plutil -extract TeamIdentifier.0 raw -o - "$decoded")"
    bundle="$(plutil -extract CFBundleIdentifier raw -o - "scripts/$plist")"
    if [[ "$(plutil -extract Entitlements.com\\.apple\\.application-identifier raw -o - "$decoded")" != "$team.$bundle" ]]; then
      echo "error: $profile is not for $bundle" >&2
      exit 1
    fi
    cp "$profile" "$app/Contents/embedded.provisionprofile"
    cat > "$entitlements" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.application-identifier</key><string>$team.$bundle</string>
  <key>com.apple.developer.team-identifier</key><string>$team</string>
  <key>com.apple.developer.applesignin</key><array><string>Default</string></array>
</dict></plist>
PLIST
    codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --sign "$SIGN_IDENTITY" "$app"
    rm -f "$decoded" "$entitlements"
    echo "signed $exe with Sign in with Apple"
  else
    codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$app"
  fi
  codesign --verify --strict "$app"
  echo "built $app"
}

bundle RemoteMac Info.plist
