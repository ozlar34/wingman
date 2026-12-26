"""Your own voice, step 2 (on the Mac with VoiceInk): a page to correct 30 short texts. Everything stays in DIR.
python3 voice_page.py DIR            makes DIR/page.html and saves what the page sends to DIR/refs.json (127.0.0.1 only, stops after 12 h)
python3 voice_page.py DIR --stats    how often the models disagree; prints no text"""
import base64, hashlib, html, json, pathlib, random, re, secrets, sys, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
D = pathlib.Path(sys.argv[1]); MODELS = ["parakeet", "nano", "cohere2"]; N = 30
norm = lambda t: re.sub(r"[^\w ]", "", t.lower().replace("-", " ")).split()
rows = lambda f: [json.loads(l) for l in open(D / f)]
R = {m: {r["id"]: r for r in rows(m + ".jsonl") if "id" in r} for m in MODELS}; wav = {r["id"]: r["wav"] for r in rows("voice.jsonl")}
pool = [i for i in sorted(wav) if all(i in R[m] and not R[m][i].get("error") for m in MODELS) and 3 <= R["nano"][i]["audio_s"] <= 12]
differ = [i for i in pool if len({" ".join(norm(R[m][i]["text"])) for m in MODELS}) > 1]
if "--stats" in sys.argv:
    print(f"{len(pool)} clips of 3-12 s; the models disagree on {len(differ)}")
    for m in MODELS: print(m, "median ms", sorted(R[m][i]["ms"] for i in pool)[len(pool) // 2], "| words", sum(len(norm(R[m][i]["text"])) for i in pool), "| empty", sum(not R[m][i]["text"].strip() for i in pool))
    sys.exit()
# Only clips where the models disagree: where all three agree, a correction cannot show which one is better.
rnd = random.Random(7); pick = rnd.sample(differ, min(N, len(differ))); (D / "pick.json").write_text(json.dumps({"ids": pick, "pool": len(pool), "differ": len(differ)}))
cards = []
for n, i in enumerate(pick):
    texts = list(dict.fromkeys(R[m][i]["text"].strip() for m in MODELS)); rnd.shuffle(texts)      # mixed order, no names: you do not see which model wrote what
    cards.append({"id": i, "audio": "data:audio/wav;base64," + base64.b64encode(pathlib.Path(wav[i]).read_bytes()).decode(), "texts": texts})
KEY = secrets.token_hex(16); DONE = D / "refs.json"
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def head(self, c): self.send_response(c); self.send_header("Access-Control-Allow-Origin", "null"); self.send_header("Access-Control-Allow-Headers", "content-type,x-key"); self.end_headers()
    def do_OPTIONS(self): self.head(204)
    def do_POST(self):
        if self.headers.get("x-key") != KEY: return self.head(403)
        d = json.loads(self.rfile.read(min(int(self.headers["Content-Length"]), 10**6))); t = DONE.with_suffix(".tmp"); t.write_text(json.dumps(d, ensure_ascii=False)); t.replace(DONE); self.head(200)
srv = HTTPServer(("127.0.0.1", 0), H)
old = json.loads(DONE.read_text()) if DONE.exists() else {}
PAGE = """<!doctype html><meta charset=utf-8><title>Your voice: 30 short texts</title><style>
body{font:16px/1.5 -apple-system,sans-serif;background:#0f1218;color:#e8eaf0;max-width:760px;margin:0 auto;padding:28px 20px 90px}p{color:#a5adbd}h1{font-size:22px;margin:0}
.c{background:#181d28;border-radius:14px;padding:18px;margin:18px 0;border:2px solid transparent}.c.ok{border-color:#2f7d4f}.c.skip{opacity:.45}.n{color:#a5adbd;font-size:13px}audio{width:100%;margin:8px 0}
button{font:inherit;color:inherit;background:#262d3d;border:0;border-radius:9px;padding:8px 12px;cursor:pointer}button:hover{background:#33405a}.t{display:block;width:100%;text-align:left;margin:6px 0}
textarea{font:inherit;color:inherit;background:#0f1218;border:1px solid #3a4560;border-radius:9px;width:100%;box-sizing:border-box;padding:10px;margin:8px 0;min-height:76px}.g{background:#2f7d4f}
#b{position:fixed;left:0;right:0;bottom:0;background:#181d28;padding:14px;text-align:center}</style>
<h1>Which text is what you said?</h1><p>Play it, click the best text, correct it if needed, then press <b>Correct</b>. Write exactly the words you said. Commas and capitals do not count. Private or unclear: <b>Skip</b>. It saves by itself, and everything stays on this Mac.</p><div id=l></div><div id=b></div>
<script>const C=__C__,S=__S__,L=document.getElementById('l'),B=document.getElementById('b');let ok=true;
const bar=()=>{const n=Object.keys(S).length;B.textContent=(ok?'':'NOT SAVED: tell Claude. ')+n+' of '+C.length+' done'+(n==C.length&&ok?'. Finished, thank you! Tell Claude "done".':'')};
const save=()=>fetch('http://127.0.0.1:__P__/',{method:'POST',headers:{'content-type':'application/json','x-key':'__K__'},body:JSON.stringify(S)}).then(r=>{ok=r.ok}).catch(()=>{ok=false}).then(bar);
const el=(t,c,x)=>{const e=document.createElement(t);if(c)e.className=c;if(x)e.textContent=x;return e};
C.forEach((c,n)=>{const d=el('div','c'),a=el('audio'),t=el('textarea'),y=el('button','g','Correct'),s=el('button','','Skip');a.controls=true;a.src=c.audio;t.setAttribute('aria-label','Text '+(n+1));
const show=()=>{d.className='c'+(S[c.id]?(S[c.id].skip?' skip':' ok'):'')};d.append(el('div','n',(n+1)+' of '+C.length),a);
c.texts.forEach(x=>{const b=el('button','t',x||'(nothing)');b.onclick=()=>{t.value=x;t.focus()};d.append(b)});if(S[c.id]&&S[c.id].text)t.value=S[c.id].text;
const go=v=>{S[c.id]=v;show();save();const q=d.nextElementSibling;if(q)q.scrollIntoView({behavior:'smooth',block:'center'})};
y.onclick=()=>{if(t.value.trim())go({text:t.value.trim()});else t.focus()};s.onclick=()=>go({skip:true});t.oninput=()=>{if(S[c.id]){delete S[c.id];show();save()}};d.append(t,y,' ',s);show();L.append(d)});bar()</script>"""
js = lambda o: json.dumps(o, ensure_ascii=False).replace("<", "\\u003c")
page = D / "page.html"; page.touch(mode=0o600); page.write_text(PAGE.replace("__P__", str(srv.server_port)).replace("__K__", KEY).replace("__S__", js(old)).replace("__C__", js(cards)))
print("ready", len(cards), flush=True); threading.Timer(12 * 3600, srv.shutdown).start(); srv.serve_forever()
