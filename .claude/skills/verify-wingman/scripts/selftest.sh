#!/usr/bin/env bash
# selftest.sh : tests the checks themselves, without Claude and without the app. About 5 s. Run it after changing a script or bin/wingman.
. "$(dirname "$0")/lib.sh"; cd "$HERE"
python3 - "$ROOT" <<'P' || exit 1
import json, subprocess, sys, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from check_answer import verdict
S = "\n\nSources:\n  [S1] drive · Plan · 2026-12-19  \n  first word 1.0s · total 2.0s\n"; bad = 0
def t(name, ok):
    global bad; bad += not ok; print("ok  " if ok else "FAIL", name)
W = "end of march"
t("good answer passes", verdict("End of March. [S1]" + S, 0, W) == "PASS")
for n, a in {"cut in a word": ("Read-out end of March, Maya Chen's sala" + S, 0), "cut in a number": ("End of March 202" + S, 0), "wrong fact": ("In June." + S, 0), "no sources": ("End of March [S1].", 0),
             "error exit": ("End of March, exit 0." + S, 1), "model error": ("No answer: the model call failed. End of March." + S, 0)}.items(): t(n + " fails", verdict(*a, W).startswith("FAIL"))
# exact text through the real command: a fixed service answer in pieces, with letters of 2-4 bytes at the edges
for size in (1, 7, 64, 5000):
    text = "Für März: “fest” 🎯 " * 9 + "Maya Chen's salary."
    raw = ("\x1d" + json.dumps({"sources": []}) + "\x1d" + text + "\n\n\x1e" + json.dumps({"sources": [{"n": 1, "source": "drive", "title": "Plan", "date": "2026-12-19"}], "t_first_word_s": 1, "t_total_s": 2})).encode()
    class H(BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_POST(self):
            self.rfile.read(int(self.headers["Content-Length"])); self.send_response(200); self.end_headers()
            for i in range(0, len(raw), size): self.wfile.write(raw[i:i + size]); self.wfile.flush()
    s = HTTPServer(("127.0.0.1", 0), H); threading.Thread(target=s.serve_forever, daemon=True).start()
    out = subprocess.run([sys.argv[1] + "/bin/wingman", "ask", "x"], capture_output=True, text=True, env={"PATH": "/usr/bin:/bin:/opt/homebrew/bin", "WINGMAN_PORT": str(s.server_port), "PYTHONIOENCODING": "utf-8"}).stdout; s.shutdown()
    t(f"command prints every letter (pieces of {size})", out.split("\n\nSources:")[0].strip() == text)
sys.exit(bad > 0)
P
bad=0; no() { if ("${@:2}") >/dev/null 2>&1; then echo "FAIL $1"; bad=1; else echo "ok   $1"; fi; }
for p in 8787 8788 08787 80 x 99999 ""; do no "port '$p' refused" check_port "$p"; done
T="$RUNS/run-selftest-$$"; mkdir -p "$T/evidence/run-x"; echo 8931 > "$T/port"
no "folder without marker refused" use_run "$T"; touch "$T/.wingman-verify"
(use_run "$T"; new_evidence a.txt) || bad=1; no "same proof name refused" eval 'use_run "$T"; new_evidence a.txt'; no "proof name with ../ refused" eval 'use_run "$T"; new_evidence ../x'
no "deeper folder refused" use_run "$T/evidence/run-x"; no "other folder refused" use_run /tmp
if (use_run "$T/" && [ "$RUN" = "$T" ]); then echo "ok   ending slash is the same run"; else echo "FAIL ending slash"; bad=1; fi
# a process that ignores the first stop signal must still go away
set -m; cp /bin/bash "$T/WingmanPanel"; "$T/WingmanPanel" -c 'trap "" TERM; while :; do sleep 1; done' & echo $! > "$T/app.pid"; set +m; sleep .5
if (use_run "$T"; stop app) 2>/dev/null && [ ! -f "$T/app.pid" ]; then echo "ok   stubborn process stopped"; else echo "FAIL stubborn process"; bad=1; fi
# first process gone, a helper of this run lives on; and one that is not from this run
set -m; (cd "$T/evidence" && bash -c 'sleep 60 & exit') & P=$!; set +m; sleep .5; echo $P > "$T/service.pid"
if (use_run "$T"; stop service) && ! kill -0 -- "-$P" 2>/dev/null; then echo "ok   left-over helper stopped"; else echo "FAIL left-over helper"; bad=1; fi
set -m; (cd / && bash -c 'sleep 60 & exit') & P=$!; set +m; sleep .5; echo $P > "$T/service.pid"
if ! (use_run "$T"; stop service) 2>/dev/null && kill -0 -- "-$P"; then echo "ok   foreign process not touched"; else echo "FAIL foreign process"; bad=1; fi; kill -- "-$P"
# the real settings of Wingman: macOS ignores the throw-away home for UserDefaults.standard, so only the one line that picks the file may use it
SRC="$RUNS/../../app/WingmanPanel/Sources/WingmanPanel"; [ -d "$SRC" ] || { echo "FAIL source folder not found"; bad=1; }
if grep -rnE "UserDefaults\.standard|@AppStorage" "$SRC" | grep -vE "^[^:]*SpeechModel\.swift:[0-9]+:(//|let prefs)" ; then echo "FAIL a setting goes past 'prefs'"; bad=1; else echo "ok   settings only through 'prefs'"; fi
rm -rf "$T"; exit $bad
