# /// script
# requires-python = ">=3.11"
# dependencies = ["jiwer", "whisper-normalizer", "numpy", "num2words"]
# ///
"""Score all runs in results/. Usage: uv run score.py"""
import json, pathlib, re, sys, unicodedata
import numpy as np, jiwer
from num2words import num2words
from whisper_normalizer.english import EnglishTextNormalizer
R = pathlib.Path("results"); D = pathlib.Path("data"); EN = EnglishTextNormalizer()
def load(p): return [json.loads(l) for l in p.read_text().splitlines()] if p.exists() else []
def de(t):
    t = t.lower().replace("n. chr.", "nach christus").replace("v. chr.", "vor christus").replace("ca.", "circa").replace("z. b.", "zum beispiel").replace("%", " prozent ")
    t = re.sub(r"(?<=\d)[.\s](?=\d{3}\b)", "", t)
    t = re.sub(r"\d+", lambda m: " " + num2words(int(m[0]), lang="de") + " ", t).replace("ß", "ss")
    t = "".join(c if c.isalnum() or c.isspace() else " " for c in unicodedata.normalize("NFC", t))
    return " ".join(w for w in t.split() if w not in ("äh", "ähm", "hm"))
def en(t): return " ".join(EN(re.sub(r"\b(?:[A-Za-z]\. ){1,}[A-Za-z]\.", lambda m: re.sub(r"[. ]", "", m[0]), t)).split())
norm = lambda t, l: de(t) if l == "de" else en(t)
def counts(ref, hyp):
    if not ref: return 0, 0
    if not hyp: return len(ref.split()), len(ref.split())
    o = jiwer.process_words(ref, hyp); return o.substitutions + o.deletions + o.insertions, len(ref.split())
rng = np.random.default_rng(0)
def boot(e, n, e0=None):
    k = rng.integers(0, len(e), (4000, len(e))); w = 100 * e[k].sum(1) / n[k].sum(1)
    if e0 is not None: w = w - 100 * e0[k].sum(1) / n[k].sum(1)
    return np.percentile(w, [2.5, 97.5])

clips = {c["id"]: c for c in load(D / "clips.jsonl")}; ORDER = ["parakeet", "nano", "nano-lang", "nano-clean", "cohere2"]
runs = {m: {r["id"]: r for r in load(R / f"clips-{m}.jsonl") if "id" in r} for m in ORDER}
runs = {m: r for m, r in runs.items() if r}
ids = [i for i in clips if all(i in r for r in runs.values())]
print(f"## Accuracy: % of words wrong, lower is better ({len(ids)} of {len(clips)} clips)\n[95% range of the difference to parakeet; * = the difference is real]")
err = {m: {i: counts(norm(clips[i]["ref"], clips[i]["lang"]), norm(r[i]["text"], clips[i]["lang"])) for i in ids if clips[i]["ref"]} for m, r in runs.items()}
groups = {s: [i for i in ids if clips[i]["set"] == s] for s in ("meetings-en", "calls-en", "accents-en", "parliament-de", "read-de")}
allsets = [i for g in groups.values() for i in g]
groups["short <3 s"] = [i for i in allsets if runs["parakeet"][i]["audio_s"] < 3]; groups["en+de, long >8 s"] = [i for i in allsets if runs["parakeet"][i]["audio_s"] > 8]; groups["ALL"] = allsets
for g, ii in groups.items():
    if not ii: continue
    b = np.array([err["parakeet"][i] for i in ii]); out = []
    for m in runs:
        a = np.array([err[m][i] for i in ii]); w = 100 * a[:, 0].sum() / a[:, 1].sum(); s = f"{m} {w:.2f}"
        if m != "parakeet": lo, hi = boot(a[:, 0], a[:, 1], b[:, 0]); s += f" [{lo:+.2f},{hi:+.2f}]{'*' if lo * hi > 0 else ''}"
        out.append(s)
    print(f"{g} (n={len(ii)}, {b[:, 1].sum()} words): " + " | ".join(out))
print("\n## Question mark at the end of the line (Wingman uses it)")
for m, r in runs.items():
    q = [i for i in ids if i.startswith(("meetings-en", "calls-en"))]; rnd = [i for i in q if clips[i]["set"] != "questions-en"]
    Q = lambda t: t.strip().endswith("?"); pos = [i for i in q if Q(clips[i]["ref"])]; neg = [i for i in rnd if not Q(clips[i]["ref"])]
    print(f"{m}: found {sum(Q(r[i]['text']) for i in pos)}/{len(pos)} questions; false '?' on {sum(Q(r[i]['text']) for i in neg)}/{len(neg)} other lines")
print("\n## Words written when nobody speaks (should be 0)")
for m, r in runs.items():
    z = [i for i in ids if clips[i]["set"] == "no-speech"]; w = [r[i]["text"].strip() for i in z]; print(f"{m}: text in {sum(bool(x) for x in w)}/{len(z)}:", [x[:50] for x in w if x][:10])
print("\n## Errors / empty text on real speech / wrong-language or runaway text")
for m, r in runs.items():
    sp = [i for i in ids if clips[i]["ref"]]
    print(m, "errors", sum(bool(r[i]["error"]) for i in ids), "empty", sum(not r[i]["text"].strip() for i in sp), "more than twice the words wrong", sum(err[m][i][0] >= 2 * max(3, err[m][i][1]) for i in sp))
names = json.loads((D / "names.json").read_text()); vr = {r["id"]: r for r in load(R / "names-parakeet-vocab.jsonl") if "id" in r}
print("\n## Names in business calls: written correctly")
for m, r in {**runs, "parakeet+vocabulary": vr}.items():
    hit = tot = extra = 0
    for i in ids:
        if not i.startswith("calls-en") or i not in r: continue
        for n in names:
            a, b = len(re.findall(rf"\b{n}\b", clips[i]["ref"])), len(re.findall(rf"\b{n}\b", r[i]["text"])); tot += a; hit += min(a, b); extra += max(0, b - a)
    print(f"{m}: {hit}/{tot}, written but not said: {extra}")

print("\n## Speed (MacBook): ms per clip")
for m in ("parakeet", "nano", "cohere2"):
    rr = [load(R / f"speed-{m}-{k}.jsonl") for k in (1, 2, 3)]; x = [[q["ms"] for q in r if "ms" in q] for r in rr if r]
    if not x: continue
    meta = [q for r in rr for q in r if q.get("meta")]; f = np.concatenate(x); au = sum(q["audio_s"] for q in rr[0] if "ms" in q)
    print(f"{m}: median {np.median(f):.0f}, p95 {np.percentile(f, 95):.0f}, max {f.max():.0f} | medians per round {[round(float(np.median(y))) for y in x]} | {au / (sum(x[0]) / 1000):.0f}x real time | load {[round(q['load_s'], 1) for q in meta]} s | first call {[round(q['first_call_s'], 2) for q in meta]} s | app memory {meta[0]['footprint_mb']:.0f} MB")
print("\n## Whole meetings, cut as in Wingman (MacBook)")
live = load(D / "live.jsonl"); base = None
for m in ("parakeet", "nano", "cohere2"):
    L = load(R / f"live-{m}.jsonl")
    if not L: continue
    tx = {i["id"]: sorted((q for q in L if q.get("id") == i["id"] and "text" in q), key=lambda q: q["start"]) for i in live}; per = []
    for i in live:
        per.append(counts(en(" ".join(u[2].lower() for u in i["ref"])), en(" ".join(q["text"] for q in tx[i["id"]]))))
    a = np.array(per); lag = np.array([q["lag_s"] for v in tx.values() for q in v if q["text"].endswith("?") or True]); ms = np.array([q["ms"] for v in tx.values() for q in v])
    print(f"{m}: {100 * a[:, 0].sum() / a[:, 1].sum():.1f}% wrong, per meeting {[round(100 * e / n, 1) for e, n in per]} | lines {len(ms)}, questions {sum(q['text'].endswith('?') for v in tx.values() for q in v)} | compute per line median {np.median(ms):.0f} ms, p95 {np.percentile(ms, 95):.0f} | question lag median {np.median([q['lag_s'] for v in tx.values() for q in v if q['text'].endswith('?')]):.2f} s, all lines p95 {np.percentile(lag, 95):.2f} s, max {lag.max():.2f} s | failed {sum(q.get('error') == 'failed' for q in L)}")
