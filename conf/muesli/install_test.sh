#!/usr/bin/env bash
# install.sh against a local git repo whose build script stages a fake app, and stub
# security/codesign/osascript/open: checkout, build env, identity discovery, inside-out signing, skip
# when unchanged, build failure. No real app, keychain or Xcode is touched.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
src="$tmp/upstream"
mkdir -p "$tmp/bin" "$src/scripts" "$tmp/apps" "$tmp/conf/muesli" "$tmp/conf/shell"
touch "$src/scripts/MuesliLocalOnly.entitlements"
cat > "$src/scripts/build_native_app.sh" <<'EOF'
#!/bin/bash
[[ -n ${FAIL_BUILD:-} ]] && { echo "boom"; exit 3; }
env | grep -E '^(MUESLI_|LOCALVQE_REPO)' | grep -v -E '^MUESLI_(APP|CACHE|REPO)=' | sort > "$CALLS.env"
echo "build $1" >> "$CALLS"
c="$MUESLI_INSTALL_DIR/Muesli.app/Contents"
mkdir -p "$c/MacOS" "$c/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS" "$c/Resources/Fonts.bundle" "$c/Resources/mlx-swift_Cmlx.bundle/Contents/Resources"
[[ -n ${NO_METALLIB:-} ]] || touch "$c/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
for f in MacOS/Muesli MacOS/muesli-cli Frameworks/Sparkle.framework/Versions/B/Autoupdate Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer; do cp /usr/bin/true "$c/$f"; done
touch "$c/Frameworks/libggml.dylib" "$c/Resources/Fonts.bundle/a.ttf"
echo '#!/bin/sh' > "$c/Resources/helper.sh" && chmod +x "$c/Resources/helper.sh"
printf '<plist><dict><key>CFBundleExecutable</key><string>Muesli</string></dict></plist>' > "$c/Info.plist"
EOF
chmod +x "$src/scripts/build_native_app.sh"
up() { git -C "$src" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
git init -q -b main "$src"
up add -A && up commit -qm one
printf '#!/bin/bash\necho "$*" >> "%s/seeds"; ls -d "%s/apps/Muesli.app" >/dev/null\n' "$tmp" "$tmp" > "$tmp/conf/shell/appsync.py" && chmod +x "$tmp/conf/shell/appsync.py"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
stub security 'cat "'"$tmp"'/identities"'
stub codesign 'echo "codesign $*" >> "'"$tmp"'/calls"'
stub osascript 'r="'"$tmp"'/running"; if [[ $* == *"is running"* ]]; then [[ -f $r ]] && echo true || echo false; elif [[ $* == *quit* ]]; then rm -f "$r"; fi'
stub open 'echo "open $*" >> "'"$tmp"'/calls"'
stub PlistBuddy '[[ $2 == *SUFeedURL* ]] && echo "${FEED:-}" || echo Muesli'
stub launchctl 'echo "$1" >> "'"$tmp"'/ctl"'
export HOME="$tmp/home"
mkdir -p "$HOME/Library/LaunchAgents" && touch "$HOME/Library/LaunchAgents/org.nix-community.home.keep-Muesli.plist"
# macapp.sh puts /usr/bin first on PATH; route the stubbed tools by absolute path instead.
for f in muesli/install.sh shell/macapp.sh; do
  sed -e "s#/usr/libexec/PlistBuddy#$tmp/bin/PlistBuddy#; s#/usr/bin/open#$tmp/bin/open#" \
    -e "s#^export PATH=.*#export PATH=\"$tmp/bin:\$PATH\"#" "$here/../$f" > "$tmp/conf/$f"
done
export MUESLI_REPO="file://$src" MUESLI_APP="$tmp/apps/Muesli.app" MUESLI_CACHE="$tmp/cache" XDG_STATE_HOME="$tmp/state" CALLS="$tmp/calls"
mkdir -p "$tmp/cache/src" && touch "$tmp/cache/src/not-a-checkout"
run() { : > "$tmp/calls"; : > "$tmp/ctl"; bash "$tmp/conf/muesli/install.sh" > "$tmp/out" 2>&1 && echo 0 || echo $?; }
signed() { awk '/--sign/ {print $NF}' "$tmp/calls" | sed "s#$MUESLI_APP.new/Contents/##; s#$MUESLI_APP.new#APP#" | tr '\n' ';'; }

fail=0
check() { if [[ $1 == "$2" ]]; then echo "ok   $3"; else echo "FAIL $3: want [$1] got [$2]"; fail=1; fi; }

cat > "$tmp/identities" <<'EOF'
  1) AAA "Apple Development: Someone (X)"
  2) BBB "Developer ID Application: Someone (Y)"
     2 valid identities found
EOF
check 0 "$(run)" "first install"
check "build release" "$(grep '^build' "$tmp/calls")" "runs the fork's release build"
check "LOCALVQE_REPO=$tmp/cache/LocalVQE;MUESLI_BUILD_LOCALVQE=1;MUESLI_INSTALL_DIR=$tmp/cache/out;MUESLI_REQUIRE_LOCALVQE=1;MUESLI_SKIP_SIGN=1;MUESLI_SPARKLE_FEED_URL=;" \
  "$(tr '\n' ';' < "$tmp/calls.env")" "builds unsigned, with LocalVQE, without a Sparkle feed"
check BBB "$(sed -n '/^codesign/{s/.*--sign \(.*\) \/.*/\1/p;q;}' "$tmp/calls")" "prefers Developer ID over Apple Development"
order="$(signed)"
check "Frameworks/Sparkle.framework;Frameworks/Sparkle.framework/Versions/B/Autoupdate;Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc;Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer;Frameworks/libggml.dylib;MacOS/muesli-cli;APP;" \
  "$(tr ';' '\n' <<<"$order" | grep -v '^APP$' | grep . | sort | tr '\n' ';')APP;" "signs every nested Mach-O and bundle, skips scripts and resource bundles"
[[ $order == *"Installer.xpc/Contents/MacOS/Installer;"*"Installer.xpc;"*"Sparkle.framework;"* && $order == *";APP;" ]] && check y y "inside out, app last" || check y n "inside out, app last: $order"
grep -q -- "--entitlements $tmp/cache/src/scripts/MuesliLocalOnly.entitlements" "$tmp/calls" && check y y "app gets the local-only entitlements" || check y n "app gets the local-only entitlements"
[[ -d $MUESLI_APP && ! -e $MUESLI_APP.new && ! -e $tmp/cache/out ]] && check y y "swapped into place, staging removed" || check y n "swapped into place, staging removed"
check "" "$(grep '^open' "$tmp/calls" || true)" "not relaunched when it was not running"
check "sync muesli" "$(cat "$tmp/seeds")" "syncs the repo settings before the first launch"
[[ ! -e $tmp/cache/src/not-a-checkout ]] && check y y "replaces a cache that is not a checkout" || check y n "replaces a cache that is not a checkout"

check 0 "$(run)" "second run"
check "" "$(cat "$tmp/calls")" "unchanged fork and identity: nothing to do"

sed -i.bak s/BBB/CCC/ "$tmp/identities"
check 0 "$(run)" "renewed certificate, same name"
grep -q -- "--sign CCC " "$tmp/calls" && check y y "signs again with the renewed certificate" || check y n "signs again with the renewed certificate"

touch "$tmp/cache/src/scripts/compiled.o"
before="$(stat -f %Fm "$tmp/cache/src/scripts/build_native_app.sh" 2>/dev/null || stat -c %.Y "$tmp/cache/src/scripts/build_native_app.sh")"
echo two > "$src/new.txt" && up add -A && up commit -q --amend -m rewritten
check 0 "$(run)" "force-pushed fork"
check "build release;two" "$(grep '^build' "$tmp/calls");$(cat "$tmp/cache/src/new.txt")" "builds the rewritten tip"
after="$(stat -f %Fm "$tmp/cache/src/scripts/build_native_app.sh" 2>/dev/null || stat -c %.Y "$tmp/cache/src/scripts/build_native_app.sh")"
check "$before" "$after" "unchanged sources keep their mtime"
[[ -f $tmp/cache/src/scripts/compiled.o ]] && check y y "build products survive the update" || check y n "build products survive the update"

up commit -q --amend -m "same files"
check 0 "$(run)" "rewritten commit, same files"
check "" "$(cat "$tmp/calls")" "same files under a new commit: nothing to do"

touch "$tmp/running"
echo three > "$src/new.txt" && up commit -qam three
check 1 "$(FAIL_BUILD=1 run)" "build failure fails"
grep -q "boom" "$tmp/out" && check y y "build failure shows the log tail" || check y n "build failure shows the log tail"
[[ -d $MUESLI_APP && -f $tmp/running ]] && check y y "build failure keeps the old app running" || check y n "build failure keeps the old app running"

check 1 "$(NO_METALLIB=1 run)" "build without MLX kernels fails"
grep -q "no MLX default.metallib" "$tmp/out" && check y y "says the metallib is missing" || check y n "says the metallib is missing"
check 1 "$(FEED=https://example.org/appcast.xml run)" "build with a Sparkle feed fails"
[[ -d $MUESLI_APP && -f $tmp/running ]] && check y y "rejected builds leave the old app running" || check y n "rejected builds leave the old app running"

printf '     0 valid identities found\n' > "$tmp/identities"
check 0 "$(run)" "identity gone"
grep -q -- "--sign - " "$tmp/calls" && check y y "falls back to ad hoc" || check y n "falls back to ad hoc"
grep -q "signing ad hoc" "$tmp/out" && check y y "says it signed ad hoc" || check y n "says it signed ad hoc"
check "open -a $MUESLI_APP" "$(grep '^open' "$tmp/calls")" "relaunched when it was running"
exit $fail
