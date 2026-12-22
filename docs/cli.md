# The `remote-mac` command

Share a Mac from a terminal: over SSH to a Mac mini with no screen attached, from a script, or because a terminal is
where you already are. Phones, iPads and other Macs connect to it exactly as they do when sharing is turned on in the
app.

## Install

With Homebrew:

```bash
brew install --cask selamet/tap/remote-mac
```

Homebrew asks once whether to trust the `selamet/tap` tap. `brew upgrade` brings later releases.

Without Homebrew:

```bash
curl -fsSL https://remotemac.selamet.dev/install.sh | sh
```

The script downloads the disk image and installs it only if Apple notarized it and Remote Mac's developer team
(`9RHWLJA274`) signed both the image and the app. It copies the app to `/Applications`, or to `~/Applications` when
`/Applications` is not writable. It links the command into `/usr/local/bin`, or `~/.local/bin` when that is not
writable. It asks for no password. Running it again updates the app. You can read
[the script](../site/install.sh) before you run it.

For zsh and bash the script also adds a marked block to `~/.zshrc` or `~/.bash_profile`. The block puts the command on
the PATH and turns on tab completion. Set `REMOTE_MAC_NO_MODIFY_RC=1` to leave those files alone.

Either way the command lives inside the app at `Remote Mac.app/Contents/MacOS/remote-mac`.

## Use

```bash
remote-mac
```

<p align="center">
  <img src="images/cli.svg" width="640" alt="The remote-mac view: QR code, link, session, trusted devices and a waiting request">
</p>

This opens a full-screen view. It starts the app in the background if the app isn't running and turns sharing on.
The view shows:

- the pairing QR code and link;
- the current session and the trusted devices;
- devices waiting for an answer, each with the four digits that both screens show.

| Key | Does |
|---|---|
| `a` / `d` | Allow or deny the device that has waited longest |
| `s` | Turn sharing off, or on again |
| `x` | End the current session |
| `n` | Make a new pairing key (press twice). Every device has to pair again |
| `p` | While permissions are missing: open their settings again. They also open by themselves the first time |
| `q` | Leave the view. Sharing stays on |

The same things work as separate commands, for scripts:

```bash
remote-mac start                 # turn sharing on
remote-mac stop                  # turn it off; nothing listens on the network afterwards
remote-mac status                # sharing, session, waiting devices
remote-mac devices               # trusted devices and their ids
remote-mac allow [id]            # let a waiting device in
remote-mac deny [id]
remote-mac forget "Ayşe's iPad"  # by name or by id
remote-mac disconnect
remote-mac new-key --yes
remote-mac permissions           # open the settings for missing permissions on this Mac's screen
remote-mac update                # install the newest version; --check only looks
remote-mac uninstall             # remove Remote Mac and everything it left; asks first
remote-mac link                  # the pairing link alone, to send in a message
remote-mac qr                    # the QR code alone
remote-mac open                  # the app's window
```

The link looks like `https://remotemac.selamet.dev/pair#n=…&a=…&k=…`. Chat apps show it as a link. It opens a page with
an Open in Remote Mac button, or the app itself on an iPhone or iPad whose Remote Mac knows the site. The key is after the `#`, which browsers never
send to a server. Pasting the whole link into either field of the Connect tab on a Mac fills both. The QR code carries
the same details as `remotemac://pair?…`.

`status`, `devices` and every command that changes something take `--json`. Exit codes:

| Code | Meaning |
|---|---|
| 0 | Done |
| 1 | The app refused, for example because no device was waiting |
| 2 | Wrong usage |
| 3 | The app is not running or not installed |

## Tab completion

Press Tab after `remote-mac` to see every command with what it does. After `forget`, Tab offers the names of your
trusted devices. After `allow` or `deny`, it offers the devices waiting for an answer. The names come from the running
app, so the list is always current.

Homebrew and the install script set this up. Otherwise load it yourself:

```bash
eval "$(remote-mac completion zsh)"      # in ~/.zshrc, after compinit
eval "$(remote-mac completion bash)"     # in ~/.bash_profile
remote-mac completion fish | source      # in ~/.config/fish/config.fish
```

The same files are in the app at `Remote Mac.app/Contents/Resources/completions`.

## What it can't do

- **Grant the permissions.** macOS ties Screen Recording and Accessibility to the signed app and accepts them only from
  someone at the Mac, in System Settings. Do this once, in person or over Screen Sharing. After that everything works
  over SSH. Until then the command says which permission is missing.
- **Share a Mac nobody is logged in to.** Screen capture runs inside a logged-in user's session. With automatic login
  turned on, a Mac mini comes back by itself after a power cut. "Start at login" in the app's settings keeps sharing
  on after that.
- **Show another Mac's screen in the terminal.** A terminal can't show video at a usable latency. Use the app's
  **Connect** tab for that.

## How it works

The command never captures the screen or sends input itself. Every macOS permission belongs to the signed app.

The command talks to the running app over a Unix socket at
`~/Library/Application Support/RemoteMac/control.sock`:

- Only its owner can open the socket: the file has mode `0600` and the folder `0700`. The app also checks the
  connecting process's user id.
- Each request and each reply is one line of JSON.
- A `watch` request keeps the connection open, and the app sends its state again after every change.

The socket offers nothing that the menu bar panel does not. The protocol is in
`Sources/RemoteControlCore/ControlProtocol.swift`.

If the app isn't running, the command starts it with `open -g` and `-background YES`, so the app opens without a
window. Sharing shows in the menu bar as usual. The app keeps running after the command exits.

## Update

```bash
remote-mac update           # install the newest version
remote-mac update --check   # only say whether there is one
```

It reads `https://remotemac.selamet.dev/version.json`. An install made with Homebrew is upgraded with
`brew upgrade --cask remote-mac`; any other runs the install script again, which checks the new image's
notarization and signature, quits the running app and starts it again, and leaves the shell's startup files alone.
The app looks for a new version when it starts and once a day after, and says so at the bottom of its window, in
`remote-mac status` and on the live screen. It sends nothing but the request for that file.

## Uninstall

```bash
remote-mac uninstall
```

It lists what it will remove and asks first; `--yes` skips the question. It quits the app, moves the app, its data
and caches to the Trash (through Finder when macOS keeps a terminal out of `/Applications`), removes the command link,
the settings, the keychain entries and the Screen Recording and Accessibility permissions, and takes the installer's
lines out of `~/.zshrc` or `~/.bash_profile`. An install made with Homebrew is handed to
`brew uninstall --cask remote-mac`. Devices that paired with this Mac have to pair again after a new install.
