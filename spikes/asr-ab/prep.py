# /// script
# requires-python = ">=3.11"
# dependencies = ["pyarrow", "soundfile", "soxr", "numpy"]
# ///
"""Download public test speech and write 16 kHz clips + manifests. Usage: uv run prep.py DATA_DIR"""
import io, json, random, re, sys, urllib.request, pathlib
import numpy as np, pyarrow.parquet as pq, soundfile as sf, soxr
D = pathlib.Path(sys.argv[1]); W = D / "wav"; P = D / "parquet"
for x in (W, P): x.mkdir(parents=True, exist_ok=True)
random.seed(20261226)
API = "https://huggingface.co/api/datasets/%s/parquet/%s/%s"

def get(url, dst):
    if not dst.exists():
        tmp = dst.with_suffix(".part"); urllib.request.urlretrieve(url, tmp); tmp.rename(dst)
    return dst

def tables(ds, cfg, split, cols=None):
    for n, u in enumerate(json.load(urllib.request.urlopen(API % (ds, cfg, split)))):
        yield pq.read_table(get(u, P / f"{ds.replace('/', '_')}-{cfg}-{split}-{n}.parquet"), columns=cols)

def save(name, blob=None, x=None, sr=16000):
    if blob is not None: x, sr = sf.read(io.BytesIO(blob), dtype="float32")
    if x.ndim > 1: x = x.mean(1)
    if sr != 16000: x = soxr.resample(x, sr, 16000)
    f = W / (re.sub(r"\W+", "_", name) + ".wav"); sf.write(f, x, 16000, subtype="PCM_16"); return f"wav/{f.name}"

# (set, dataset, config, split, text column, language, how many random clips)
SETS = [("meetings-en", "hf-audio/open-asr-leaderboard", "ami_cleaned", "test", "text", "en", 500),
        ("calls-en", "hf-audio/open-asr-leaderboard", "earnings22", "test", "text", "en", 500),
        ("accents-en", "facebook/voxpopuli", "en_accented", "test", "normalized_text", "en", 300),
        ("parliament-de", "facebook/voxpopuli", "de", "test", "normalized_text", "de", 300),
        ("read-de", "google/fleurs", "de_de", "test", "raw_transcription", "de", 300)]
clips = []
for name, ds, cfg, split, col, lang, n in SETS:
    rows = []
    for t in tables(ds, cfg, split):
        cols = t.column_names; txt = t[col].to_pylist()
        ids = t["id" if "id" in cols else "audio_id"].to_pylist()
        rows += [(str(ids[k]), txt[k], t["audio"][k]) for k in range(len(txt)) if txt[k] and len(txt[k].split()) >= 2]
    pick = set(random.sample(range(len(rows)), min(n, len(rows))))
    # extra set: every question, because Wingman reacts to a line that ends in "?"
    qs = [k for k in range(len(rows)) if k not in pick and rows[k][1].strip().endswith("?")] if name in ("meetings-en", "calls-en") else []
    qs = random.sample(qs, min(150, len(qs)))
    print(name, "rows", len(rows), "picked", len(pick), "extra questions", len(qs), flush=True)
    for k in sorted(pick) + qs:
        i, text, au = rows[k]; s = name if k in pick else "questions-en"
        clips.append(dict(id=f"{name}/{k}/{i}", wav=save(f"{name}_{k}", au["bytes"].as_py()), lang=lang, set=s, ref=text))

# whole meetings: the mix of all headsets is close to what the Mac plays in a call
MEET = ["ES2004a", "IS1009a", "TS3003a", "EN2002b"]
ref = {m: [] for m in MEET}
for t in tables("edinburghcstr/ami", "ihm", "test", ["meeting_id", "text", "begin_time", "end_time"]):
    for r in t.to_pylist():
        if r["meeting_id"] in ref: ref[r["meeting_id"]].append((r["begin_time"], r["end_time"], r["text"]))
live = []
for m in MEET:
    x, sr = sf.read(get(f"https://groups.inf.ed.ac.uk/ami/AMICorpusMirror/amicorpus/{m}/audio/{m}.Mix-Headset.wav", P / f"{m}.wav"), dtype="float32")
    if x.ndim > 1: x = x.mean(1)
    u = sorted(ref[m]); live.append(dict(id=m, wav=save(m, x=x, sr=sr), lang="en", set="live", ref=[list(q) for q in u]))
    # non-speech: gaps where no person has a line. A good model writes nothing here.
    end, gaps = 0.0, []
    for b, e, _ in u:
        if b - end > 2.5: gaps.append((end + .5, min(b - .5, end + 8)))
        end = max(end, e)
    for a, b in random.sample(gaps, min(15, len(gaps))):
        clips.append(dict(id=f"gap/{m}/{a:.1f}", wav=save(f"gap_{m}_{a:.1f}", x=x[int(a * sr):int(b * sr)], sr=sr), lang="en", set="no-speech", ref=""))
rng = np.random.default_rng(1)
for k in range(20):
    n = 16000 * (1 + k % 5); w = rng.normal(0, 1, n)
    x = [np.zeros(n), w * .003, w * .03, np.cumsum(w) / 400 * .1, .02 * np.sin(2 * np.pi * 50 * np.arange(n) / 16000)][k // 4]
    clips.append(dict(id=f"noise/{k}", wav=save(f"noise_{k}", x=np.clip(x, -1, 1).astype("float32")), lang="en", set="no-speech", ref=""))

# names: words with a capital inside a sentence that are not ordinary dictionary words
common = {w.strip().lower() for w in open("/usr/share/dict/words")}
names = set()
for c in clips:
    if c["id"].startswith("calls-en"):
        for a, b in re.findall(r"([^\s.?!]) ([A-Z][a-z]{3,})\b", c["ref"]):
            l = b.lower()
            if l not in common and l.rstrip("s") not in common: names.add(b)
random.shuffle(clips)     # mixed order, so heat or load does not hit one set only
def dump(f, rows): (D / f).write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
dump("clips.jsonl", clips); dump("live.jsonl", live)
dump("names.jsonl", [c for c in clips if c["id"].startswith("calls-en")])
sp = [c for c in clips if c["set"] in ("meetings-en", "calls-en", "parliament-de")]; dump("speed.jsonl", sp[:150])
(D / "names.json").write_text(json.dumps(sorted(names)))
print(len(clips), "clips;", len(names), "names;", {s: sum(c["set"] == s for c in clips) for s in {c["set"] for c in clips}})
