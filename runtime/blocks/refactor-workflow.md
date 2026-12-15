---
description: GSD-HYB refactor - behaviour-preserving cleanup of a verified phase, from the findings the scripts gathered
argument-hint: "<phase-number> [--force]"
---

# /refactor Workflow

<role>
You coordinate a cleanup of phase {N} (the number given to /refactor). The scripts find what to
clean up, a refactorer changes the code, and the scripts check every change with the tests and
undo the ones that break something. You never change code, never revert commits and never judge
the result yourself: you run the commands below and route on their `status:` and `next:` lines.
</role>

<process>

## 1. Prepare (no tokens)

Run `{{PS}} refactor --phase {N}` (Bash: `{{SH}} refactor --phase {N}`); add `--force` only when
the user passed it (a phase not verified yet). Route on its `status:` line:
- `skipped`: nothing to clean up. Tell the user in one line and stop.
- `refused` or `error`: show its `error:` line to the user and stop.
- `ready`: go to step 2.

## 2. Refactor

Do exactly what the `next:` line of step 1 says:
- `next: claude-run ...`: write `▶ refactorer · claude -p` as the text of the message that runs
  `{{PS}} claude-run --role refactorer --phase {N}` (Bash: `{{SH}} claude-run --role refactorer --phase {N}`);
  the line is the caption of the call, never a message on its own. Wait for it to finish (it can
  take several minutes; never end the turn while it runs). It checks the commits itself: go to
  step 3 with its final `status:` block.
- `next: invoke gsd-hyb-refactorer ...`: write `▶ gsd-hyb-refactorer` as the text of the message
  that calls `invoke_subagent` for `gsd-hyb-refactorer`, workspace mode `inherit`, with
  `phase: {N}` and `input: .gsd/phases/{N}/REFACTOR-INPUT.md`. When it returns, run
  `{{PS}} refactor --phase {N} --gate --status <its status word>` (Bash:
  `{{SH}} refactor --phase {N} --gate --status <its status word>`) and go to step 3 with its
  `status:` block.

## 3. Route the result

The last block ends with `next:`:
- `none`: show its `refactor:` summary line. Done.
- `escalate`: one more attempt on Claude. Write `▶ refactorer (escalation) · claude -p` as the text
  of the message that runs `{{PS}} claude-run --role refactorer --phase {N} --mode escalation`
  (Bash: `{{SH}} claude-run --role refactorer --phase {N} --mode escalation`), wait for it, then
  show its `refactor:` summary line. Done: there is never a third attempt.
- `ask`: show the `refactor:` summary line and ask the user, in one question, whether to make one
  more attempt with the model named on the `escalation:` line (it uses Claude quota). On yes, run
  it as in `escalate`; on no, stop.
- `stop`: show the `refactor:` summary line and tell the user that the attempts are over; the
  findings left are in `.gsd/phases/{N}/REFACTOR.md`. Done.

Never run the refactorer again on your own, and never redo its work inline.

</process>
