#!/usr/bin/env bash
# launch.sh [port] : build this checkout, make a throw-away home with the fictional demo pack, start service + app.
# Prints RUN_DIR= last. Exit: 2 port, 3 build, 4 service not ready, 5 app stopped, 6 setup (packages, model, demo data). Cleans up after itself on failure.
set -euo pipefail
. "$(dirname "$0")/lib.sh"; PORT="${1:-8931}"; check_port "$PORT"
! lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1 || die 2 "port $PORT is busy"
RUN="$RUNS/run-$(date +%Y%m%d-%H%M%S)-$$"; mkdir -p "$RUN/home" "$RUN/evidence"; touch "$RUN/.wingman-verify"; echo "$PORT" > "$RUN/port"
code=6; trap 'c=$?; if [ $c != 0 ]; then echo "launch failed ($code). Logs: $RUN" >&2; "$HERE/cleanup.sh" "$RUN" >&2 || true; exit $code; fi' EXIT
cd "$ROOT"; uv sync -q --locked
fingerprint > "$RUN/fingerprint"
{ echo "checkout: $ROOT"; echo "commit: $(git rev-parse --short HEAD)"; echo "source fingerprint: $(cat "$RUN/fingerprint")"; git status --short; } > "$RUN/evidence/build.txt"; git diff HEAD -- app wingmand bin examples > "$RUN/evidence/uncommitted.diff"
git ls-files -o --exclude-standard app wingmand bin examples | while read -r f; do git diff --no-index /dev/null "$f" >> "$RUN/evidence/uncommitted.diff" || true; done
code=3; (cd app/WingmanPanel && swift build -c release) > "$RUN/build.log" 2>&1 || { tail -20 "$RUN/build.log" >&2; exit 3; }
cp app/WingmanPanel/.build/release/WingmanPanel "$RUN/WingmanPanel"
code=6
# make_demo_store.py deletes ~/.wingman-demo and writes next to itself: give it a copy and its own HOME.
cp -R examples/demo-pack "$RUN/demo-pack"; HOME="$RUN/home" .venv/bin/python "$RUN/demo-pack/make_demo_store.py" > "$RUN/seed.log"
.venv/bin/python - "$RUN" <<'P'
import json, sys
from datetime import datetime, timedelta
run = sys.argv[1]; f = run + "/demo-pack/profile.json"; store = run + "/home/.wingman-demo"; load = lambda p: json.load(open(p)); save = lambda o, p: json.dump(o, open(p, "w"), indent=1)
p = load(f); p["models"].update(provider="claude-cli", parse="haiku", answer="sonnet", deep="sonnet", key_file=run + "/home/no-key.env")   # the logged-in Claude Code, no API key
# No model calls that nobody asked for: the service builds no briefs by itself; every meeting gets the prepared one.
p["brief_auto"] = False
ev = load(store + "/demo-events.json"); base = datetime.fromisoformat(ev["base"]); b = load(store + "/briefs/demo_pilot_review.json")
for e in ev["events"]:
    if e["id"] == "demo_pilot_review": e["offset_min"] = 18          # far enough for a run, near enough for the "Next" pill (20 min)
    if e["offset_min"] > 0 and len(e["people"]) > 1:
        save({**b, "event_id": e["id"], "title": e["title"], "start": (base + timedelta(minutes=e["offset_min"])).isoformat(timespec="seconds")}, f"{store}/briefs/{e['id']}.json")
save(ev, store + "/demo-events.json"); save(p, f)
import os; os.makedirs(run + "/home/.config/wingman"); save({"store": store, "user_name": "Jordan"}, run + "/home/.config/wingman/listen.json")
# the embedding model: a first download takes minutes, so it is not part of the service's time limit
from fastembed import TextEmbedding; list(TextEmbedding(p["models"]["embed"].split(":", 1)[1]).embed(["ready"]))
P
code=4; set -m     # own process groups, so cleanup also stops the `claude` helpers
nohup .venv/bin/python wingmand/ask_service.py --profile "$RUN/demo-pack/profile.json" --port "$PORT" > "$RUN/service.log" 2>&1 < /dev/null & echo $! > "$RUN/service.pid"
# ready = the demo items are indexed, not only "the port answers"
ok=""; for _ in $(seq 90); do
  kill -0 "$(cat "$RUN/service.pid")" 2>/dev/null || { tail -20 "$RUN/service.log" >&2; exit 4; }
  if curl -s -m 2 "http://127.0.0.1:$PORT/health" > "$RUN/health.json" && python3 -c 'import json,sys; h=json.load(open(sys.argv[1])); sys.exit(not (h.get("last_refresh") and h.get("items")))' "$RUN/health.json" 2>/dev/null; then ok=1; break; fi; sleep 1
done; [ "$ok" ] || { cat "$RUN/health.json" >&2; tail -20 "$RUN/service.log" >&2; exit 4; }
code=5; "$HERE/app.sh" "$RUN" start
echo "URL=http://127.0.0.1:$PORT"; echo "RUN_DIR=$RUN"
