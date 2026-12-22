#!/usr/bin/env bash
# make apps: Dimble from our fork's qmachu branch, for https://github.com/fif7y/dimble/pull/230 (opening
# the panel spread the hidden icons over the bar when the clock is hidden). Once a release has it, the
# cask "fif7y/tap/dimble" goes back in conf/pkgs/homebrew.nix and this file goes.
# Without its update key Dimble turns its updater off, so it stays on this build.
# Needs Xcode, and xcodegen on PATH.
set -euo pipefail
conf="$(cd "$(dirname "$0")" && pwd)"
. "$conf/../shell/macapp.sh"
app=Dimble fork=Quentin-M branch=qmachu
repo="${DIMBLE_REPO:-https://github.com/Quentin-M/dimble}"
dst="${DIMBLE_APP:-/Applications/Dimble.app}"
cache="${DIMBLE_CACHE:-$HOME/Library/Caches/dimble-build}"

build() {
  cd "$work"
  # Its setting presets sit next to the real binary; through a nix profile's symlink it finds none and
  # the app is built without a framework search path.
  "$(readlink -f "$(command -v xcodegen)")" generate -q
  xcodebuild -project Pelmet.xcodeproj -scheme Pelmet -configuration Release -derivedDataPath "$cache/derived" \
    -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO build
  mkdir -p "$out"
  ditto "$cache/derived/Build/Products/Release/Dimble.app" "$out/Dimble.app"
  /usr/libexec/PlistBuddy -c 'Set :SUPublicEDKey ""' "$out/Dimble.app/Contents/Info.plist"
}

verify() {
  [[ -z $(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$out/Dimble.app/Contents/Info.plist") ]] \
    || { echo "dimble: build has an update key, it would update itself to upstream; not installing" >&2; exit 1; }
}

# The cask's copy goes without zap, which would take the settings and the icon layout with it.
before_swap() {
  if brew list --cask dimble >/dev/null 2>&1; then brew uninstall --cask dimble; fi
}

macapp_install
