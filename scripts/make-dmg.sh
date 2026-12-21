#!/bin/zsh
# Packs build/RemoteHost.app and build/RemoteClient.app into site/RemoteMac.dmg for download from the site.
#
# A disk image that opens on anyone's Mac has to be signed with a Developer ID certificate and notarised by Apple:
#   1. Create a "Developer ID Application" certificate (Xcode > Settings > Accounts > Manage Certificates).
#   2. Store notarisation credentials once: xcrun notarytool store-credentials remotemac
#   3. scripts/bundle.sh, then DEVELOPER_ID="Developer ID Application: Name (TEAMID)" scripts/make-dmg.sh
#
# The copies in the image are signed without the development profile, so they do not offer Sign in with Apple;
# signing in by e-mail works as usual.
#
# LOCAL_ONLY=1 skips signing and notarisation and only lays the image out, to look at it. Such an image opens
# only on Macs registered on the developer account, so it is written to build/ and never to site/.
set -euo pipefail
cd "$(dirname "$0")/.."

NOTARY_PROFILE="${NOTARY_PROFILE:-remotemac}"
for app in RemoteHost RemoteClient; do
  [[ -d "build/$app.app" ]] || { echo "error: build/$app.app is missing; run scripts/bundle.sh first." >&2; exit 1; }
done

if [[ -n "${LOCAL_ONLY:-}" ]]; then
  out="build/RemoteMac-local.dmg"
elif [[ -z "${DEVELOPER_ID:-}" ]]; then
  echo "error: DEVELOPER_ID is not set." >&2
  echo "It must name a Developer ID Application certificate: security find-identity -v -p codesigning" >&2
  echo "Without one the image would be refused on other people's Macs. LOCAL_ONLY=1 lays one out for a look." >&2
  exit 1
else
  out="site/RemoteMac.dmg"
fi

# dmgbuild lays the window out (picture, icon positions) without scripting Finder. It lives in its own environment
# under build/, made on first use.
venv="build/dmg-venv"
if [[ ! -x "$venv/bin/dmgbuild" ]]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install --quiet dmgbuild
fi

# In the image the apps carry the names people see everywhere else, so it is clear which one goes on which Mac.
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
typeset -A names=(RemoteHost "Remote Mac Sunucusu" RemoteClient "Remote Mac")
for app in RemoteHost RemoteClient; do
  target="$stage/${names[$app]}.app"
  cp -R "build/$app.app" "$target"
  if [[ -z "${LOCAL_ONLY:-}" ]]; then
    rm -f "$target/Contents/embedded.provisionprofile"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$target"
    codesign --verify --strict "$target"
  fi
done

rm -f "$out"
"$venv/bin/dmgbuild" -s scripts/dmg/settings.py -D stage="$stage" -D here="$PWD/scripts/dmg" "Remote Mac" "$out" >/dev/null

if [[ -z "${LOCAL_ONLY:-}" ]]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID" "$out"
  xcrun notarytool submit "$out" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$out"
  spctl --assess --type open --context context:primary-signature "$out"
fi
echo "built $out"
