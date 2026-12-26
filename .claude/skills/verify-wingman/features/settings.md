# Settings and connections

Shows which accounts Wingman reads, plus general options and the glossary.

## Sub-features

- `settings-connections`, `settings-general`, `settings-glossary` (⌘S saves)

## How to get to it (user POV)

- Menu bar → "Settings…"

## Driving it with verify-wingman

- **View.** `$S/app.sh "$RUN_DIR" start --demo-phase settings`, wait 4 s, `$S/shot.sh "$RUN_DIR" settings` → tabs Connections, General, Glossary; in demo data every account is "Not connected" or "Connect your … account first".
- **Glossary (service).** `$S/svc.sh "$RUN_DIR" settings '{"glossary":{"PIL":"the pilot project"}}'`, then `$S/svc.sh "$RUN_DIR" settings` lists it.
- **Glossary (unlocked screen).** Add a term, ⌘S, restart the app in this view → still there, and `$S/svc.sh "$RUN_DIR" settings` lists it.

## Gotchas

- Never press Connect: it can write to the real Keychain.
- "Claude (model): Not connected" shows although answers work, because this run uses the Claude Code login instead of a key.
