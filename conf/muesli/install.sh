#!/usr/bin/env bash
# make apps: Muesli from the tip of STRML's fork. It runs outside nix, whose macOS builder is sandboxed:
# SwiftPM cannot sandbox its CoreML and Metal steps in there. An empty Sparkle feed keeps the app from
# updating itself to upstream. Needs Xcode, and cmake on PATH.
set -euo pipefail
conf="$(cd "$(dirname "$0")" && pwd)"
. "$conf/../shell/macapp.sh"
app=Muesli fork=STRML branch=main entitlements=scripts/MuesliLocalOnly.entitlements
repo="${MUESLI_REPO:-https://github.com/STRML/muesli}"
dst="${MUESLI_APP:-/Applications/Muesli.app}"
cache="${MUESLI_CACHE:-$HOME/Library/Caches/muesli-build}"

build() {
  cd "$work"
  MUESLI_SKIP_SIGN=1 MUESLI_BUILD_LOCALVQE=1 MUESLI_REQUIRE_LOCALVQE=1 \
    MUESLI_SPARKLE_FEED_URL= MUESLI_INSTALL_DIR="$out" LOCALVQE_REPO="$cache/LocalVQE" \
    scripts/build_native_app.sh release
}

# The SwiftPM layout the app needs at runtime: MLX kernels, and no Sparkle feed back to upstream.
verify() {
  [[ -f $out/Muesli.app/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib ]] \
    || { echo "muesli: build has no MLX default.metallib, not installing" >&2; exit 1; }
  [[ -z $(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$out/Muesli.app/Contents/Info.plist") ]] \
    || { echo "muesli: build has a Sparkle feed, it would update itself to upstream; not installing" >&2; exit 1; }
}

after_swap() { "$conf/../shell/appsync.py" sync muesli; }

macapp_install
