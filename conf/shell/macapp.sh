# Sourced by the installers `make apps` runs: an app built from the tip of a fork's branch, signed with
# this Mac's code-signing identity and swapped into /Applications, only when the fork's files or the
# identity changed. The checkout stays in the cache, so an update recompiles what changed.
# A stable identity keeps the app's permissions across rebuilds; with none, the app is signed ad hoc
# and asks again each update.
# The installer sets app, repo, branch, fork, dst, cache and defines
#   build        checkout in $work -> $out/$app.app, output to the log
#   verify       optional: refuses a build that must not be installed
#   before_swap  optional: the new app is signed, the old one closed and still in place
#   after_swap   optional: the new app is in place, not launched yet
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

macapp_install() {
  name="$(tr '[:upper:]' '[:lower:]' <<<"$app")"
  state="${XDG_STATE_HOME:-$HOME/.local/state}/$name/installed"
  log="$cache/build.log" work="$cache/src" out="$cache/out"

  # The branch is force-pushed: take its tip as is, never merge.
  if [[ ! -d $work/.git ]]; then
    rm -rf "$work"
    git init -q "$work"
  fi
  git -C "$work" fetch -q --depth 1 "$repo" "$branch"
  git -C "$work" -c advice.detachedHead=false checkout -q --force --detach FETCH_HEAD
  rev="$(git -C "$work" rev-parse HEAD)"

  # -v still lists a revoked certificate, tagged CSSMERR_TP_CERT_REVOKED.
  identities="$(security find-identity -v -p codesigning | grep -v CSSMERR_ || true)"
  local kind line=
  for kind in '"Developer ID Application: ' '"Apple Development: ' '"'; do
    line="$(grep -m1 -F "$kind" <<<"$identities" || true)"
    [[ -z $line ]] || break
  done
  # By fingerprint: a renewed certificate keeps its name.
  identity=- signer="ad hoc"
  if [[ -n $line ]]; then
    identity="$(awk '{print $2}' <<<"$line")"
    signer="$(awk -F'"' '{print $2}' <<<"$line")"
  else
    echo "$name: no code-signing identity in the keychain, signing ad hoc (permissions reset on each update)" >&2
  fi

  # The files, not the commit: a rebase of the fork that changes no file is not an update.
  want="$(git -C "$work" rev-parse "HEAD^{tree}") $identity"
  if [[ -d $dst && -f $state && $(<"$state") == "$want" ]]; then
    echo "$name: $fork ${rev:0:7} is installed, nothing to do"
    return
  fi

  rm -rf "$out"
  echo "$name: building $fork ${rev:0:7}, log: $log"
  if ! (build) >"$log" 2>&1; then
    tail -20 "$log" >&2
    echo "$name: build failed, see $log" >&2
    exit 1
  fi
  if declare -F verify >/dev/null; then verify; fi

  new="$dst.new"
  rm -rf "$new"
  ditto "$out/$app.app" "$new"
  main="$new/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$new/Contents/Info.plist")"
  # Inside out: find -depth lists nested code before the bundle that seals it.
  find "$new/Contents" -depth ! -type l \( -name '*.dylib' -o -name '*.so' -o -name '*.framework' -o -name '*.xpc' -o -name '*.app' -o -name '*.appex' -o -type f -perm -u+x \) |
    while read -r p; do
      [[ $p == "$main" ]] && continue
      [[ -f $p && $p != *.dylib && $p != *.so ]] && ! file -b "$p" | grep -q Mach-O && continue
      sign "$p"
    done
  sign ${entitlements:+--entitlements "$work/$entitlements"} "$new"
  codesign --verify --deep --strict "$new"

  # launchd restarts the app the moment it quits: unload its agent until the swap is done.
  agent="org.nix-community.home.keep-$app"
  plist="$HOME/Library/LaunchAgents/$agent.plist"
  if [[ -f $plist ]]; then
    launchctl bootout --wait "gui/$UID/$agent" 2>/dev/null || true
    trap 'launchctl bootstrap "gui/$UID" "$plist"' EXIT
  fi
  was_running=false
  if running; then
    was_running=true
    osascript -e "quit app \"$app\""
    while running; do sleep 0.2; done
  fi

  if declare -F before_swap >/dev/null; then before_swap; fi

  rm -rf "$dst"
  mv "$new" "$dst"
  if declare -F after_swap >/dev/null; then after_swap; fi
  rm -rf "$out"
  mkdir -p "$(dirname "$state")"
  echo "$want" >"$state"
  echo "$name: installed $fork ${rev:0:7}, signed by $signer"
  if $was_running; then /usr/bin/open -a "$dst"; fi
}

running() { [[ $(osascript -e "application \"$app\" is running") == true ]]; }

# The hardened runtime only loads frameworks signed by the app's own team, and ad hoc has none.
sign() {
  local runtime=(--options runtime)
  [[ $identity != - || -n ${entitlements:-} ]] || runtime=()
  codesign --force ${runtime[@]+"${runtime[@]}"} --timestamp=none --sign "$identity" "$@"
}
