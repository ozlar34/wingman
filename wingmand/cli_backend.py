"""Model calls through the logged-in Claude Code CLI (`claude -p`), so a Claude subscription can replace an API key.

Speed: a process that is already started answers about as fast as the API. The pool keeps one idle, pre-started
process per (model, system prompt). A call takes that process, uses it for one question, then closes it, and a
replacement starts in the background. Each question gets a fresh process, so no question sees an earlier one.
"""
import json, os, subprocess, threading, time

FLAGS = ["--tools", "", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence",
         "--exclude-dynamic-system-prompt-sections"]
MAX_KEYS = 8          # distinct (model, system prompt) pairs kept warm
MAX_IDLE_S = 1800     # restart an idle process after this long


def _env():
    return {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}


def _cmd(model, system, *extra):
    return [os.environ.get("WINGMAN_CLAUDE_BIN", "claude"), "-p", "--model", model, "--system-prompt", system, *FLAGS, *extra]


class Pool:
    def __init__(self, cwd):
        self.cwd = cwd; self.lock = threading.Lock(); self.idle = {}   # key -> (proc, started_at)

    def _spawn(self, model, system):
        return subprocess.Popen(_cmd(model, system, "--input-format", "stream-json", "--output-format", "stream-json",
                                     "--verbose", "--include-partial-messages"),
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                text=True, cwd=self.cwd, env=_env())

    def _refill(self, key):
        p = self._spawn(*key)
        with self.lock:
            old = self.idle.pop(key, None); self.idle[key] = (p, time.time())
            while len(self.idle) > MAX_KEYS: _close(self.idle.pop(next(iter(self.idle)))[0])   # drop the oldest key
        if old: _close(old[0])

    def take(self, model, system):
        key = (model, system)
        with self.lock: got = self.idle.pop(key, None)
        if got and (got[0].poll() is not None or time.time() - got[1] > MAX_IDLE_S): _close(got[0]); got = None
        proc = got[0] if got else self._spawn(model, system)
        threading.Thread(target=self._refill, args=(key,), daemon=True).start()
        return proc

    def warm(self, model, system):
        threading.Thread(target=self._refill, args=((model, system),), daemon=True).start()


def _close(p):
    try: p.stdin.close()
    except Exception: pass
    try: p.terminate()
    except Exception: pass


def stream(pool, model, system, user, on_usage):
    """Yield answer text as it arrives; call on_usage(usage_dict) at the end."""
    p = pool.take(model, system)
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
        raise RuntimeError("claude CLI ended without a result")
    finally:
        _close(p)


def structured(model, system, user, schema, cwd):
    """One cold call with a JSON schema. Returns (dict, usage). Used for brief, recap and context: nobody waits live."""
    r = subprocess.run(_cmd(model, system, "--output-format", "json", "--json-schema", json.dumps(schema)),
                       input=user, capture_output=True, text=True, cwd=cwd, env=_env(), timeout=600)
    d = json.loads(r.stdout or "{}")
    if d.get("is_error") or "structured_output" not in d: raise RuntimeError(str(d.get("result") or r.stderr)[:200])
    return d["structured_output"], d.get("usage")
