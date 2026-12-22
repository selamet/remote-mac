#!/bin/sh
# Installs Remote Mac and its remote-mac command without Homebrew:
#
#   curl -fsSL https://remotemac.selamet.dev/install.sh | sh
#
# Downloads the signed, notarized disk image, checks that Apple accepted it and that it was signed by
# Remote Mac's developer team, copies the app to /Applications (or ~/Applications) and links the command
# onto the PATH. Asks for no password. Run it again to update.
#
# For zsh and bash it adds a marked block to ~/.zshrc or ~/.bash_profile that puts the command on the PATH and
# turns on its tab completion; fish picks up ~/.config/fish/completions by itself.
#
# Overrides: REMOTE_MAC_APP_DIR (where the app goes), REMOTE_MAC_BIN_DIR (where the command is linked),
# REMOTE_MAC_DMG (a disk image already on this Mac, checked the same way), REMOTE_MAC_NO_MODIFY_RC=1 (leave shell
# startup files alone).

# Everything is inside main, so a download cut short runs nothing.
main() {
  set -eu

  origin="https://remotemac.selamet.dev"
  team="9RHWLJA274"
  bundle_id="com.selametsamli.remotemac"

  say() { printf '%s\n' "$*"; }
  die() { printf 'remote-mac install: %s\n' "$*" >&2; exit 1; }

  [ "$(uname -s)" = "Darwin" ] || die "Remote Mac runs on macOS."
  major="$(sw_vers -productVersion | cut -d. -f1)"
  [ "$major" -ge 26 ] || die "Remote Mac needs macOS 26 or later; this Mac has $(sw_vers -productVersion)."

  work="$(mktemp -d)"
  mount="$work/mount"
  cleanup() {
    hdiutil detach -quiet "$mount" 2>/dev/null || true
    rm -rf "$work"
  }
  trap cleanup EXIT INT TERM

  if [ -n "${REMOTE_MAC_DMG:-}" ]; then
    dmg="$REMOTE_MAC_DMG"
  else
    dmg="$work/RemoteMac.dmg"
    say "Downloading Remote Mac…"
    curl -fL --progress-bar --proto '=https' --tlsv1.2 -o "$dmg" "$origin/RemoteMac.dmg" || die "The download failed."
  fi

  # The disk image must carry Apple's notarization and the team's signature; nothing else is opened.
  spctl --assess --type open --context context:primary-signature "$dmg" 2>/dev/null \
    || die "Apple did not accept this disk image; nothing was installed."
  signed_by() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
  [ "$(signed_by "$dmg")" = "$team" ] || die "The disk image is not signed by Remote Mac's developer; nothing was installed."

  mkdir -p "$mount"
  hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$mount" "$dmg" || die "The disk image could not be opened."
  source="$mount/Remote Mac.app"
  [ -d "$source" ] || die "The disk image has no Remote Mac.app."
  codesign --verify --deep --strict "$source" 2>/dev/null || die "The app's signature does not check out; nothing was installed."
  [ "$(signed_by "$source")" = "$team" ] || die "The app is not signed by Remote Mac's developer; nothing was installed."

  if [ -n "${REMOTE_MAC_APP_DIR:-}" ]; then
    app_dir="$REMOTE_MAC_APP_DIR"
  elif [ -w /Applications ]; then
    app_dir="/Applications"
  else
    app_dir="$HOME/Applications"
  fi
  mkdir -p "$app_dir"
  target="$app_dir/Remote Mac.app"

  # A running copy is asked to quit, so it is not replaced under its own feet; it is started again afterwards.
  was_running=""
  if pgrep -qf "$target/Contents/MacOS/RemoteMac"; then
    was_running="yes"
    say "Quitting the running Remote Mac to update it…"
    osascript -e "quit app id \"$bundle_id\"" >/dev/null 2>&1 || true
    i=0
    while pgrep -qf "$target/Contents/MacOS/RemoteMac" && [ "$i" -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
    pgrep -qf "$target/Contents/MacOS/RemoteMac" && die "Remote Mac did not quit; quit it and run this again."
  fi

  rm -rf "$target.installing"
  ditto "$source" "$target.installing"
  rm -rf "$target"
  mv "$target.installing" "$target"
  say "Installed $target"

  command="$target/Contents/MacOS/remote-mac"
  if [ -x "$command" ]; then
    if [ -n "${REMOTE_MAC_BIN_DIR:-}" ]; then
      bin_dir="$REMOTE_MAC_BIN_DIR"
    elif [ -w /usr/local/bin ]; then
      bin_dir="/usr/local/bin"
    else
      bin_dir="$HOME/.local/bin"
    fi
    mkdir -p "$bin_dir"
    ln -sf "$command" "$bin_dir/remote-mac"
    say "Linked $bin_dir/remote-mac"
    completions="$target/Contents/Resources/completions"
    marker="# Added by the Remote Mac installer"
    shell_name="$(basename "${SHELL:-}")"
    on_path=""
    case ":$PATH:" in *":$bin_dir:"*) on_path="yes" ;; esac

    if [ -d "$completions" ] && [ -d "$HOME/.config/fish" ]; then
      mkdir -p "$HOME/.config/fish/completions"
      cp "$completions/remote-mac.fish" "$HOME/.config/fish/completions/remote-mac.fish"
    fi

    case "$shell_name" in
      zsh) rc="$HOME/.zshrc" ;;
      bash) rc="$HOME/.bash_profile" ;;
      *) rc="" ;;
    esac
    if [ -n "$rc" ] && [ -z "${REMOTE_MAC_NO_MODIFY_RC:-}" ] && ! grep -qs "$marker" "$rc"; then
      {
        printf '\n%s\n' "$marker"
        [ -n "$on_path" ] || printf 'export PATH="%s:$PATH"\n' "$bin_dir"
        if [ "$shell_name" = "zsh" ]; then
          printf 'fpath=("%s" $fpath)\nautoload -Uz compinit && compinit -i\n' "$completions"
        else
          printf 'command -v remote-mac >/dev/null && eval "$(remote-mac completion bash)"\n'
        fi
      } >> "$rc"
      say "Added the command and its tab completion to $rc; open a new terminal to use them."
    elif [ -z "$on_path" ] && ! grep -qs "$marker" "${rc:-/nonexistent}"; then
      say ""
      say "$bin_dir is not on your PATH. Add it, for example:"
      say "  echo 'export PATH=\"$bin_dir:\$PATH\"' >> ~/.zprofile"
    fi
  else
    say "This release of the app has no remote-mac command yet."
  fi

  [ -n "$was_running" ] && open -g -b "$bundle_id" || true

  say ""
  say "Run remote-mac to share this Mac from a terminal, or open Remote Mac from Applications."
  say "The first time, macOS asks for Screen Recording and Accessibility in the app's window."
  say "To uninstall: rm -rf \"$target\", remove the remote-mac link and the block marked \"Added by the Remote Mac installer\"."
}

main "$@"
