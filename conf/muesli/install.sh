#!/usr/bin/env bash
# make apps: build Muesli from the tip of STRML's fork, sign it with this Mac's code-signing identity
# and swap it into /Applications. Runs only when the fork or the identity changed. It runs outside
# nix, whose macOS builder is sandboxed: SwiftPM cannot sandbox its CoreML and Metal steps in there.
# The checkout stays in the cache, so an update recompiles what changed.
# A stable identity keeps the mic, accessibility and input monitoring grants across rebuilds; with
# none, the app is signed ad hoc and asks again each update. An empty Sparkle feed keeps the app from
# updating itself to upstream. Needs Xcode, and cmake on PATH.
set -euo pipefail
conf="$(cd "$(dirname "$0")" && pwd)"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
repo="${MUESLI_REPO:-https://github.com/STRML/muesli}"
dst="${MUESLI_APP:-/Applications/Muesli.app}"
cache="${MUESLI_CACHE:-$HOME/Library/Caches/muesli-build}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/muesli/installed"
log="$cache/build.log"
work="$cache/src" out="$cache/out"

# The fork's main is force-pushed: take its tip as is, never merge.
if [[ ! -d $work/.git ]]; then
  rm -rf "$work"
  git init -q "$work"
fi
git -C "$work" fetch -q --depth 1 "$repo" main
git -C "$work" -c advice.detachedHead=false checkout -q --force --detach FETCH_HEAD
rev="$(git -C "$work" rev-parse HEAD)"

identities="$(security find-identity -v -p codesigning)"
identity="$(awk -F'"' '/"Developer ID Application: /{print $2; exit}' <<<"$identities")"
[[ -n $identity ]] || identity="$(awk -F'"' '/"Apple Development: /{print $2; exit}' <<<"$identities")"
[[ -n $identity ]] || identity="$(awk -F'"' '/"/{print $2; exit}' <<<"$identities")"
[[ -n $identity ]] || {
  identity=-
  echo "muesli: no code-signing identity in the keychain, signing ad hoc (permissions reset on each update)" >&2
}

want="$rev $identity"
if [[ -d $dst && -f $state && $(<"$state") == "$want" ]]; then
  echo "muesli: STRML ${rev:0:7} is installed, nothing to do"
  exit 0
fi

rm -rf "$out"
echo "muesli: building STRML ${rev:0:7}, log: $log"
if ! (cd "$work" && MUESLI_SKIP_SIGN=1 MUESLI_BUILD_LOCALVQE=1 MUESLI_REQUIRE_LOCALVQE=1 \
  MUESLI_SPARKLE_FEED_URL= MUESLI_INSTALL_DIR="$out" LOCALVQE_REPO="$cache/LocalVQE" \
  scripts/build_native_app.sh release) >"$log" 2>&1; then
  tail -20 "$log" >&2
  echo "muesli: build failed, see $log" >&2
  exit 1
fi
# The SwiftPM layout the app needs at runtime: MLX kernels, and no Sparkle feed back to upstream.
[[ -f $out/Muesli.app/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib ]] \
  || { echo "muesli: build has no MLX default.metallib, not installing" >&2; exit 1; }
[[ -z $(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$out/Muesli.app/Contents/Info.plist") ]] \
  || { echo "muesli: build has a Sparkle feed, it would update itself to upstream; not installing" >&2; exit 1; }

# launchd restarts the app the moment it quits: unload its agent until the swap is done.
agent=org.nix-community.home.keep-Muesli
plist="$HOME/Library/LaunchAgents/$agent.plist"
if [[ -f $plist ]]; then
  launchctl bootout --wait "gui/$UID/$agent" 2>/dev/null || true
  trap 'launchctl bootstrap "gui/$UID" "$plist"' EXIT
fi
running() { [[ $(osascript -e 'application "Muesli" is running') == true ]]; }
was_running=false
if running; then
  was_running=true
  osascript -e 'quit app "Muesli"'
  while running; do sleep 0.2; done
fi

new="$dst.new"
rm -rf "$new"
ditto "$out/Muesli.app" "$new"
sign() { codesign --force --options runtime --timestamp=none --sign "$identity" "$@"; }
main="$new/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$new/Contents/Info.plist")"
# Inside out: find -depth lists nested code before the bundle that seals it.
find "$new/Contents" -depth ! -type l \( -name '*.dylib' -o -name '*.so' -o -name '*.framework' -o -name '*.xpc' -o -name '*.app' -o -name '*.appex' -o -type f -perm -u+x \) |
  while read -r p; do
    [[ $p == "$main" ]] && continue
    [[ -f $p && $p != *.dylib && $p != *.so ]] && ! file -b "$p" | grep -q Mach-O && continue
    sign "$p"
  done
sign --entitlements "$work/scripts/MuesliLocalOnly.entitlements" "$new"
codesign --verify --deep --strict "$new"
"$conf/muesli.sh" seed

rm -rf "$dst"
mv "$new" "$dst"
rm -rf "$out"
mkdir -p "$(dirname "$state")"
echo "$want" >"$state"
echo "muesli: installed STRML ${rev:0:7}, signed by $identity"
$was_running && /usr/bin/open -a "$dst"
exit 0
