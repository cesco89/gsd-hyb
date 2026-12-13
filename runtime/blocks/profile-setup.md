> **GSD-HYB — choose the project profiles now** (SPEC.md is written; the roadmap is not).
> 1. Read `project.profile` in `.agents/gsd-hyb/config`. If it is not `auto`, skip this block.
> 2. From SPEC.md (and `.gsd/ARCHITECTURE.md` when the project was mapped), propose:
>    - the profiles the project needs, from `code`, `writing`, `research`, `data`, `design`
>      (one line each: why, citing SPEC.md);
>    - the default profile: the one most phases will use.
> 3. Ask the user to confirm or change the proposal, in one message. Wait for the answer.
> 4. Run, with the confirmed values (comma-separated, no spaces):
>    - PowerShell: `{{PS}} set project.profiles=<p1,p2> project.profile=<default>`
>    - Bash: `{{SH}} set project.profiles=<p1,p2> project.profile=<default>`
> 5. When you write the roadmap, end every phase heading's block with a line
>    `**Profile:** <name>` (or `<name>, <name>` for a mixed phase).
