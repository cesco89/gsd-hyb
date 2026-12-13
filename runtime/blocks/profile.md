> **GSD-HYB profile — do this before any other work.** You are the `{{ROLE}}` role. The files in
> `.agents/gsd-hyb/profiles/` say how each kind of work (code, writing, research, data, design, ...)
> is done and what counts as evidence for it.
> 1. Find the profile(s) that apply to you:
>    - executor: the `profile:` field in the frontmatter of your plan;
>    - verifier: the `profile:` field of every `*-PLAN.md` of the phase;
>    - planner: every profile in `project.profiles`;
>    - any other role, and any plan without `profile:`: `project.profile`.
>
>    `project.profiles` and `project.profile` are in `.agents/gsd-hyb/config`; read it only when
>    you need one of them.
> 2. If the profile you need is `auto` or empty, do nothing else: return `status: blocked` with
>    the reason `project profile not set: run /gsd-hyb profile`.
> 3. Read the section `## {{ROLE}}` of `.agents/gsd-hyb/profiles/<profile>.md` for each profile
>    and follow it for the whole task. It adds to this agent's rules; on what counts as evidence
>    or as done, the profile wins.
> 4. Write `profile: <name>` in the frontmatter of every `.gsd/` file you create (plans,
>    summaries, reports).
