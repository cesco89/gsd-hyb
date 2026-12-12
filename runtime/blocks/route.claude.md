> **GSD-HYB — {{TITLE}} runs on {{LABEL}} via `claude -p`.** Apply this step's
> conditions as written (flags, skips, existing files, banners). Where the step would invoke
> `{{AGENT}}` (delegated mode) or do the work inline, do this instead — never call
> `invoke_subagent` for `{{AGENT}}` and never do the work yourself:
> 1. Write the line `▶ {{ROLE}} → {{LABEL}} · claude -p` as the text of the message that runs the
>    command below (the line is the caption of the call, never a message on its own; a message with the line and no command is a bug).
> 2. In that same message, run this exact command from the project root, replacing
>    only `{N}` with the phase number. Add nothing else (no `--prompt`, no extra text):
>    `claude-run` writes the subagent's prompt itself.
>    - PowerShell: `{{PS}} claude-run --role {{ROLE}} {{ARGS}}`
>    - Bash: `{{SH}} claude-run --role {{ROLE}} {{ARGS}}`
> 3. The command can take several minutes: wait for it to finish (keep checking its status),
>    never end the turn or ask for confirmation while it runs.
> 4. Its output ends with the role's compact Return Contract (`status: ...`). Route on it exactly
>    as this step routes the subagent's result. `status: error` → show the error line to the user
>    and stop the workflow (if it also prints a `usage:` line, fix the arguments and run it once
>    more first); never redo the work inline.
> 5. Then carry on with the rest of this workflow yourself: state updates, `git add`/`git commit`
>    steps and the final banner. `claude -p` subagents never commit `.gsd/` files.
