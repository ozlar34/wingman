#!/usr/bin/env bash
# ask.sh RUN_DIR NAME "question" ["expected regex" ["forbidden regex"]] : the real `bin/wingman ask`, saved and checked.
# PASS needs the expected fact. Without a regex it prints FORMAT OK: the facts are then yours to check. PASS = the expected words are there; still read the answer.
# ask.sh RUN_DIR NAME --health : the real `bin/wingman health`.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; port_ours || die 4 "the service of this run is not running"; new_evidence "$2.txt"; O="$RUN/evidence/$2.txt"
if [ "$3" = --health ]; then WINGMAN_PORT="$PORT" "$ROOT/bin/wingman" health | tee "$O"; exit "${PIPESTATUS[0]}"; fi
WINGMAN_PORT="$PORT" "$ROOT/bin/wingman" ask "$3" > "$O" 2>&1; c=$?
cat "$O"; python3 "$HERE/check_answer.py" "$O" "$c" "${4:-}" "${5:-}" | tee -a "$O"; exit "${PIPESTATUS[0]}"
