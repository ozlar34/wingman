#!/usr/bin/env bash
# qa.sh RUN_DIR NAME : the 33 questions of qa.py against this run's service (about 1-2 minutes, real Claude calls). PASS = nothing wrong and at least 30 complete.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; port_ours || die 4 "the service of this run is not running"; new_evidence "$2.json"
python3 "$HERE/qa.py" "$PORT" "$RUN/evidence/$2.json"
