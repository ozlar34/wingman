# Brief before a meeting

One screen before a meeting: your stake, points to raise, likely questions with answers ready, open threads, people.

## Sub-features

- `brief-view`, `brief-copy` (Copy), `brief-say` (Say it), `brief-close` (Esc)

## How to get to it (user POV)

- The "Next · …" pill from 20 minutes before the meeting, then ⌥Space. Or Today → a meeting with "brief ready".

## Driving it with verify-wingman

- **View.** `$S/app.sh "$RUN_DIR" start --demo-phase brief`, wait 5 s, `$S/shot.sh "$RUN_DIR" brief` → "Pilot planning review", YOUR STAKE, RAISE, LIKELY QUESTIONS, OPEN THREADS and PEOPLE are filled.
- **Enter does not listen in a test copy.** `$S/keys.sh "$RUN_DIR" brief-enter "hotkey,return" "brief,idle"` → `PASS`, and the log has `listening blocked`.
- **Buttons (unlocked screen).** Click "Say it" next to a question → the answer view opens with that question.

## Gotchas

- Enter starts listening in the real app. Never press "Copy": it replaces the clipboard.
- This proves the view, not the building of a brief: the text comes from `brief.json`.
- The demo meeting is 18 minutes after launch. From minute 17 the "Started" pill replaces "Next": launch again for a longer run.
