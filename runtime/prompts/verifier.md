Agent definition: `.agents/agents/gsd-verifier.md`

Invocation:
```
phase: {{PHASE}}
```

Verify against the codebase, not the SUMMARY claims. gsd-hyb precheck has just written
`.gsd/phases/{{PHASE}}/PRECHECK.md`: use it as the agent definition's precheck block says, and run
every other command you need yourself.
`ACCEPTANCE.md` and `REVIEW.md` in the same folder, when they exist, are inputs too (see the
precheck block of the agent definition).
Write `.gsd/phases/{{PHASE}}/VERIFICATION.md`. Do not modify source code.
