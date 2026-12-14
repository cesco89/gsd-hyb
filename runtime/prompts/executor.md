Agent definition: `.agents/agents/gsd-executor.md`

Invocation:
```
plan_path: {{PLAN}}
phase: {{PHASE}}{{CONTINUATION}}
```

Read `.gsd/STATE.md` and `PROJECT_RULES.md` first. Execute this plan only. One commit per task,
verified with `git log -1 --oneline`. Write the plan's `*-SUMMARY.md` next to it.
