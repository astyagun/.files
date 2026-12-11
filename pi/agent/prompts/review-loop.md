---
description: Review the current work in a loop until it is clean
argument-hint: "[what to review: files, 'branch main', free text; default: what this session changed]"
---
# Review loop

Loop: reviewer child → vet → fix, until satisfied. You fix; the reviewer is a disposable child process (no MCP; bash only for reproductions in /tmp, never in the workspace).

Review target: $@ (default: what this session changed; if unsure, ask before round 1).

## Round 1 setup

`rm -rf /tmp/review-loop && mkdir -p /tmp/review-loop`

## Each round (max 15)

1. Build `/tmp/review-loop/prompt.md` (the rubric must never enter this conversation):

   ```bash
   RUBRIC="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/git/github.com/earendil-works/pi-review/review.ts"
   awk '
     /^const REVIEW_RUBRIC = `/ { f=1; sub(/^const REVIEW_RUBRIC = `/,""); print; next }
     f { if (/`;$/) { sub(/`;$/,""); print; exit } print }
   ' "$RUBRIC" | sed 's/\\`/`/g' > /tmp/review-loop/prompt.md
   grep -q '^# Review Guidelines' /tmp/review-loop/prompt.md || { echo "rubric extraction failed" >&2; exit 1; }
   ```

   Then append:
   - "Review `<target>`. Only flag issues in the code under review."
   - "Verify each finding before reporting it, report only what you confirmed. Judge severity by actual usage: P0-P2 need a concrete, nameable trigger; speculative hardening is at most P3."
   - "Never modify workspace files, never run builds, never run 'pi' — to check a suspicion, copy the relevant files to /tmp and experiment there. Keep every experiment short and non-interactive (guard blocking commands with your own `timeout`): long-running scripts risk blowing the round's timeout and lose the whole review."
   Plus, via `cat >>`:
   - the project `REVIEW_GUIDELINES.md` if present
   - the diff for diff-able targets (it must include your uncommitted fixes)
   - `/tmp/review-loop/rejections.md` if it exists, under "Already rejected — do not re-raise without new evidence:"

2. Run the reviewer:

   ```bash
   timeout 1800 pi -p --no-session \
     --provider "$PI_PROVIDER" --model "$PI_MODEL" --thinking "$PI_REASONING_LEVEL" \
     --tools read,grep,find,ls,bash --no-mcp \
     "Perform the review described above." < /tmp/review-loop/prompt.md
   ```

3. Vet every finding against the code; you have the design context the reviewer lacks. Before fixing, confirm the failure mode is plausible in normal use — reject speculative findings with a reason. Fix what you accept; append each rejection with its reason to `/tmp/review-loop/rejections.md`.

## Stop conditions

- No findings, or all rejected → stop.
- Two consecutive rounds with only P3 findings → present them, stop.
- A finding needs a user decision → ask the user and stop.
- Reviewer output empty → the round failed, it does not mean "no findings": tell the user and stop.
- Reviewer timed out (`timeout` rc 124) → same: a failed round, not a clean one — tell the user and stop.
- Round 15 → hand the remaining findings to the user, stop.

On every final stop: summarize (rounds, fixes, rejections).
