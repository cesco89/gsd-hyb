> **GSD-HYB — blocking-bug escalation.** When `gsd-debugger` returns `status: escalate`, or three
> attempts on the same issue have failed, do not stop at the options below: escalate first.
> 1. Make sure `.gsd/DEBUG.md` lists every attempt and the `ruled_out` hypotheses.
> 2. Print exactly this line: `▶ escalation → {{LABEL}} · claude -p`
> 3. In the SAME message (the line is the caption of the call, never a message on its own) run `{{PS}} claude-run --role escalation {{ARGS}}`
>    (Bash: `{{SH}} claude-run --role escalation {{ARGS}}`) and wait for it to finish.
> 4. `status: fixed` → go to step 8. `status: escalate` or `error` → show its `next:` line and
>    the options below to the user.
