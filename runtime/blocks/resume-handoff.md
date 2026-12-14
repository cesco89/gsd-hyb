> **GSD-HYB — handoff.** If `.gsd/HANDOFF.md` exists, read it right after STATE.md: gsd-hyb wrote it
> when the last phase closed. It names the next phase, its profile, the command to start with and
> any open items. Show its "Next phase" and "Open items" lines in the context below. Do not re-read
> earlier phases' plans or summaries unless an open item needs it. If a phase is half executed,
> run `{{PS}} checkpoint --phase N` (Bash: `{{SH}} checkpoint --phase N`) before `/execute N`: it
> lists plans stopped at a checkpoint and how to resume them.
