> **GSD-HYB — code index (no tokens).** Before the planner, when it does not run through
> `claude-run` (which does this itself), run `{{PS}} index --phase {N}` (Bash:
> `{{SH}} index --phase {N}`). It writes `.gsd/CODE_INDEX.md`, the project's public definitions;
> the planner reads it and names in each task's `<reuse>` the code to reuse.
