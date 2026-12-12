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
> `checkpoint` or `blocked` (see 6c).
