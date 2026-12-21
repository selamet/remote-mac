# Remote Mac for iPhone and iPad

The iPhone and iPad client for Remote Mac: scan the QR code the Mac shows, watch its screen and use it by touch.

The protocol, the client transport and the shared UI kit are the Swift package at the root of this repository; `project.yml` points at it with `path: ..`.

Build:

```bash
cd ios
xcodegen generate
open RemoteMac.xcodeproj
```

Touch works like a mouse with its button held: a tap clicks, a drag drags, two fingers scroll.
