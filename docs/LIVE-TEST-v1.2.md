# Live test of v1.2 (2026-12-17)

One complete run in the Antigravity IDE, from an empty folder to a finished project, with the
release candidate `fb0727e` installed as the global skill. The user typed the commands; a script
recorded files, logs, commits, quotas and chat transcripts without calling a model.

**Result.** The product was right: both phases passed verification at the first attempt and 24 of
24 hidden checks passed. The process was not: phase 2 silently skipped acceptance, the reviewer and
most of the wave-closing steps, because the chat never received the workflow's text. The defects
below are sorted by what should be fixed before the release.

## Setup

- **Project:** `plantcards`, a Python command-line tool that turns YAML plant cards into an
  illustrated HTML catalogue. Phase 1 (code, writing): toolchain, `check`, `list`, four cards.
  Phase 2 (code, design): HTML export, design tokens, stylesheet, two generated images.
- **Input:** one prompt for `/new-project`, written to reach as many functions as possible.
- **Config:** preset C, `balanced`, plus `artist=on acceptance=on reviewer=all refactor=auto`.
  Chat: Gemini 4 Hydrogen (Low). Windows 10, PowerShell.
- **Hidden checks:** 24, run after the phases on a copy of the project. Before the run, a reference
  solution passed all 24 and each of 13 planted defects was caught.
- **`/debug`:** after phase 2 a bug that none of the 78 tests caught was committed to the project.

## Results

| | Phase 1 | Phase 2 |
|---|---|---|
| Plans, waves | 6 in 4 | 8 in 4 |
| Verification | 9/9, first attempt | 10/10, first attempt |
| Gap closures, escalations | 0, 0 | 0, 0 |
| Checkpoints | 0 | 3: style reference, a blocked test, the built site |
| Claude runs, USD at list price | 4: planner 0.55 + 0.14 (plan-check fix), acceptance 0.27, reviewer 0.16 = **1.12** | 2: planner 0.60 + 0.16 (plan-check fix) = **0.76** |
| `/plan` | 3 min | 4 min |
| `/execute` to closure | 17 min, plus 2 min of refactor | 24 min, about 11 of them waiting for the user |

- **Hidden checks:** 24/24.
- **`/debug`:** fixed in under 2 minutes: exact root cause, a regression test that failed first, one
  commit. An external check confirmed it. No escalation.
- **Whole session,** setup to fix: 64 minutes.
- **Quota,** whole session: Claude 5-hour bucket 12% → 35%, week 40% → 42%; Gemini week 87.2% →
  80.9%. The Claude figures also include the monitoring session, so they are an upper bound: by
  gsd-hyb's own snapshots the phases used 21 points.

## What was exercised

| Function | Outcome |
|---|---|
| Setup wizard, GSD install | Completed, with defects 2, 4, 5, 7 and 8 |
| Profiles proposed by `/new-project` | Worked |
| `plan-check` with one planner fix | Worked in both phases: errors found, fixed once |
| `deps-check` after a planner-written RESEARCH.md | **First time in the IDE**: worked in both phases |
| Baseline, linter, type checker, tests, formatter | Worked; a planned exclusion kept the linter out of GSD's folders |
| `suppressions:` line of `lint` | **First time in the IDE**: shown, the reason was in the summary, no gap |
| `next:` line of `lint-artifacts` | **First time in the IDE**: 4 of 4 waves closed in phase 1 |
| `<reuse>` and the code index | Worked: the wording function of phase 1 was reused in phase 2 |
| `CONTRACTS.md` and integration checks | Worked: 2 rows in phase 1, 7 in phase 2 (6 checked by script, all passing; 1 manual, checked by the verifier) |
| Artist checkpoint file and resume | **First time in the IDE**: open, answered, resolved |
| Image status `ready` | **First time in the IDE**: worked, 0 regenerations |
| Executor checkpoint and resume | Worked |
| Acceptance, reviewer | Worked in phase 1; skipped in phase 2 (defect 1) |
| `precheck`, verifier | Worked in both phases; defect 3 |
| Refactor | Ran in phase 1 without its script steps (defect 6) |
| `cleanup`, handoff, `report` | Worked |
| `/debug` | Worked |
| `verify`, `tools`, `checkpoint`, `check-anchors`, `set` (valid and invalid), `apply`, `restore`, `restore --all`, `cleanup --dry-run`, `deps-check --package` | Run on a copy after the test: all as documented |

**Not exercised:** the researcher (the planner wrote RESEARCH.md itself), the dependency checkpoint
(every package was declared), worktrees, `sync` and the merge of parallel branches (defect 4), gap
closure, escalation, the refactor gate, other languages than Python.

## Defects to fix before the release

**Status: all nine fixed** after this run, on `dev/v1.2`: 1, 6, 9 and the rule part of 4 in
`6e10d1a`; 3 in `36f87a7`; 2 in `b0adaf7`; 5, 7, 8 and the setup part of 4 in `aacaed1`. The script parts are
covered by the parity test (`install` too, in a new scenario). See "Retest" at the end for the check in the IDE.

1. **The chat works without the workflow when Antigravity does not attach it.**
   - For `/execute 1` the message carried the workflow's text (about 19,500 characters). For
     `/resume`, `/plan 2`, `/execute 2`, `/verify` and `/debug` it carried only the command. The
     user typed all of them the same way.
   - The chat did not open the file. In phase 2 it ran `lint-artifacts` after the last wave only,
     invented a `checkpoint` option, launched parallel executors in one folder, then stopped and
     suggested `/verify 2`. Acceptance and the reviewer were on and never ran; nothing said so.
   - In the 84 GSD commands of the chats still on disk (from 2026-11-22, some older than gsd-hyb),
     the text was attached 28 times. In 12 more it was already in the chat, in 6 the chat opened
     the file, and in **38 it was never read**.
   - Fix: the always-on rule tells the chat to read `.agent/workflows/<command>.md` first when the
     text is not in the conversation; `lint-artifacts` prints a `next:` line after the last wave
     too (today it prints nothing); `precheck` and `cleanup` report an enabled role that did not
     run.
2. **`install` can fail on Windows while it removes its temporary clone.**
   - `Remove-Item` got "access denied" on a git pack file in `.gsd-hyb/upstream-tmp`. GSD was
     already copied, but the command ended with exit code 1 and left the clone behind. The chat's
     `git add -A` then committed it as an embedded repository.
   - It is intermittent: three later installs on the same machine succeeded, and a read-only file alone
     does not cause it. The likely cause, not proven, is another process (the IDE or the antivirus)
     that holds the file open.
   - Fix: retry the removal, then warn instead of failing; write the `.gitignore` entry for
     `.gsd-hyb/` during `install`, not only at `apply`.
3. **`precheck` runs `rubric:` and `manual:` lines that follow a command.**
   - Only the first line of a `<verify>` is checked for the prefix. The line
     `rubric: ... score >= 4/5` ran in bash: two false NOT A COMMAND results, and the `>` created an
     empty file named `=` in the project. That file then makes `/refactor` refuse ("uncommitted
     changes"). Reproduced with both scripts. `plan-check` did not report the plan.
   - Fix: take those lines out of the command in both scripts and leave them to the verifier.
4. **After `git init` during the setup, Antigravity does not see the repository.**
   - Every launch in a worktree failed ("VCS type Unknown", "refusing to branch"). The chat fell
     back to the project folder. In phase 1 it ran the plans one at a time; in phase 2 it ran three
     in parallel in the same folder, and one plan's commit swept in another plan's staged file.
   - Fix: the setup asks the user to reopen the folder after `git init`; the rule says that without
     worktrees the plans of a wave run one at a time.
5. **The setup is never committed.** The patched workflows, the rule, the config and the project
   copy of the runtime were still uncommitted at the end, although the README says to commit them.
   Fix: the setup commits them after `apply`, or `apply` prints the command.
6. **The refactorer ran without its script steps.** `cleanup` printed "follow
   `.agent/workflows/refactor.md` now"; the chat launched the refactorer directly. So there was no
   `REFACTOR-INPUT.md`, no gate and no `REFACTOR.md`. Its two commits were sound, but no script
   checked them. Fix: print the exact first command (`refactor --phase N`) instead of a file name.
7. **The chat reads only the first 250 of the 378 lines of `SKILL.md`.** It skipped the questions on
   billing and permissions and the write step, and tried `apply` before `init-config` (an error, then
   it recovered). Fix: a short list of the steps and their commands at the top, details after.
8. **The setup speaks English on an Italian system** (reported by the user). The rule on the language
   is in `SKILL.md`, but nothing gives the chat the OS language, and the first message is only
   `/gsd-hyb`. Fix: `detect` prints the OS language, and the skill names that line.
9. **Files named in the chat are not links** (reported by the user). In the five main chats, 25
   mentions were links and 48 were plain names. Fix: the always-on rule asks for a link.

## Retest after the fixes (2026-12-17, evening)

A second, smaller project in the IDE with the fixed candidate `8d8cb37`: one phase (code, writing),
three plans in two waves, `acceptance=on reviewer=all refactor=auto`, commands typed as before.
Phase 1 passed at the first attempt (6/6); Claude 1.43 USD at list price; 11 minutes from `/execute` to
closure. Read from the chats' transcripts:

| Defect | Outcome |
|---|---|
| 1, workflow not attached | Fixed: in all three commands the chat opened the workflow file first. After the last wave acceptance, reviewer and verifier ran in the same turn |
| 2, `install` | No error; `.gsd-hyb/` was not committed |
| 3, `rubric:` lines | Fixed: a `<verify>` with both kinds of lines gave one PASS and one MANUAL, no stray file |
| 4, no worktrees | The setup asked to reopen the folder. The IDE's log shows no reopening, and the worktree launch failed; the chat said why and ran the plans one at a time. **Parallel worktrees were still not exercised** |
| 5, setup commit | Fixed: `chore: gsd-hyb setup` |
| 6, refactorer | Fixed: `refactor --phase 1`, refactorer, gate (green, 1 commit kept), report |
| 7, `SKILL.md` | Fixed: the chat read the second part before the proposal; every question asked, right order |
| 8, language | Fixed: Italian from the first sentence |
| 9, links | 12 links. Left as plain text: the plan names after `/plan` and some names in the setup, where the rule does not exist yet |

**New defect, fixed:** `refactor` refused to start because of untracked `__pycache__/` folders; the chat
deleted them and went on. Caches are now skipped.

Noted for the next version: the researcher ran (0.80 USD, over half of the phase's cost) although the
user had asked for no research, because the request was lost between `/new-project` and `/plan`;
`/new-project` takes GSD's own scripts for existing code and offers `/map`; the chat tried a `get`
command that does not exist.

## Improvements for the next version

1. `lint-artifacts` rejects `profile: code, design` in the VERIFICATION.md of a mixed phase.
2. Acceptance checks compare literal text: 2 of 7 were false failures (`2 to 4` against `` `2` to
   `4` ``; `site/` against `site`). The verifier recognised both. The role should prefer behaviour
   to wording.
3. A plan's test fixed the image status to `planned`, so it broke when the artist wrote `ready`, and
   cost a checkpoint. Planners should not test values that a later plan changes.
4. `deps-check` says nothing about a very old minor version (ruff 0.8.4 when 0.17.8 is current). An
   information line would do.
5. `/verify` cannot recover acceptance or the reviewer when `/execute` skipped them; and `/execute`
   on a phase whose plans are all done goes to closure without verifying.
6. A step-by-step driver: a command that prints the next action of the phase from the files on disk
   (`next --phase N`), so that the flow depends less on what the chat remembers.
7. Tests for `install`, `sync` and `cleanup`, which the parity test does not cover.
8. A run in another language, and one that reaches gap closure and the Claude escalation.
9. Keep a "no research" request from `/new-project` (e.g. a line in ROADMAP.md that `/plan` honours).
10. `/new-project` should not count GSD's and gsd-hyb's scripts as existing code.
11. A `get <key>` command for the config.
12. A run with parallel executors in worktrees on a repository made during the setup.

## Reproducing it

The kit is outside the repository (`live-test/`): the prompt, the Italian checklist, the recorder,
the hidden checks with their self-test, and the recorded timeline.
