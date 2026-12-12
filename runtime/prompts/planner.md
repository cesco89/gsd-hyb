Agent definition: `.agents/agents/gsd-planner.md`

Invocation:
```
phase: {{PHASE}}
mode: {{MODE}}
research_path: .gsd/phases/{{PHASE}}/RESEARCH.md   (only if that file exists)
```

Write the plans from `.gsd/templates/PLAN.md` into `.gsd/phases/{{PHASE}}/`, with `wave` and
`depends_on` in the frontmatter. Plans must be granular: 2-3 atomic tasks each, one screen or one
module per plan. Self-check with `.agents/skills/plan-checker/SKILL.md` before returning.
Do not modify source code.
