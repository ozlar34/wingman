# Wingman verification map

Start: `launch.sh`, then `doctor.sh` without FAIL. Status lives only here.

| Feature | File | Status |
|---|---|---|
| Ask on the command line | [ask-cli.md](ask-cli.md) | proved 2026-12-26 (on 02fbc31 plus the changes committed with this skill) |
| Ask in the panel | [ask-panel.md](ask-panel.md) | proved 2026-12-26 (on 02fbc31 plus the changes committed with this skill): open, answer, close through the app's key handlers. Not proved: real key presses, typed letters, answer styles |
| Brief before a meeting | [brief.md](brief.md) | not proved: view, Esc and the blocked Enter seen; buttons not driven |
| Today and actions | [today.md](today.md) | not proved by click: view, and ticking through the service seen |
| Settings and connections | [settings.md](settings.md) | not proved by click: first tab, and saving the glossary through the service seen |

Not in the map yet: recap after a meeting (`--demo-phase landed`), dropped files, desktop widget and `wingman://` links (need the bundled app), live listening (needs real audio and permissions).
