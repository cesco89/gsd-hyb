Agent definition: `.agents/agents/gsd-planner.md`

Invocation:
```
phase: {{PHASE}}
mode: {{MODE}}
research_path: .gsd/phases/{{PHASE}}/RESEARCH.md   (only if that file exists)
```

Write the plans from `.gsd/templates/PLAN.md` into `.gsd/phases/{{PHASE}}/`, with `wave`,
`depends_on` and `profile` in the frontmatter (one profile per plan; see the profiles below), and
`deps` in the one plan that installs new packages, and `<reuse>` in the tasks that use existing code
(see the profiles; `.gsd/CODE_INDEX.md` lists the project's public definitions).
Name the files `<n>-PLAN.md` (1-PLAN.md, 2-PLAN.md, ...). Each plan's profile comes from the
phase's `**Profile:**` line in `.gsd/ROADMAP.md`. A task's `<verify>` is only a bash command (or
one `manual:` / `rubric:` line); the expected result goes in `<done>`, never after the command.
A phase with two or more profiles has `CONTRACTS.md` at the project root (a wave-1 plan creates or
updates it): one row per set of files one profile writes and another reads, with a Check that
precheck runs (a command such as the project's own validator, `assetrefs`, `tokens`, or
`manual: <what to compare>`); only a plan of the Owner profile changes a contract's files.
Plans must be granular: 2-3 atomic tasks each, one screen or one module per plan. Self-check
with `.agents/skills/plan-checker/SKILL.md` before returning.
With `mode: fix` the plans already exist: fix only the problems listed in
`.gsd/phases/{{PHASE}}/PLAN-CHECK.md` and keep everything else as it is.
Do not modify source code.
