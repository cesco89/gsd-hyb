> **GSD-HYB — dependency check (no tokens).** When the research above wrote or changed
> `.gsd/phases/{N}/RESEARCH.md`, run `{{PS}} deps-check --phase {N}` (Bash:
> `{{SH}} deps-check --phase {N}`). Skip it when the researcher ran through `claude-run`, whose
> output already shows the `deps-check:` lines. It checks each package of the Dependencies table
> on its public registry and on OSV.dev (it exists, it is not deprecated or abandoned, no known
> vulnerability in that version) and writes `.gsd/phases/{N}/DEPS-CHECK.md`. Follow its last line:
> - no `next:` line: carry on (warnings are for you to judge);
> - `next: fix the research once ...`: invoke the researcher again exactly as above, with the task
>   it names, then run deps-check once more;
> - `next: stop ...`: show the errors to the user and ask: another package or version (the
>   researcher fixes the table), or this package anyway (`set "deps.registry.skip=<name>"`).
>   plan-check blocks `/execute` until then.
