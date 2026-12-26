"""Your own voice, step 1 (on the Mac with VoiceInk): list recordings of 3 to 20 s. Prints counts only, never text."""
import json, pathlib, wave, sys
D = pathlib.Path(sys.argv[1]); R = pathlib.Path.home() / "Library/Application Support/com.prakashjoshipax.VoiceInk/Recordings"; D.mkdir(parents=True, exist_ok=True); out = []
for f in sorted(R.glob("*.wav")):
    try:
        with wave.open(str(f)) as w: s = w.getnframes() / w.getframerate()
    except Exception: continue
    if 3 <= s <= 20: out.append({"id": f.stem, "wav": str(f), "lang": "en", "set": "voice"})
(D / "voice.jsonl").write_text("".join(json.dumps(o) + "\n" for o in out)); print(len(out), "recordings of 3-20 s")
