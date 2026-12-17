> **GSD-HYB — before starting the next wave**, make sure every `*-SUMMARY.md` of this wave exists
> in this workspace. If one was written only inside a subagent worktree, run `{{PS}} sync`
> (Bash: `{{SH}} sync`): it copies `.gsd/` artifacts back (a newer rewrite replaces the
> project's copy, which is backed up first).
> Then commit them, as separate commands: `git add .gsd/phases/{N}/` and
> `git commit -m "docs(phase-{N}): wave {W} summaries"` (skip the commit if nothing is staged).
> Finally run `{{PS}} lint-artifacts --phase {N}` (Bash: `{{SH}} lint-artifacts --phase {N}`). If
> it reports problems, show them to the user in one line each and continue: they do not stop
> the workflow. Then do what its `next:` line says, in the same turn: the next wave or, after the
> last one, the optional roles and the verifier.
