> **GSD-HYB — refactor (refactor=auto).** Only when the verdict is PASS, before this step's own
> work: follow steps 1 to 3 of `.agent/workflows/refactor.md` for this phase (without `--force`),
> then continue here. It spends tokens only when the scripts find something to clean up, and the
> scripts undo every change that breaks a check. Never skip it on PASS; never run it on FAIL.
