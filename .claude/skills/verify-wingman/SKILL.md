---
name: verify-wingman
description: Drive a throw-away copy of Wingman (macOS menu-bar meeting copilot, its local Ask service and the `wingman` command) on fictional demo data and capture proof - window pictures, command transcripts, service state. Use to prove a change to the panel, the Ask service, briefs, Today, settings or the CLI before calling it done. Does not cover live listening or speech accuracy.
---

# Verify Wingman

Main surface: the floating panel (`app/WingmanPanel`). Second: `bin/wingman`. Both talk to `wingmand/ask_service.py` on 127.0.0.1. Run everything from the repo root. Demo data: Acme Robotics; the user is "Jordan".

## Hard limits

- **Microphone:** `app.sh` starts the app with `WINGMAN_NO_LISTEN=1`, so the app itself refuses to listen. Never start Wingman in another way for a test. The same switch blocks "Record speaker sample" and leaves ⌥Space to the real app.
- **Clipboard:** never press Copy, "copy draft" or ⌘C: they replace the user's clipboard. Read a draft with `svc.sh "$RUN_DIR" "actions/draft?id=<action id>"` instead.
- **Keychain:** never press Connect in Settings. The throw-away home does not isolate the Keychain.
- **Real services:** 8787 and 8788 are the user's own. The scripts refuse them. Never use `curl` or `bin/wingman` directly: an empty port means 8787. Use `svc.sh` and `ask.sh`.
- Never run `make_demo_store.py` by hand: it **deletes** `~/.wingman-demo`. `launch.sh` runs a copy with its own HOME.
- Run it on the Mac mini. On the MacBook the panel appears on the user's screen: ask first.

## Launch

```bash
.claude/skills/verify-wingman/scripts/launch.sh        # optional port, default 8931
```

It prints `URL=` and `RUN_DIR=`. Shell variables do not survive between tool calls: write both values out in every later call, or start the call with `S=.claude/skills/verify-wingman/scripts; RUN_DIR=<absolute path>`. The recipes use these names.

It builds this checkout, seeds a throw-away home, starts service and app. Ready = the demo items are indexed. About 15 s with a warm build; the first build and the first model download take minutes. On failure it prints the reason, cleans up and exits: 2 port, 3 build (`build.log`), 4 service (`service.log`), 5 app (`app.log`), 6 setup.

- **After any code change: clean up and launch again.** App and service keep the code from the launch. Doctor fails when the code is different.
- Isolation: the app has its own home and settings. The service and `bin/wingman` run with the real HOME, because the Claude login needs it; their data and profile are inside `$RUN_DIR`.
- Claude calls: your questions; `--demo-phase asked` (also a follow-up); `--demo-phase landed` (writes a recap, which changes Today: use a fresh run). The service builds no briefs by itself here. The API-key provider and brief building are not covered.
- Two runs side by side work on different ports.

## Doctor

`$S/doctor.sh "$RUN_DIR"` is read-only. Any `FAIL`: do not drive; clean up and launch again.

## Drive

```bash
$S/ask.sh "$RUN_DIR" ask-1 "when is the holdout read-out planned?" "end of March"   # the command; PASS needs the expected fact
$S/keys.sh "$RUN_DIR" ask-2 "hotkey,esc,hotkey,ask=Who owns the read-out?" "brief,idle,ask,ask"   # keys, log and picture, also with a locked screen
$S/app.sh "$RUN_DIR" start --demo-phase today                                        # open one view directly
$S/shot.sh "$RUN_DIR" today-1                                                        # picture, also with a locked screen
$S/tick.sh "$RUN_DIR" tick-1 "tagging plan"                                          # mark an action as done, checked
$S/selftest.sh                                                                       # tests these checks and the command's output
$S/qa.sh "$RUN_DIR" qa-1                                                              # 33 questions with known answers, about 20 s
uv run -q python tests/test_service.py                                               # service tests: no network, no model, about 5 s
$S/app.sh "$RUN_DIR" start --feed ME.aiff OTHERS.aiff --demo-keys "hotkey,hotkey,cmd+l,x,x,x,x,x,x,x,x,cmd+l"   # a whole meeting from two sound files (make them with `say -o`), never the microphone
```

- With `--feed`, copy `~/Library/Application Support/FluidAudio/Models/parakeet-ultra` to the same place under `$RUN_DIR/home` first (`cp -Rc`), else the run downloads the speech model.
- Never overwrite `$RUN_DIR/WingmanPanel` in place: macOS then kills it. Delete it first, or launch again.
- `keys.sh` keys: `hotkey` (⌥Space), `esc`, `return`, `tab`, `cmd+l` (Start or Stop listening), `cmd+t` (Today), `cmd+up`, `cmd+3`, `cmd+comma`, `ask=<question>` (no comma in it). First key after 3 s, then one each 1.5 s. Esc, Return and Tab go through the app's key monitor; `hotkey` calls the handler of ⌥Space. It compares the view after each key. `ask=` is refused when the question field is not open. It does not prove that macOS delivers ⌥Space or that the text field takes typed letters.
- `--demo-phase`: `brief`, `today`, `settings`, `asked`, `landed`, `ghost`, `michint`, `listening`, `issue` (no microphone), `recap-error`, `settings-general` (pictures only). It proves how a view **looks with service data**, not that the user can reach it.
- Allow about 4 s for a view, 8 s for an answer.
- Mouse clicks need an unlocked screen: `orca computer get-app-state --app pid:$(cat "$RUN_DIR/app.pid")`. No recipe has been proved with clicks yet.
- Recipes: [`features/README.md`](features/README.md).

## Evidence

In `$RUN_DIR/evidence/`: `build.txt` (commit and a fingerprint of the exact source), `uncommitted.diff`, pictures, transcripts. The scripts never overwrite a proof. A proof shows the action and the result, and for a change of state also a second view. Open every picture and read it; a file that exists proves nothing. Report a path you could not drive as "not proved", with the reason.

## Cleanup

`$S/cleanup.sh "$RUN_DIR"`, always. It stops only this run's processes, deletes the throw-away home and keeps `evidence/` and logs. If it says "not clean", read the reason: run it once more, then ask the user. Never kill by name.
