# Bench 2a: Claude models per role

Run on 2026-12-13 with `claude -p` only (no Gemini agents, no IDE). 11 calls, 3.01 USD at list
price, about 7 minutes of wall time with calls in parallel. On a Claude Code subscription the
real cost is usage-limit share; list price is kept as a proxy for comparing models.

The harness (`bench-harness/bench2a.py`) and its project copies live outside this repository.

## Setup

- **Project:** the small `ledger` Python app used by the earlier benches, preset C, profiles
  `code` and `writing`. Phase 1 (code) asks for 9 requirements; phase 2 (writing) is a user
  guide with 6 requirements.
- **Planner:** the prompt from `claude-run --role planner` (dry run). Its plans are graded:
  - statically: frontmatter, `profile:`, file names, 1-3 tasks per plan, `<files>`, `<verify>` and
    `<done>`, each `<verify>` a valid bash command, no file edited by two plans of one wave, and
    every requirement covered;
  - downstream: one fixed executor (Haiku medium) carries out the plans; then 17 hidden
    acceptance tests and `precheck` run.
- **Escalation:** a prepared debug state (`DEBUG.md` with 3 ruled-out attempts) for a CSV round
  trip that fails. There are two planted causes: a hand-written CSV reader and writer, and
  `Ledger.add` dropping identical transactions. 20 hidden tests in total.

## Results

| Role | Model, effort | Plans (static) | Hidden tests | Precheck | List USD | Time |
|---|---|---|---|---|---|---|
| Planner, code | Opus, medium | PASS 9/9 | 17/17 | 6 pass, 0 fail | 0.76 | 99 s |
| Planner, code | Sonnet, medium (run 1) | PASS 9/9 | 17/17 | 6 pass, 0 fail | 0.46 | 87 s |
| Planner, code | Sonnet, medium (run 2) | PASS 9/9 | 17/17 | 6 pass, 0 fail | 0.38 | 77 s |
| Planner, code | Haiku, high | FAIL | 17/17 | 0 pass, 8 fail | 0.03 | 104 s |
| Planner, writing | Sonnet, medium | PASS 6/6 | n/a | n/a | 0.46 | 101 s |
| Escalation | Sonnet, high | n/a | 19/20 | n/a | 0.34 | 53 s |
| Escalation | Opus, medium | n/a | 18/20 | n/a | 0.31 | 30 s |

Haiku as executor cost 0.04-0.13 USD per phase.

## Findings

- **Sonnet medium plans as well as Opus at 50-60% of the list cost.** It met the pre-registered
  rule for the balanced level: static checks and coverage at 100%, downstream result within one
  test of Opus, cost at most 70% of Opus.
- **Haiku is not fit to plan.** Its code works, but its `<verify>` lines mix the command with
  prose (`python -m unittest tests.test_validation -v (exit 0, output ends with OK)`), so none of
  them runs, and its files are named `01-PLAN.md`. **It is fine as an executor** of plans written
  by Opus or Sonnet.
- **The writing planner** added a `profile: code` plan for a checker script. That is a
  reasonable choice in a mixed phase, but it was not explained.
- **Escalation:** neither model fixed both causes. Opus fixed the CSV code and did not mention
  the second cause, although the symptom ("returns fewer transactions") pointed at it. Sonnet high
  fixed the CSV code, found the second cause and left it for a human decision, since the SPEC does
  not settle it. With one run each, list costs are about equal.
- **The downstream task was too easy:** every planner reached 17/17. What told the planners apart
  was whether the `<verify>` commands could run, whether the plans followed the profile, and
  cost.

## Changes made from these results

- `precheck` checks each `<verify>` with `bash -n` first. Invalid shell shows as `NOT A COMMAND
  (bash syntax error ...)`, with a hint to move the expected output to `<done>`.
- Profile block (planner): use the phase's `**Profile:**` line from the roadmap and explain any
  other profile; `<verify>` holds only commands, or one `manual:` or `rubric:` line.
- Planner prompt: `<n>-PLAN.md` file names, profile from the roadmap, command-only `<verify>`.
- Escalation prompt: check every part of the symptom against the fix before returning `fixed`, and
  report causes it should not fix alone in `next:`.

## Decisions for phase 5 (quality levels)

| Role | economy | balanced | quality |
|---|---|---|---|
| Planner | Sonnet medium | Sonnet medium | Opus medium |
| Executor (Claude) | Haiku medium | Haiku or Sonnet | Sonnet |
| Escalation | Sonnet high | Opus medium | Opus medium |

Escalation stays on Opus by default. It is not worse on cost, and one run per model cannot show a
quality difference. Re-check this after the escalation prompt change, with 2-3 runs per model on a
harder task.

Not covered yet: the researcher role, variance beyond two planner runs, and the writing task `t4`
(phase 2b).
