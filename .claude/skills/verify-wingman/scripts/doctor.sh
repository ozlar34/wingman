#!/usr/bin/env bash
# doctor.sh RUN_DIR : read-only. Is this run worth driving?
. "$(dirname "$0")/lib.sh"; use_run "$1"; bad=0
t() { local m; if m="$("${@:2}" 2>&1)"; then echo "ok   $1"; else echo "FAIL $1${m:+: ${m:0:300}}"; bad=1; fi; }
data() { curl -s -m 5 "http://127.0.0.1:$PORT/health" | python3 -c 'import json,sys; h=json.load(sys.stdin); n=len(json.load(open(sys.argv[1]))); s=h["sources"]
if h["errors"] or h["items"]<=n or set(s)!={"fixtures","wingman_live"}: sys.exit(json.dumps(h))' "$RUN/demo-pack/items.json"; }
same() { local n; n="$(fingerprint)"; [ "$n" = "$(cat "$RUN/fingerprint")" ] || { echo "clean up and launch again to test the new code"; return 1; }; }
nomic() { ps -Eww -o command= -p "$(cat "$RUN/app.pid")" | grep -q 'WINGMAN_NO_LISTEN=1'; }
port_ours && P=1 || P=0
t "service runs and port $PORT is its own" port_ours
if [ $P = 1 ]; then t "fictional demo data is loaded, no errors" data; fi
t "app runs from this run" app_alive
t "never-listen switch is set" nomic
t "code is the same as at launch" same
t "claude is logged in (needed for answers)" claude auth status
"$HERE/shot.sh" "$RUN" --check >/dev/null 2>&1; case $? in 0) echo "info panel is on screen";; 1) echo "info panel is hidden (normal when no view is open)";; *) echo "FAIL panel window"; bad=1;; esac
if orca computer list-windows --app "pid:$(cat "$RUN/app.pid" 2>/dev/null)" >/dev/null 2>&1; then echo "info screen looks unlocked: mouse clicks may work"; else echo "info no mouse clicks (screen locked): use --demo-keys and the service"; fi
exit $bad
