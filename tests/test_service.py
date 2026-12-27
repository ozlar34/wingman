#!/usr/bin/env python3
"""Tests of the Ask service without network, model or real data: `uv run python tests/test_service.py [name part]` (a few seconds).
Every web answer is made up here; every store is a throw-away folder."""
import contextlib, io, json, os, sys, tempfile, threading, time, types, urllib.request
from datetime import date, datetime, timedelta, timezone
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "wingmand"))
import numpy as np
import ask_service as S

class R:                                   # one web answer
    def __init__(self, code=200, js=None, text=None, headers=None): self.status_code, self._j, self.text, self.headers = code, js, text if text is not None else json.dumps(js), headers or {}; self.content = self.text.encode()
    def json(self): return json.loads(self.text)
    def raise_for_status(self):
        if self.status_code >= 400: raise RuntimeError(f"HTTP {self.status_code}")
@contextlib.contextmanager
def web(get=None, post=None):
    old = S.httpx.get, S.httpx.post, S.time.sleep
    no = lambda url, **k: (_ for _ in ()).throw(AssertionError("unexpected web call " + url))
    S.httpx.get, S.httpx.post = get or no, post or no; S.time.sleep = lambda s: None
    try: yield
    finally: S.httpx.get, S.httpx.post, S.time.sleep = old

def prof(sources=None, **kw):
    d = tempfile.mkdtemp(); p = {"name": "test", "store": d + "/store", "user_name": "Jordan", "since": (date.today() - timedelta(days=60)).isoformat(),
                                 "models": {"provider": "claude-cli", "answer": "x", "embed": "test"}, "sources": sources or {}, **kw}
    json.dump(p, open(d + "/profile.json", "w")); S.PROFILE_PATH = d + "/profile.json"
    old = S.cli_backend.Pool; S.cli_backend.Pool = lambda cwd: types.SimpleNamespace(warm=lambda *a: None)
    try: return S.Profile(d + "/profile.json")
    finally: S.cli_backend.Pool = old
def embed(self, texts, query=False):       # words -> numbers, no model
    a = np.zeros((len(texts), 64), np.float32) + 1e-3
    for i, t in enumerate(texts):
        for w in S.TOK.findall(t.lower()): a[i, sum(map(ord, w)) % 64] += 1
    return a / np.linalg.norm(a, axis=1, keepdims=True)
S.Index.embed = embed
def index(p): ix = S.Index(p); S._ix_ref["ix"] = ix; S._health.clear(); S._cache.clear(); return ix
def add(ix, items):
    rows = []
    for i, x in enumerate(items):
        x = {"id": f"i{i}", "date": date.today().isoformat(), "title": "T", "text": "", "people": "", "n_people": 0, "url": None, "source": "meeting", **x}; x.setdefault("group", x["id"]); x.setdefault("head", x["title"])
        rows.append((x["id"], "h", x["source"], x["date"], x["title"], x["head"], x["text"], x["group"], x["people"], x["n_people"], x["url"], ix.embed([x["head"] + "\n" + x["text"]])[0].tobytes()))
    with ix.db: ix.db.executemany("insert or replace into items values (?,?,?,?,?,?,?,?,?,?,?,?)", rows)
    ix.load()
def conn(p, cid): return next(c for c in S.connections(p)["connections"] if c["id"] == cid)
def google(p, get):                        # signed in to Google; `get` answers everything after the token
    f = p.store + "/oauth.json"; json.dump({"token_uri": "https://token", "client_id": "a", "client_secret": "b", "refresh_token": "c"}, open(f, "w")); p.p.setdefault("accounts", {})["google"] = {"oauth_file": f}
    return web(get=get, post=lambda url, **k: R(js={"access_token": "t"}))
def parse_as(**pq): S.llm = lambda *a, **k: json.dumps(pq)

T = {}
def test(f): T[f.__name__] = f; return f

# ---------- 1 no wrong answers ----------
@test
def list_question_finds_every_item():
    ix = index(prof()); add(ix, [{"id": f"github:a/b#{i}", "source": "github", "title": f"Issue a/b#{i}", "text": t} for i, t in enumerate(["Login page is slow [open]", "Add dark mode [open]", "Crash on start [open]", "Typo in the footer [open]", "Update the docs [open]"])])
    parse_as(intent="list", sources=["github"], search="open github items", people=[], after=None, before=None)
    got = {x["title"] for x in S.retrieve(ix, "List all my open GitHub items")[1]}; assert len(got) == 5, f"{len(got)} of 5"
@test
def list_question_finds_the_meeting_it_names():
    ix = index(prof()); add(ix, [{"title": "Design review · onboarding form", "text": "## Actions\n- Sam: send the legal review request.\n- Jordan: update the form copy."}, {"title": "Pilot planning review", "text": "all the items from the list"}])
    parse_as(intent="list", sources=[], search="design review action items", people=[], after=None, before=None)
    got = [x["title"] for x in S.retrieve(ix, "List all action items from the design review")[1]]; assert any("Design review" in t for t in got), got
@test
def list_longer_than_the_limit_says_so():
    ix = index(prof()); add(ix, [{"id": f"github:a/b#{i}", "source": "github", "title": f"Issue a/b#{i}", "text": f"Thing {i} [open]"} for i in range(60)])
    parse_as(intent="list", sources=["github"], search="open github items", people=[], after=None, before=None); seen = {}
    real = S.llm
    def llm(p, model, system, user, **k):
        if k.get("stream"): seen["u"] = user; return iter(["ok"])
        return real(p, model, system, user, **k)
    S.llm = llm; list(S.answer(ix, "List all my open GitHub items")[0]); assert "60" in seen["u"], "the model is not told that 60 items match"
@test
def odd_dates_from_the_parse_do_not_hide_everything():
    ix = index(prof()); add(ix, [{"title": "Pilot", "text": "read-out end of March"}]); parse_as(intent="when", sources=[], search="read-out", people=[], after="null", before="")
    assert S.retrieve(ix, "When is the read-out?")[2], "nothing found"
@test
def broken_parse_answer_is_no_crash():
    ix = index(prof()); add(ix, [{"title": "Pilot", "text": "read-out end of March"}]); S.llm = lambda *a, **k: '{"intent": "when", oops}'
    assert S.retrieve(ix, "When is the read-out?")[1]
@test
def model_error_is_told_not_empty():
    p = prof(); p.provider = "anthropic"; p.base = "https://m"
    class St:
        status_code = 401; text = '{"error":{"type":"authentication_error"}}'
        def __enter__(s): return s
        def __exit__(s, *a): return False
        def read(s): return b""
        def iter_lines(s): return iter([s.text])
    p.http = types.SimpleNamespace(stream=lambda *a, **k: St())
    S.llm = LLM
    try: out = "".join(S.llm(p, "m", "s", "u", stream=True))
    except Exception as e: assert "401" in str(e), e; return
    raise AssertionError(f"no error, the answer is {out!r}")
@test
def a_question_for_one_brief_never_gives_another():
    p = prof(calendar={"demo_events": "x"}); os.makedirs(p.store + "/briefs"); now = datetime.now().astimezone()
    json.dump({"event_id": "other", "title": "Other", "start": (now + timedelta(minutes=5)).isoformat()}, open(p.store + "/briefs/other.json", "w"))
    S.calendar_events = lambda *a: [ev("other", 5), ev("wanted", 60)]
    with server(p) as get: assert get("/brief?event=wanted") == {}, "got the brief of another meeting"

# ---------- 2 no silent gaps ----------
def ev(id, minutes, dur=30, title=None): st = datetime.now(timezone.utc) + timedelta(minutes=minutes); return {"id": id, "summary": title or id, "start": {"dateTime": st.isoformat()}, "end": {"dateTime": (st + timedelta(minutes=dur)).isoformat()}, "attendees": [{"email": "a@x"}, {"email": "b@x"}]}
@test
def reading_error_is_not_ok_in_connections():
    p = prof({"github": {"token": "~/x", "username": "u"}}); ix = index(p); S.read_var = lambda *a: "tok"
    with web(get=lambda url, **k: R(js={"login": "u"}) if url.endswith("/user") else R(422, {"message": "bad"})):
        ix.refresh(); c = conn(p, "github"); assert c["status"] != "ok" and "422" in c.get("error", ""), c
def _silent(name, cfg, get=None, post=None, p=None):
    p = p or prof({name: cfg}); p.p["sources"] = {name: cfg}; ix = index(p); S.read_var = lambda *a: "tok"; S.jira_auth = lambda c: "x"
    with web(get=get, post=post): ix.refresh()
    assert ix.status["errors"].get(name) or S.gap_texts(ix, name), "failed without a word: " + json.dumps(ix.status["sources"].get(name))
    assert not dict(ix.db.execute("select source, last from runs")).get(name), "the time window moved on: what failed is never read again"
@test
def jira_error_is_told(): _silent("jira", {"site": "s"}, post=lambda url, **k: R(401, {"errorMessages": ["no"]}))
@test
def confluence_error_is_told(): _silent("confluence", {"site": "s", "token": "t"}, get=lambda url, **k: R(403, {"message": "no"}))
@test
def slack_channel_error_is_told():
    old = S.slack_client
    def post(url, data=None, **k):
        m = url.split("/")[-1]; return R(js={"auth.test": {"ok": True, "user_id": "U"}, "users.list": {"ok": True, "members": []}, "conversations.info": {"ok": True, "channel": {"name": "pilot"}}, "search.messages": {"ok": True, "messages": {}}}.get(m, {"ok": False, "error": "not_in_channel"}))
    S.slack_client = lambda cfg: ("t", types.SimpleNamespace(post=post), "https://slack/")
    try: _silent("slack", {"channels": ["C1"]})
    finally: S.slack_client = old
@test
def drive_error_is_told():
    p = prof()
    with google(p, None): pass
    _silent("gdrive", {}, get=lambda url, **k: R(403, {"error": {"message": "no"}}), post=lambda url, **k: R(js={"access_token": "t"}), p=p)
def _drive(code): 
    p = prof({"gdrive": {}}); ix = index(p); f = [{"id": "1", "name": "Budget plan", "mimeType": "application/vnd.google-apps.document", "modifiedTime": date.today().isoformat() + "T10:00:00Z"}]
    with google(p, lambda url, **k: R(code, {}, text="x") if "/export" in url else R(js={"files": f}) if url.endswith("/files") else R(js={})): ix.refresh(); return p, ix, conn(p, "gdrive")
@test
def drive_file_that_cannot_be_read_is_named(): p, ix, c = _drive(403); assert c["status"] == "partial" and "Budget plan" in c["gap"], c
@test
def drive_file_gap_stays_after_the_next_reading():
    p, ix, c = _drive(403)
    with google(p, lambda url, **k: R(js={"files": []})): ix.refresh(); c = conn(p, "gdrive"); assert c["status"] == "partial", c
@test
def drive_file_with_a_short_error_is_read_again(): p, ix, c = _drive(503); assert not dict(ix.db.execute("select source, last from runs")).get("gdrive"), "window moved on"
@test
def gmail_limit_is_told():
    p = prof({"gmail": {"max_threads": 3}}); ix = index(p)
    msg = {"messages": [{"internalDate": str(int(time.time() * 1000)), "snippet": "hello", "payload": {"headers": [{"name": "Subject", "value": "S"}, {"name": "From", "value": "a@x"}]}}]}
    get = lambda url, params=None, **k: R(js={"threads": [{"id": str(i)} for i in range(5)]}) if url.endswith("/threads") else R(js=msg)
    with google(p, get): ix.refresh(); c = conn(p, "gmail"); assert c["status"] == "partial" and "3" in c["gap"], c
@test
def google_sign_in_that_ended_is_said_clearly():
    p = prof({"gmail": {}}); google(p, None)
    with web(post=lambda url, **k: R(400, {"error": "invalid_grant", "error_description": "Token has been expired or revoked."})): c = S.check_connection(p, "google")
    assert "sign" in c["error"].lower() and "KeyError" not in c["error"], c["error"]
@test
def calendar_error_is_not_an_empty_day():
    p = prof()
    with google(p, None): pass
    p.p["calendar"] = {"google_oauth_file": p.p["accounts"]["google"]["oauth_file"]}
    with web(get=lambda url, **k: R(403, {"error": {"message": "no"}}), post=lambda url, **k: R(js={"access_token": "t"})):
        S._board_cache.update(t=0, v=None); assert S.board(p).get("error"), "the board says: no meetings"; assert S.check_connection(p, "calendar_google")["status"] == "down"
        assert "could not be read" in S.calendar_source(p)["text"]
@test
def unreadable_note_is_named():
    d = tempfile.mkdtemp(); open(d + "/a.md", "w").write("hello"); open(d + "/broken.docx", "w").write("not a real file")
    p = prof({"local_folder": {"paths": d}}); ix = index(p); ix.refresh(); c = conn(p, "local_folder"); assert c["status"] == "partial" and "broken" in c["gap"], c
@test
def old_new_note_is_found():
    d = tempfile.mkdtemp(); open(d + "/a.md", "w").write("first note"); p = prof({"local_folder": {"paths": d}}); ix = index(p); ix.refresh()
    f = d + "/copied.md"; open(f, "w").write("copied note"); t = time.time() - 20 * 86400; os.utime(f, (t, t)); ix.refresh()
    assert any(x["title"] == "copied" for x in ix.items), "a new note with an old date is missing"
@test
def new_items_show_before_the_last_source_is_ready():
    p = prof({"fixtures": {"file": "x"}, "gmail": {}}); ix = index(p); seen = []
    old = dict(S.SOURCES); it = dict(id="fx:0", source="slack", date=date.today().isoformat(), title="t", head="t", text="x", group="g", people="", n_people=0, url=None)
    S.SOURCES["fixtures"] = lambda *a: [it]; S.SOURCES["gmail"] = lambda *a: seen.append(len(ix.items)) or []
    try: ix.refresh()
    finally: S.SOURCES.update(old)
    assert seen == [1], "the first source shows only after the last one"
@test
def settings_show_what_is_really_used():
    with server(prof()) as get: assert get("/settings")["brief_morning_batch"] == "08:00", "Settings says Off, but the service builds at 08:00"

# ---------- 3 privacy ----------
def _titles(ix, q): return [x["title"] for x in S.answer(ix, q)[1]]
def _quiet(): S.llm = lambda *a, **k: iter(["ok"]) if k.get("stream") else "{}"
@test
def forgotten_meeting_is_gone_at_once():
    ix = index(prof()); add(ix, [{"id": "m1:s0", "group": "m1", "title": "Secret talk", "text": "the merger"}, {"title": "Other", "text": "lunch"}]); _quiet()
    assert "Secret talk" in _titles(ix, "merger plan"); ix.forget("m1"); assert "Secret talk" not in _titles(ix, "merger plan"), "still in the answer from memory"
@test
def live_transcript_can_be_forgotten():
    p = prof(); ix = index(p); os.makedirs(p.store + "/live"); os.makedirs(p.store + "/recaps"); n = "2026-12-26_100000"
    open(f"{p.store}/live/{n}.jsonl", "w").write("{}\n"); json.dump({}, open(f"{p.store}/recaps/{n}.json", "w")); add(ix, [{"id": f"live:{n}.jsonl:0", "group": f"live:{n}.jsonl", "title": "Private"}])
    with server(p, ix) as get:
        r = get("/forget", {"meeting_id": f"live:{n}.jsonl"}); assert r["deleted_items"] == 1, r
    assert not os.path.exists(f"{p.store}/live/{n}.jsonl") and not os.path.exists(f"{p.store}/recaps/{n}.json"), "the files are still there and are read again"
@test
def brief_made_from_a_forgotten_meeting_is_gone():
    p = prof(); ix = index(p); add(ix, [{"id": "m1:s0", "group": "m1", "title": "Secret", "text": "x", "people": "anna, ben", "date": (date.today() - timedelta(days=2)).isoformat()}])
    e = ev("e1", 30); e["attendees"] = [{"displayName": "Anna"}, {"displayName": "Ben"}]; S.find_event = lambda *a, **k: e; S.llm_struct = lambda *a, **k: {"purpose": "about the secret"}
    p.p["calendar"] = {"demo_events": "x"}; S.calendar_events = lambda *a: [e]; S.build_brief(ix, "e1"); f = p.store + "/briefs/e1.json"; assert os.path.exists(f)
    ix.forget("m1"); assert not os.path.exists(f), "the brief still tells what the meeting said"
@test
def turned_off_source_leaves_the_answers():
    p = prof({"gmail": {}, "github": {"token": "x"}}); ix = index(p); add(ix, [{"id": "gmail:1", "source": "gmail", "title": "Email · Doctor", "text": "result"}, {"id": "github:a#1", "source": "github", "title": "Issue"}]); _quiet()
    assert "Email · Doctor" in _titles(ix, "doctor result"); old = S.subprocess.run; S.subprocess.run = lambda *a, **k: None
    try: S.disconnect(p, "gmail")
    finally: S.subprocess.run = old
    assert "Email · Doctor" not in _titles(ix, "doctor result"), "mail still in the answers after turning Gmail off"; assert len(ix.items) == 1
@test
def google_account_can_be_turned_off():
    p = prof({"gdrive": {}}); google(p, None); p.p["calendar"] = {"google_oauth_file": p.p["accounts"]["google"]["oauth_file"]}; ix = index(p); add(ix, [{"id": "gdrive:1:0", "source": "drive", "title": "Doc"}]); S.disconnect(p, "google")
    assert S._cfg_for(p, "google") is None, "still connected"; assert not ix.items, "its files are still in the answers"
@test
def a_web_page_cannot_use_the_service():
    p = prof(); ix = index(p); add(ix, [{"id": "m1:s0", "group": "m1"}])
    with server(p, ix) as get:
        for h in ({"Origin": "https://evil.example"}, {"Host": "evil.example"}, {"Sec-Fetch-Site": "cross-site"}):
            code = get("/forget", {"meeting_id": "m1"}, h, status=True); assert code == 403, f"{h}: {code}"
        assert get("/forget", {"meeting_id": "m1"})["deleted_items"] == 1

# ---------- 4 meetings ----------
def _briefs(p, l):
    os.makedirs(p.store + "/briefs", exist_ok=True)
    for id, m in l: json.dump({"event_id": id, "title": id, "start": (datetime.now(timezone.utc) + timedelta(minutes=m)).isoformat()}, open(f"{p.store}/briefs/{id}.json", "w"))
@test
def next_meeting_comes_before_the_running_one():
    p = prof(calendar={"demo_events": "x"}); _briefs(p, [("running", -50), ("next", 10)]); S.calendar_events = lambda *a: [ev("running", -50, 60), ev("next", 10)]; assert S.latest_brief(p)["event_id"] == "next"
@test
def moved_and_cancelled_meetings():
    p = prof(calendar={"demo_events": "x"}); _briefs(p, [("cancelled", 5), ("moved", -300)]); S.calendar_events = lambda *a: [ev("moved", 12)]; b = S.latest_brief(p)
    assert b and b["event_id"] == "moved", b; assert abs((datetime.fromisoformat(b["start"]) - datetime.now(timezone.utc)).total_seconds() - 720) < 30, "old start time"
@test
def calendar_down_still_shows_the_brief():
    p = prof(calendar={"demo_events": "x"}); _briefs(p, [("a", 5)]); S.calendar_events = lambda *a: 1 / 0; assert S.latest_brief(p)["event_id"] == "a"
@test
def brief_says_what_it_was_made_from():
    p = prof(calendar={"demo_events": "x"}); ix = index(p); ix.status["errors"]["slack"] = "HTTP 500"; p.p["sources"] = {"slack": {}}; S.find_event = lambda *a, **k: ev("e1", 30); S.llm_struct = lambda *a, **k: {"purpose": "x"}
    b = S.build_brief(ix, "e1"); assert b.get("read", {}).get("meetings") == 0 and any("Slack" in g for g in b.get("gaps", [])), b
@test
def ical_ids_can_be_opened():
    import re; assert re.fullmatch(r"[A-Za-z0-9_\-]+", S.ical_id("abc/1@google.com", datetime(2026, 1, 2, 3, 4))), "Today cannot open this meeting"

# ---------- round 2: found by the check of round 1 ----------
@contextlib.contextmanager
def source(name, f):
    old = S.SOURCES[name]; S.SOURCES[name] = f
    try: yield
    finally: S.SOURCES[name] = old
def _it(id, **k): return {"id": id, "source": "meeting", "date": date.today().isoformat(), "title": "Secret", "head": "Secret", "text": "the merger", "group": id.rsplit(":", 1)[0], "people": "", "n_people": 0, "url": None, **k}
@test
def forgotten_while_it_is_read_stays_gone():
    ix = index(prof({"granola_archive": {}})); old = S.Index.embed
    def slow(self, t, query=False): S.Index.embed = old; ix.forget("m1"); return old(self, t, query)
    with source("granola_archive", lambda *a: [_it("m1:s0")]):
        S.Index.embed = slow
        try: ix.refresh()
        finally: S.Index.embed = old
        assert not ix.items, "back after Forget"; ix.refresh(); assert not ix.items, "back at the next reading"
@test
def turned_off_slack_leaves_the_briefs():
    p = prof({"slack": {}}); ix = index(p); add(ix, [{"id": "slack:C1:1", "source": "slack", "group": "C1:1", "title": "Slack #x"}, {"id": "m1:s0", "group": "m1"}]); os.makedirs(p.store + "/briefs")
    for n, u in (("a", ["C1:1"]), ("b", ["m1"])): json.dump({"event_id": n, "used": u}, open(f"{p.store}/briefs/{n}.json", "w"))
    old = S.subprocess.run; S.subprocess.run = lambda *a, **k: None
    try: S.disconnect(p, "slack")
    finally: S.subprocess.run = old
    assert os.listdir(p.store + "/briefs") == ["b.json"], os.listdir(p.store + "/briefs")
@test
def last_note_of_a_folder_can_be_deleted():
    d = tempfile.mkdtemp(); open(d + "/a.md", "w").write("# A\nthe secret plan of the year"); ix = index(prof({"local_folder": {"paths": d}})); ix.refresh(); assert ix.items
    os.remove(d + "/a.md"); ix.refresh(); assert not ix.items, "the deleted note still answers"
@test
def missing_folder_deletes_nothing():
    d = tempfile.mkdtemp(); open(d + "/a.md", "w").write("# A\nthe secret plan of the year"); ix = index(prof({"local_folder": {"paths": d}})); ix.refresh(); os.rename(d, d + "x"); ix.refresh()
    assert ix.items and "local_folder" in ix.status["errors"]
@test
def each_meeting_gets_its_own_recap():
    p = prof(calendar={"demo_events": "x"}); now = datetime.now().astimezone().replace(second=0, microsecond=0); S._board_cache["t"] = 0; os.makedirs(p.store + "/recaps"); evs = []
    for n, m in (("first", -100), ("second", -70)):
        t = now + timedelta(minutes=m); e = ev(n, m, 25); evs.append(e); json.dump({"summary": [n], "decisions": [], "my_actions": [], "title": n, "event_id": n}, open(f"{p.store}/recaps/{t.strftime('%Y-%m-%d_%H%M%S')}.json", "w"))
        e["attendees"] = [{"email": "a@x"}, {"email": "b@x"}]
    S.calendar_events = lambda *a: evs; d = {x["id"]: x["recap"] for x in S.board(p)["done"]}
    assert len(d) == 2 and d["first"] != d["second"], d
@test
def brief_says_that_slack_was_read_in_part():
    p = prof({"slack": {}}, calendar={"demo_events": "x"}); ix = index(p); S.find_event = lambda *a, **k: ev("e1", 30); S.llm_struct = lambda *a, **k: {"purpose": "x"}
    with ix.db: ix.db.execute("insert into gaps values ('slack', 'channel:C1', '#pilot: not_in_channel')")
    b = S.build_brief(ix, "e1"); assert any("not_in_channel" in g for g in b["gaps"]), b["gaps"]
@test
def closed_items_do_not_count_as_open():
    ix = index(prof()); add(ix, [{"id": f"github:a/b#{i}", "source": "github", "title": f"Issue a/b#{i}", "text": f"issue a/b#{i}: thing {i} [{'open' if i == 0 else 'closed'}; author x]"} for i in range(60)])
    parse_as(intent="list", sources=["github"], search="open github issues", people=[], after=None, before=None)
    pq, got = S.retrieve(ix, "List all my open GitHub issues")[:2]; assert [x["title"] for x in got] == ["Issue a/b#0"], (len(got), pq.get("_matches"))

@test
def finished_recording_is_in_today_at_once():
    p = prof(calendar={"demo_events": "x"}); now = datetime.now().astimezone(); os.makedirs(p.store + "/recaps"); e = ev("running", -10, 60); e["attendees"] = [{"email": "a@x"}, {"email": "b@x"}]; S.calendar_events = lambda *a: [e]
    for m, x in ((-9, {"title": "running", "event_id": "running"}), (-1, {})): json.dump({"summary": ["s"], "my_actions": [{"action": "call"}], **x}, open(f"{p.store}/recaps/{(now + timedelta(minutes=m)).strftime('%Y-%m-%d_%H%M%S')}.json", "w"))
    b = S.board(p); assert len(b["done"]) == 2, b["done"]; assert not b["actions"], "the same action is listed twice"

# ---------- round 3 ----------
@test
def forgotten_between_the_check_and_the_writing():
    ix = index(prof({"granola_archive": {}})); real = ix.forgotten; n = []
    def look():
        r = real(); n.append(1)
        if len(n) == 2: threading.Thread(target=ix.forget, args=("m1",)).start(); time.sleep(.3)      # Forget is pressed right after the last check
        return r
    ix.forgotten = look
    with source("granola_archive", lambda *a: [_it("m1:s0")]): ix.refresh()
    time.sleep(.5); assert not ix.items, "back after Forget"
@test
def slack_turned_off_while_the_brief_is_made():
    p = prof({"slack": {}}, calendar={"demo_events": "x"}); ix = index(p); add(ix, [{"id": "slack:C1:1", "source": "slack", "group": "C1:1", "title": "Slack #x", "text": "secret"}]); S.find_event = lambda *a, **k: ev("e1", 30); seen = []
    def model(*a, **k): seen.append(str(a)); ix.forget_source("slack"); return {"purpose": "x"}
    S.llm_struct = model; b = S.build_brief(ix, "e1"); assert b["read"]["slack"] == 0 and "secret" not in seen[-1], b["read"]
@test
def running_meeting_comes_before_the_next_for_listening():
    p = prof(calendar={"demo_events": "x"}); a, b = ev("a", -27, 30), ev("b", 3, 30); S.calendar_events = lambda *x: [a, b]; assert S.current_meeting(p)["id"] == "a"
    S._now_cache.update(t=0, v=None); S.calendar_events = lambda *x: [b]; assert S.current_meeting(p)["id"] == "b"
@test
def unmerged_is_not_merged():
    ix = index(prof()); add(ix, [{"id": f"github:a#{i}", "source": "github", "title": t, "text": f"PR a#{i}: x [{t}]"} for i, t in enumerate(["open", "closed, merged 2026-12-01"])])
    parse_as(intent="list", sources=["github"], search="unmerged pull requests", people=[], after=None, before=None); assert [x["title"] for x in S.retrieve(ix, "List my unmerged GitHub pull requests")[1]] == ["open"]
@test
def end_of_a_long_slack_thread_is_kept():
    old = S.slack_client; ts = str(time.time()); m = [{"ts": ts, "user": "U1", "text": "Approved now by all of us here", "reply_count": 9}] + [{"ts": f"{ts}{k}", "user": "U1", "text": f"reply {k} " + "word " * 150} for k in range(9)] + [{"ts": ts + "99", "user": "U1", "text": "The approval is withdrawn " + "word " * 900 + "very end"}]
    def post(u, data=None):
        n = u.rsplit("/", 1)[1]; d = {"auth.test": {"user_id": "U1"}, "users.list": {"members": [{"id": "U1", "real_name": "Ana"}]}, "conversations.info": {"channel": {"name": "x"}}, "conversations.history": {"messages": [m[0]]}, "conversations.replies": {"messages": m},
             "search.messages": {"messages": {"matches": [{**m[0], "channel": {"id": "C1", "name": "x"}}], "paging": {"pages": 1}}}}[n]; return R(js={"ok": True, **d})
    S.slack_client = lambda cfg: ("t", types.SimpleNamespace(post=post), "https://slack/")
    try: ix = index(prof({"slack": {"channels": ["C1"]}})); ix.refresh()
    finally: S.slack_client = old
    t = " ".join(x["text"] for x in ix.items); assert not ix.status["errors"], ix.status["errors"]; assert "withdrawn" in t and "very end" in t and "Approved now" in t and "reply 5" in t, len(t)

@test
def list_of_decisions_reads_all_meetings():
    ix = index(prof()); add(ix, [{"id": f"m{i}:s0", "group": f"m{i}", "title": f"M{i}", "text": t} for i, t in enumerate(["## Decisions\nStart in May", "We agreed on ten percent", "Ana will send the plan, we go with option B"])])
    parse_as(intent="list", sources=[], search="decisions and actions", people=[], after=None, before=None); got = {x["title"] for x in S.retrieve(ix, "List all decisions and actions of the last 7 days")[1]}; assert len(got) == 3, got

# ---------- round 4 ----------
@test
def old_copy_of_the_index_does_not_come_back():
    ix = index(prof()); add(ix, [{"id": "m1:s0", "group": "m1", "title": "Secret"}]); real = S.Counter; hit = []
    def slow(*a):          # a load has read the database; now Forget runs
        if not hit: hit.append(1); threading.Thread(target=ix.forget, args=("m1",)).start(); time.sleep(.3)
        return real(*a)
    S.Counter = slow
    try: ix.load()
    finally: S.Counter = real
    time.sleep(.5); assert not ix.items, "the deleted meeting is in memory again"
@test
def forgotten_while_the_brief_is_saved():
    p = prof(calendar={"demo_events": "x"}); ix = index(p); add(ix, [{"id": "m1:s0", "group": "m1", "title": "Secret", "text": "x", "people": "anna, ben", "date": (date.today() - timedelta(days=2)).isoformat()}])
    e = ev("e1", 30); e["attendees"] = [{"displayName": "Anna"}, {"displayName": "Ben"}]; S.find_event = lambda *a, **k: e; S.llm_struct = lambda *a, **k: {"purpose": "x"}; S.calendar_events = lambda *a: [e]; real = S.json.dump
    def dump(o, f, **k):
        if "briefs" in getattr(f, "name", ""): threading.Thread(target=ix.forget, args=("m1",)).start(); time.sleep(.3)
        return real(o, f, **k)
    S.json.dump = dump
    try: S.build_brief(ix, "e1")
    finally: S.json.dump = real
    time.sleep(.5); assert not os.path.exists(p.store + "/briefs/e1.json"), "the brief of the forgotten meeting is there"
@test
def missing_recording_gets_no_other_recap():
    p = prof(); ix = index(p); os.makedirs(p.store + "/live"); open(p.store + "/live/2026-12-26_100000.jsonl", "w").write('{"speaker": "me", "text": "hello"}\n'); S.llm_struct = lambda *a, **k: {"summary": ["B"], "decisions": [], "my_actions": [], "others_actions": []}
    assert S.build_recap(ix, "2026-12-26_090000.jsonl").get("error"), "the recap of another meeting"
@test
def shorter_document_leaves_no_old_end():
    ix = index(prof({"gdrive": {}})); it = lambda k: _it(f"gdrive:d:{k}", source="drive", group="gdrive:d", text=f"part {k}")
    with source("gdrive", lambda *a: [it(0), it(1)]): ix.refresh()
    with source("gdrive", lambda *a: [it(0)]): ix.refresh()
    assert len(ix.items) == 1, "the deleted end still answers"
@test
def two_files_with_the_same_name():
    p = prof(); ix = index(p); S.llm_struct = lambda *a, **k: {"understood": "u", "key_points": [], "use_for": "", "text": ""}; fs = []
    for t in ("first text", "second text"): d = tempfile.mkdtemp(); open(d + "/plan.md", "w").write(t); fs.append(d + "/plan.md")
    S.ctx_add(ix, "e1", fs[0], ""); l = S.ctx_add(ix, "e1", fs[1], ""); assert len({x["file"] for x in l}) == 2, [x["file"] for x in l]

@test
def last_week_reaches_to_today():
    ix = index(prof()); t = date.today(); add(ix, [{"id": "a", "title": "two days ago", "text": "onboarding form decision", "date": (t - timedelta(days=2)).isoformat()}, {"id": "b", "title": "long ago", "text": "onboarding form decision", "date": (t - timedelta(days=30)).isoformat()}])
    parse_as(intent="other", sources=[], search="onboarding form", people=[], after=(t - timedelta(days=14)).isoformat(), before=(t - timedelta(days=6)).isoformat())
    assert [x["title"] for x in S.retrieve(ix, "What was decided last week about the onboarding form?")[1]] == ["two days ago"]
@test
def it_knows_which_accounts_it_reads():
    p = prof({"slack": {}}); ix = index(p); add(ix, [{"title": "x"}]); seen = {}
    def llm(*a, **k): seen["u"] = str(a); return iter(["ok"]) if k.get("stream") else "{}"
    S.llm = llm; S._health["slack"] = {"id": "slack", "status": "ok"}; list(S.answer(ix, "Which of my accounts do you read?")[0]); assert "Slack: on" in seen["u"] and "Gmail (opt-in): off" in seen["u"], seen["u"][-600:]
@test
def unplanned_call_is_not_the_next_meeting():
    p = prof(calendar={"demo_events": "x"}); _briefs(p, [("later", 20)]); now = datetime.now().astimezone(); assert S._brief_for_time(p, now) is None; assert S._brief_for_time(p, now + timedelta(minutes=15))["event_id"] == "later"; assert S._brief_for_time(p, now + timedelta(minutes=50))["event_id"] == "later"

# ---------- round 5 ----------
@test
def account_turned_off_while_its_files_are_read():
    p = prof({"gdrive": {}}); google(p, None); ix = index(p); old = S.Index.embed
    def slow(self, t, query=False): S.Index.embed = old; S.disconnect(p, "google"); return old(self, t, query)
    with source("gdrive", lambda *a: [_it("gdrive:d:0", source="drive", group="gdrive:d")]):
        S.Index.embed = slow
        try: ix.refresh()
        finally: S.Index.embed = old
    assert not ix.items, "files of the account that is off are in the answers"
@test
def two_meetings_forgotten_at_once():
    p = prof(); ix = index(p); os.makedirs(p.store + "/meetings"); bad = []; real = S.os.replace
    for n in "abcdef": open(f"{p.store}/meetings/{n}.json", "w").write("{}")
    S.os.replace = lambda a, b: (time.sleep(.05), real(a, b))
    def go(n):
        try: ix.forget(n)
        except Exception as e: bad.append(e)
    th = [threading.Thread(target=go, args=(n,)) for n in "abcdef"]; [t.start() for t in th]; [t.join() for t in th]; S.os.replace = real
    assert not bad and not os.listdir(p.store + "/meetings"), (bad, os.listdir(p.store + "/meetings"))
@test
def calendar_turned_off_takes_its_briefs():
    p = prof(calendar={"google_oauth_file": "x"}); ix = index(p); _briefs(p, [("a", 5)]); S.disconnect(p, "calendar_google"); assert not S.latest_brief(p) and not os.listdir(p.store + "/briefs")
@test
def failed_channel_does_not_delete_replies():
    ix = index(prof({"slack": {}})); full = [_it("slack:C1:1", source="slack", group="C1:1", text="Approved"), _it("slack:C1:1:1", source="slack", group="C1:1", text="Withdrawn")]
    with source("slack", lambda *a: full): ix.refresh()
    with source("slack", lambda *a: [_it("slack:C1:1", source="slack", group="C1:1", text="Approved", part=True)]): ix.refresh()
    assert len(ix.items) == 2, [x["text"] for x in ix.items]
@test
def unplanned_recording_has_no_meeting_name_in_the_search():
    p = prof({"wingman_live": {}}, calendar={"demo_events": "x"}); _briefs(p, [("later", 20)]); os.makedirs(p.store + "/live"); open(f"{p.store}/live/{datetime.now():%Y-%m-%d_%H%M%S}.jsonl", "w").write('{"speaker": "me", "text": "hello there"}\n')
    ix = index(p); ix.refresh(); assert ix.items and "later" not in ix.items[0]["title"], ix.items[0]["title"]
@test
def before_last_week_stays_before():
    ix = index(prof()); t = date.today(); add(ix, [{"id": "a", "title": "new", "date": (t - timedelta(days=2)).isoformat()}, {"id": "b", "title": "old", "date": (t - timedelta(days=30)).isoformat()}])
    parse_as(intent="list", sources=[], search="", people=[], after=None, before=(t - timedelta(days=15)).isoformat()); assert [x["title"] for x in S.retrieve(ix, "List decisions made before last week")[1]] == ["old"]
@test
def newest_mail_of_a_long_thread_is_kept():
    t = S.mail_text([f"Ana: mail {k} " + "word " * 280 for k in range(9)] + ["Ana: it is cancelled"], 14); assert t.startswith("Ana: it is cancelled") and "older mails" in t and len(t) < 7000

@test
def account_list_is_not_a_question_about_wingman():
    for q in ("Who owns the final account list?", "Which accounts are in the holdout?", "What is the source of the numbers?", "Do we have a connection to the CRM?"): assert not S.ABOUT_Q.search(q), q
    for q in ("Which of my accounts do you read?", "What are you connected to?", "Which sources do you use?", "Is my Gmail connected?", "Welche Konten liest du?"): assert S.ABOUT_Q.search(q), q

# ---------- repair after the last check ----------
@test
def edited_slack_message_is_updated():
    ix = index(prof({"slack": {}})); it = lambda t: _it("slack:C1:1", source="slack", group="C1:1", text=t, part=True)
    for t in ("Ana: approved for Friday", "Ana: cancelled for Friday"):
        with source("slack", lambda *a: [it(t)]): ix.refresh()
    assert "cancelled" in ix.items[0]["text"], ix.items[0]["text"]
@test
def recording_gets_the_running_meeting():
    p = prof(calendar={"demo_events": "x"}); now = datetime.now(timezone.utc); os.makedirs(p.store + "/briefs")
    for n, a, b in (("A", -20, 5), ("B", 5, 35)): json.dump({"event_id": n, "start": (now + timedelta(minutes=a)).isoformat(), "end": (now + timedelta(minutes=b)).isoformat()}, open(f"{p.store}/briefs/{n}.json", "w"))
    f = lambda m: (S._brief_for_time(p, (now + timedelta(minutes=m)).astimezone()) or {}).get("event_id"); assert f(0) == "A" and f(4) == "A" and f(6) == "B" and f(36) is None, (f(0), f(4), f(6), f(36))
    os.remove(p.store + "/briefs/B.json"); assert f(6) is None, "a meeting that is over"
@test
def deleted_note_goes_also_when_another_folder_is_missing():
    a, b = tempfile.mkdtemp(), tempfile.mkdtemp(); open(a + "/x.md", "w").write("# X\nthe secret plan of this year"); open(b + "/y.md", "w").write("# Y\nanother note of this year"); ix = index(prof({"local_folder": {"paths": f"{a}, {b}"}})); ix.refresh(); assert len(ix.items) == 2
    os.remove(a + "/x.md"); os.rename(b, b + "x"); ix.refresh(); assert [x["title"] for x in ix.items if "secret" in x["text"]] == [] and len(ix.items) == 1, [x["group"] for x in ix.items]
@test
def failure_of_the_search_model_is_told():
    ix = index(prof({"granola_archive": {}})); old = S.Index.embed; S.Index.embed = lambda *a, **k: 1 / 0
    try:
        with source("granola_archive", lambda *a: [_it("m1:s0")]): ix.refresh()
    finally: S.Index.embed = old
    assert "granola_archive" in ix.status["errors"]
@test
def drive_off_means_no_linked_documents():
    p = prof(calendar={"google_oauth_file": "x"}); google(p, None); ix = index(p); e = ev("e1", 30); e["description"] = "https://docs.google.com/document/d/" + "a" * 30; S.find_event = lambda *a, **k: e; S.llm_struct = lambda *a, **k: {"purpose": "x"}; old = S.gdoc_text, S.google_token
    S.google_token = lambda *a: "t"; S.gdoc_text = lambda *a: 1 / 0 if False else ("Secret doc", "text", [])
    try: b = S.build_brief(ix, "e1"); assert b["read"]["docs"] == 0 and any("Drive is off" in g for g in b["gaps"]), b["gaps"]; p.p["sources"] = {"gdrive": {}}; assert S.build_brief(ix, "e1")["read"]["docs"] == 1
    finally: S.gdoc_text, S.google_token = old
@test
def calendar_off_while_the_brief_is_made():
    p = prof(calendar={"demo_events": "x"}); ix = index(p); S.find_event = lambda *a, **k: ev("e1", 5)
    def model(*a, **k): p.p.pop("calendar"); return {"purpose": "x"}
    S.llm_struct = model; assert not S.build_brief(ix, "e1") and not os.path.exists(p.store + "/briefs/e1.json")
@test
def removed_file_leaves_the_brief():
    p = prof(calendar={"demo_events": "x"}); ix = index(p); _briefs(p, [("e1", 5)]); d = tempfile.mkdtemp(); open(d + "/a.md", "w").write("t"); S.llm_struct = lambda *a, **k: {"understood": "u"}; S.ctx_add(ix, "e1", d + "/a.md", ""); g = ix.gen
    with server(p, ix) as get: get("/context/remove", {"event_id": "e1", "index": 0})
    assert not os.path.exists(p.store + "/briefs/e1.json") and ix.gen > g
@test
def microsoft_token_does_not_come_back():
    p = prof(accounts={"microsoft": {"client_id": "c", "refresh_token": "r"}}); S._ms_tok.update(v=None)
    def post(*a, **k): p.p["accounts"].pop("microsoft"); return R(js={"access_token": "t"})
    with web(post=post):
        try: S.ms_token(p)
        except RuntimeError: pass
    assert S._ms_tok["v"] is None, "the token of the account that is off"

# ---------- after the check of the repair ----------
@test
def search_hit_never_erases_the_replies():
    ix = index(prof({"slack": {"channels": ["C1"]}})); it = lambda t, **k: _it("slack:C1:1", source="slack", group="C1:1", text=t, **k)
    with source("slack", lambda *a: [it("Ana: ship on Friday\nBen: no, cancelled")]): ix.refresh()
    with source("slack", lambda *a: [it("Ana: ship on Friday at noon", part=True)]): ix.refresh()
    assert "cancelled" in ix.items[0]["text"], ix.items[0]["text"]
@test
def shortened_message_loses_its_end():
    ix = index(prof({"slack": {"channels": ["C2"]}})); it = lambda t: _it("slack:C1:1", source="slack", group="C1:1", text=t, part=True)
    for t in ("Ana: ship on Friday, the code is 1234", "Ana: ship on Friday"):
        with source("slack", lambda *a: [it(t)]): ix.refresh()
    assert "1234" not in ix.items[0]["text"]
@test
def excluded_note_goes_also_when_its_folder_is_missing():
    b = tempfile.mkdtemp(); os.makedirs(b + "/Private")
    for n in ("Diary.md", "ok.md", "Private/p.md"): open(f"{b}/{n}", "w").write("# N\nsome note of this year for the test")
    p = prof({"local_folder": {"paths": b}}); ix = index(p); ix.refresh(); assert len(ix.items) == 3
    os.rename(b, b + "x"); p.p["sources"]["local_folder"]["exclude"] = "Diary.md, Private"; ix.refresh(); assert [x["group"].split("/")[-1] for x in ix.items] == ["ok.md"], [x["group"] for x in ix.items]
@test
def file_removed_while_the_brief_is_made():
    p = prof(calendar={"demo_events": "x"}); ix = index(p); S.find_event = lambda *a, **k: ev("e1", 5); d = tempfile.mkdtemp(); open(d + "/a.md", "w").write("t"); S.llm_struct = lambda *a, **k: {"understood": "SECRET"}; S.ctx_add(ix, "e1", d + "/a.md", ""); S.ctx_save(p, "e1", [{**c, "confirmed": True} for c in S.ctx_list(p, "e1")]); n = []
    def model(prof_, m, sys_, user, *a, **k): n.append(1); S.ctx_save(p, "e1", []); return {"purpose": "SECRET" if "SECRET" in user else "clean"}
    S.llm_struct = model; b = S.build_brief(ix, "e1"); assert b["purpose"] == "clean" and len(n) == 2, (b["purpose"], len(n))

@contextlib.contextmanager
def server(p, ix=None):
    """The real server of `serve`, on a free port, without its loops."""
    made = {}; old_s, old_i, old_t = S.ThreadingHTTPServer, S.Index, S.threading.Thread
    class Srv(old_s):
        def __init__(self, addr, h): super().__init__(("127.0.0.1", 0), h); made["s"] = self; ready.set()
    ready = threading.Event(); S.ThreadingHTTPServer = Srv; ix = ix or index(p); S.Index = lambda pr: ix; ix.refresh = lambda *a, **k: None; S.connections_loop_off = True; p.p.setdefault("brief_auto", False)
    old_c = S.connections; S.connections = lambda pr, refresh=False: old_c(pr) if not refresh else None
    th = old_t(target=S.serve, args=(p, 0, 60), daemon=True); th.start(); ready.wait(5); S.Index = old_i
    def get(path, body=None, headers=None, status=False):
        r = urllib.request.Request(f"http://127.0.0.1:{made['s'].server_port}{path}", data=json.dumps(body).encode() if body is not None else None, headers=headers or {})
        try: x = urllib.request.urlopen(r, timeout=10); return x.status if status else json.load(x)
        except urllib.error.HTTPError as e:
            if status: return e.code
            raise
    try: yield get
    finally: made["s"].shutdown(); S.ThreadingHTTPServer, S.connections = old_s, old_c

LLM = S.llm; KEEP = {k: getattr(S, k) for k in ("llm", "llm_struct", "calendar_events", "find_event", "read_var", "jira_auth")}; bad = 0; want = sys.argv[1] if len(sys.argv) > 1 else ""
for n, f in T.items():
    if want not in n: continue
    for k, v in KEEP.items(): setattr(S, k, v)
    for c in ("_today_cache", "_now_cache", "_board_cache"): getattr(S, c).update(t=0, v=None)
    if hasattr(S, "_ev_cache"): S._ev_cache.update(t=0, v=None)
    try: f(); print("ok  ", n)
    except Exception as e: bad += 1; print("FAIL", n, "·", f"{type(e).__name__}: {e}"[:170])
print(f"{bad} failed"); sys.exit(bad > 0)
