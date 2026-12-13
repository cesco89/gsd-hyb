> **GSD-HYB precheck — evidence gathered by commands.** Before verifying phase N (the `phase:` of
> your invocation), run from the project root `{{PS}} precheck --phase N` (Bash:
> `{{SH}} precheck --phase N`), unless `.gsd/phases/N/PRECHECK.md` exists and its `commit:` equals
> the output of `git rev-parse --short HEAD`. Then read PRECHECK.md:
> - a PASS is evidence for the task it names: cite it in VERIFICATION.md instead of running the
>   command again;
> - investigate every FAIL, TIMEOUT and NOT A COMMAND, and judge every profile-check problem;
> - MANUAL entries (checkpoints, `manual:` and `rubric:` checks) are yours to judge.
>
> - Acceptance checks (when `.gsd/phases/N/ACCEPTANCE.md` exists) were written from SPEC and the
>   plans by a role that could not see the code: a failing one is a failing must-have, unless you
>   show that the check itself is wrong (say why in VERIFICATION.md).
> - When `.gsd/phases/N/REVIEW.md` exists, confirm or reject each `must-fix` finding with your own
>   evidence; a confirmed one is a gap.
>
> PRECHECK never decides a must-have: you do, against the codebase and the files themselves.
