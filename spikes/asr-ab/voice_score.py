"""Your own voice, step 3 (on the Mac with VoiceInk): python3 voice_score.py DIR. Prints numbers only, never text.
The corrections may be tidied (filler words left out), so the main score removes fillers and repeats from the correction and from every model."""
import json, pathlib, random, re, sys
D = pathlib.Path(sys.argv[1]); M = ["parakeet", "nano", "cohere2"]
R = {m: {r["id"]: r["text"] for r in map(json.loads, open(D / f"{m}.jsonl")) if "id" in r} for m in M}
refs = json.loads((D / "refs.json").read_text()); P = json.loads((D / "pick.json").read_text())
NUM = {w: str(n) for n, w in enumerate("zero one two three four five six seven eight nine ten eleven twelve".split())}
SHORT = {"gonna": "going to", "wanna": "want to", "gotta": "got to", "okay": "ok", "i'm": "i am", "it's": "it is", "that's": "that is", "let's": "let us", "don't": "do not", "can't": "can not", "cannot": "can not", "i've": "i have", "i'll": "i will", "i'd": "i would", "we're": "we are", "you're": "you are", "there's": "there is", "what's": "what is", "doesn't": "does not", "didn't": "did not", "isn't": "is not"}
def plain(t):
    t = t.lower().replace("’", "'").replace("%", " percent "); t = re.sub(r"[^\w' ]", " ", t)
    return [NUM.get(x, x) for w in t.split() for x in SHORT.get(w.strip("'"), w.strip("'")).replace("'", "").split()]
SURE = {"um", "uh", "uhm", "umm", "uhh", "erm", "er", "ah", "eh", "hm", "hmm", "mm", "mhm", "äh", "ähm"}; MAYBE = SURE | {"like", "so", "well", "actually", "basically", "just", "yeah", "ok", "right", "and", "oh"}
def tidy(ws, drop):
    o = []
    for w in ws:
        if w in drop: continue
        o.append(w)
        for n in (3, 2, 1):
            if len(o) >= 2 * n and o[-n:] == o[-2 * n:-n]: del o[-n:]; break
    return o
def tidy2(ws, drop): return tidy(re.sub(r"\b(you know|i mean|kind of|sort of)\b", " ", " ".join(ws)).split(), drop)
def ed(a, b):      # (changed, left out, added)
    d = [[(j, 0, 0, j) for j in range(len(b) + 1)]]
    for i, x in enumerate(a, 1):
        r = [(i, 0, i, 0)]
        for j, y in enumerate(b, 1):
            p = d[i-1][j-1]; q = d[i-1][j]; s = r[j-1]
            r.append(min((p[0] + (x != y), p[1] + (x != y), p[2], p[3]), (q[0] + 1, q[1], q[2] + 1, q[3]), (s[0] + 1, s[1], s[2], s[3] + 1)))
        d.append(r)
    return d[-1][-1]
ids = [i for i in P["ids"] if refs.get(i, {}).get("text")]; print(f"{len(ids)} corrected, {sum(1 for i in P['ids'] if refs.get(i, {}).get('skip'))} skipped, {len(P['ids']) - len(refs)} open")
same = {m: sum(R[m][i].strip() == refs[i]["text"].strip() for i in ids) for m in M}; print("taken without a change:", same, "| changed by hand:", sum(all(R[m][i].strip() != refs[i]["text"].strip() for m in M) for i in ids))
rnd = random.Random(1)
for name, f in (("as written", plain), ("sure fillers and repeats removed", lambda t: tidy(plain(t), SURE)), ("all possible fillers removed", lambda t: tidy2(plain(t), MAYBE))):
    ref = {i: f(refs[i]["text"]) for i in ids}; n = sum(map(len, ref.values())); E = {m: {i: ed(ref[i], f(R[m][i])) for i in ids} for m in M}
    print(f"\n{name} ({n} words)")
    for m in M:
        e = [sum(E[m][i][k] for i in ids) for k in range(4)]; s = f"  {m}: {100*e[0]/n:.1f}% wrong ({e[0]}: changed {e[1]}, left out {e[2]}, added {e[3]}) | clips without a mistake {sum(E[m][i][0] == 0 for i in ids)}"
        if m != "parakeet":
            df = []
            for _ in range(4000):
                k = [rnd.choice(ids) for _ in ids]; df.append(100 * sum(E[m][i][0] - E["parakeet"][i][0] for i in k) / max(1, sum(len(ref[i]) for i in k)))
            df.sort(); s += f" | against parakeet {df[100]:+.1f} to {df[3899]:+.1f}; better {sum(E[m][i][0] < E['parakeet'][i][0] for i in ids)}, worse {sum(E[m][i][0] > E['parakeet'][i][0] for i in ids)}"
        print(s)
    a = [E["nano"][i][0] - E["cohere2"][i][0] for i in ids]; print("  nano against cohere2: better", sum(x < 0 for x in a), "worse", sum(x > 0 for x in a))
fw = {m: sum(w in SURE for i in ids for w in plain(R[m][i])) for m in M}; print("\nfillers (um, uh …) written:", fw, "| in your texts:", sum(w in SURE for i in ids for w in plain(refs[i]["text"])))

# A place where all three models wrote the same words and you wrote something else = your edit (or a mistake they share): it cannot separate them.
f = lambda t: tidy2(plain(t), SURE); ref = {i: f(refs[i]["text"]) for i in ids}; E = {i: [ed(ref[i], f(R[m][i])) for m in M] for i in ids}
print("\nper clip, words in your text: mistakes of parakeet/nano/cohere2 (added by each)"); print(" ".join(f"{len(ref[i])}:{'/'.join(str(e[0]) for e in E[i])}({'/'.join(str(e[3]) for e in E[i])})" for i in ids))
cut = [i for i in ids if min(e[3] for e in E[i]) >= 3]; ok = [i for i in ids if i not in cut]; n = sum(len(ref[i]) for i in ok)
print(f"\nwithout the {len(cut)} clips where every model has 3 or more words that you left out: {len(ok)} clips, {n} words")
for k, m in enumerate(M):
    e = [E[i][k][0] for i in ok]; s = f"  {m}: {100*sum(e)/n:.1f}% wrong ({sum(e)}), clips without a mistake {e.count(0)}"
    if k:
        p = [E[i][0][0] for i in ok]; b = sum(x < y for x, y in zip(e, p)); w = sum(x > y for x, y in zip(e, p)); df = []
        for _ in range(4000):
            q = [rnd.randrange(len(ok)) for _ in ok]; df.append(100 * sum(e[j] - p[j] for j in q) / sum(len(ref[ok[j]]) for j in q))
        df.sort(); s += f" | against parakeet {df[100]:+.1f} to {df[3899]:+.1f}; better {b}, worse {w}"
        a = sum(e) - sum(p); s += f" | over all clips about {a / n * P['differ'] / P['pool'] * 100:+.1f} points (rough)"
    print(s)
