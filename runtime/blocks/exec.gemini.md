> **GSD-HYB — execution runs as the native subagent `gsd-executor` on {{LABEL}}.**
> For every plan of the wave:
> 1. Print the wave banner `GSD ► EXECUTING PHASE {N} — WAVE {W} (Plan {n})` and the line
>    `▶ gsd-executor → {{LABEL}}`
> 2. In the SAME message, call `invoke_subagent` for `gsd-executor` with the invocation prompt
>    below (the line is the caption of the call, never a message on its own; a message with it and no tool call is a bug). Never execute a plan inline while `invoke_subagent` is available.
>
> **Anti-block rule:** never end your turn after a banner and never ask for confirmation between
> plans or waves. When an executor returns `complete`, check `.gsd/phases/{N}/`: while any
> `*-PLAN.md` has no matching `*-SUMMARY.md`, launch the next one in the same turn. Stop only on
> `checkpoint` or `blocked`, as below.
>
> **No worktrees.** When a launch in a worktree fails ("VCS type Unknown", "refusing to branch"),
> Antigravity does not see the git repository (e.g. `git init` ran after the folder was opened).
> Tell the user once to close and reopen the folder, and from then on run the plans of every wave
> **one at a time, in the project** (workspace mode `inherit`): never two executors in one folder.
>
> **Checkpoints (`checkpoint` or `blocked`).** Do not stop the other plans of the wave: let the
> running subagents finish. Then run `{{PS}} checkpoint --phase {N}` (Bash: `{{SH}} checkpoint
> --phase {N}`) and follow it: show each open checkpoint file to the user, record each answer in
> the user's own words, naming the option chosen (e.g. "approved: chalk 5.3.0", "no library"), with
> `checkpoint --phase {N} --plan {n} --answer "<answer>"` (if it says to
> merge a branch first, merge it and run it again), then resume each answered plan **one at a
> time, in the project** (workspace mode `inherit`): invoke `gsd-executor` with the invocation
> prompt plus the line `continuation: .gsd/phases/{N}/{n}-CHECKPOINT.md`. Never relaunch a plan
> that has an unresolved `{n}-CHECKPOINT.md` without that line. The next wave starts when every
> plan of this wave has its SUMMARY.
