# Building from source

## Requirements

- macOS 26 and Xcode 26 (Swift 6.2)
- For the iOS app: [XcodeGen](https://github.com/yonaskolb/xcodegen) (`brew install xcodegen`)
- For the servers: Python 3 (the containers use 3.13) or Docker

## Tests

```bash
swift test                                        # everything in the Swift package
swift test --filter LocalizationTables            # just the translation tables
cd relay && python3 -m unittest test_relay
cd accounts && python3 -m unittest test_accounts
cd site && python3 -m unittest test_build
```

`Tests/EndToEndTests/LiveAccountTests.swift` runs only when `ACCOUNTS_TEST_URL` and `ACCOUNTS_TEST_LOG` point at a
running account service; it is skipped otherwise.

## The Mac app

macOS ties the Screen Recording and Accessibility permissions to the app's code signature, so the app must be signed,
even for your own use; otherwise it loses those permissions on every rebuild.

```bash
security find-identity -v -p codesigning           # pick an identity
SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/bundle.sh
open build/RemoteMac.app
```

`scripts/bundle.sh` builds the release binaries and assembles `build/RemoteMac.app` with its icon, every language and
the `remote-mac` command in `Contents/MacOS`, signed on its own first.
Sign in with Apple needs a provisioning profile for the bundle identifier in `signing/RemoteMac.provisionprofile`;
without one the app is built without that button and everything else works. If you build under your own Apple
developer team, change the bundle identifier in `scripts/Info.plist` first.

On first launch macOS asks for Screen Recording (to send the picture) and Accessibility (to move the pointer and type).
Both are needed only on the Mac that is shared.

### A disk image for others

To hand the app to other people it must be signed with a Developer ID certificate and notarized:

```bash
xcrun notarytool store-credentials remotemac         # once; another name works with NOTARY_PROFILE=<name>
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" scripts/make-dmg.sh
```

This writes `site/RemoteMac.dmg`, stapled and ready to download. The site build publishes it twice: as
`RemoteMac.dmg` for the download button and the install script, and as `RemoteMac-<version>.dmg` for the Homebrew cask.
After a release, `scripts/update-tap.sh` points the cask in `selamet/homebrew-tap` at the new version and its checksum.

## The iPhone and iPad app

```bash
cd ios
xcodegen generate
open RemoteMac.xcodeproj
```

Set your own team and bundle identifier in `ios/project.yml` (`DEVELOPMENT_TEAM`, `bundleIdPrefix`) before running on
a device. The app links the Swift package at the root of the repository.

## The servers and the website

See [self-hosting.md](self-hosting.md) for the relay and the account service, and `site/build.py` for the website:

```bash
python3 site/build.py              # writes site/public/
python3 scripts/site-og.py         # redraws the share pictures (needs Google Chrome)
```
