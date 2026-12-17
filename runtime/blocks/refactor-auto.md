> **GSD-HYB — refactor (refactor=auto).** Only when the verdict is PASS, before this step's own
> work: run `{{PS}} refactor --phase {N}` (Bash: `{{SH}} refactor --phase {N}`), do what its `next:`
> line says (steps 2 and 3 of `.agent/workflows/refactor.md`), then continue here. Never launch the
> refactorer without that command. It spends tokens only when the scripts find something to clean up, and the
> scripts undo every change that breaks a check. Never skip it on PASS; never run it on FAIL.
