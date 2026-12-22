#!/usr/bin/env bash
# muesli.sh against a scratch config, a copied script dir and stub osascript/open: no real app is touched.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/conf"
cp "$here/muesli.sh" "$tmp/conf/"
printf '#!/bin/bash\necho "osascript $*" >> "%s/calls"\necho false\n' "$tmp" > "$tmp/bin/osascript"
printf '#!/bin/bash\necho "open $*" >> "%s/calls"\n' "$tmp" > "$tmp/bin/open"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" MUESLI_CONFIG="$tmp/live/config.json"
sync() { : > "$tmp/calls"; "$tmp/conf/muesli.sh" "$@" > "$tmp/out" 2>&1 && echo 0 || echo $?; }

fail=0
check() { if [[ $1 == "$2" ]]; then echo "ok   $3"; else echo "FAIL $3: want [$1] got [$2]"; fail=1; fi; }

check 1 "$(sync restore)" "restore without a repo snapshot fails"
check "" "$(cat "$tmp/calls")" "restore without a repo snapshot leaves Muesli running"
check 0 "$(sync seed)" "seed without a repo snapshot is a no-op"
[[ -e $MUESLI_CONFIG ]] && check absent present "seed without a repo snapshot writes nothing" || check y y "seed without a repo snapshot writes nothing"

mkdir -p "$tmp/live"
cat > "$MUESLI_CONFIG" <<'JSON'
{"dictation_hotkey": {"keyCode": 63, "label": "Fn"}, "user_name": "Q", "openrouter_api_key": "k", "hf_token": "t", "custom_llm_headers": {"Authorization": "Bearer x"}, "launch_at_login": true}
JSON
check 0 "$(sync backup)" "backup succeeds"
check '{"dictation_hotkey":{"keyCode":63,"label":"Fn"},"launch_at_login":true}' "$(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), separators=(",", ":"), sort_keys=True))' "$tmp/conf/config.json")" "backup keeps settings, drops name and secrets"

rm "$MUESLI_CONFIG"
check 0 "$(sync seed)" "seed on a new Mac"
check "$(cat "$tmp/conf/config.json")" "$(cat "$MUESLI_CONFIG")" "seed copies the repo snapshot"
echo '{"dictation_hotkey": {"keyCode": 61, "label": "Right Option"}}' > "$MUESLI_CONFIG"
sync seed >/dev/null
check 61 "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dictation_hotkey"]["keyCode"])' "$MUESLI_CONFIG")" "seed leaves an existing config alone"

check 0 "$(sync restore)" "restore with a snapshot"
check "osascript -e quit app \"Muesli\";osascript -e application \"Muesli\" is running;open -a Muesli;" "$(tr '\n' ';' < "$tmp/calls")" "restore quits, waits, relaunches"
check "$(cat "$tmp/conf/config.json")" "$(cat "$MUESLI_CONFIG")" "restore copies the repo snapshot"
exit $fail
