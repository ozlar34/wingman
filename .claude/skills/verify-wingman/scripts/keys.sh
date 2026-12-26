#!/usr/bin/env bash
# keys.sh RUN_DIR NAME "keys" "expected views" : restart the app, press the keys, compare the view after each key, save log + picture.
# Example: keys.sh "$RUN_DIR" ask-1 "hotkey,esc,hotkey" "brief,idle,ask"
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; new_evidence "$2.log"
"$HERE/app.sh" "$RUN" start --demo-keys "$3" || exit 1
N="$(awk -F, '{print NF}' <<<"$3")"; for _ in $(seq $((N * 2 + 8))); do [ "$(grep -c '^key ' "$RUN/app.log")" -ge "$N" ] && break; sleep 1; done
case "$3" in *ask=*) sleep 9;; *) sleep 1;; esac       # time for the answer
GOT="$(sed -nE 's/^key .*: ([^:]*)$/\1/p' "$RUN/app.log" | paste -sd, -)"; { echo "keys: $3"; echo "expected: $4"; echo "got: $GOT"; cat "$RUN/app.log"; } > "$RUN/evidence/$2.log"
[ "$GOT" = "$4" ] || { "$HERE/shot.sh" "$RUN" "$2"; echo "FAIL expected $4, got $GOT"; exit 1; }
# "idle" as the last view: the window itself must be gone. Any other view: there must be a picture.
if [ "${4##*,}" = idle ]; then "$HERE/shot.sh" "$RUN" --check 2>/dev/null; c=$?; [ $c = 1 ] || { echo "FAIL the panel should be hidden (check: $c)"; exit 1; }; echo "PASS views: $GOT; panel is hidden"
else "$HERE/shot.sh" "$RUN" "$2" || { echo "FAIL no picture"; exit 1; }; echo "PASS views: $GOT; now read the picture"; fi
