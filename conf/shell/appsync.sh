#!/usr/bin/env bash
# App settings <-> repo, for every app the repo carries settings for.
#   backup   live -> repo: DockDoor, BetterShot, Wave Link and Muesli copy; Alfred already writes into the repo
#   restore  repo -> live: each app quits, takes the repo settings, relaunches
#   seed     make nix: a new Mac takes the repo settings once; later runs leave live settings alone
# Apps not installed are skipped; one failing app does not stop the others.
set -euo pipefail
# make nix runs this with only nix tools on PATH; the app scripts need plutil, defaults, osascript.
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin"
conf="${APPSYNC_CONF:-$(cd "$(dirname "$0")/.." && pwd)}"
apps="${APPSYNC_APPS:-/Applications}"

rc=0
sync() { # sync <app> <command...>
  local app=$1 agent="org.nix-community.home.keep-${1// /-}"
  local plist="$HOME/Library/LaunchAgents/$agent.plist"
  shift
  if [[ ! -d "$apps/$app.app" ]]; then
    echo "$app: not installed, skipped"
    return
  fi
  # launchd restarts the app the moment it quits: unload its agent while the settings change.
  [[ ${*: -1} == backup || ! -f $plist ]] || launchctl bootout --wait "gui/$UID/$agent" 2>/dev/null || true
  if ! "$@"; then
    echo "$app: ${*: -1} failed" >&2
    rc=1
  fi
  [[ ${*: -1} == backup || ! -f $plist ]] || launchctl bootstrap "gui/$UID" "$plist" || rc=1
}
plist() { python3 -I "$conf/shell/plistsync.py" "$@"; }

case "${1:-}" in
  backup | restore | seed)
    sync "DockDoor Pro" plist dockdoor "$1"
    sync "Elgato Wave Link" "$conf/wavelink/wavelink.sh" "$1"
    sync "BetterShot" plist bettershot "$1"
    sync "Muesli" "$conf/muesli/muesli.sh" "$1"
    if [[ $1 == backup ]]; then
      echo "alfred: writes into $conf/alfred live, nothing to copy"
      git -C "$conf" status --short -- dockdoor wavelink bettershot muesli alfred 2>/dev/null || true
    else
      sync "Alfred 5" "$conf/alfred/alfred.sh" "$1"
    fi
    ;;
  *)
    echo "usage: appsync backup|restore|seed" >&2
    exit 1
    ;;
esac
exit $rc
