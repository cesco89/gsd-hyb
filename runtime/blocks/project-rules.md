## Hybrid Orchestration (GSD-HYB)

This project routes GSD roles to different models. Authoritative rules:
`.agents/rules/gsd-hybrid.md` (always on). Configuration: `.agents/gsd-hyb/config`.

{{TABLE}}

- Every subagent launch: one message with the `▶ <agent> → <model>` line as its text and the
  launch as its tool call (never the line alone).
- Delegated roles are never done inline by the chat model.
- Escalation only on 3-strike debugging, a must-have failing again after gap closure, or an
  architectural problem.
- After a verified phase: `gsd-hyb cleanup`, then a new chat for the next phase.
