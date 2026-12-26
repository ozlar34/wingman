"""check_answer.py FILE EXIT_CODE EXPECTED FORBIDDEN : verdict on one `wingman ask` output."""
import re, sys
def verdict(t, code, want="", bad=""):
    if code != 0: return f"FAIL: exit code {code}"
    p = t.split("\n\nSources:\n")
    if len(p) != 2: return "FAIL: no Sources block"
    a = p[0].strip()
    if not a or "No answer:" in a: return "FAIL: no answer"
    if not re.search(r"^  \[S1\] ", p[1], re.M) or not re.search(r"^  first word [\d.]+s · total [\d.]+s$", p[1], re.M): return "FAIL: sources or timing missing"
    if not re.search(r"""[.!?*)\]"'”’`]$|\b\d{4}-\d\d-\d\d$""", a): return f"FAIL: answer ends with {a[-30:]!r}"
    if bad and re.search(bad, a, re.I): return f"FAIL: contains /{bad}/"
    if want and not re.search(want, a, re.I): return f"FAIL: expected /{want}/"
    return "PASS" if want else "FORMAT OK: check the facts yourself"
if __name__ == "__main__":
    v = verdict(open(sys.argv[1]).read(), int(sys.argv[2]), *sys.argv[3:5]); print(v); sys.exit(v.startswith("FAIL"))
