#!/bin/zsh
# Gets the provisioning profiles that let the Mac apps use Sign in with Apple and puts them in signing/.
# Xcode issues them for a throwaway project carrying the apps' bundle ids; this Mac must be allowed
# to be registered on the developer account (it asks Apple to do so).
# Usage: DEVELOPMENT_TEAM=XXXXXXXXXX scripts/fetch-signing-profiles.sh
set -euo pipefail

if [[ -z "${DEVELOPMENT_TEAM:-}" ]]; then
  echo "error: DEVELOPMENT_TEAM is not set (the ten-character team id)." >&2
  exit 1
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Src" "$root/signing"
printf 'import AppKit\nNSApplication.shared.run()\n' > "$work/Src/main.swift"

target() {
  cat <<YAML
  $1:
    type: application
    platform: macOS
    sources: [Src]
    settings: {base: {PRODUCT_BUNDLE_IDENTIFIER: $2}}
    entitlements:
      path: $1.entitlements
      properties: {com.apple.developer.applesignin: [Default]}
YAML
}

{
  cat <<YAML
name: SigningProfiles
options:
  deploymentTarget: {macOS: "26.0"}
settings:
  base:
    DEVELOPMENT_TEAM: $DEVELOPMENT_TEAM
    CODE_SIGN_STYLE: Automatic
    SWIFT_VERSION: "5"
    ENABLE_HARDENED_RUNTIME: YES
    GENERATE_INFOPLIST_FILE: YES
targets:
YAML
  target RemoteHost "$(plutil -extract CFBundleIdentifier raw -o - "$root/scripts/Host-Info.plist")"
  target RemoteClient "$(plutil -extract CFBundleIdentifier raw -o - "$root/scripts/Client-Info.plist")"
} > "$work/project.yml"

cd "$work"
xcodegen generate > /dev/null
for app in RemoteHost RemoteClient; do
  xcodebuild -project SigningProfiles.xcodeproj -scheme "$app" -destination "platform=macOS" -derivedDataPath build \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > "$work/$app.log" 2>&1 \
    || { grep -E "error:" "$work/$app.log" >&2; exit 1; }
  cp "build/Build/Products/Debug/$app.app/Contents/embedded.provisionprofile" "$root/signing/$app.provisionprofile"
  echo "signing/$app.provisionprofile"
done
