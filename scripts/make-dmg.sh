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

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
for app in RemoteHost RemoteClient; do
  cp -R "build/$app.app" "$stage/$app.app"
  if [[ -z "${LOCAL_ONLY:-}" ]]; then
    rm -f "$stage/$app.app/Contents/embedded.provisionprofile"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$stage/$app.app"
    codesign --verify --strict "$stage/$app.app"
  fi
done
ln -s /Applications "$stage/Applications"

rm -f "$out"
hdiutil create -quiet -volname "Remote Mac" -srcfolder "$stage" -fs HFS+ -format UDZO "$out"

if [[ -z "${LOCAL_ONLY:-}" ]]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID" "$out"
  xcrun notarytool submit "$out" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$out"
  spctl --assess --type open --context context:primary-signature "$out"
fi
echo "built $out"
