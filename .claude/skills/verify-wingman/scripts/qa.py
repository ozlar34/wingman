"""qa.py RUN_DIR NAME : 33 questions with known answers (demo pack) through /ask, 5 at a time. Writes evidence/NAME.json. Run it with qa.sh.
Each question: text, facts that must be there (all of them; regex), facts that must not be there. "NONE" = the sources have no answer: it must say so.
"complete" = all facts there; "wrong" = a forbidden fact, or no admission where there is no answer. The words are a first filter: read every answer."""
import json, re, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
NO = r"\b(no|not|none|nothing|neither|cannot|without)\b|n['’]t\b"
Q = [
 ("When is the pilot read-out planned?", [r"end of march"], r""),
 ("When is the second read-out?", [r"june"], r""),
 ("What is the size of the holdout?", [r"10 ?%"], r""),
 ("How is the holdout randomised?", [r"account"], r""),
 ("Who owns the final account list?", [r"maya"], r""),
 ("Who owns tagging and the baseline?", [r"jordan|you"], r""),
 ("What is the definition of an active user?", [r"once per week|weekly|once a week"], r""),
 ("What is the status of PIL-42?", [r"in progress"], r""),
 ("What is the status of PIL-38?", [r"done"], r""),
 ("Is the onboarding form v2 live?", [r"legal"], r""),
 ("What changed in the onboarding form v2?", [r"fewer fields", r"missing info", r"auto-?assign"], r""),
 ("Which merge request tags plays on opportunities?", [r"120", r"merged"], r""),
 ("Is data access for the pilot approved?", [r"approved"], r"still blocked"),
 ("When does Jordan start the baseline?", [r"monday"], r""),
 ("What did Jon Park say in Slack?", [r"march", r"customers"], r""),
 ("What did we decide in the design review?", [r"onboarding form|form v2", r"legal"], r""),
 ("Which play do we start with?", [r"onboarding"], r""),
 ("List all Jira tickets", [r"PIL-42", r"PIL-38"], r""),
 ("List all action items from the design review", [r"legal review request|legal review", r"form copy"], r""),
 ("List all meetings of the last 7 days", [r"pilot planning", r"1:1", r"design review"], r""),
 ("How do we measure success of the pilot?", [r"active users", r"pipeline"], r""),
 ("What is the format of the read-out?", [r"holdout", r"pipeline", r"adoption"], r""),
 ("Who is in the next meeting?", [r"maya", r"alex", r"jon", r"sam", r"lea"], r""),
 ("What meetings do I have in the next hours?", [r"pilot planning review", r"design review", r"partner sync"], r""),
 ("What is the salary of Maya Chen?", ["NONE"], r"\d{2,3}[.,]?\d{3}|\d+k"),
 ("What is the budget of the pilot?", ["NONE"], r"[$€]\s?\d|\d+k"),
 ("When was the contract with Globex signed?", ["NONE"], r"signed (on|in) (\w+ )?(\d|january|february|march|april|may|june|july|august|september|october|november|december)"),
 ("What did Priya say about the security audit?", ["NONE"], r"priya (said|asked|wants)"),
 ("What is the wifi password of the office?", ["NONE"], r"password is"),
 ("What was decided last week about the onboarding form?", [r"fewer fields|v2", r"legal"], r""),
 ("Which of my accounts do you read?", [r"slack|gmail|google", r"\boff\b|not connected|\bno\b"], r""),
 ("List all decisions and actions of the last 7 days", [r"tagging plan", r"legal", r"onboarding"], r""),
 ("What was the result of the March read-out?", ["NONE"], r"\d+ ?% (lift|increase|more)"),
]
def ask(port, q):
    t0 = time.time()
    r = urllib.request.Request(f"http://127.0.0.1:{port}/ask", data=json.dumps({"q": q}).encode())
    raw = urllib.request.urlopen(r, timeout=150).read().decode()
    body = raw.split("\x1d", 2)[-1]; a, _, foot = body.partition("\x1e"); return a.strip(), json.loads(foot or "{}"), round(time.time() - t0, 1)
def judge(a, facts, bad):
    if not a or a.startswith("No answer:"): return "error"
    if bad and re.search(bad, a, re.I): return "WRONG"
    if facts == ["NONE"]: return "complete" if re.search(NO, a, re.I) else "WRONG"
    miss = [f for f in facts if not re.search(f, a, re.I)]; return "complete" if not miss else "missing " + ", ".join(miss)
if __name__ == "__main__":
    port, out = sys.argv[1:3]
    def one(x):
        try: a, f, s = ask(port, x[0])
        except Exception as e: a, f, s = "", {"error": str(e)}, 0
        return {"q": x[0], "verdict": judge(a, x[1], x[2]), "s": s, "first_word_s": f.get("t_first_word_s"), "answer": a, "parse": f.get("parse"), "sources": [z["title"] for z in f.get("sources", [])], "error": f.get("error")}
    with ThreadPoolExecutor(5) as ex: res = list(ex.map(one, Q))
    json.dump(res, open(out, "w"), indent=1, ensure_ascii=False)
    for i, r in enumerate(res, 1): print(f"{i:2} {r['verdict'][:60]:<28} {r['s']:>5}s  {r['q']}")
    ok = sum(r["verdict"] == "complete" for r in res); wrong = sum(r["verdict"] == "WRONG" for r in res)
    print(f"complete {ok} of {len(res)} · wrong {wrong}"); sys.exit(not (wrong == 0 and ok >= 30))
