#!/bin/zsh
# Points the Homebrew cask in selamet/homebrew-tap at the version in scripts/Info.plist and at the checksum of
# site/RemoteMac.dmg. Run after make-dmg.sh and after the site with that image is live.
# Usage: scripts/update-tap.sh
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(plutil -extract CFBundleShortVersionString raw -o - scripts/Info.plist)"
dmg="site/RemoteMac.dmg"
[[ -f "$dmg" ]] || { echo "error: $dmg is missing; run scripts/make-dmg.sh first" >&2; exit 1; }
sha="$(shasum -a 256 "$dmg" | cut -d' ' -f1)"

# The cask downloads the versioned copy; it has to be the same file.
live="$(curl -fsSL "https://remotemac.selamet.dev/RemoteMac-$version.dmg" | shasum -a 256 | cut -d' ' -f1)"
[[ "$live" == "$sha" ]] || { echo "error: the site does not serve this image as RemoteMac-$version.dmg yet" >&2; exit 1; }

tap="$(mktemp -d)"
trap 'rm -rf "$tap"' EXIT
git clone --quiet git@github.com:selamet/homebrew-tap.git "$tap"
cask="$tap/Casks/remote-mac.rb"
sed -i '' -E "s/^  version \".*\"/  version \"$version\"/; s/^  sha256 \".*\"/  sha256 \"$sha\"/" "$cask"
if git -C "$tap" diff --quiet; then
  echo "the cask already points at $version"
  exit 0
fi
git -C "$tap" commit --quiet -am "remote-mac $version"
git -C "$tap" push --quiet
echo "cask updated to $version ($sha)"
