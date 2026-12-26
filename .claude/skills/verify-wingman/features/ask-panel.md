# Ask in the panel

⌥Space opens a field; Enter shows an answer with sources, answer styles and a follow-up question.

## Sub-features

- `panel-open`, `panel-ask`, `panel-depth` (Brief / Say it / Deep, ⌘1 ⌘2 ⌘3), `panel-close` (Esc)

## How to get to it (user POV)

- ⌥Space, or menu bar → "Open Wingman". When a brief is due (20 min before to 2 h after the start), the first ⌥Space opens the brief; after Esc, ⌥Space opens Ask. In a meeting it opens by itself when someone asks you something.

## Driving it with verify-wingman

- **Open and ask.** `$S/keys.sh "$RUN_DIR" panel-ask "hotkey,esc,hotkey,ask=When is the holdout read-out planned?" "brief,idle,ask,ask"` → `PASS`; the picture shows the question, an answer with end of March, sources.
- **Asked in a meeting (view).** `--demo-phase asked`, wait 8 s, picture → "You were asked", headline, sources.
- **Answer keys stay out of the way.** `$S/keys.sh "$RUN_DIR" panel-keys "hotkey,esc,hotkey,cmd+up,cmd+3" "brief,idle,ask,ask,ask"` → `PASS`; the picture shows an empty question field and no answer.
- **Close.** `$S/keys.sh "$RUN_DIR" panel-close "hotkey,esc,hotkey,esc" "brief,idle,ask,idle"` → `PASS … panel is hidden`. It checks the window itself, not only the state of the app.

## Gotchas

- The demo meeting starts 18 minutes after launch, so the first ⌥Space shows the brief. From minute 17 the "Started" pill comes, and ⌥Space then means "listen": launch again.
- ⌘1, ⌘2 and typing letters are not driven yet.
- 👍 / 👎 write `feedback.jsonl` in the run's home; cleanup deletes it, so copy it to `evidence/` first.
