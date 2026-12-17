# Bench 2b: writing task t4 (mini text adventure)

Status: **design and decision rules, written on 2026-12-16 before any model run.** Scope
A has run: see [Results](#results-scope-a-2026-12-16).

This bench answers ROADMAP phase 2b, scaled down as bench 2a was: one run per variant, and only the
variants that answer a question. It also closes two open exit checks: phase 4 (`precheck` catches
every planted graph defect on `t4`) and phase 5 (acceptance on a task where the executor's own tests
are weak). The harness lives outside this repository: `bench-harness/bench2b.py`, the task in
`bench-harness/t4/`, and the IDE kits in `t4-test/`. The runtime is `dev/v1.2` pinned at `f1f10a3`,
preset C, level balanced, profile `writing`.

## Scope A (decided 2026-12-16, before any model run)

Only the two exit checks run for v1.2.0:

- **Calls:** two Claude calls, about 0.8 USD at list price, and no IDE run:
  - the Sonnet medium planner writes the plans;
  - one real `claude-run --role acceptance` writes its checks from SPEC and those plans.
- **Story:** the defects are planted in the generated skeleton story, placed inside the project
  that has the Sonnet plans (`bench2b.py planted skeleton`). B5 and B6 apply as written.
- **Deferred,** with no change to the defaults:
  - the executor and planner comparison: B1–B4, the IDE runs and the grader;
  - the per-profile model `[?]` of phase 7, which stays out of v1.2.0.

## Setup

- **Engine and format given.** `advengine/` loads scenes from Markdown files and plays them.
  - A scene file has a header (`id`, `title`, `start`, `sets`, `ending`) and a `## Choices` list
    of `- text -> target [if flag]`.
  - The engine reports format errors only; it has no graph validator.
- **Task.** Act 1 of an original mystery, "The Keeper of Gull Rock", from a story bible in SPEC.md.
  - 12–16 scenes, start scene `arrival`.
  - Endings `truth`, `storm` and `silence`, all reachable.
  - Flags `found_logbook` and `trusted_mara`; `truth` only with both.
  - No missing targets, no unreachable scenes, no dead ends; 2–3 choices per scene, each leading
    to a different scene.
  - 120–250 words per scene (80–200 for an ending); second person, present tense; three named
    characters.
- **Hidden grading.**
  - Deterministic graph checks G0–G13 (`t4/graph.py`). They explore every state (scene, flags)
    reachable from the start.
  - A rubric scored by a fixed, blind grader: Claude Opus medium, no tools, run in an empty
    folder. It sees only the brief and the story; scenes are numbered, with no file or model
    names. Six criteria, each 1–10: mystery, prose, choices, characters, atmosphere, voice. Each
    output is graded twice in separate calls.
  - The **noise** of an output is the mean absolute difference between its two gradings,
    averaged over the six criteria.

| Output | Planner (headless) | Executor | Where | Question |
|---|---|---|---|---|
| `flash-sp` | Sonnet medium | Gemini flash | IDE | baseline (preset C balanced) |
| `pro-sp` | Sonnet medium | Gemini pro | IDE | does `pro` write better? (per-profile model, phase 7) |
| `flash-op` | Opus medium | Gemini flash | IDE | does an Opus plan help downstream? |
| `claude-sp` | Sonnet medium | Claude Sonnet medium | headless | how does the other family compare? |

The plans are written once per planner and frozen. The IDE runs only `/execute 1` on them.

- **Phase 4 and 5 exits** (`bench2b.py planted`, no model). Six defects are planted, one at a
  time, in a real output that passes the graph checks:
  - D1: a choice leads to a missing scene;
  - D2: the `storm` ending becomes unreachable;
  - D3: `trusted_mara` is read but never set;
  - D4: an orphan scene;
  - D5: a loop with no ending;
  - D6: the `[if]` conditions are removed.

  `precheck` runs on each copy, and on the clean output, with three sets of checks:
  1. the plans' own `<verify>` commands only;
  2. the same, plus the acceptance checks that one real `claude-run --role acceptance` (Sonnet
     medium) wrote from SPEC and the plans;
  3. the same, plus the scene graph check as a project check (`.gsd/checks/scenes.py`).

## Decision rules

- **B1 — grader noise.**
  - If an output's noise is above 1.0, its rubric score is only indicative.
  - If every output's noise is above 1.0, the decisions below use the graph checks only.
- **B2 — Gemini `pro` executor for writing** (the `[?]` model per profile of phase 7). Adopt it
  only when both hold:
  - `pro-sp` passes at least as many graph checks as `flash-sp`;
  - its rubric mean is higher by at least max(1.0, 2 × the larger noise of the two).

  Otherwise the per-profile model is dropped from phase 7.
- **B3 — Opus planner for writing.** `flash-op` against `flash-sp`, with the same rule as B2.
  Otherwise the writing planner stays Sonnet medium.
- **B4 — Claude executor.** For information only. Preset C keeps Gemini executors. If `claude-sp`
  beats the best Gemini output by the B2 margin, the README says so where it describes preset A.
- **B5 — phase 4 exit.** It closes when check set 3 catches 6 of 6 defects with no failure on the
  clean output. Phase 7 then turns the scene check into a built-in `precheck` check, and the exit
  is checked again with the built-in.
- **B6 — phase 5 exit.**
  - Acceptance shows a gain on `t4` when check set 2 catches at least one defect that set 1
    misses, with no failure on the clean output.
  - A failure on the clean output means a fix to the acceptance prompt first.
  - `acceptance=on` for writing in balanced is considered only if set 2 catches at least 3
    defects more than set 1 and the acceptance call costs under 0.5 USD.

## Self-test (2026-12-16, no model)

On a generated skeleton story (14 scenes, filler prose), with `precheck` from the pinned runtime:

- the clean story passes every graph check;
- each defect makes its own graph check fail;
- `precheck` with the project check fails on each of the 6 defects and passes on the clean story;
- with no checks, nothing fails.

## Cost estimate

| Item | Calls | Claude, USD at list price |
|---|---|---|
| Planners | 2 | ~1.0 |
| Claude executor | 1 | ~0.5–1.0 |
| Acceptance | 1 | ~0.3 |
| Grader | 8 | ~1.2–1.6 |
| **Total** | **12** | **~3–4** |

Gemini: 3 IDE runs of `/execute 1`, about 1% of the weekly quota each.

## Results (scope A, 2026-12-16)

Two Claude calls, 0.89 USD at list price: planner 0.71, acceptance 0.18. The Claude 5-hour bucket
went from 6% to 10%.

- **Planner (Sonnet medium, writing):**
  - 4 plans, 9 tasks; plan-check passed with 0 errors and 0 warnings;
  - the first plan writes `STYLE.md`, `GLOSSARY.md` and `CONTINUITY.md` (with the scene graph);
  - its `<verify>` commands load the story with the engine and assert each scene's exact choices,
    flags and word range.
- **Acceptance (Sonnet medium):** it wrote 8 checks from SPEC and the plans, without the code:
  load, scene count, choices, endings, flags, graph, length, names.

Planted defects in the skeleton story, which is placed in the project with the Sonnet plans:

| Check set | Defects caught | Failures on the clean story |
|---|---|---|
| 1. plans' `<verify>` only | not measurable | all 8 (see below) |
| 2. plus acceptance checks | **6 / 6** | none of the acceptance checks |
| 3. plus project scene check | **6 / 6** | none from the scene check |

What caught each defect in set 2:

| Defect | Acceptance checks that failed |
|---|---|
| D1 | `a-graph` |
| D2 | `a-endings`, `a-graph` |
| D3 | `a-endings`, `a-flags`, `a-graph` |
| D4 | `a-graph` |
| D5 | `a-graph` |
| D6 | `a-flags` |

- **B5, phase 4 exit: met.** The scene check run by `precheck` catches 6 of 6, with no failure on
  the clean story. It is a project check (`.gsd/checks/scenes.py`). Phase 7 does not make it a
  built-in, because the scene format is the project's own: a mixed project names the engine's
  validator as the check of a `CONTRACTS.md` contract, and `t5` checks the exit again.
- **B6, phase 5 exit: met, with a caveat.** The acceptance checks, written from SPEC and the plans
  only, catch 6 of 6 with no false failure.
  - The comparison with the plans' own checks cannot be made on the skeleton. Those checks name
    the scene ids the planner chose (`cottage`, `lamp_room`, ...), so they fail on any story but
    the one written for them, the clean one included.
  - On a real output they would be strong rather than weak: they assert every scene's exact
    choices.
  - So `t4` does not show that acceptance adds a catch the plans miss. It shows that acceptance
    alone covers the graph requirements.
  - Per B6, `acceptance=on` for writing in balanced is not adopted (no measured gain over the
    plans).
- B1–B4 (executor and planner comparison, grader) were not run (scope A).
