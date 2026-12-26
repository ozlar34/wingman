#!/usr/bin/env bash
# shot.sh RUN_DIR NAME|--check : picture of the panel -> evidence/NAME.png. Works while the screen is locked.
# Exit: 1 panel hidden, 3 app not running, 4 the app has no panel window at all.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; app_alive || die 3 "app is not running"
L="$(swift "$HERE/shot.swift" "$(cat "$RUN/app.pid")" | awk '$3>300')"     # the panel is the only tall window; the menu bar icon is small
[ -n "$L" ] || die 4 "no panel window"; W="$(awk '$4==1{print $1; exit}' <<<"$L")"; [ -n "$W" ] || die 1 "panel hidden"
[ "$2" != --check ] || exit 0
new_evidence "$2.png"; screencapture -x -o -l"$W" "$RUN/evidence/$2.png" && [ -s "$RUN/evidence/$2.png" ] || { rm -f "$RUN/evidence/$2.png"; die 5 "no picture: may this terminal record the screen?"; }; echo "$RUN/evidence/$2.png"
