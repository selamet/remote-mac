# Architecture

Remote Mac has three parts that run on devices, and two small servers that are optional for anyone on the same network.

```
  iPhone / iPad / Mac                                   Mac at home (sharing on)
 ┌────────────────────┐   same network: direct TCP+UDP  ┌───────────────────────┐
 │ RemoteClientCore   │ ◀──────────────────────────────▶│ RemoteHostCore        │
 │  transport, decode │                                 │  capture, encode,     │
 │  touch, keyboard   │      elsewhere: both go out     │  input, session server│
 └─────────┬──────────┘         to the relay            └──────────┬────────────┘
           │            ┌────────────────────────┐                 │
           └──────────▶ │ relay/ (TCP 47810,     │ ◀───────────────┘
                        │ UDP 47811): forwards   │
                        │ sealed bytes           │
                        └────────────────────────┘
           optional:    ┌────────────────────────┐
           both apps ──▶│ accounts/ (HTTPS):     │ lists your Macs, carries
                        │ email + device list    │ sealed connection requests
                        └────────────────────────┘
```

## Targets

| Target | Depends on | Job |
|---|---|---|
| `RemoteKit` | Foundation, CryptoKit, AVFoundation | The protocol: framing, control messages, media packets, encryption, pairing codes, relay and account clients, Opus audio, localization |
| `RemoteHostCore` | RemoteKit | Screen capture (ScreenCaptureKit), HEVC encoding (VideoToolbox), sound capture, input injection (CGEvent), clipboard, approvals, guest passes, the session server |
| `RemoteClientCore` | RemoteKit | The client transport, HEVC sample building and display, touch-to-mouse (`Trackpad`), keyboard composition, reconnection, presence checks |
| `RemoteUI` | RemoteKit | SwiftUI shared by both apps: account screens, pairing card and QR code, approval cards, device lists, theme |
| `RemoteMac` | all of the above | The Mac app: a menu bar item and one window with a **Connect** tab and a **Share this Mac** tab |
| `RemoteControlCore` | Foundation | The local control socket (protocol, server, client), the terminal QR code and screen |
| `remote-mac` | RemoteControlCore | The command: drives the running app over the control socket. See [cli.md](cli.md) |
| `ios/` | RemoteKit, RemoteClientCore, RemoteUI | The iPhone and iPad app |

The host and the client never import each other; everything they share is in `RemoteKit`. That is also what lets the
end-to-end tests run a real host and a real client against each other over loopback sockets.

## A session

1. **Finding the Mac.** A pairing code carries the Mac's Bonjour name, its last known address and the pairing key.
   `PresenceProbe` tries the Mac's own addresses and asks the relay at the same time, and reports `local`, `remote` or
   `offline`.
2. **Control connection (TCP).** Handshake, approval, then sealed control messages: keys and mouse buttons, the
   picture size and frame rate wanted, quality, displays, clipboard, open apps, the Mac's load, and keep-alives.
   Messages are length-prefixed (`MessageFramer`), big-endian (`Wire`).
3. **Media (UDP).** Each datagram holds one sealed packet: a kind byte (video, input, audio) and its body, kept under
   1200 bytes so it is never fragmented. Video frames are split across datagrams and reassembled on the client.
   Pointer movement and scrolling go here too, so a lost packet never holds up the next one.
4. **The picture.** ScreenCaptureKit captures the chosen display at the size the client asked for. VideoToolbox
   encodes it as HEVC in real time with no frame reordering; low-latency rate control below about 1920×1200, the
   regular real-time mode above it, where it encodes faster. Keyframes are sent only when the client asks, for
   example after a lost frame. The client hands the frames to `AVSampleBufferDisplayLayer` as they arrive.
5. **Sound.** 48 kHz stereo Opus in 20 ms packets, only while the client asks for it.
6. **Input.** The host turns keys, clicks and scrolls into `CGEvent`s. On iPhone and iPad touch works like a
   trackpad: a tap clicks, a drag moves, two fingers scroll, four-finger gestures open Mission Control and switch
   spaces.

One device is served at a time; a second one is told the Mac is busy.

## Through the relay

When the devices are on different networks both sides connect out to the relay:

- The Mac registers under an identifier derived from its pairing key and keeps the connection open.
- The client asks for the same identifier. The relay hands both a session token, and from then on forwards TCP bytes
  and UDP datagrams between them unchanged.
- Each side repeats a short registration datagram, so the relay knows where that side's UDP packets come from and
  where to send the other side's.

The relay holds no keys and no state beyond the open connections. See [security.md](security.md).

## The account service

Optional. Devices sign in with an emailed code or Sign in with Apple. The service keeps the list of a person's
devices, so the apps can show your Macs on all your devices, and it carries requests to connect: a device asks by
email, the Mac's owner answers in the Mac app, and the answer (the pairing code, sealed to the asking device) goes
back through the service. See [accounts/README.md](../accounts/README.md).

## The website

`site/` is plain HTML, CSS and a little JavaScript, built by `site/build.py` into one copy per language with
`hreflang` links, a sitemap and share pictures, and served by Caddy. Texts are in `site/i18n/<language>.json`.
