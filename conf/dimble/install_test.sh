#!/usr/bin/env bash
# install.sh against a local git repo with stub xcodegen/xcodebuild/brew/codesign: what differs from
# Muesli's (conf/muesli/install_test.sh covers the shared steps). No real app, keychain or Xcode is touched.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
src="$tmp/upstream" log="$tmp/calls"
mkdir -p "$tmp/bin" "$tmp/real" "$tmp/apps/Dimble.app" "$tmp/conf/dimble" "$tmp/conf/shell" "$tmp/home"
git init -q -b qmachu "$src"
git -C "$src" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m one

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/$1"; chmod +x "$tmp/$1"; }
stub real/xcodegen 'echo "xcodegen $0" >> "'"$log"'"'
ln -s "$tmp/real/xcodegen" "$tmp/bin/xcodegen"
stub bin/xcodebuild 'while [[ $1 != -derivedDataPath ]]; do shift; done
c="$2/Build/Products/Release/Dimble.app/Contents"; mkdir -p "$c/MacOS"; cp /usr/bin/true "$c/MacOS/Dimble"; echo key > "$c/Info.plist"'
stub bin/PlistBuddy 'case $2 in *Set*SUPublicEDKey*) [[ -n ${KEEP_KEY:-} ]] || : > "$3" ;; *SUPublicEDKey*) cat "$3" ;; *) echo Dimble ;; esac'
stub bin/brew 'case $1 in list) [[ -f "'"$tmp"'/cask" ]] ;; *) echo "brew $*" >> "'"$log"'"; rm -f "'"$tmp"'/cask" ;; esac'
stub bin/security 'echo "  1) AAA \"Apple Development: Someone (X)\""'
stub bin/codesign 'echo "codesign $*" >> "'"$log"'"; [[ -z ${FAIL_SIGN:-} ]]'
stub bin/osascript 'r="'"$tmp"'/running"; case $* in *"is running"*) [[ -f $r ]] && echo true || echo false ;; *quit*) rm -f "$r" ;; esac'
stub bin/open 'echo "open $*" >> "'"$log"'"'
stub bin/launchctl 'true'
for f in dimble/install.sh shell/macapp.sh; do
  sed -e "s#/usr/libexec/PlistBuddy#$tmp/bin/PlistBuddy#; s#/usr/bin/open#$tmp/bin/open#" \
    -e "s#^export PATH=.*#export PATH=\"$tmp/bin:\$PATH\"#" "$here/../$f" > "$tmp/conf/$f"
done
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/state" DIMBLE_REPO="file://$src" DIMBLE_APP="$tmp/apps/Dimble.app" DIMBLE_CACHE="$tmp/cache"
run() { : > "$log"; bash "$tmp/conf/dimble/install.sh" > "$tmp/out" 2>&1 && echo 0 || echo $?; }

fail=0
check() { if [[ $1 == "$2" ]]; then echo "ok   $3"; else echo "FAIL $3: want [$1] got [$2]"; fail=1; fi; }

touch "$tmp/cask" "$tmp/running" "$DIMBLE_APP/old"
check 1 "$(KEEP_KEY=1 run)" "build that would update itself fails"
check 1 "$(FAIL_SIGN=1 run)" "signing failure fails"
[[ -f $DIMBLE_APP/old && -f $tmp/cask && -f $tmp/running ]] && check y y "failures keep the old app running, and its cask" || check y n "failures keep the old app running, and its cask"

check 0 "$(run)" "first install"
check "xcodegen $(readlink -f "$tmp/real/xcodegen")" "$(grep '^xcodegen' "$log")" "xcodegen runs by its real path"
check "brew uninstall --cask dimble" "$(grep '^brew' "$log")" "cask removed without zap"
check "" "$(cat "$DIMBLE_APP/Contents/Info.plist")" "installed app has no update key"
[[ ! -e $DIMBLE_APP/old ]] && check y y "old app replaced" || check y n "old app replaced"
check "open -a $DIMBLE_APP" "$(grep '^open' "$log")" "relaunched when it was running"
grep -q -- "--options runtime" "$log" && check y y "hardened runtime with an identity" || check y n "hardened runtime with an identity"

check 0 "$(run)" "second run"
check "" "$(cat "$log")" "unchanged fork: nothing to do"

stub bin/security 'echo "     0 valid identities found"'
check 0 "$(run)" "identity gone"
grep -q -- "--options runtime" "$log" && check n y "no hardened runtime when ad hoc" || check n n "no hardened runtime when ad hoc"
check "codesign" "$(grep -o "^codesign" "$log" | sort -u)" "still signed, ad hoc"
check "" "$(grep '^brew' "$log" || true)" "no cask, nothing to uninstall"
exit $fail
