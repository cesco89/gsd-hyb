> **GSD-HYB — blocking-bug escalation.** When `gsd-debugger` returns `status: escalate`, or three
> attempts on the same issue have failed, do not stop at the options below: escalate first.
> 1. Make sure `.gsd/DEBUG.md` lists every attempt and the `ruled_out` hypotheses.
> 2. Print exactly this line: `▶ gsd-hyb-escalation → {{LABEL}}`
> 3. In the SAME message (the line is the caption of the call, never a message on its own) call `invoke_subagent` for `gsd-hyb-escalation` (workspace mode
>    `inherit`) with `issue: {description}` and `debug_state: .gsd/DEBUG.md`.
> 4. `status: fixed` → go to step 8. `status: escalate` → show its `next:` line and the options
>    below to the user.
