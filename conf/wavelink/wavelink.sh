#!/usr/bin/env bash
# Wave Link extras; appsync carries its config.
set -euo pipefail

case "${1:-}" in
  plugins)
    # The Marketplace needs a login and has no public links, so a Mac that has a plugin packs it into the
    # private q repo and one that lacks it unpacks that copy. One archive per plugin, named after its version.
    q="$(cd "$(dirname "$0")" && pwd -P)/../../../.."
    [[ -d $q/settings ]] || { echo "wavelink: warning: no $q/settings, plugins live in the private q repo; nothing synced" >&2; exit 0; }
    store="$q/settings/wavelink/plugins"
    dir="$HOME/Library/Audio/Plug-Ins/Components"
    mkdir -p "$dir" "$store"
    shopt -s nullglob
    for c in MONOCORE ElgatoNoiseRemoval ElgatoCompressor ElgatoEq ElgatoDeEsser; do
      found=("$dir/$c"*.component) saved=("$store/$c"*.tar.xz)
      if [[ ${#found[@]} -eq 0 ]]; then
        if [[ ${#saved[@]} -eq 0 ]]; then
          echo "Wave Link: $c is missing, install it from Marketplace on one Mac"
        else
          /usr/bin/tar -C "$dir" -xf "${saved[0]}"
          echo "Wave Link: installed $c"
        fi
        continue
      fi
      # Newest installed bundle, saved when the repo has nothing as new.
      comp="$(printf '%s\n' "${found[@]}" | sort -V | tail -1)"
      version="$(/usr/bin/plutil -extract CFBundleVersion raw "$comp/Contents/Info.plist")"
      if [[ ${#saved[@]} -gt 0 ]]; then
        stored="${saved[0]##*@}"
        stored="${stored%.tar.xz}"
        [[ $(printf '%s\n%s\n' "$stored" "$version" | sort -V | tail -1) != "$stored" ]] || continue
      fi
      archive="$store/${comp##*/}@$version.tar.xz"
      /usr/bin/tar -C "$dir" -cJf "$archive.tmp" "${comp##*/}"
      mv "$archive.tmp" "$archive"
      for old in ${saved[@]+"${saved[@]}"}; do [[ $old == "$archive" ]] || rm "$old"; done
      echo "Wave Link: saved $c $version to the repo"
    done
    ;;
  level)
    # Break-glass for the main-output mix level: Wave Link's UI has no slider for it.
    rpc() {
      (jq -nc --arg m "$1" --argjson p "${2:-null}" '{jsonrpc:"2.0",id:1,method:$m} + if $p then {params:$p} else {} end'
       sleep 0.5) | websocat -t --origin streamdeck:// ws://127.0.0.1:1884 | jq -c .result
    }
    mix="$(rpc getOutputDevices | jq -r '.mainOutput as $m | .outputDevices[]
      | select(.id == $m.outputDeviceId) | .outputs[] | select(.id == $m.outputId) | .mixId')"
    [[ -n "$mix" ]] || { echo "wavelink: no mix on the main output (is Wave Link running?)" >&2; exit 1; }
    if [[ -n "${2:-}" ]]; then
      jq -en --argjson l "$2" '$l >= 0 and $l <= 1' >/dev/null 2>&1 \
        || { echo "wavelink: level must be 0..1, got '$2'" >&2; exit 1; }
      rpc setMix "$(jq -nc --arg id "$mix" --argjson l "$2" '{id:$id, level:$l, isMuted:false}')" >/dev/null
    fi
    rpc getMixes | jq -r --arg id "$mix" '.mixes[] | select(.id == $id) | "\(.name) \(.level * 100 | round)%\(if .isMuted then " muted" else "" end)"'
    ;;
  *)
    echo "usage: wavelink.sh plugins|level [0..1]" >&2
    exit 1
    ;;
esac
