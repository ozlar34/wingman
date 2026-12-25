"""Model calls through the logged-in Claude Code CLI (`claude -p`), so a Claude subscription can replace an API key.

Speed: a process that is already started answers about as fast as the API. The pool keeps one idle, pre-started
process per (model, system prompt, fast). A call takes that process, uses it for one question, then closes it, and a
replacement starts in the background. Each question gets a fresh process, so no question sees an earlier one.
"""
import json, os, subprocess, threading, time

FLAGS = ["--tools", "", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence",
         "--exclude-dynamic-system-prompt-sections"]
# Live answers: hidden thinking costs 1-2 s before the first word (measured 2026-12-25), so keep it small.
FAST = ["--effort", "low", "--settings", '{"alwaysThinkingEnabled":false}']
CALL_MAX_S = 90       # stop a stuck live call instead of waiting forever
MAX_KEYS = 8          # distinct (model, system prompt, fast) keys kept warm
MAX_IDLE_S = 1800     # restart an idle process after this long


def _env():
    return {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}


def _cmd(model, system, *extra):
    return [os.environ.get("WINGMAN_CLAUDE_BIN", "claude"), "-p", "--model", model, "--system-prompt", system, *FLAGS, *extra]


class Pool:
    def __init__(self, cwd):
        self.cwd = cwd; self.lock = threading.Lock(); self.idle = {}   # (model, system, fast) -> (proc, started_at)

    def _spawn(self, model, system, fast):
        return subprocess.Popen(_cmd(model, system, "--input-format", "stream-json", "--output-format", "stream-json",
                                     "--verbose", "--include-partial-messages", *(FAST if fast else [])),
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                text=True, cwd=self.cwd, env=_env())

    def _refill(self, key):
        p = self._spawn(*key)
        with self.lock:
            old = self.idle.pop(key, None); self.idle[key] = (p, time.time())
            while len(self.idle) > MAX_KEYS: _close(self.idle.pop(next(iter(self.idle)))[0])   # drop the oldest key
        if old: _close(old[0])

    def take(self, model, system, fast=True):
        key = (model, system, fast)
        with self.lock: got = self.idle.pop(key, None)
        if got and (got[0].poll() is not None or time.time() - got[1] > MAX_IDLE_S): _close(got[0]); got = None
        proc = got[0] if got else self._spawn(*key)
        threading.Thread(target=self._refill, args=(key,), daemon=True).start()
        return proc

    def warm(self, model, system, fast=True):
        threading.Thread(target=self._refill, args=((model, system, fast),), daemon=True).start()


def explain(e):
    """A model-call error as one plain sentence for the user."""
    t = str(e).strip() or type(e).__name__; low = t.lower()
    if "limit" in low: return f"No answer: the Claude usage limit is reached. Try again after the reset. ({t[:160]})"
    if "login" in low or "log in" in low or "authenticat" in low or "api key" in low: return f"No answer: Claude is not logged in on this Mac. Open a terminal, start `claude` and log in. ({t[:160]})"
    return f"No answer: the model call failed. ({t[:160]})"


def _close(p):
    try: p.stdin.close()
    except Exception: pass
    try: p.terminate()
    except Exception: pass


def stream(pool, model, system, user, on_usage, fast=True):
    """Yield answer text as it arrives; call on_usage(usage_dict) at the end."""
    p = pool.take(model, system, fast); late = threading.Event()
    timer = threading.Timer(CALL_MAX_S, lambda: (late.set(), p.kill())); timer.daemon = True; timer.start()
    try:
        p.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": user}}) + "\n"); p.stdin.flush()
        for line in p.stdout:
            try: ev = json.loads(line)
            except ValueError: continue
            if ev.get("type") == "stream_event":
                d = ev["event"]
                if d.get("type") == "content_block_delta" and d["delta"].get("type") == "text_delta": yield d["delta"]["text"]
            elif ev.get("type") == "result":
                on_usage(ev.get("usage"))
                if ev.get("is_error"): raise RuntimeError(str(ev.get("result"))[:200])
                return
        raise RuntimeError(f"no result after {CALL_MAX_S} s" if late.is_set() else "claude CLI ended without a result")
    finally:
        timer.cancel(); _close(p)


def structured(model, system, user, schema, cwd):
    """One cold call with a JSON schema. Returns (dict, usage). Used for brief, recap and context: nobody waits live."""
    r = subprocess.run(_cmd(model, system, "--output-format", "json", "--json-schema", json.dumps(schema)),
                       input=user, capture_output=True, text=True, cwd=cwd, env=_env(), timeout=600)
    d = json.loads(r.stdout or "{}")
    if d.get("is_error") or "structured_output" not in d: raise RuntimeError(str(d.get("result") or r.stderr)[:200])
    return d["structured_output"], d.get("usage")
