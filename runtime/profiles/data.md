---
profile: data
summary: Data analysis and pipelines. Evidence is a re-run from raw data that reproduces the reported numbers.
artifacts: DATA_DICTIONARY.md
commit_type: data
checks:
---

# Profile: data

Every number in a deliverable must be reproducible by running the project's scripts or notebooks
from the raw data. `DATA_DICTIONARY.md` describes each dataset and column: source, unit, type,
allowed values, how missing values are handled.

## researcher

- Profile the data before proposing methods: sizes, types, missing values, ranges, duplicates.
  Put the commands and their output in the research report.
- Note licensing and privacy constraints of each dataset.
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

- Raw data is read-only; every transformation is a script or notebook step in the repository.
- Must-haves are checks with numbers: row counts, totals, value ranges, a metric with a tolerance
  (e.g. "accuracy >= 0.80 on the held-out set").
- One plan per pipeline stage (ingest, clean, analyse, report), in dependency order.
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

- Never edit data by hand. Fix seeds for anything random. Write outputs to the paths the plan
  names, never over the raw data.
- Update `DATA_DICTIONARY.md` when a dataset or column is added or changes meaning.
- Each task's `<verify>` re-runs the step from its inputs and prints the numbers it checks.
- One commit per task: `data(phase-N): <task>` (large generated outputs stay out of git unless
  the plan says otherwise).
- Keep pipeline code short and plain: one clear step per function, no abstraction the plan does
  not need, a short comment only where the purpose is not obvious. Reuse existing steps.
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
  Fix every problem it lists; never silence a rule (`noqa`, `type: ignore`, ...) without giving
  the reason in the summary. When `lint` prints `suppressions:`, write each listed line's reason
  in your plan's SUMMARY under `## Rule Suppressions`, or remove the suppression by fixing its cause.

## verifier

- PRECHECK.md, Code tools: every lint or type problem listed as new is a gap; so is a new rule
  suppression whose reason is not in its plan's summary.
- PRECHECK.md, Dependencies: every undeclared package is a gap.
- PRECHECK.md, Reuse: every `copied: FAIL` line (new code repeating code that existed before the
  phase) is a gap; repeats in new code and long functions are notes for the reviewer.
- Re-run the pipeline from the raw data in a clean state (delete generated outputs first), then
  compare every reported number with the regenerated one, within the stated tolerance.
- Check that columns used in the analysis are described in `DATA_DICTIONARY.md`.
- A number that cannot be reproduced is FAIL.

## debugger

- Bisect the pipeline: compare intermediate outputs stage by stage with the expected counts and
  ranges until the first stage that diverges.

## escalation

- When the data cannot support a must-have (too little, biased, leaking), show the evidence and
  propose what would make it answerable; return `status: escalate`.

## acceptance

- Scripts recompute the must-have numbers independently from the raw data (row counts,
  totals, ranges, the metric with its tolerance) and compare them with the outputs.
- A check reads raw data only; it never trusts the pipeline's intermediate files.

## reviewer

- Look for leakage between training and test data, silent row drops, unit or time-zone
  mistakes, and charts or tables whose numbers do not match the data.
- A must-fix finding gives the query or command that shows the problem.

## refactorer

- Keep every query, transformation and output identical: same rows, columns, units and order.
- Shared steps (loading, cleaning, joins) become one function only when two places really repeat
  them; never change a random seed, a sampling step or a numeric tolerance.
