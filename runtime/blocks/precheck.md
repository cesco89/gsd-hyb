> **GSD-HYB precheck — evidence gathered by commands.** Before verifying phase N (the `phase:` of
> your invocation), run from the project root `{{PS}} precheck --phase N` (Bash:
> `{{SH}} precheck --phase N`), unless `.gsd/phases/N/PRECHECK.md` exists and its `commit:` equals
> the output of `git rev-parse --short HEAD`. Then read PRECHECK.md:
> - a PASS is evidence for the task it names: cite it in VERIFICATION.md instead of running the
>   command again;
> - investigate every FAIL, TIMEOUT and NOT A COMMAND, and judge every profile-check problem;
> - MANUAL entries (checkpoints, `manual:` and `rubric:` checks) are yours to judge.
>
> PRECHECK never decides a must-have: you do, against the codebase and the files themselves.
