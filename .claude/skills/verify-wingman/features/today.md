# Today and actions

The meetings of today, and open actions with a draft ready to copy.

## Sub-features

- `today-view`, `today-done` (tick an action), `today-draft` (copy draft), `today-recap`

## How to get to it (user POV)

- Menu bar → "Today…", or the desktop widget.

## Driving it with verify-wingman

- **View.** `$S/app.sh "$RUN_DIR" start --demo-phase today`, wait 4 s, `$S/shot.sh "$RUN_DIR" today` → "Team standup" with 2 actions, and "Book the read-out slot" under open actions.
- **Tick (service).** `$S/tick.sh "$RUN_DIR" today-tick "tagging plan"` → `PASS`. Then open the view again and take a picture: the action is gone.
- **Tick (unlocked screen).** Click the box next to an action, then read `$S/svc.sh "$RUN_DIR" board`.

## Gotchas

- Demo times are relative to launch. Late in the evening the later meetings fall on tomorrow, and early in the morning the standup falls on yesterday. That is the seed, not a bug.
- Never press "copy draft": it replaces the clipboard.
- The panel reads `/board`. `/today` has only meetings, no actions.
