#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Installs Porthole for Mac: downloads the disk image, checks it, copies the app. Never uses sudo.
# Read it first, or set PORTHOLE_APPS to install somewhere other than /Applications.
set -eu

VERSION=0.3.4
SHA256=6c9df3ffa92988964702e41491eaa7b8a4bebc629a83622f288aa12052ac1bdd
URL="https://github.com/h4ux/porthole/releases/download/v$VERSION/Porthole-$VERSION.dmg"
REQUIREMENT='identifier "app.porthole.mac" and anchor apple generic and notarized'

tmp='' mounted='' staged='' old=''
say() { printf '%s\n' "$*"; }
fail() { printf 'Porthole was not installed: %s\n' "$*" >&2; exit 1; }

cleanup() {
  # A half-finished swap puts the previous version back.
  if [ -n "$old" ] && [ -e "$old" ] && [ ! -e "$dest" ]; then mv "$old" "$dest"; fi
  [ -z "$staged" ] || rm -rf "$staged"
  [ -z "$mounted" ] || hdiutil detach -quiet "$tmp/mnt" 2>/dev/null || hdiutil detach -quiet -force "$tmp/mnt" 2>/dev/null || return 0
  [ -z "$tmp" ] || rm -rf "$tmp"
}

# Everything is in a function so that a download cut short runs nothing.
main() {
  [ "$(uname -s)" = Darwin ] || fail "it only runs on a Mac."
  [ "$(id -u)" != 0 ] || fail "run this as yourself, without sudo."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "it needs macOS 14 or later."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || fail "it needs a Mac with Apple silicon."

  apps=${PORTHOLE_APPS:-/Applications}
  if [ ! -w "$apps" ]; then
    [ -z "${PORTHOLE_APPS:-}" ] || fail "can't write to $apps."
    apps="$HOME/Applications"
    mkdir -p "$apps"
  fi
  dest="$apps/Porthole.app"

  if [ -e "$dest" ] || [ -L "$dest" ]; then
    id=$(plutil -extract CFBundleIdentifier raw -o - "$dest/Contents/Info.plist" 2>/dev/null || true)
    [ "$id" = app.porthole.mac ] || fail "$dest is a different app, such as the App Store version. Quit it, move it to the Trash, then run this again."
  fi
  if pgrep -xq Porthole; then fail "Porthole is running. Quit it from its menu, then run this again."; fi

  tmp=$(mktemp -d)
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM

  say "Downloading Porthole $VERSION..."
  curl -fL --proto '=https' --proto-redir '=https' --progress-bar -o "$tmp/Porthole.dmg" "$URL" || fail "the download failed."
  [ "$(shasum -a 256 "$tmp/Porthole.dmg" | cut -d' ' -f1)" = "$SHA256" ] || fail "the download doesn't match its checksum."

  mkdir "$tmp/mnt"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$tmp/mnt" "$tmp/Porthole.dmg" </dev/null || fail "the disk image didn't open."
  mounted=1
  app="$tmp/mnt/Porthole.app"
  [ -d "$app" ] || fail "the app is missing from the disk image."

  staged="$apps/.Porthole-install-$$.app"
  ditto "$app" "$staged" || fail "couldn't copy it to $apps."
  # Check the copy that will run, not just the image.
  codesign --verify --deep --strict -R="$REQUIREMENT" "$staged" 2>/dev/null || fail "its signature or notarization isn't valid."
  spctl --assess --type execute "$staged" 2>/dev/null || fail "macOS doesn't accept it on this Mac."

  if [ -e "$dest" ]; then
    old="$tmp/previous.app"
    mv "$dest" "$old" || fail "couldn't replace $dest."
  fi
  mv "$staged" "$dest" || fail "couldn't move it into $apps."
  staged=''

  say "Installed Porthole $VERSION in $apps."
  say "Open it with:  open \"$dest\""
  say "It lives in the menu bar and will ask for two permissions."
}

main "$@"
