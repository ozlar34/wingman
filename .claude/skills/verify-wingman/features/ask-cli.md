# Ask on the command line

`wingman ask` prints an answer from the user's own memory, then its sources and timing.

## Sub-features

- `cli-ask` full answer with sources. `cli-unknown` says so when the sources do not contain the answer. `cli-health` index state.

## How to get to it (user POV)

- `bin/wingman ask "question"`, `bin/wingman health`

## Driving it with verify-wingman

- **Answer.** `$S/ask.sh "$RUN_DIR" cli-ask "when is the holdout read-out planned?" "end of March"` → `PASS`.
- **Unknown.** `$S/ask.sh "$RUN_DIR" cli-unknown "what is the salary of Maya Chen?"` → `FORMAT OK`; read it: it must say that the sources do not include it, and give no amount.
- **Health.** `$S/ask.sh "$RUN_DIR" cli-health --health` → items from the demo pack, `errors` empty.
- **Exact text.** `$S/selftest.sh` sends a fixed answer through the real command and compares every letter.

## Gotchas

- Read the last words. Until 2026-12-26 the CLI dropped the end of every answer ("Maya Chen's sala"); `selftest.sh` guards this. `ask.sh` cannot see a cut that happens to end like a sentence.
- Wording changes per run. Check facts, not exact text.
