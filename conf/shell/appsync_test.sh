#!/usr/bin/env bash
# appsync.sh against stub app scripts and a fake /Applications: dispatch, skips, failure isolation.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/conf/shell" "$tmp/conf/wavelink" "$tmp/conf/muesli" "$tmp/conf/alfred" "$tmp/apps/DockDoor Pro.app" "$tmp/apps/BetterShot.app" "$tmp/apps/Alfred 5.app"
for s in wavelink/wavelink.sh muesli/muesli.sh alfred/alfred.sh; do
  printf '#!/bin/bash\necho "%s $1" >> "%s/calls"\n' "${s%%/*}" "$tmp" > "$tmp/conf/$s"
done
mkdir -p "$tmp/bin" "$tmp/home/Library/LaunchAgents"
printf '#!/bin/bash\nlast="${@: -1}"\necho "$1 ${last##*/}" >> "%s/ctl"\n' "$tmp" > "$tmp/bin/launchctl"
chmod +x "$tmp/bin/launchctl"
touch "$tmp/home/Library/LaunchAgents/org.nix-community.home.keep-DockDoor-Pro.plist"
export HOME="$tmp/home" PATH="$tmp/bin:$PATH"
chmod +x "$tmp/conf/"*/*.sh
# plistsync stub: logs "<app> <cmd>"; exits $FAIL_<app> when set.
stub() {
  cat > "$tmp/conf/shell/plistsync.py" <<EOF
import os, sys
open("$tmp/calls", "a").write(" ".join(sys.argv[1:]) + "\n")
sys.exit(int(os.environ.get("FAIL_" + sys.argv[1], 0)))
EOF
}
stub
export APPSYNC_CONF="$tmp/conf" APPSYNC_APPS="$tmp/apps"

fail=0
check() { if [[ $1 == "$2" ]]; then echo "ok   $3"; else echo "FAIL $3: want [$1] got [$2]"; fail=1; fi; }
run() { : > "$tmp/calls"; : > "$tmp/ctl"; "$here/appsync.sh" "$@" > "$tmp/out" 2>&1 && echo 0 || echo $?; }
calls() { tr '\n' ';' < "$tmp/calls"; }

export FAIL_dockdoor=3
check 1 "$(run backup)" "backup: a failing app makes the run fail"
check "dockdoor backup;bettershot backup;" "$(calls)" "backup: Wave Link skipped (not installed), Alfred has no copy step"
grep -q "Elgato Wave Link: not installed, skipped" "$tmp/out" && check y y "backup: skip reported" || check y n "backup: skip reported"
grep -q "DockDoor Pro: backup failed" "$tmp/out" && check y y "backup: failure reported" || check y n "backup: failure reported"
check "" "$(cat "$tmp/ctl")" "backup: launchd agents left alone"

mkdir -p "$tmp/apps/Elgato Wave Link.app" "$tmp/apps/Muesli.app"
check 1 "$(run restore)" "restore: failure still fails the run"
check "dockdoor restore;wavelink restore;bettershot restore;muesli restore;alfred restore;" "$(calls)" "restore: keeps going after DockDoor fails"
check "bootout org.nix-community.home.keep-DockDoor-Pro;bootstrap org.nix-community.home.keep-DockDoor-Pro.plist;" "$(tr '\n' ';' < "$tmp/ctl")" "restore: agent unloaded, loaded again after a failure, apps without one untouched"

unset FAIL_dockdoor
check 0 "$(run seed)" "seed: all apps succeed"
check "dockdoor seed;wavelink seed;bettershot seed;muesli seed;alfred seed;" "$(calls)" "seed: every installed app"

# make nix runs this through the appsync wrapper: nix tools and python3, no /usr/bin, so no plutil,
# defaults or osascript.
printf '#!/bin/bash\ncommand -v plutil >/dev/null || exit 9\necho "alfred $1" >> "%s/calls"\n' "$tmp" > "$tmp/conf/alfred/alfred.sh"
: > "$tmp/calls"
check 0 "$(PATH="$tmp/bin:$(dirname "$(command -v bash)"):$(dirname "$(command -v python3)")" "$here/appsync.sh" seed >/dev/null 2>&1 && echo 0 || echo $?)" "seed: macOS tools found without /usr/bin on PATH"
check "alfred seed" "$(grep alfred "$tmp/calls")" "seed: Alfred reached under the activation PATH"

check 1 "$(run nope)" "unknown command"
exit $fail
