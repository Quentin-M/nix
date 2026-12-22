#!/usr/bin/env bash
# Muesli config <-> repo, driven by appsync. Muesli rewrites config.json while running, so it is a
# copy: backup copies live -> repo, restore copies repo -> live. Backup drops the user name and any
# key, token or secret field; custom words, templates and provider URLs still land in the repo.
set -euo pipefail
live="${MUESLI_CONFIG:-$HOME/Library/Application Support/Muesli/config.json}"
repo="$(cd "$(dirname "$0")" && pwd)/config.json"

running() { [[ $(osascript -e 'application "Muesli" is running') == true ]]; }
need_repo() { [[ -f $repo ]] || { echo "muesli: no $repo yet; set Muesli up, then run appsync backup" >&2; exit 1; }; }

case "${1:-}" in
  backup)
    python3 -I - "$live" "$repo" <<'PY'
import json, re, sys
live, repo = sys.argv[1:]
cfg = json.load(open(live))
drop = re.compile(r"(^user_name$|api_key|token|secret|password|headers)", re.I)
kept = {k: v for k, v in cfg.items() if not drop.search(k)}
with open(repo, "w") as f:
    json.dump(kept, f, indent=2, sort_keys=True)
    f.write("\n")
PY
    echo "saved -> $repo"
    ;;
  restore)
    need_repo
    osascript -e 'quit app "Muesli"'
    while running; do sleep 0.2; done
    mkdir -p "$(dirname "$live")"
    cp "$repo" "$live"
    open -a Muesli
    echo "restored <- $repo"
    ;;
  seed)
    # make nix: only a Mac without a Muesli config gets the repo one.
    if [[ ! -f $live && -f $repo ]]; then
      mkdir -p "$(dirname "$live")"
      cp "$repo" "$live"
      chmod 600 "$live"
      echo "muesli: seeded from $repo"
    fi
    ;;
  *)
    echo "usage: muesli.sh backup|restore|seed" >&2
    exit 1
    ;;
esac
