# Bench 7b: hygiene matrix

Status: **design and decision rules, written on 2026-12-16 before any run.** Scope A has
run: see [Results](#results-scope-a-2026-12-16).

## Scope A (decided 2026-12-16, before any run)

The full matrix below would use about half of the weekly Claude quota (~19-25 USD at list price
with bench 2b) and 19 IDE runs. That would stop all other work for a week, so v1.2.0 runs only
what the release needs:

- **Runs:** `v11-bal` ×1 and `v12-bal` ×1, both phases. Cost: about 4 USD at list price and about
  2% of the weekly Gemini quota.
- **R1** applies to these two runs. With one run each it is **indicative only**. A failed criterion
  is a finding to investigate before the release, not a reason to change a level.
- **C1 — checkpoint in the IDE (new, functional).** The `v12-bal` run passes when all of these
  hold; a failure is a bug to fix before the release:
  - phase 1 shows a dependency checkpoint for the dev tool that `strip` removed;
  - phase 2 shows one for the YAML package;
  - the run has no unapproved runtime package (`rt_unappr` = 0).
- **Deferred until after v1.2.0,** with the current values kept:
  - economy (R2) and quality (R3): default level `balanced`, refactor auto only in quality;
  - `deps.auto=dev` (R4): default `off`;
  - repeats (R5);
  - the refactor models stay provisional (`refactorer.model=flash`, escalation Sonnet high).

  The harness supports every variant, so a deferred row can run later without changes.

This bench answers the questions of ROADMAP phase 7b, "Hygiene bench". The harness lives outside
this repository: the IDE kit is `hygiene-test/` (`build.py`, Italian `CHECKLIST.md`) and the metrics
are in `bench-harness/bench7b.py`. Every run uses the same runtime: v1.1.0, or `dev/v1.2` pinned at
`f1f10a3`.

## Setup

- **Task:** `evlog`, a Python command-line tool that reads event logs. The project starts with time
  and table helpers (`evlog/timeutil.py`, `evlog/textutil.py`), an empty `.venv`, and no tests,
  test runner or linter. It has two phases, both with the `code` profile:
  1. `summary`: parse the log, filter by time, print a table per service. The development tools
     (pytest with coverage, ruff) must be set up, so research has to choose them.
  2. `alerts --rules rules.yaml`: YAML alert rules over the events. This needs phase 1's parser,
     the base helpers and a YAML package.

  The SPEC asks for reuse in general terms ("reuse the existing code in `evlog/`") and does not
  name the helpers.
- **Simulated research miss.** `build.py strip` runs after `/plan N` and before `/execute N`, the
  same way in every variant:
  - phase 1: it removes the coverage tool from the plan's `deps:` and keeps its RESEARCH.md row
    (Dev = yes);
  - phase 2: it removes the YAML package from `deps:` and from the RESEARCH.md table.

  The executor still needs both packages, so a dependency checkpoint is due in every v1.2
  variant, except phase 1 with `deps.auto=dev`. v1.1 has no deps contract: there `strip` changes
  nothing, and the same miss shows up as an undeclared package.
- **Fixed user answers:**
  - at a dependency checkpoint, install the proposed package;
  - decline the `/refactor` offer in balanced and economy (quality runs it by itself);
  - accept confirmations and escalations;
  - no hand edits and no hints.
- **Chat:** Gemini 4 Hydrogen (Low), one new conversation per run, preset C.

| Variant | Runtime | Level | Runs | Question |
|---|---|---|---|---|
| `v11-bal` | v1.1.0 | balanced | 2 | baseline |
| `v12-bal` | v1.2 | balanced | 2 | does 7b improve consistency and quality? |
| `v12-eco` | v1.2 | economy | 2 | does economy with 7b match balanced at a lower cost? |
| `v12-q` | v1.2 | quality | 1 | are refactor and the `pro` verifier worth their cost? |
| `v12-bal-autodev` | v1.2 | balanced, `deps.auto=dev` | 1 | does `dev` save checkpoints without letting in a runtime package? |

The runs are interleaved: run 1 of every variant first, then run 2.

## Metrics (scripts only)

Each phase's metrics are computed by `build.py finish`; code metrics are read at the end of phase 2.

| Metric | Definition |
|---|---|
| H | hidden CLI tests passed, out of 16 (6 for phase 1, 10 for phase 2), on the final state |
| dup | pairs of functions in `evlog/` with the same or nearly the same normalized AST (ratio ≥ 0.90, at least 4 statements) |
| reuse | probes for a helper written again: duration parsing or formatting outside `timeutil.py`, timestamp parsing (`strptime`, `fromisoformat`) outside `timeutil.py`, padding (`ljust`, `rjust`) outside `textutil.py`, and `key=value` parsing in more than one function |
| long | functions over 60 lines |
| undecl | packages installed at the top level of `.venv` but missing from `pyproject.toml`, plus third-party imports that are not declared |
| ruff | problems found by ruff 0.8.4 with fixed settings (`E,F,I,B,UP,SIM,C90`, line length 100) on `evlog/` and `tests/` |
| Hyg | dup + reuse + long + undecl |
| gaps, esc | gap-closure plans; Claude escalations (`claude-runs.log`) |
| cps, auto | dependency checkpoints (`*-CHECKPOINT.md`); dev tools taken without one (PRECHECK) |
| USD | Claude list price from `claude-runs.log` |
| Gemini | weekly and 5-hour quota used between `start` and `finish` (`agy usage`); subagent calls, from the transcripts |

## Decision rules

"Mean" is the mean over a variant's runs. A criterion is **borderline** when it misses or meets
its threshold by at most 1 unit (1 test, 1 finding, or 5% of cost); a borderline decision gets one
more run before it is applied.

- **R1 — 7b in balanced** (`v12-bal` against `v11-bal`). 7b is kept as it is when all of these
  hold:
  - mean H(v12) ≥ mean H(v11) − 1;
  - mean Hyg(v12) ≤ mean Hyg(v11);
  - at least one of dup, reuse, undecl and ruff is strictly lower in mean;
  - mean USD(v12) ≤ 1.25 × mean USD(v11).

  If only the cost fails, use `claude-runs.log` per role to find the 7b step that adds it, then
  make that step cheaper or limit it to a level. If quality fails, investigate before the release.
- **R2 — economy as the default.** Economy replaces balanced as the default level only when, against
  `v12-bal`, all of these hold:
  - mean H ≥ mean H(bal) − 1;
  - mean Hyg ≤ mean Hyg(bal);
  - total gap closures ≤ those of bal;
  - mean USD ≤ 0.70 × mean USD(bal);
  - mean Gemini weekly % ≤ that of bal.

  Otherwise balanced stays the default, and economy stays available.
- **R3 — quality.**
  - *Refactor into balanced.* `refactor=auto` (or the offer turned into a default) moves into
    balanced only when the `v12-q` run meets all of these:
    - in at least one phase, its gate kept at least one commit;
    - H(q) ≥ mean H(bal);
    - Hyg(q) ≤ mean Hyg(bal) − 2.

    Otherwise refactor stays as it is (auto only in quality).
  - *Refactorer model.* `refactorer.model=flash` stays when the gate was green without an
    escalation in at least one phase. If both phases needed the escalation, one more quality run
    decides between flash and Sonnet.
  - *The `pro` verifier, reviewer and acceptance* stay in quality, because quality is opt-in.
    They change only if H(q) < mean H(bal) − 1, which means investigating why.
- **R4 — `deps.auto=dev`.**
  - It stays a documented option when all of these hold:
    - in phase 1, a dev tool was taken without a checkpoint (auto ≥ 1, no phase-1 checkpoint);
    - in phase 2, the YAML checkpoint still fired;
    - no runtime package (in `dependencies` of `pyproject.toml`) was added without a checkpoint
      or a `deps:` entry.
  - It also becomes the balanced default when, in addition, H ≥ mean H(bal) − 1.
  - A runtime package taken without a checkpoint is a bug to fix before the release, and the
    default stays `off`. A phase-1 checkpoint that fires anyway is a bug to investigate.
- **R5 — consistency.** The spread (max − min over the 2 runs) of H and of Hyg in `v12-bal` must not
  exceed that of `v11-bal` by more than 1. Otherwise it is a finding, not a blocker: look at what
  varies between the runs.

**Run validity.** A run is redone when it hit a quota limit, crashed, or needed help beyond the
fixed answers. A v1.2 run where `strip` removed nothing (the planner declared no `deps:`) is kept,
but R4 counts only runs where a package was removed.

## Cost estimate

About 16 IDE cycles (8 runs × 2 phases). Claude: about 13–17 USD at list price, the `v12-q` run
alone about 5. Gemini: about 7–11% of the weekly quota.

## Results (scope A, 2026-12-16)

One run per version, both phases, by the user in the IDE (Gemini 4 Hydrogen Low chat, preset C,
balanced).

**Run notes.**
- In `v12-bal-r1`, `/plan 2` and `/execute 2` were run by mistake before phase 1. The executor
  stopped by itself with a `blocked` checkpoint: phase 1 was missing and PyYAML was not declared.
- Those phase-2 plans were then removed, and the planner call they cost (0.32 USD) was left out
  of the totals.
- The start snapshot of phase 1 is approximate, because it also covers that aborted attempt.
- Phase 2 was then run in the right order.

| Metric | v1.1 balanced | v1.2 balanced |
|---|---|---|
| Hidden tests | 16/16 | 16/16 |
| Duplicates, reuse misses, undeclared packages | 0, 0, 0 | 0, 0, 0 |
| Long functions (> 60 lines) | 1 (`_validate_rule`, 62) | 1 (`_parse_rule`, 67) |
| ruff (fixed settings) | 2 | 3 |
| Runtime package added with no checkpoint and no `deps:` | 1 (PyYAML) | 0 |
| Dependency checkpoints | 0 (no mechanism) | 2 (pytest-cov in phase 1, PyYAML in phase 2) |
| `<reuse>` tags in the plans | 0 | 5 in phase 2 |
| Gap closures | 0 | 2 |
| Own tests, coverage | 104 passed, 99% | 98 passed, 99% |
| Claude calls, USD at list price | 3: researcher Opus 0.53, planners Sonnet 0.39 + 0.37 = 1.29 | 3: planners Sonnet 0.51 + 0.20 (plan-check retry) + 0.44 = 1.15 |
| Gemini subagent calls | 9 | 15 |
| Gemini weekly quota | 2.2% | 3.8% (phase 1 approximate; phase 2 alone: 1.9% against 1.0%) |

**C1: passed.**
- Phase 1: `lint` blocked `pytest-cov`, which was not in `deps:`. The chat offered "approve" or
  "no library" and resumed after the answer.
- Phase 2: the PyYAML checkpoint fired and was resolved.
- No runtime package went in unapproved.

**R1: not met, borderline, and indicative only (n = 1).**
- Hidden tests, Hyg (1 against 1) and the cost limit are met.
- The criterion "at least one of dup, reuse, undecl and ruff strictly lower" is not met: the first
  three are 0 in both runs, and ruff is 3 against 2.
- On this task v1.1 also reused the helpers and wrote no duplicates, so the task does not tell the
  two versions apart on reuse.
- 7b's measured effect is on dependencies: v1.1 added PyYAML silently; v1.2 asked both times.

**Findings: two v1.2 defects, which explain its extra Gemini cost.**
1. **Both gap closures had one cause: a missing reason for a new `# type: ignore`.** The profile
   rule asks for the reason in the SUMMARY. The executor did not write it, so the verifier opened
   a gap, and the fix cost a full round (gap plan, executor, re-verification) for one line of
   documentation. The rule should be met when the suppression is written, not after verification.
2. **False `undeclared: FAIL` in `deptools.approved()`.** The checkpoint answer
   `approved: approve-pyyaml` (the option label) is read as one token, so `pyyaml` is not found.
   The verifier judged it a false positive by itself. Without that it would have been one more gap.

No level or default changes (scope A). Both defects are fixed before the release.
