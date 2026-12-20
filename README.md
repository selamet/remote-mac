# Remote Mac for iPhone

The iPhone client for [Remote Mac](https://github.com/selamet/remote-mac): scan the QR code the Mac shows, watch its screen and use it by touch.

The protocol, the client transport and the shared UI kit come from the main repository as a Swift package. Check both out side by side:

```
projects/
  remote-mac/        # main repository
  remote-mac-ios/    # this one
```

Build:

```bash
xcodegen generate
open RemoteMac.xcodeproj
```

Touch works like a mouse with its button held: a tap clicks, a drag drags, two fingers scroll.
