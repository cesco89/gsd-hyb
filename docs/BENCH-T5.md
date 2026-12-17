# Bench t5: mixed project (ROADMAP phase 7)

Status: **one run (`bal-r1`), done on 2026-12-16/17. The phase 7 exit is met.**

## Question

Can one phase that mixes three profiles (code, writing, design) finish with every integration
check of `precheck` passing? This is the exit of ROADMAP phase 7. The run is also the first time
the planner writes `CONTRACTS.md` in the IDE: the SPEC says where the parts meet but does not
name the file.

## Setup

- Kit `t5-test/` (outside the repo): `build.py`, `spec.py`, Italian `CHECKLIST.md`, state in
  `kit.json`. The runtime was pinned at `80369e4`.
- Task "The Moonflower Night", one phase with `Profile: code, writing, design`:
  - code: `python -m advengine html <scenes> <out>`, a static site with images and a stylesheet,
    plus unit tests;
  - writing: 6–8 scenes, start `arrival`, endings `dawn` and `locked`, no flags;
  - design: `DESIGN_TOKENS.json` (at most 6 colours), `web/style.css`, `ART_BIBLE.md`,
    `ASSETS.md`, and 3–4 768x512 PNG illustrations from the artist.
- Config: preset C, balanced; `project.profiles=code,writing,design`; `artist=on` (flash);
  `code.test=python -m unittest discover -s tests`. Researcher Opus medium, planner Sonnet
  medium. Chat: Gemini 4 Hydrogen (Low).
- Hidden checks: `bench-harness/t5/graph.py`, H0–H15, run by `finish`, no model.
  - Story: H0–H8. Look: H9–H10. Engine: H11–H13.
  - Contracts: H14, `CONTRACTS.md` covers the scenes (a command), `assetrefs` and `tokens`.
  - **H15: the "Integration checks" section of the phase's PRECHECK.md has no FAIL and no SKIP.**
- Kit selftest before the run: 17/17.
  - The reference solution passes H0–H15, with the same output from sh and ps1.
  - Three planted defects are each caught both by the integration section and by their hidden
    check: a missing image, a colour outside the tokens, and a malformed scene.
  - It found one false FAIL in `assetrefs` (test fixtures), fixed in `80369e4` before the run.

## Results

| Metric | `bal-r1` |
|---|---|
| Hidden checks H0–H15 | **16/16** (8 scenes, 4 illustrations, 6 colours, export, 12 unit tests) |
| Integration checks (H15) | **4 contracts:** Scenes (command), Scene images (`assetrefs`, 16 files) and Colours (`tokens`) PASS; Page markup MANUAL, compared by the verifier |
| `CONTRACTS.md` | Written by the planner, unprompted, as a task of plan 1.1 (profile code) |
| `plan-check` | 6 plans, 14 tasks, 0 errors, 0 warnings |
| PRECHECK | 21 pass, 0 fail, 3 manual, 3 skipped (no linter or type checker in the project; no banned list) |
| Verification | 14/14 must-haves, first attempt |
| Gap closures | 0 |
| Checkpoints | 2: artist reference images (plan 1.4), the built site (plan 1.6, added by the planner); both approved at once |
| Image regenerations | 0 asked by the user; 1 by the artist on its own rubric (`dawn-bloom.png` repeated the reference pose) |
| Claude, USD at list price | researcher Opus 0.84 + planner Sonnet 0.77 = **1.61** (estimate 1.2–2.0) |
| Claude quota | 5-hour bucket 1% → 13%, week 37% → 38% |
| Gemini | 8 subagent calls; weekly quota −2.2% (estimate 2–4%), 5-hour −8.6% |
| Time | `/plan` 6 min; `/execute` 57 min, of which about 37 min waiting for the user's checkpoint answers |

**The contracts the planner wrote.**

| Contract | Files | Owner | Readers | Check |
|---|---|---|---|---|
| Scenes | `story/scenes/*.md` | writing | code | `python -m advengine check story/scenes` |
| Scene images | `story/scenes/*.md, ASSETS.md` | writing, design | code | `assetrefs` |
| Colours | `DESIGN_TOKENS.json, web/*.css` | design | code | `tokens` |
| Page markup | `advengine/export.py, web/style.css` | code, design | design, code | manual: every class and element the stylesheet targets is emitted by the exporter |

These match the rows the kit expected, and add a sensible manual contract. The verifier checked
the manual row selector by selector (10 of 10 emitted).

**Waves.**
1. Plans 1.1 (code), 1.2 (writing) and 1.3 (design), in parallel worktrees, merged cleanly.
2. Artist: art bible and references, then a checkpoint.
3. Artist: the 4 scene images.
4. Executor: an export test on the real files, then a checkpoint on the built site.

Every role was launched, and the chat did none of a subagent's work. `cleanup` removed the 4
worktrees.

**Calibration.** 12 points of the 5-hour bucket for 1.61 USD gives about 0.13 USD per point,
below the earlier 0.16–0.26 (third sample).

## Findings

1. **Defect: the artist's checkpoint writes no `<n>-CHECKPOINT.md`.**
   - The checkpoint protocol (`blocks/checkpoint-agent.md`) is patched only into
     `gsd-executor`. `blocks/artist-agent.md` only says to return `status: checkpoint`.
   - So `gsd-hyb checkpoint --phase 1 --plan 4 --answer ...` failed with
     `no checkpoint for plan 4`. The chat recovered by sending the answer to the still-running
     artist with `send_message`, which worked here.
   - Effects:
     - the answer is not recorded, and PRECHECK's "Checkpoints" section lists only plan 1.6;
     - a resume in a new chat would have no continuation file.
   - The executor's checkpoint (plan 1.6) went through the whole cycle: open → answered →
     resolved, then a resumed executor.
2. **Minor: scene images stay `draft` in `ASSETS.md`.**
   - The artist sets `draft` unless the plan says the user approved the image, and no step
     promotes it later.
   - `profiles/design.md` treats a `draft` left after the retries as something to report. The
     verifier put it in its notes and opened no gap.
   - Fixed in `e75ff7d`: a good image is `ready`; `draft` is left for a failed one.
3. **Minor, known pattern: the chat closed only wave 1.**
   - After waves 2–4 it did not run `lint-artifacts`, which `close-wave` asks for.
   - Those waves ran in the project and the agents committed their own summaries, and
     `lint-artifacts` is info only, so nothing was lost.
   - It is the known pattern: the Hydrogen Low chat skips steps that are written only in
     workflow text.
   - Correction (2026-12-17): `usage.log` of all the IDE runs shows about 7 skipped waves of 32,
     so most waves are closed. Since `9fea843`, `lint-artifacts` prints the next step.
4. Kit only (outside the repo): H14 prints an empty `missing: ` detail when it passes.

Not yet seen in the IDE:
- a `suppressions:` line with a real new suppression (this run had none);
- Fix C on the planner path (the researcher ran).

## Decision

- **Phase 7 exit met:** `t5` is complete, with every integration check passing and the contracts
  written by the planner.
- Defect 1 is fixed (2026-12-17, NEXT 2.5); not yet seen in the IDE.
- Findings 2 and 3 are candidates for the smaller items.
- The model per profile stays out of v1.2.0.
