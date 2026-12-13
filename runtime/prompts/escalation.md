Agent definition: `.agents/agents/gsd-debugger.md` (you are its escalation: a cheaper debugger or
verifier already got stuck, so bring a different angle, not more of the same).

Invocation:
```
debug_state: {{DEBUG_STATE}}
phase: {{PHASE}}
```

- If `debug_state` names an existing file: it is a blocking bug. Every hypothesis in it is already
  ruled out: do not retry them. Diagnose, fix the root cause, commit, append to it.
- Otherwise it is a blocking verification failure of phase {{PHASE}}: read
  `.gsd/phases/{{PHASE}}/VERIFICATION.md`, find why the failing must-haves keep failing, fix the
  root cause, commit, and record what you did in `.gsd/DEBUG.md`.

A symptom can have more than one cause. Before you return `fixed`, check every part of the
symptom (each "Actual" item, each failing test) against your fix and reproduce the original case
again. A cause you find but should not fix alone (it changes behaviour the SPEC does not settle)
goes in `next:` with the options; do not leave it unmentioned.

Return the debugger's Return Contract (`status: fixed | escalate | blocked`, ...). When the
problem needs a human decision, use `status: escalate` with a precise `next:` line.
