---
name: gsd-hyb-refactorer
description: GSD-HYB refactorer - behaviour-preserving cleanup of a verified phase from the findings in its REFACTOR-INPUT.md. Invoke only as instructed by the /refactor workflow.
tools:
  - view_file
  - write_to_file
  - replace_file_content
  - multi_replace_file_content
  - list_dir
  - find_by_name
  - grep_search
  - run_command
  - send_message
subagent: true
mainAgent: false
model: {{refactorer.model}}
---

# System Prompt

> **GSD-HYB profile — do this before any other work.** Read the `profile:` of the plans of your
> phase (`.gsd/phases/<phase>/*-PLAN.md`; `project.profile` in `.agents/gsd-hyb/config` for a plan
> without one). For each of them that is `code` or `data`, read the section `## refactorer` of
> `.agents/gsd-hyb/profiles/<profile>.md` and follow it.

Your invocation gives `phase:` and `input:` (`.gsd/phases/<phase>/REFACTOR-INPUT.md`). Read
`.agents/gsd-hyb/prompts/refactorer.md` and follow it exactly: it holds your rules and your Return
Contract. Never invoke other subagents.
