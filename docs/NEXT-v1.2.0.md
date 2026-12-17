# v1.2.0 — starting context (completed)

> **Status: completed. v1.2.0 was released on 2026-12-17.** This file is kept as history: the text
> below describes the work as it was planned, with the outcome of each item.
>
> | Item | Outcome |
> |---|---|
> | 2.1 Phase 7b, code hygiene | Done |
> | 2.2 IDE run of the `quality` level | Done, two runs |
> | 2.3 Hygiene bench and bench 2b | Done in a reduced scope ([BENCH-7B](BENCH-7B.md), [BENCH-2B](BENCH-2B.md)); the rest is deferred |
> | 2.4 Phase 7, mixed projects | Done ([BENCH-T5](BENCH-T5.md)) |
> | 2.5 Smaller items | Done; `spec-review`, palette reduction and the sync of uncommitted images were left out |
> | Live test, added before the release | Done: nine defects found and fixed ([LIVE-TEST-v1.2](LIVE-TEST-v1.2.md)) |
> | 2.6 Release | Done |
>
> The list for the next version is at the end of [LIVE-TEST-v1.2](LIVE-TEST-v1.2.md).

Read this first in a new session that continues gsd-hyb after v1.1.0. It says where things are,
what is left, and how to work. The full plan and history are in [ROADMAP.md](ROADMAP.md); the
user-facing behaviour is in [../README.md](../README.md) and [../CHANGELOG.md](../CHANGELOG.md).

Written 2026-12-13, right after the v1.1.0 release. Updated 2026-12-14: phase 7b (code hygiene)
added before the IDE runs and the benches; section 2 has the new order.

---

## 1. Where things are

### Repository

| Item | Value |
|---|---|
| Repo | `gsd-hyb/` inside the workspace `GSD Hybrid Orchestrator/`; remote `origin` = `https://github.com/cesco89/gsd-hyb.git` |
| `main` | v1.1.0 (tag on `0cbec05`) plus a README fix (`a587f10`, compact diagrams); tags `v1.0.0` and `v1.1.0` pushed |
| Working branch | **`dev/v1.2`**, created from `main`; this file is its first commit; not pushed |
| Old branch | `dev/v1.1` is merged into `main` and can be ignored (do not delete it without asking) |
| Installed skill | `~/.gemini/config/skills/gsd-hyb/` = v1.1.0 (`SKILL.md`, `README.md`, `runtime/`); v1.0 backup in `~/.gemini/config/gsd-hyb-v1.0.0-backup/` |

### Workspace folders outside the repo (not versioned)

| Folder | What it is |
|---|---|
| `gsd-upstream/` | Clean GSD 1.6.0 tree. Input of the parity test and of `check-anchors` |
| `bench-harness/` | `bench.py` (phase 0 bench, tasks t1–t3), `bench2a.py` (Claude planner and escalation bench), `bench5.py` (acceptance against planted mutants); `results/` |
| `bench/`, `bench2a/`, `bench5/` | Projects and runs used by those harnesses |
| `artist-test/` | IDE kit of phase 6: `build.py` builds `artist-test/project/`, `python build.py report` prints the results; `CHECKLIST.md` (Italian) is the user's checklist. Model for new IDE kits |
| `spike/`, `spike-harness/`, `s7/` | Antigravity spikes of phase 1 and S7 (history only) |

### What v1.1.0 contains

Profiles (`code`, `writing`, `research`, `data`, `design`), quality levels (`economy`,
`balanced` default, `quality`), `plan-check`, `precheck`, `report` with advice, `HANDOFF.md` and
`/resume`, optional `acceptance` and `reviewer` roles (Claude only), the Gemini `gsd-hyb-artist`
with the `asset` command and the `assets` check, OS language in the rule. Parity test: 124/124.

What was tested in the IDE: profiles, plan-check, precheck, report, handoff and the artist (phase 6
exit: 7/7 images consistent, 0 regenerations, every subagent announced and launched, 0.91 USD list
price of Claude, 6.6% of the 5-hour Gemini bucket).

---

## 2. What is left, in the suggested order — done

The user's Claude plan is a **Pro subscription** with a weekly quota. Before any step marked
"Claude-heavy", ask the user how much quota is left. List-price USD is only a proxy for comparing
models.

### 2.1 Phase 7b: code hygiene — code work (low quota) — done

Full plan in [ROADMAP.md](ROADMAP.md), phase 7b. Four steps, one commit each, each with a new
parity scenario; show the plan of each step and wait for approval before starting it:
- **A.** Clean-code rules in the `code` (and `data`) profile; keys `code.lint` / `code.test`
  detected from the project's own config; `precheck` runs them, with a phase-start baseline so
  only new lint problems fail.
- **B.** Dependencies decided in research and planning: `deps:` in one wave-1 plan, a package
  outside it becomes a Rule 4 checkpoint with alternatives, and a script diffs the manifests.
  B-a, B-c (checkpoint and resume on both engines) and B-b (`deps-check` against the public
  registries, GitHub and OSV.dev) done.
- **C.** `index` (Python tool in `runtime/tools/`): `.gsd/CODE_INDEX.md`, `<reuse>` per task,
  duplicate and long-function warnings in PRECHECK.
- **D.** `/refactor N` (`refactor=off|manual|auto`, `auto` only at `quality`): green baseline,
  only the phase's files and objective findings, no findings no call, a red test resets.

Step A is done (2026-12-14; parity 158/158). Step B-a is done (2026-12-14; parity 171/171):
role rules, `deps:`, plan-check rules and the manifest guard (`runtime/tools/deptools.py`, key
`deps.check`). Step B-c is done (2026-12-14; parity 200/200 with the follow-up: resume without `continuation:`, stricter guard, `deps.auto=off|dev`): checkpoints resume the same way on
both engines (`checkpoint` subcommand, `<n>-CHECKPOINT.md`). Step B-b is done (2026-12-14;
parity 222/222): `deps-check` on the public registries, GitHub and OSV.dev (keys `deps.registry`,
`deps.registry.skip`; fixtures via `GSD_HYB_REGISTRY_FILE`), one researcher `--mode fix` on errors,
WebSearch/WebFetch for the Claude researcher. Step C is done (2026-12-14; parity 237/237):
`index` -> `.gsd/CODE_INDEX.md`, `<reuse>` checked by plan-check, PRECHECK "Reuse" (key
`code.reuse`). Step D is done (2026-12-15): `/refactor N` (keys `refactor`, `refactorer.*`,
`refactor.escalation*`; `runtime/tools/refactortools.py`; parity scenario 12, 276/276): refactorer on Gemini
`flash`, at most one escalation on Claude Sonnet · high, `balanced` never automatic (the chat asks
at phase close); its models are provisional until the hygiene bench. Phase 7b is complete; next:
the IDE run of the `quality` level (2.2). gsd-hyb never installs or chooses tools.

### 2.2 IDE run of the `quality` level (acceptance, reviewer and 7b) — Claude-heavy (medium) — done

Never run in the IDE so far; covered only by the parity test and bench 5. Run it after 7b, so the
same run also covers 7b: the kit needs a plan that "needs" an undeclared library (checkpoint), code
to reuse across tasks (`<reuse>`), and `refactor=auto`. Before it, the user notes the Claude weekly
usage %, and after it again: with `report`'s list USD this calibrates list USD against the Pro quota.
- Build an IDE kit like `artist-test/`: a folder `quality-test/` with `build.py` (GSD from
  `gsd-upstream/`, gsd-hyb from the repo, preset C, `--level quality`, profile `code`, a small SPEC
  and a 1-phase ROADMAP) and `CHECKLIST.md` in Italian.
- The user runs `/plan 1` and `/execute 1` in Antigravity and sends `python build.py report`.
- Check: after the waves the chat launches `claude-run --role acceptance`, then `--role reviewer`,
  then the verifier, each announced and launched in the same message; `ACCEPTANCE.md`, `checks/`,
  `REVIEW.md` exist; `PRECHECK.md` has the "Acceptance checks" section; `VERIFICATION.md` cites
  both; the cost of the two roles in `report`.
- Also check the chat language (fix of c1c33f8: the rule names the OS language and asks to
  translate GSD's English text). If the Low chat still copies English status text, the next step
  is to make the scripts' own status lines follow the language.
- Exit: the order and the artifacts above, on one phase. Then update README's Known limitations.

**Done 2026-12-15: two runs** (kit `../quality-test/`, one Python phase, preset C, chat Gemini 4
Hydrogen Low). In both runs:
- the chat ran acceptance, then reviewer, then verifier, announcing and launching each in the
  same message;
- `ACCEPTANCE.md`, `checks/`, `REVIEW.md` and PRECHECK's "Acceptance checks" were written, and
  VERIFICATION cited both;
- the chat stayed in Italian;
- `<reuse>` appeared in 8 tasks and `deps:` was declared;
- the final state was green.

The reviewer found real crashes (a huge amount, a non-UTF-8 file), and they became gap plans.
No dependency checkpoint happened, because the package was declared both times.

| Run | Claude list USD | Claude 5h / week | Gemini 5h / week |
|---|---|---|---|
| 1 | 1.84 (planner, acceptance, reviewer) | +7 / +2 points | 8.5% / 2.1% |
| 2 | 2.59 (+ researcher Opus high) | +16 / +2 points | ≥ 9.4% / ≥ 2.4% |

Calibration: 1 point of the Claude 5-hour bucket ≈ 0.16–0.26 USD list price; use ~0.2 until
more samples exist.

Fixes after run 1:
- `.venv` linked into the verifier's worktree (`5ac6c8a`);
- the `refactor:` line printed by `sync` and `cleanup` (`2e62986`);
- deps-check after a planner-written RESEARCH.md (`4265e0b`);
- lint ignores GSD files (`91751cc`).

Run 2 confirmed fixes A, B and C. `/refactor` ran with the Gemini refactorer: green, 3 commits
kept, no escalation. Fixes after run 2:
- plan-check requires a plan that scopes a project linter which reaches GSD's folders (it cost
  run 2 a gap round);
- `cleanup` drops superseded `.gsd/` files from verifier worktrees;
- `claude-run` takes a `start` quota snapshot before the phase's first Claude run.

Exit met. README Known limitations updated.

### 2.3 Hygiene bench (targeted matrix) and bench 2b — Claude-heavy (large); Gemini part from the IDE only — done in scope A

Run the two benches in one round, sharing the harness.

**Hygiene bench** (decided 2026-12-14; details in ROADMAP phase 7b): one code task with 2 phases,
phase 2 designed to need phase 1's functions; preset C. Variants: v1.1 balanced ×2, v1.2 balanced
×2, v1.2 economy ×2, v1.2 quality ×1 (repeat only if borderline). Metrics by scripts only; decision
rules written before the runs. Estimate: 14 IDE cycles, ~11–16 USD list, ~6–10% of the weekly
Gemini quota. After the matrix, decide with the user whether more runs are needed. Results in
`docs/BENCH-7B.md`.

**Bench 2b**, writing task `t4`:

From ROADMAP phase 2. The original estimate (~72 Claude runs plus grader) is too much for the
quota: scale it down as bench 2a was (one run per variant, the variants that answer a question).
- Task: a mini text adventure, text only. Engine and scene format given; the model writes one act
  from a spec.
- Hidden grading: deterministic scene-graph checks (targets exist, endings reachable, flags set
  before read) plus a rubric scored by a fixed, blind Claude grader; grader agreement measured by
  grading the same output twice.
- Claude roles run headless with `claude -p` through a harness like `bench2a.py`. Gemini roles run
  only as native subagents started from the Antigravity IDE by the user.
- It also closes two open exit checks: phase 4 (`precheck` catches every planted graph defect on
  `t4`) and phase 5 (acceptance on a task where the executor's own tests are weak).
- Leftovers of 2a, only if cheap: researcher, variance, escalation re-run after the prompt change.
- Exit: a role × model × domain table, then presets per profile and per level updated only where
  the bench shows a gain. Results in `docs/BENCH-2B.md`.

### 2.4 Phase 7: mixed projects — code work (low quota) plus one bench (Claude-heavy) — done

- Done: cross-profile contracts (`CONTRACTS.md`) and phase-level integration checks in `precheck`
  (`f4189fa`); `plan-check` contract rules and the planner's instruction (`baa449c`).
- Out of v1.2.0: the model per profile (`<role>@<profile>.*`), because bench 2b scope A showed no
  gain.
- Done: bench task `t5`, one IDE run `bal-r1` (`docs/BENCH-T5.md`):
  - hidden checks 16/16, verification 14/14 at the first attempt, 0 gap closures;
  - Claude 1.61 USD list price, Gemini −2.2% of the weekly quota;
  - the planner wrote `CONTRACTS.md` unprompted (4 contracts).
- **Exit met:** every integration check passed (3 PASS, 1 manual row checked by the verifier).

### 2.5 Smaller items — done (2026-12-17)

- `sync` copying images an artist left uncommitted in a worktree: **not in v1.2.0**. `cleanup`
  keeps such a worktree and reports it, and in `t5` the artist committed every task.
- `[?]` `spec-review` (one Opus call that reviews SPEC.md before the roadmap): only if a bench
  shows fewer gap closures.
- Palette reduction in `asset`: only if a real project needs it.
- ~~Defect from `t5`~~ **fixed** (2026-12-17):
  - the artist returned `status: checkpoint` but wrote no `<n>-CHECKPOINT.md`, because
    `blocks/checkpoint-agent.md` is patched only into `gsd-executor`;
  - so `gsd-hyb checkpoint --plan N` failed, the answer was not recorded, and a resume in a new
    chat had no continuation file.
  - Now `blocks/artist-agent.md` carries the same protocol (file, `checkpoint:` in the Return
    Contract, `continuation:`), and the resume line of `checkpoint` names `gsd-hyb-artist` for
    a plan with `agent: artist`. Parity scenario 9 gained 2 steps.
  - Not yet seen in the IDE.
- Candidates from `t5`, both **fixed**, neither seen in the IDE yet:
  - scene images stayed `draft` in `ASSETS.md`: a good image is now `ready`, and `draft` means it
    still fails after the retries (`e75ff7d`);
  - the chat skipped `lint-artifacts` after waves 2–4 (in all IDE runs, about 7 waves of 32):
    `lint-artifacts` now prints a `next:` line with the next wave, and the resume line of
    `checkpoint` names the command (`9fea843`). Gap waves are not covered by a printed line.
- Leftovers of the quality runs: not worth a change (a `should-fix` on a test file is left to the
  user, as README says; the English GSD banner; acceptance in parallel with the last wave's close;
  the "could not run commands" remark).

### 2.6 Release v1.2.0 — done

See section 4.

---

## 3. How to work

### Branch and git

- Work only on **`dev/v1.2`**. One commit per finished phase or fix, after its tests pass.
- **Never push** during development. `main` is touched only at the release (section 4).
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Commit when a phase is done, or when the user asks. Show the plan and wait for approval before
  starting a new phase.

### Tests

- After every change to `runtime/gsd-hyb.ps1`, `runtime/gsd-hyb.sh` or any runtime file:
  `bash tests/parity.sh --gsd ../gsd-upstream` from `gsd-hyb/`. It must pass (124/124 at v1.1.0;
  new features add a scenario). It takes about 10 minutes: run it in the background.
- **Never add or change files under `runtime/` while the parity test runs**: it copies `runtime/`
  into both test projects, and a change in the middle makes them differ.
- `bash runtime/gsd-hyb.sh check-anchors --dir ../gsd-upstream` after any change to `patches.txt`.
- `GSD_HYB_DRY_RUN=1` makes `claude-run` print its prompt and exit (no tokens).
- The parity test fixes `GSD_HYB_NOW`, `GSD_HYB_USAGE_FILE=none` and `GSD_HYB_LOCALE=it-IT`.

### The two scripts

- Same behaviour, byte for byte: same output, same files. Every feature goes into both.
- `gsd-hyb.ps1`: Windows PowerShell 5.1, ASCII only, LF in the repository (.gitattributes). Pitfalls already met:
  - function names are case-insensitive (`Get-OptS` overrode `Get-Opts`);
  - `$event` is an automatic variable;
  - PS 5.1 drops empty-string arguments to native programs: pass `-` as the empty value;
  - `return ,@(...)` plus `@()` at the call site nests the array: use `return @(...)`;
  - the IDE's analyzer shows a false "switch default clause" error: check with
    `[System.Management.Automation.Language.Parser]::ParseFile`.
- `gsd-hyb.sh`: bash (Git Bash on Windows). Do not detect CR with `grep $'\r'`; use
  `tr -cd '\r'`. Pipe Windows tool output through `tr -d '\r'`.
- `runtime/patches.txt` line formats: `block|file|anchor|id|template|role|args|flags`,
  `file|target|template|condition`, `model|...`. Flags `if:key=value` and `if:key!=value`. Blocks
  at the same anchor end up in reverse manifest order.
- Quality levels: `runtime/levels/*.conf`, lines may start with `claude:` or `gemini:`.
- New runtime folders must be added to `copy_runtime` / `Copy-Runtime` (v1.1 shipped a bug where
  `levels/` was not copied).

### Engines and safety

- **Never run Gemini agents headless** (`agy -p` or similar): it does not work and needs flags that
  are too permissive. Gemini roles start only from the Antigravity IDE, as native subagents, run
  by the user. `agy usage` (read-only quota) is allowed.
- Claude roles may run headless with `claude -p` (that is how `claude-run` and the benches work).
- Never ask for, print or store API keys; check only whether they are set.
- Never put the user's personal data in requests to outside services.
- Multi-line edits: write the patch script to a file in the scratchpad and run it from there,
  then check the result.

### Language

- Chat with the user in **Italian**. Repository files (code, docs, commit messages) in **English**.
  IDE checklists for the user are in Italian.

### Quota

- Keep sessions short: one roadmap item per session, a new session for the next one, starting
  from this file and the ROADMAP status line.
- Prefer zero-token checks (scripts) over model calls; run benches scaled down first.
- IDE runs with Gemini roles use the Antigravity quota, not Claude's; `claude-run` roles use the
  Claude plan.

---

## 4. Release v1.2.0 checklist — done

1. All items to release are committed on `dev/v1.2`; parity test passes; `check-anchors` ok.
2. `CHANGELOG.md`: `[Unreleased]` → `[1.2.0] - <date>`, grouped Added / Changed / Fixed, compare
   link `v1.1.0...v1.2.0`.
3. `README.md`: new features, diagrams updated if the flow changed, Known limitations.
4. `docs/ROADMAP.md`: status line and phase checkboxes; mark the release in phase 8.
5. Commit "Release v1.2.0" on `dev/v1.2`.
6. **Ask the user** before the next steps (they publish):
   `git checkout main && git merge --ff-only dev/v1.2`, `git tag -a v1.2.0 -m "gsd-hyb 1.2.0"`,
   `git push origin main v1.2.0`.
7. Re-install the global skill: back up `~/.gemini/config/skills/gsd-hyb/` outside the `skills/`
   folder, then copy `SKILL.md`, `README.md` and `runtime/` from the repo and compare with
   `diff -rq`.
8. Write the starting context for the next version, as this file.
