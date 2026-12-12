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
> launch the next one in the same turn. Stop only on `checkpoint`, `blocked` or `error`.
