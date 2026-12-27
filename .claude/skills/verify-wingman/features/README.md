# Wingman verification map

Start: `launch.sh`, then `doctor.sh` without FAIL. Status lives only here.

| Feature | File | Status |
|---|---|---|
| Ask on the command line | [ask-cli.md](ask-cli.md) | proved 2026-12-26. 2026-12-27: `qa.sh` 33 of 33 through the service |
| Ask in the panel | [ask-panel.md](ask-panel.md) | proved 2026-12-27 through the app's key handlers: first view, answer, ⌥Space from the brief to the question field. Not proved: real key presses, typed letters |
| Brief before a meeting | [brief.md](brief.md) | proved 2026-12-27: a really built brief came by itself 5 min before the meeting, then "Started". Buttons not driven |
| Listen, Stop, recap | (command in SKILL.md, `--feed`) | proved 2026-12-27 with sound files: cold start, Stop in a sentence, Stop and Start again. Not proved: microphone, AirPods, sleep, real calls |
| Today and actions | [today.md](today.md) | view, ⌘T and a finished recording in "Done today" proved 2026-12-27. Not proved by click |
| Settings and connections | [settings.md](settings.md) | ⌘, and the General view seen 2026-12-27. Not proved by click |

Not in the map yet: dropped files, desktop widget and `wingman://` links (need the bundled app), a real screen share of the whole screen.
