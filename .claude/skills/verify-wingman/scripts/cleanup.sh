#!/usr/bin/env bash
# cleanup.sh RUN_DIR : stop this run's app and service, then delete its throw-away home. Keeps evidence/ and the logs. Safe to repeat.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; bad=0
stop app || bad=1; stop service || bad=1
[ $bad = 0 ] || die 1 "not clean: nothing deleted, run cleanup again"
defaults delete "wingman-verify-$(basename "$RUN")" >/dev/null 2>&1; rm -f "$HOME/Library/Preferences/wingman-verify-$(basename "$RUN").plist"     # the settings of this run; none = fine
rm -rf "$RUN/home" "$RUN/demo-pack" "$RUN/WingmanPanel" || die 1 "not clean: some files could not be deleted"
echo "clean. evidence in $RUN/evidence:"; ls -1 "$RUN/evidence"
