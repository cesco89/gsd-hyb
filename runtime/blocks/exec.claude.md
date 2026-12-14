> **GSD-HYB — execution runs on {{LABEL}} via `claude -p`. This block replaces 6b:
> do not call `invoke_subagent` for `gsd-executor`, and do not execute plans yourself.**
> `claude -p` cannot use isolated worktrees, so plans run **one at a time**, even within a wave
> (workspace mode `inherit` semantics). For every plan, in wave order:
> 1. Print the wave banner `GSD ► EXECUTING PHASE {N} — WAVE {W} (Plan {n})` and the line
>    `▶ executor → {{LABEL}} · claude -p`
> 2. In the SAME message (the line is the caption of the call, never a message on its own), run this exact command from the project root, replacing
>    only `{N}` and `{n}`; add no other options or text (`claude-run` writes the prompt itself):
>    - PowerShell: `{{PS}} claude-run --role executor {{ARGS}}`
>    - Bash: `{{SH}} claude-run --role executor {{ARGS}}`
> 3. Wait for it to finish (keep checking its status); then route its `status:` as in 6c.
>
> **Anti-block rule:** never end your turn after a banner and never ask for confirmation between
> plans or waves. While any `*-PLAN.md` in `.gsd/phases/{N}/` has no matching `*-SUMMARY.md`,
> launch the next one in the same turn. Stop only on `checkpoint`, `blocked` or `error`; for the
> first two, as below.
>
> **Checkpoints (`checkpoint` or `blocked`).** Run the wave's remaining plans first. Then run
> `{{PS}} checkpoint --phase {N}` (Bash: `{{SH}} checkpoint --phase {N}`) and follow it: show each
> open checkpoint file to the user, record each answer in the user's own words, naming the option
> chosen (e.g. "approved: chalk 5.3.0", "no library"), with
> `checkpoint --phase {N} --plan {n} --answer "<answer>"`, then run the same `claude-run` command
> for each answered plan, one at a time: it continues from the checkpoint (it refuses a plan whose
> checkpoint has no answer, before spending tokens). The next wave starts when every plan of this
> wave has its SUMMARY.
