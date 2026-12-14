Agent definition: `.agents/agents/gsd-researcher.md`

Invocation:
```
mode: {{MODE}}
phase: {{PHASE}}
```

- `mode: research`: derive the research questions yourself from the phase's entry in
  `.gsd/ROADMAP.md` and from `.gsd/SPEC.md`; pick the discovery level the phase needs. Write
  `.gsd/phases/{{PHASE}}/RESEARCH.md`, citing findings with file:line.
- `mode: map`: map the codebase; write `.gsd/ARCHITECTURE.md` and `.gsd/STACK.md`.
- `mode: fix`: `.gsd/phases/{{PHASE}}/RESEARCH.md` exists and the dependency check found errors:
  fix only the rows of the Dependencies table that `.gsd/phases/{{PHASE}}/DEPS-CHECK.md` lists
  (another version or package, and its "Minimal use" note); keep everything else as it is. A
  package the user asked for by name stays: say so in your reply.

Do not modify source code.
