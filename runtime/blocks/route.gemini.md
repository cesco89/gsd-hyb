> **GSD-HYB — {{TITLE}} runs as the native subagent `{{AGENT}}` on {{LABEL}}.**
> 1. Call `invoke_subagent` for `{{AGENT}}` now, with the invocation prompt below, in a message
>    whose text is exactly `▶ {{AGENT}} → {{LABEL}}`. The line is the caption of the call, never
>    a message on its own: a message with that line and no tool call is a bug. Never do this
>    work inline while `invoke_subagent` is available; never ask for confirmation.
> 2. When it returns, if an artifact it reports (e.g. a `.md` under `.gsd/`) is missing from this
>    workspace, run `{{PS}} sync` (Bash: `{{SH}} sync`) before continuing. If sync prints a
>    `refactor:` line, follow `.agent/workflows/refactor.md` for that phase first, without asking.
> 3. Then carry on with the rest of this workflow yourself: state updates, `git add`/`git commit`
>    steps and the final banner.
