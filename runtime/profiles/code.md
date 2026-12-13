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

## executor

- One commit per task: `feat(phase-N): <task>` (`fix(...)` for a fix), after its `<verify>`
  command passes. Run it; never predict its output.
- Do not change files outside the plan's `<files>` lists unless a task cannot pass without it;
  say so in the summary.
- The summary lists, for each task, the verify command and the line of its output that proves it.

## verifier

- Evidence is a command you ran and its real output. Reading code is not evidence.
- Run the full test suite once, plus each must-have's own check.
- A must-have without passing evidence is FAIL, whatever the summary says.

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
- A must-fix finding names the input that breaks and the expected result.
