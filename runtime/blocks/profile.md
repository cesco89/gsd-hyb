> **GSD-HYB profile — do this before any other work.** You are the `{{ROLE}}` role. The files in
> `.agents/gsd-hyb/profiles/` say how each kind of work (code, writing, research, data, design, ...)
> is done and what counts as evidence for it.
> 1. Find the profile(s) that apply to you:
>    - executor: the `profile:` field in the frontmatter of your plan;
>    - verifier: the `profile:` field of every `*-PLAN.md` of the phase;
>    - planner: every profile in `project.profiles`; the phase's `**Profile:**` line in
>      `.gsd/ROADMAP.md` says which of them this phase uses. Give each plan one of those; a plan
>      with any other profile states why in its objective;
>    - any other role, and any plan without `profile:`: `project.profile`.
>
>    `project.profiles` and `project.profile` are in `.agents/gsd-hyb/config`; read it only when
>    you need one of them.
> 2. If the profile you need is `auto` or empty, do nothing else: return `status: blocked` with
>    the reason `project profile not set: run /gsd-hyb profile`.
> 3. Read the section `## {{ROLE}}` of `.agents/gsd-hyb/profiles/<profile>.md` for each profile
>    and follow it for the whole task. It adds to this agent's rules; on what counts as evidence
>    or as done, the profile wins.
> 4. Planner: a task's `<verify>` holds only what precheck can run with bash, one or more
>    command lines; judgements go last, one `manual: <check>` or `rubric: <criterion>` per line
>    (from the first of them on, nothing is run: the verifier judges it). Never add prose to a
>    command (not `pytest -q (exit 0)`): the expected result goes in `<done>`.
>    In a phase with two or more profiles, a wave-1 plan creates or updates `CONTRACTS.md` at the
>    project root: one row per set of files one profile writes and another reads, columns
>    `Contract | Files | Owner | Readers | Check`. Check is a command precheck runs (for a format
>    the project owns, such as scene files, the project's own validator), `assetrefs` (asset paths
>    named in the files are rows of `ASSETS.md`), `tokens` (colours come from
>    `DESIGN_TOKENS.json`) or `manual: <what to compare>`. Only a plan of the Owner profile
>    changes a contract's files.
> 5. Write `profile: <name>` in the frontmatter of every `.gsd/` file you create (plans,
>    summaries, reports).
