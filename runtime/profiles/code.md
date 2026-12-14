---
profile: code
summary: Software. Evidence is a command and its real output (tests, build, lint).
artifacts:
commit_type: feat
checks:
---

# Profile: code

GSD's own rules already describe software work. This profile only makes the evidence standard
explicit so that every role applies the same one.

## researcher

- Prefer primary sources: the project's code (cite `file:line`), official documentation, release
  notes. Record the versions you checked.
- For every option you compare, state what it costs to adopt and what it rules out later.

## planner

- Every must-have and every task `<verify>` is a **command** whose output proves it (a test, a
  build, a script), never "check that it works".
- A plan that adds behaviour also adds or updates the tests that prove it.
- Plans of the same wave must not edit the same files.
- Plan only what the must-haves need: no task "for later", no option, layer or abstraction nobody
  asked for. Prefer code the project already has and the standard library.

## executor

- One commit per task: `feat(phase-N): <task>` (`fix(...)` for a fix), after its `<verify>`
  command passes. Run it; never predict its output.
- Do not change files outside the plan's `<files>` lists unless a task cannot pass without it;
  say so in the summary.
- The summary lists, for each task, the verify command and the line of its output that proves it.
- Write the least code that does the task, simple rather than clever: plain names, no speculative
  parameters, abstractions or functions. A short comment only where the purpose is not obvious.
- Reuse what the project already has. Extract a shared function at the second real use, not
  before.
- Before each task commit, lint the files you changed:
  `bash .agents/gsd-hyb/gsd-hyb.sh lint --phase <N> <files>` (PowerShell:
  `powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1 lint --phase <N> <files>`).
  Fix every problem it lists; `lint: off` means the project has no linter to run.
- Never silence a rule (`noqa`, `eslint-disable`, `@ts-ignore`, ...) to make a check pass. If a
  rule is wrong for one line, silence that line only and give the reason in the summary.

## verifier

- Evidence is a command you ran and its real output. Reading code is not evidence.
- Run the full test suite once (or cite the test PASS in PRECHECK.md while its commit matches
  HEAD), plus each must-have's own check.
- A must-have without passing evidence is FAIL, whatever the summary says.
- PRECHECK.md, Code tools: every lint or type problem listed as new is a gap; so is a new rule
  suppression whose reason is not in its plan's summary.

## debugger

- Reproduce with a command first; when possible, write a failing test that shows the bug and keep
  it after the fix.
- The fix is done when that test and the full suite pass.

## escalation

- Look for the cause the cheaper agents could not see: shared state, ordering, environment,
  versions, a wrong assumption in the plan itself.
- If the right fix changes the architecture or a must-have, stop and return `status: escalate`
  with the options and their cost.

## acceptance

- One script per must-have: call the public interface named in SPEC or the plans (function,
  CLI command, HTTP route) with real inputs and assert exact outputs, plus one invalid input.
- Never assert only that something runs or returns non-empty output.

## reviewer

- Look for what tests miss: unhandled error paths, inputs the SPEC allows but the code rejects
  (or the reverse), duplicated logic, names that contradict behaviour, missing tests for a
  must-have.
- Clean code: dead code, functions or options nothing uses, abstractions with one caller,
  comments that repeat the code, clever code where plain code would do. These are `should-fix`
  unless they hide a defect.
- A must-fix finding names the input that breaks and the expected result.
