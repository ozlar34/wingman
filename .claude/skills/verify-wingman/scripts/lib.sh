# Shared by all scripts (source it). Paths are absolute, ports are checked, processes are stopped only after an identity check.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"; ROOT="$(cd "$HERE/../../../.." && pwd -P)"; RUNS="$ROOT/.scratch/verify"
die() { echo "$2" >&2; exit "$1"; }
check_port() { [[ "$1" =~ ^[1-9][0-9]{3,4}$ ]] && [ "$1" -le 65535 ] || die 2 "bad port: $1"; case "$1" in 8787|8788) die 2 "$1 is a real Wingman service: pick another port";; esac; }
# use_run DIR : sets RUN and PORT. Only a folder that launch.sh made, directly under .scratch/verify of this checkout.
use_run() {
  RUN="$(cd "${1:?RUN_DIR missing}" 2>/dev/null && pwd -P)" || die 2 "no such run: $1"
  [ "$(dirname "$RUN")" = "$RUNS" ] && [ -f "$RUN/.wingman-verify" ] || die 2 "not a run of this checkout: $RUN"
  PORT="$(cat "$RUN/port")"; check_port "$PORT"
}
cmd_of() { ps -ww -o command= -p "${1:-0}" 2>/dev/null; }
service_alive() { local p; p="$(cat "$RUN/service.pid" 2>/dev/null)"; [ -n "$p" ] && [[ "$(cmd_of "$p")" == *"$RUN/demo-pack/profile.json"* ]]; }
app_alive() { local p; p="$(cat "$RUN/app.pid" 2>/dev/null)"; [ -n "$p" ] && [[ "$(cmd_of "$p")" == "$RUN/WingmanPanel"* ]]; }
port_ours() { service_alive && [ "$(lsof -nP -t -iTCP:"$PORT" -sTCP:LISTEN)" = "$(cat "$RUN/service.pid")" ]; }
# stop NAME : TERM to its process group, wait, then KILL. The pid file goes away only when the whole group is gone.
stop() {
  local f="$RUN/$1.pid" p n; [ -f "$f" ] || return 0; p="$(cat "$f")"
  if "$1_alive"; then
    kill -- "-$p" 2>/dev/null; for n in $(seq 25); do kill -0 -- "-$p" 2>/dev/null || break; sleep .2; done
    if kill -0 -- "-$p" 2>/dev/null; then kill -KILL -- "-$p" 2>/dev/null; sleep .5; fi
    if kill -0 -- "-$p" 2>/dev/null; then echo "$1 ($p) is still running" >&2; return 1; fi
  elif kill -0 -- "-$p" 2>/dev/null; then     # the first process is gone, helpers live on: stop them only if all of them work inside this run
    local m; m="$(pgrep -g "$p")" && [ -n "$m" ] || { echo "$1: cannot list group $p: not touched. Ask the user." >&2; return 1; }
    for n in $m; do case "$(lsof -a -d cwd -Fn -p "$n" 2>/dev/null | sed -n 's/^n//p')" in "$RUN"/*) ;; *) echo "$1: process $n in group $p is not from this run: not touched. Ask the user." >&2; return 1;; esac; done
    kill -KILL -- "-$p" 2>/dev/null; sleep .5; if kill -0 -- "-$p" 2>/dev/null; then echo "$1: helpers in group $p are still running" >&2; return 1; fi
  fi
  rm -f "$f"
}
# one value for the exact source under test, also when it is not committed
fingerprint() { (cd "$ROOT" && git ls-files -co --exclude-standard app/WingmanPanel wingmand bin examples/demo-pack | sort | while read -r f; do [ -f "$f" ] && shasum "$f"; done | shasum | cut -c1-12); }
new_evidence() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die 2 "bad evidence name: $1"
  (set -C; : > "$RUN/evidence/$1") 2>/dev/null || die 2 "evidence/$1 exists: use a new name, never overwrite a proof"     # reserves the name
}
