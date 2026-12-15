> **GSD-HYB — routing the verdict.**
> - **PASS:** after step 6 (commit), close the phase: run `{{PS}} cleanup` (Bash: `{{SH}} cleanup`)
>   and show its summary to the user. It only removes subagent worktrees already merged and writes
>   `.gsd/HANDOFF.md`; suggest a new chat for the next phase, starting with `/resume`. If its output
>   has a `refactor:` line, do what it says before anything else: "ask the user" → ask that
>   question in one line, and on yes follow `.agent/workflows/refactor.md` for the phase;
>   "refactor=auto" → follow `.agent/workflows/refactor.md` for the phase now, without asking.
> - **FAIL, blocking:** escalate instead of writing more gap plans when a must-have that already
>   failed in a previous verification of this phase (gap closure already executed) fails again,
>   or the verifier reports a cross-cutting architectural problem. Print
>   `▶ gsd-hyb-escalation → {{LABEL}}` and in the SAME message (the line is only the caption of the call) call `invoke_subagent` for
>   `gsd-hyb-escalation` (workspace mode `inherit`) with: `phase: {N}`, the failing must-haves,
>   and `report: .gsd/phases/{N}/VERIFICATION.md`. Show its `status:` and `next:` lines to the user.
> - **FAIL, otherwise:** continue below (gap closure plans).
