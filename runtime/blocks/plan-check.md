> **GSD-HYB — plan check (no tokens).** After the plans are written and before step 8, run
> `{{PS}} plan-check --phase {N}` (Bash: `{{SH}} plan-check --phase {N}`). Skip it only when the
> planner ran through `claude-run`, whose output already shows the `plan-check:` lines.
> It checks the plans' frontmatter, every `<verify>` command, and files shared by plans of the
> same wave, and writes `.gsd/phases/{N}/PLAN-CHECK.md`. Follow its last line:
> - no `next:` line: the plans passed (warnings are for you to judge); carry on with step 8;
> - `next: fix the plans once ...`: invoke the planner again exactly as in step 6 (same
>   subagent or the same `claude-run` command with `--mode fix`), with the task it names, then
>   run plan-check once more;
> - `next: stop ...`: show the errors to the user and stop; do not run `/execute`.
