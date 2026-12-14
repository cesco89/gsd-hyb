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

## planner

- Raw data is read-only; every transformation is a script or notebook step in the repository.
- Must-haves are checks with numbers: row counts, totals, value ranges, a metric with a tolerance
  (e.g. "accuracy >= 0.80 on the held-out set").
- One plan per pipeline stage (ingest, clean, analyse, report), in dependency order.

## executor

- Never edit data by hand. Fix seeds for anything random. Write outputs to the paths the plan
  names, never over the raw data.
- Update `DATA_DICTIONARY.md` when a dataset or column is added or changes meaning.
- Each task's `<verify>` re-runs the step from its inputs and prints the numbers it checks.
- One commit per task: `data(phase-N): <task>` (large generated outputs stay out of git unless
  the plan says otherwise).
- Keep pipeline code short and plain: one clear step per function, no abstraction the plan does
  not need, a short comment only where the purpose is not obvious. Reuse existing steps.
- Before each task commit, lint the files you changed:
  `bash .agents/gsd-hyb/gsd-hyb.sh lint --phase <N> <files>` (PowerShell:
  `powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1 lint --phase <N> <files>`).
  Fix every problem it lists; never silence a rule without giving the reason in the summary.

## verifier

- PRECHECK.md, Code tools: every lint or type problem listed as new is a gap; so is a new rule
  suppression whose reason is not in its plan's summary.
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
