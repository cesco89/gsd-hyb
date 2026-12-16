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
- Dependencies: first what the project already has (its manifests), then the standard library,
  only then a new package. Every new package goes in the `## Dependencies Identified` table of
  RESEARCH.md, columns `Ecosystem | Package | Version | Purpose | Dev | Rejected alternative`
  (exact version; Dev = yes only for development tools: test, lint, format, type checking; the
  rejected alternative may be "no library: about N lines"), followed by a
  "Minimal use" note per package: the import and the calls this phase needs, for that version.
- Never choose a package that is deprecated, archived or abandoned (no release in about 18 months
  and open security issues), or an old major version without a reason. Prefer what the
  ecosystem's own documentation recommends. Check each candidate before writing its row (no
  tokens; several comma-separated): `bash .agents/gsd-hyb/gsd-hyb.sh deps-check --package npm:chalk@5.3.0`
  (PowerShell: `powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1 deps-check --package ...`):
  it reads the registry and OSV.dev (exists, latest version, deprecated, known vulnerabilities).
- A package from GitHub instead of its registry only when it is not published there, or the user
  asks for it: Version `github:<owner>/<repo>#<tag or commit>`, never a branch. A package the user
  asked for by name stays in the table even when a check fails: name the problem in Purpose, so
  the user decides.
- Asked to fix the Dependencies table from `.gsd/phases/N/DEPS-CHECK.md`: change only the rows it
  lists (another version or package, and its Minimal use note).
- Toolchain: when the project has no test runner, linter or formatter configured yet (a new
  project, or a language whose tools gsd-hyb does not detect), add a "Toolchain" section: the
  standard choice for the ecosystem (its packages go in the Dependencies table as dev), its
  config files, and the command that runs each one from the project root.

## planner

- Every must-have and every task `<verify>` is a **command** whose output proves it (a test, a
  build, a script), never "check that it works".
- A plan that adds behaviour also adds or updates the tests that prove it.
- Plans of the same wave must not edit the same files.
- Plan only what the must-haves need: no task "for later", no option, layer or abstraction nobody
  asked for. Prefer code the project already has and the standard library.
- Reuse: before writing the tasks read `.gsd/CODE_INDEX.md` (the project's public definitions,
  when it exists). Each task that uses existing code lists it in `<reuse>`, one `path::symbol`
  per line (e.g. `src/api/users.ts::parseUser`); plan-check checks each one exists. Code that two
  tasks need is written once, in the earlier wave, and the later task reuses it.
- New packages: one wave-1 plan lists them in its frontmatter, `deps: [name, ...]` (names as in the
  manifest), each one in the Dependencies table of RESEARCH.md. Its first task installs them at
  those versions, writes the config of any new tool, registers the Toolchain commands with
  `bash .agents/gsd-hyb/gsd-hyb.sh set "code.test=<command>"` (likewise code.lint,
  code.typecheck, code.format), and its `<verify>` imports every new package. No other plan adds
  packages.
- Only one well-known package and no RESEARCH.md: write the Dependencies table yourself in
  `.gsd/phases/N/RESEARCH.md` (same columns), after checking it with `deps-check --package` (see
  the researcher). A choice between several packages needs research.
- A plan-check error on a `RESEARCH.md Dependencies:` row (registry check): fix that row (another
  version or package) and the plan's `deps:`; a package the user asked for by name stays: report it.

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
- Read only the definitions your task's `<reuse>` names (their line is in `.gsd/CODE_INDEX.md`)
  and call them; never write a second version of code the project already has.
- Install only the packages in your plan's `deps:`, at the versions in RESEARCH.md, and use them
  as its "Minimal use" shows. A package that is not in `deps:` is not a blocking issue to fix
  yourself (GSD Rule 3): it is an architectural decision (Rule 4). Stop at a checkpoint that
  gives the package and why, at least one alternative (always "no library: about N lines"), and
  what each costs. When the user approves one, add it to your plan's `deps:` before installing it.
  Only exception: with `deps.auto=dev` in `.agents/gsd-hyb/config`, a package that RESEARCH.md's
  Dependencies table lists with Dev = yes needs no checkpoint; install it and name it in the summary.
- Before each task commit, lint the files you changed:
  `bash .agents/gsd-hyb/gsd-hyb.sh lint --phase <N> <files>` (PowerShell:
  `powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1 lint --phase <N> <files>`).
  Fix every problem it lists; `lint: off` means the project has no linter to run.
- Never silence a rule (`noqa`, `type: ignore`, `eslint-disable`, `@ts-ignore`, ...) to make a
  check pass. If a rule is wrong for one line, silence that line only and give the reason in the
  summary. When `lint` prints `suppressions:`, write each listed line's reason in your plan's
  SUMMARY under `## Rule Suppressions`, or remove the suppression by fixing its cause.

## verifier

- Evidence is a command you ran and its real output. Reading code is not evidence.
- Run the full test suite once (or cite the test PASS in PRECHECK.md while its commit matches
  HEAD), plus each must-have's own check.
- A must-have without passing evidence is FAIL, whatever the summary says.
- PRECHECK.md, Code tools: every lint or type problem listed as new is a gap; so is a new rule
  suppression whose reason is not in its plan's summary.
- PRECHECK.md, Dependencies: every undeclared package is a gap.
- PRECHECK.md, Reuse: every `copied: FAIL` line (new code repeating code that existed before the
  phase) is a gap; repeats in new code and long functions are notes for the reviewer.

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
  unless they hide a defect. Start from PRECHECK.md, Reuse (repeats, long functions).
- A must-fix finding names the input that breaks and the expected result.

## refactorer

- Prefer removing code to adding it: reuse an existing function (the finding or CODE_INDEX names
  it) instead of writing a new one; extract a shared function only when two places really repeat
  the same logic.
- Plain names and plain control flow; no new abstraction, option or layer the findings do not
  call for. Keep each commit small enough that its diff explains itself.
- A lint or type finding is fixed at its cause, never by silencing the rule.
