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

Do not modify source code.
