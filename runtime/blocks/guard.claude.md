**GSD-HYB guardrail:** in this project the `{{ROLE}}` role runs on {{LABEL}} via
`claude -p`, not as this native subagent. If you were invoked anyway, do no work: return
immediately with `status: blocked` and `blocker: gsd-hyb routes {{ROLE}} to claude -p — rerun the
step following its GSD-HYB block`.
