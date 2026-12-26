#!/usr/bin/env bash
# svc.sh RUN_DIR PATH ['json'] : read (or, with json, write) this run's service. Use it instead of curl: it cannot reach another service.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; port_ours || die 4 "the service of this run is not running"
case "${2#/}" in connections/*) die 2 "refused: can change the real Keychain";; esac
curl -sS -f -m 60 ${3:+-X POST -d "$3"} "http://127.0.0.1:$PORT/${2#/}"; c=$?; echo; exit $c
