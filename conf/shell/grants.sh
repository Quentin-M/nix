#!/usr/bin/env bash
# Last part of make nix (make grants alone too): give our apps their privacy permissions up front. Hammerspoon does the clicking, so it is
# the one app to allow by hand (Accessibility). macOS still asks for Touch ID or the password.
# Microphone cannot be added from outside: Muesli is made to ask, and the prompt accepted.
#
# A grant belongs to the app's signature. The one it was made for is kept in ~/.local/state/grants, so a
# finished grant never opens System Settings again, and one made for another signature is made anew.
set -euo pipefail
exec </dev/null # hs reads a piped stdin to its end and would hang

GRANTS="
Accessibility|Alfred 5
Accessibility|BetterShot
Accessibility|Dimble
Accessibility|DockDoor Pro
Accessibility|Muesli
ScreenCapture|BetterShot
ScreenCapture|Dimble
ScreenCapture|DockDoor Pro
ListenEvent|Muesli
AllFiles|OpenDisk
Microphone|Muesli
"

here=$(cd "$(dirname "$0")" && pwd)
state=${XDG_STATE_HOME:-$HOME/.local/state}/grants
hs=/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs

lua() { "$hs" -t 10 -c "return dofile('$here/grants.lua')('$1', '${2:-}')" 2>/dev/null | tail -1; }

# wait_for <seconds> <wanted> <step> [app]
wait_for() {
  local end=$((SECONDS + $1))
  while ((SECONDS < end)); do
    [[ $(lua "$3" "${4:-}") == "$2" ]] && return
    sleep 0.5
  done
  return 1
}

signature() { /usr/bin/codesign -d -r- "/Applications/$1.app" 2>/dev/null | sed -n 's/^designated => //p'; }

show() {
  /usr/bin/open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_$1"
  sleep 3
}

grant() {
  local pane=$1 app=$2 file=$3
  local id
  id=$(/usr/bin/defaults read "/Applications/$app.app/Contents/Info" CFBundleIdentifier)
  [[ $pane == Microphone ]] || show "$pane"
  if [[ -s $file ]]; then # granted to another signature: macOS refuses it while the switch still shows on
    /usr/bin/tccutil reset "$([[ $pane == AllFiles ]] && echo SystemPolicyAllFiles || echo "$pane")" "$id" >/dev/null
    sleep 2
  fi
  if [[ $pane == Microphone ]]; then
    local try
    for ((try = 0; try < 20; try++)); do
      case $(lua microphone "$id") in
        granted) return ;;
        "no window" | closed) /usr/bin/open -a "$app" ;;
      esac
      sleep 1
      lua allow "$app" >/dev/null
      sleep 1
    done
    return 1
  fi
  case $(lua state "$app") in
    on) return ;;
    off) lua press "$app" >/dev/null ;;
    missing)
      [[ $(lua add) == ok ]] || return 1
      echo "grants: approve $pane for $app with Touch ID or your password"
      wait_for 90 open panel || return 1
      wait_for 10 ok select "$app" && wait_for 5 ok open || { lua cancel >/dev/null; return 1; }
      sleep 1
      [[ $(lua state "$app") != off ]] || lua press "$app" >/dev/null
      ;;
    *) return 1 ;;
  esac
  wait_for 90 on state "$app" || return 1
  # A running app sees Screen Recording only after a restart; launchd brings it back.
  [[ $pane != ScreenCapture ]] || /usr/bin/osascript -e "quit app \"$app\"" >/dev/null 2>&1 || true
}

todo=()
while IFS='|' read -r pane app; do
  [[ -n $pane && -d /Applications/$app.app ]] || continue
  file="$state/$pane.$app"
  [[ -s $file && $(<"$file") == "$(signature "$app")" ]] || todo+=("$pane|$app")
done <<<"$GRANTS"
[[ ${#todo[@]} -gt 0 ]] || exit 0

if [[ $("$hs" -t 5 -c 'return hs.accessibilityState()' 2>/dev/null | tail -1) != true ]]; then
  echo "grants: allow Hammerspoon under Privacy & Security → Accessibility, then run make grants" >&2
  exit 1
fi

mkdir -p "$state"
failed=0
for item in "${todo[@]}"; do
  pane=${item%%|*} app=${item#*|}
  if grant "$pane" "$app" "$state/$pane.$app"; then
    signature "$app" >"$state/$pane.$app"
    echo "grants: $app has $pane"
  else
    echo "grants: $app did not get $pane, run make grants to retry" >&2
    failed=1
  fi
done
/usr/bin/osascript -e 'quit app "System Settings"' >/dev/null 2>&1 || true
exit $failed
