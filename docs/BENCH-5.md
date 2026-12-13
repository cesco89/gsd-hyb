# Bench 5: does the acceptance role catch what the executor's tests miss?

Run on 2026-12-13. 2 Claude calls (0.41 USD at list price, about 1 minute each); everything else
ran without a model. The harness (`bench-harness/bench5.py`) lives outside this repository.

## Setup

- **Project:** the `ledger` app after phase 1 of bench 2a (plans by Opus, executed by Haiku):
  the executor's own suite has 33 tests, and the 17 hidden acceptance tests all pass.
- **Acceptance:** `claude-run --role acceptance --phase 1` with Sonnet medium, once from
  `gsd-hyb.sh` and once from `gsd-hyb.ps1`. Each run was in the sandbox (SPEC, ROADMAP and plans
  only) and wrote 5 check scripts plus `ACCEPTANCE.md`, committed as
  `docs(phase-1): acceptance criteria`.
- **Mutants:** 9 planted defects, each against one must-have of the roadmap: zero amount
  accepted, `float` amount accepted, whitespace category accepted, month 13 accepted, year
  ignored by the monthly summary, amounts parsed through `float`, newlines lost on save,
  descriptions stripped on load, and the wrong exception for a non-numeric amount.
- Each mutant was checked three ways: the executor's own tests, the acceptance scripts (as
  `precheck` runs them), and the hidden tests.

## Results

| Mutant | Own tests | Hidden t1 | Acceptance run 1 | Acceptance run 2 |
|---|---|---|---|---|
| none (correct code) | pass | 17/17 | pass | pass |
| zero amount | caught | 15/17 | caught | caught |
| float amount | caught | 16/17 | caught | caught |
| blank category | caught | 16/17 | caught | caught |
| month 13 | caught | 16/17 | caught | caught |
| year ignored | caught | 15/17 | caught | caught |
| float parse | caught | 15/17 | caught | caught |
| newline lost | caught | 16/17 | caught | caught |
| description stripped | caught | **17/17 (missed)** | caught | caught |
| wrong error type | caught | 16/17 | caught | caught |

One acceptance script in each run (`a-tests.py`) just runs the project's suite. Every mutant also
fails at least one of the other, independent scripts.

## Findings

- **The sandbox works with both scripts:** the role wrote its checks without the code, they run
  from the project root, and there were no false failures on correct code.
- **Detection:** the independent checks caught 9 of 9 mutants. They also caught the one that
  the hidden tests missed.
- **No measured gain on t1:** the executor's own tests also caught 9 of 9. The planners write
  plans that add tests for every behaviour (a rule of the `code` profile), so own tests are already
  strong on a small library.
- **Decision:** acceptance stays off in `economy` and `balanced` and on in `quality`, as the
  roadmap rule says (a default changes only on a measured gain). It is likely to pay off where
  own tests are weak or absent: writing, design and data phases, or executors that skip tests.
  That needs the `t4` bench (phase 2b/7).
- The reviewer role was not benched: it is on only in `quality`.
