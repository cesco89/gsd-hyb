> **GSD-HYB — phase closure.** If the phase is complete and verified (Route A or B), after the
> commit of step 9 run `{{PS}} cleanup` (Bash: `{{SH}} cleanup`) and add its one-line summary to
> the output. It removes only subagent worktrees whose branch is already merged, after copying back
> any `.gsd/` artifact that exists only there, and writes `.gsd/HANDOFF.md`. Then suggest a new chat
> for the next phase that starts with `/resume`: it reads STATE.md and HANDOFF.md, nothing older.
> If its output has a `refactor:` line, do what it says before anything else: "ask the user" → ask
> that question in one line, and on yes follow `.agent/workflows/refactor.md` for the phase;
> "refactor=auto" → follow `.agent/workflows/refactor.md` for the phase now, without asking.
