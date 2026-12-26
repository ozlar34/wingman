#!/usr/bin/env bash
# tick.sh RUN_DIR NAME "words of the action" : mark an open action as done through the service, and check it on a second read.
set -uo pipefail
. "$(dirname "$0")/lib.sh"; use_run "$1"; port_ours || die 4 "the service of this run is not running"; new_evidence "$2.json"
python3 - "http://127.0.0.1:$PORT" "$RUN/evidence/$2.json" "$3" <<'P'
import json, sys, urllib.request as u
url, out, words = sys.argv[1:]
def call(p, body=None): return json.load(u.urlopen(u.Request(url + p, data=json.dumps(body).encode() if body else None), timeout=20))
def open_actions(): b = call("/board"); return b["actions"] + [a for d in b["done"] for a in d["actions"]]
before = open_actions(); hit = [a for a in before if any(words in str(v) for k, v in a.items() if k != "draft")]
if len(hit) != 1: sys.exit(f"FAIL: {len(hit)} open actions match")
r = call("/actions/done", {"id": hit[0]["id"], "done": True}); after = open_actions(); json.dump({"before": before, "after": after}, open(out, "w"), indent=1, ensure_ascii=False)
ok = r == {"id": hit[0]["id"], "done": True} and {a["id"] for a in after} == {a["id"] for a in before} - {hit[0]["id"]}; print("PASS" if ok else "FAIL", f"{len(before)} open before, {len(after)} after"); sys.exit(not ok)
P
