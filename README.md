<p align="center">
  <img src="site/apple-touch-icon.png" width="96" height="96" alt="Remote Mac icon">
</p>

<h1 align="center">Remote Mac</h1>

<p align="center">
  Your Mac, with you everywhere.<br>
  Use the Mac at home from an iPhone, an iPad or another Mac: low latency, end-to-end encrypted, no account required.
</p>

<p align="center">
  <a href="https://remotemac.selamet.dev">Website</a> ·
  <a href="docs/architecture.md">Architecture</a> ·
  <a href="docs/security.md">Security model</a> ·
  <a href="docs/building.md">Building</a> ·
  <a href="docs/self-hosting.md">Self-hosting</a>
</p>

<p align="center">
  <img src="site/shots/en/mac-share.webp" width="720" alt="The Mac app's sharing tab with its QR code">
</p>

## What it does

Turn on sharing on the Mac you leave at home, scan its QR code once with your phone, tablet or laptop, and from then on
that device can see and use the Mac from anywhere.

- **Fast.** The screen is captured with ScreenCaptureKit and encoded with the hardware HEVC encoder, tuned for
  interactive use (no frame reordering, keyframes only on request). Video, sound and input travel as UDP datagrams.
- **Private.** Every session is encrypted end to end with a key that only your devices have. The relay that connects
  you across networks passes sealed bytes it cannot read.
- **Yours.** No account is needed: pairing is a QR code or a link. An optional account only lists your own Macs on
  your devices, and the Mac still asks before a new device gets in.
- **Built for touch.** On iPhone and iPad touch works like a trackpad, with a keyboard bar for the keys a touch
  keyboard lacks, Mission Control gestures and a picture that slides above the keyboard.
- **Eleven languages:** English, Turkish, German, Spanish, French, Italian, Portuguese (Brazil), Russian, Japanese,
  Korean and Simplified Chinese.

## Get it

Requires macOS 26 and iOS / iPadOS 26.

### Mac

Download the signed and notarized disk image from **[remotemac.selamet.dev](https://remotemac.selamet.dev)**.
One app does both jobs: it shares this Mac and connects to other Macs.

### Mac, from a terminal

With Homebrew:

```bash
brew install --cask selamet/tap/remote-mac
```

Without Homebrew:

```bash
curl -fsSL https://remotemac.selamet.dev/install.sh | sh
```

The script installs only an image that Apple notarized and that carries the project's signature, and it asks for no
password. Then share the Mac straight from the terminal, over SSH too:

```bash
remote-mac
```

<p align="center">
  <img src="docs/images/cli.svg" width="640" alt="remote-mac in a terminal: the pairing QR code, the link to send, the current session and a device asking to connect">
</p>

The pairing QR code shows up in the terminal, and you answer devices that ask to connect with a single key. Tab
completes commands and device names in zsh, bash and fish. `remote-mac update` installs a new version and `remote-mac uninstall` removes it all again. See
[docs/cli.md](docs/cli.md).

### iPhone and iPad

[Remote Mac: Desktop Access](https://apps.apple.com/app/id6850436465) on the App Store.

### From source

See [docs/building.md](docs/building.md).

## Repository

| Path | What it is |
|---|---|
| `Sources/RemoteKit` | Wire format, encryption, pairing codes, relay and account clients: shared by every app |
| `Sources/RemoteHostCore` | The sharing side: screen capture, HEVC encoding, sound, input injection, the session server |
| `Sources/RemoteClientCore` | The connecting side: transport, video decoding, touch and keyboard input |
| `Sources/RemoteUI` | SwiftUI pieces both apps use: account, pairing card, approvals, theme |
| `Sources/RemoteMac` | The Mac app |
| `Sources/RemoteMacCLI` | The `remote-mac` command, shipped inside the Mac app |
| `Sources/RemoteControlCore` | The local control socket between the command and the app, and the terminal screen |
| `ios/` | The iPhone and iPad app (XcodeGen project using the package at the root) |
| `relay/` | The relay server that joins two devices on different networks (Python, no dependencies) |
| `accounts/` | The optional account service (Python, SQLite, no dependencies) |
| `site/` | The website, built into static pages in eleven languages |
| `Localization/` | The texts of every language, shared by the Mac and iOS apps |
| `Tests/` | Unit tests for each target and end-to-end tests over real sockets |
| `store/` | App Store texts and the screenshot script |

## Development

```bash
swift test                                   # protocol, crypto, host, client, UI models, end to end
cd relay && python3 -m unittest test_relay   # the relay
cd accounts && python3 -m unittest test_accounts
cd site && python3 -m unittest test_build
```

See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request, and [SECURITY.md](SECURITY.md) to report a
vulnerability.

## License

[MIT](LICENSE)
