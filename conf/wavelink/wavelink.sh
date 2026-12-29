#!/usr/bin/env bash
# Wave Link extras; appsync carries its config.
set -euo pipefail

case "${1:-}" in
  plugins)
    # The Marketplace needs a login and has no public links, so a Mac that has a plugin leaves a copy on our
    # server and one that lacks it takes that copy. Never in git: they are licensed downloads.
    store="${WAVELINK_STORE:?set it to an rsync destination, host:folder}"
    dir="$HOME/Library/Audio/Plug-Ins/Components"
    copy() { /usr/bin/rsync -a --timeout=60 -e '/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=5' "$@"; }
    mkdir -p "$dir"
    shopt -s nullglob
    have=() missing=()
    for c in MONOCORE ElgatoNoiseRemoval ElgatoCompressor ElgatoEq ElgatoDeEsser; do
      found=("$dir/$c"*.component)
      if [[ ${#found[@]} -gt 0 ]]; then have+=("${found[@]}"); else missing+=("$c"); fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
      # Only what is missing: --ignore-existing never touches a plugin this Mac already has.
      copy --ignore-existing "$store/" "$dir/" 2>/dev/null \
        || echo "Wave Link: no plugin copy at $store (server unreachable, or no Mac has saved one yet)"
      for c in "${missing[@]}"; do
        found=("$dir/$c"*.component)
        if [[ ${#found[@]} -gt 0 ]]; then echo "Wave Link: installed $c"; else echo "Wave Link: $c is missing, install it from Marketplace on one Mac"; fi
      done
    fi
    if [[ ${#have[@]} -gt 0 ]]; then
      copy "${have[@]}" "$store/" 2>/dev/null || echo "Wave Link: plugins not saved to $store, it is unreachable"
    fi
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
