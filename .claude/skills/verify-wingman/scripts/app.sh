#!/usr/bin/env bash
# app.sh RUN_DIR start [app flags…] | stop : (re)start only the app of this run, for example with --demo-phase settings.
# CFFIXED_USER_HOME: own home. WINGMAN_PREFS: own settings, because macOS keeps those in the real home; cleanup.sh deletes them. WINGMAN_PORT: only this run's service. WINGMAN_NO_LISTEN: the app cannot open the microphone.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; ACT="${2:-}"; shift 2 || die 2 "usage: app.sh RUN_DIR start|stop"
for a in "$@"; do [ "$a" != --listen ] || die 2 "refused: --listen"; done
stop app || exit 1
[ "$ACT" = start ] || exit 0
port_ours || die 4 "the service of this run is not running"
n=1; while [ -e "$RUN/app-$n.log" ]; do n=$((n+1)); done; [ ! -f "$RUN/app.log" ] || mv "$RUN/app.log" "$RUN/app-$n.log"     # app.log = only the last start
set -m
HOME="$RUN/home" CFFIXED_USER_HOME="$RUN/home" WINGMAN_PORT="$PORT" WINGMAN_ALLOW_CAPTURE=1 WINGMAN_NO_LISTEN=1 WINGMAN_PREFS="wingman-verify-$(basename "$RUN")" nohup "$RUN/WingmanPanel" "$@" > "$RUN/app.log" 2>&1 < /dev/null & echo $! > "$RUN/app.pid"
sleep 3; app_alive || { tail -5 "$RUN/app.log" >&2; die 5 "app stopped at start"; }
