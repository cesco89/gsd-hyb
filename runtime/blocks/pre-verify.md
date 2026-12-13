> **GSD-HYB — {{TITLE}} before verification ({{LABEL}} via `claude -p`).** After all waves
> complete and before the verifier below, in delegated and inline mode alike:
> 1. Write the line `▶ {{ROLE}} → {{LABEL}} · claude -p` as the text of the message that runs the
>    command (the line is the caption of the call, never a message on its own).
> 2. In that same message run, replacing only `{N}`:
>    `{{PS}} claude-run --role {{ROLE}} --phase {N}` (Bash: `{{SH}} claude-run --role {{ROLE}} --phase {N}`).
>    Wait for it to finish; never end the turn while it runs.
> 3. `status: skipped` (nothing to do for this phase) or any other status: carry on with the
>    verification. Only `status: error` with a `usage:` line means fixing the arguments and running
>    it once more. Never do this role's work yourself; the verifier reads its file.
