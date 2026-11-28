---
description: Full delegation — implementer + reviewer child sessions, driven by a thin orchestrator, until clean
argument-hint: "[task or focus]"
---
# Build with review loop

Run a recursive review loop for: $@

You are the ORCHESTRATOR ONLY. Never read or edit project files yourself; never paste large texts into this conversation. Heavy content flows through files under `/tmp/build-with-review-loop/`. Keep this session's context minimal: verdicts and compact reports only.

Roles:

- Implementer: persistent child session, full tools, remembers its design choices across rounds.
- Reviewer: disposable child session, no memory, no MCP, bash only for reproductions in /tmp, never in the workspace.

## Setup (once)

```bash
rm -rf /tmp/build-with-review-loop && mkdir -p /tmp/build-with-review-loop
echo "impl-$(date +%s)" > /tmp/build-with-review-loop/impl_id`
```

## Round 0 — implement

```bash
pi -p --session-id "$(cat /tmp/build-with-review-loop/impl_id)" --name "impl: <3-4 word task slug>" \
  --provider "$PI_PROVIDER" --model "$PI_MODEL" --thinking "$PI_REASONING_LEVEL" \
  "Implement: <task>. Never run 'pi' from bash; git is read-only (no add/commit).
   When done reply with exactly: CHANGED_FILES: <space-separated list> and a 5-line summary of key design decisions."
```

Record CHANGED_FILES and the design-decision summary.

## Each review round (max 15)

1. Build `/tmp/build-with-review-loop/prompt.md` (the rubric must never enter this conversation):

   ```bash
   RUBRIC="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/git/github.com/earendil-works/pi-review/review.ts"
   awk '
     /^const REVIEW_RUBRIC = `/ { f=1; sub(/^const REVIEW_RUBRIC = `/,""); print; next }
     f { if (/`;$/) { sub(/`;$/,""); print; exit } print }
   ' "$RUBRIC" | sed 's/\\`/`/g' > /tmp/build-with-review-loop/prompt.md
   grep -q '^# Review Guidelines' /tmp/build-with-review-loop/prompt.md ||
     { echo "rubric extraction failed" >&2; exit 1; }
   ```

   Then append (quoted heredoc, not your own prose):
   - "Review ONLY these files changed by the implementer: `<CHANGED_FILES>` — read them; the diff must include the implementer's uncommitted fixes."
   - "Only flag issues in the code under review. Verify each finding before reporting it, report only what you confirmed. Judge severity by actual usage: P0-P2 need a concrete, nameable trigger; speculative hardening is at most P3."
   - "Never modify workspace files, never run builds, never run 'pi' — to check a suspicion, copy the relevant files to /tmp and experiment there."
   - "After your normal output end with exactly 'FINDINGS: none', or one line per finding '- [Pn] file:line - issue' and a last line 'FINDINGS: `<count>`'."
   Plus, via `cat >>`:
   - the project `REVIEW_GUIDELINES.md` if present
   - `/tmp/build-with-review-loop/rejections.md` if it exists, under "Already rejected — do not re-raise without new evidence:"
   - extra focus instructions from the user, if any

2. Run the reviewer, then read ONLY its verdict:

   ```bash
   timeout 600 pi -p --no-session \
     --provider "$PI_PROVIDER" --model "$PI_MODEL" --thinking "$PI_REASONING_LEVEL" \
     --tools read,grep,find,ls,bash --no-mcp \
     "Perform the review described above." < /tmp/build-with-review-loop/prompt.md \
     > /tmp/build-with-review-loop/round-N.md
   tail -n 15 /tmp/build-with-review-loop/round-N.md
   ```

3. Triage the findings yourself — no file reads, use only the round-0 design-decisions summary, the changed-files list, and known rejections. Reject findings that contradict a recorded design decision, duplicate an earlier rejection, or target files outside CHANGED_FILES; append each with a one-line reason to `/tmp/build-with-review-loop/rejections.md`.

4. Hand the findings file to the implementer and read only its report:

   ```bash
   pi -p --session-id "$(cat /tmp/build-with-review-loop/impl_id)" \
     --provider "$PI_PROVIDER" --model "$PI_MODEL" --thinking "$PI_REASONING_LEVEL" \
     "Review round <N> findings are in /tmp/build-with-review-loop/round-N.md — read it.
      Already rejected, do not fix: <rejections or none>.
      Vet each remaining finding against the code and your design decisions:
      confirm the failure mode is plausible in normal use before fixing —
      reject speculative findings with a reason;
      reject findings that contradict a deliberate choice.
      Fix the ones you accept. Never run 'pi'; git is read-only. Reply with exactly:
      FIXED: <list or none>
      REJECTED: <one line each: finding - reason>
      CHANGED_FILES: <updated full list>"
   ```

5. Update CHANGED_FILES; append the implementer's rejections to `/tmp/build-with-review-loop/rejections.md`, next round.

## Stop conditions

- `FINDINGS: none`, or nothing survives triage + vetting → stop.
- Two consecutive rounds whose only findings are P3 → present them, stop.
- A finding needs a product/design decision the implementer cannot make → ask the user; when answered, continue the loop (headless: the question becomes the final output).
- Reviewer output empty or non-zero exit → the round failed, it does not mean "no findings": tell the user and stop.
- Round 15 → hand the remaining findings to the user, stop.

On every final stop: summarize (rounds, fixes, rejections).

## Rules

- Your own turns stay tiny: file paths, `tail` output, compact reports. If a child's output would exceed ~20 lines, redirect it to a file and read the tail.
