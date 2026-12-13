# gsd-hyb roadmap (v1.1 → v1.2)

Goal: the best trade-off between **result quality** and **token use**, for any kind of GSD project
(code, writing, research, data, design, or a mix), with results that stay consistent from run to run.

Status: `[ ]` todo · `[~]` in progress · `[x]` done · `[?]` depends on a measurement

---

## Principles

1. **Measure before changing defaults.** A new role or model becomes a default only when the bench
   shows it improves quality or consistency at an acceptable quota cost.
2. **Scripts over prompts.** Anything with an objective answer (argument checks, structure checks,
   test runs, commits, sync) is done by the scripts: zero tokens, same result every time. Models are
   used only where judgement is needed.
3. **Spend early, save late.** The most expensive event is a gap-closure loop (executor + verifier
   again). Cheap checks on SPEC and plans are worth it when they prevent one.
4. **Backward compatible.** A config without the new keys behaves as `project.profile=code` with the
   v1.0 roles.
5. **PS/bash parity.** Every command exists in both scripts; `tests/parity.sh` proves byte-identical
   output files.
6. **Bounded loops.** Every retry loop (gap closure, reviewer, artist) has a maximum, then escalates
   or stops at a checkpoint.

## Decisions taken

| Decision | Choice |
|----------|--------|
| How profiles reach the agents | **Dynamic**: one fixed block per agent tells it to read its role section of `.agents/gsd-hyb/profiles/<profile>.md`; `claude-run` injects that section itself |
| Profile granularity | Project default + per-plan override. **One plan = one profile**; phases may mix profiles |
| Who decides the profile | The chat proposes it from SPEC (and `/map` output); the **user confirms**. Agents never choose it alone; the planner may only pick, per plan, from the allowed list |
| SPEC not written yet | `project.profile=auto`; the profile is proposed inside `/new-project` after SPEC.md and before the roadmap. Roles stop before spending tokens while it is still `auto` |
| User-facing knob | One **quality level** (`economy` / `balanced` / `quality`) instead of more questions; role-by-role customization stays as the advanced path |
| Model per profile (`executor@writing.*`) | Deferred to phase 7, only if the bench shows a gain. Routing then decided by a script (`route --plan`), not by the chat |
| Image generation | Only after the Antigravity spike confirms subagents can use it (phase 1) |

---

## Phase 0 — Groundwork

- [x] Tag `v1.0.0`, branch `dev/v1.1`, `CHANGELOG.md`, this roadmap.
- [x] `tests/parity.sh`: runs `gsd-hyb.ps1` and `gsd-hyb.sh` on two copies of a GSD fixture
      (init-config, set, apply, re-apply, verify, status, restore, error paths) and diffs the
      trees and the normalized outputs.
- [x] `check-anchors [--dir <path>]`: checks that every anchor of `patches.txt` exists exactly once
      in a GSD tree. `detect --remote` runs it against upstream and reports
      `gsd.upstream_anchors`, so a GSD update that would break `apply` is known before installing it.
- [x] Parity fix: `detect --remote` prints `unreachable` in bash too when upstream cannot be read.
- [x] Parity fixes found by the test (file order, empty `created.txt`, error format, config path)
      and a refused `apply` no longer writes the runtime copy. See CHANGELOG.

**Exit:** parity test green on v1.0 behaviour plus the new command. Done 2026-12-13: 28/28 on
GSD 1.6.0; `detect --remote` gives the same `gsd.upstream_anchors: ok (31 checks)` in both scripts.

## Phase 1 — Antigravity spike (run by the user in the IDE)

| Id | Question | Decides |
|----|----------|---------|
| S1 | Can a native subagent use the image-generation tool? Tool name in `tools:`? | whether `gsd-hyb-artist` is possible |
| S2 | Does the tool accept reference images? | how asset consistency is enforced |
| S3 | Where are generated images saved (project, worktree, temp)? | sync/cleanup extension |
| S4 | Quota cost per image, and does it depend on the agent alias? | cost model, `report` |
| S5 | Does a native subagent reliably read a profile file when its agent block says so? | dynamic profiles for Gemini roles |
| S6 | Can a subagent read files outside the project, or ignored files? (Antigravity copies ignored files into worktrees) | where hidden acceptance criteria can live |

Deliverable from us: a minimal agent file, a scratch project and a step-by-step checklist.

**Exit:** go / adapt decision for phases 5 and 6.

## Phase 2 — Bench extension

**2a. Claude-role bench, automated (no IDE needed: `claude-run` runs headless).**
- [ ] Roles: planner, researcher, escalation. Variants: Opus medium, Sonnet medium, Sonnet high,
      Haiku high. 3 repetitions each.
- [ ] Planner and researcher judged **downstream**: their output goes through a fixed executor, and
      hidden-test pass rate and gap closures are counted. Automated stage uses a fixed `claude -p`
      Sonnet executor for ranking; the 2-3 finalists are re-run in the IDE with the real `flash`.
- [ ] Escalation: a prepared debug state with a hard planted defect.
- [ ] Metrics: quality, list cost and tokens (`claude-runs.log`), duration, **variance**.

**2b. Writing task `t4` (mini text adventure, text only).**
- [ ] Engine and scene format given; task: write one act from a spec.
- [ ] Hidden grading: deterministic scene-graph checks (targets exist, endings reachable, flags set
      before read) + a rubric scored by a fixed, blind Claude grader. Grader agreement measured by
      grading the same output twice.

**Exit:** role × model × domain table → recommended presets per profile and per quality level.
Cost to plan for: ~72 short Claude runs plus grader passes; the Gemini runs of t4 are manual.

## Phase 3 — Profiles core (release v1.1)

- [ ] Config: `project.profiles` (allowed list), `project.profile` (default or `auto`),
      `quality.level` (`economy|balanced|quality`). Validated by `set`; old configs stay valid.
- [ ] `runtime/profiles/`: `code`, `writing`, `research`, `data`, `design`, plus user `custom-*.md`.
      Each has a machine-readable header (`checks`, `artifacts`, `commit_type`) and one section per
      role (`## researcher`, `## planner`, `## executor`, `## verifier`, `## debugger`, ...).
- [ ] Block `profile.md` in every `gsd-*` agent and the escalation agent (dynamic loading).
- [ ] `claude-run`: resolves the plan's profile (frontmatter `profile:` → config default) and adds
      only the role's section to the prompt; stops before any token is spent when the profile is
      `auto` or not allowed.
- [ ] Plan template: `profile:` in the frontmatter; planner prompt: one plan = one profile.
- [ ] Wizard (`SKILL.md`): profile step proposed from SPEC; quality-level step replaces the plain
      preset choice (presets stay as the advanced path).
- [ ] Block in `/new-project` after SPEC.md and before the roadmap (anchors to verify on GSD 1.6.0:
      `## Phase 4: Write SPEC.md` / `## Phase 7: Create Roadmap`): propose profiles, then
      `set` + `apply`; roadmap phases get their profile. Same block in `/new-milestone`.
- [ ] Brownfield: proposal also uses the `/map` output.
- [ ] `lint-artifacts`: plan frontmatter (valid profile), SUMMARY/VERIFICATION declare the profile
      applied. Run by `close-wave` and after every `claude-run`.
- [?] Optional `spec-review` (`claude-run --role planner --mode spec-review`): one Opus call per
      project that checks SPEC for vague or contradictory points and unverifiable success criteria
      before the roadmap. Kept only if the bench shows fewer gap closures.

**Exit:** parity test, apply/restore on a scratch project, v1.0 configs upgrade cleanly,
bench `t1` re-run with no regression.

## Phase 4 — Deterministic checks and metrics

- [ ] `precheck N`: runs the plans' `verify:` commands and the profile's `checks`, writes
      `.gsd/phases/N/PRECHECK.md`, which the verifier uses as gathered evidence.
- [ ] Minimal built-in checks in both scripts: word count, heading structure, banned terms, local
      links. Project-specific checks (e.g. a scene-graph checker) live in `.gsd/checks/` and are
      called by `precheck`.
- [ ] `report`: per phase, Claude cost, Gemini quota delta (`agy usage` at start and end),
      first-pass verification, gap closures, escalations, announcements without launch.
- [ ] Advisor: after a few phases `report` suggests config changes (e.g. "3 phases passed first
      time with an Opus planner: try Sonnet"; "2 gap closures on writing: enable the reviewer").
      Suggestions only; nothing changes without the user's confirmation.
- [ ] Optional per-phase cost threshold with a warning.
- [ ] `HANDOFF.md` written by `cleanup` at phase close, to start the next chat small.

**Exit:** on `t4`, `precheck` catches every planted graph defect.

## Phase 5 — New roles ([?] S5, S6)

- [ ] `plan-checker`: independent agent on a cheap model, after the planner in `/plan`; one
      planner retry at most on rejection.
- [ ] `acceptance`: hidden tests and rubrics written after the plan-checker, stored where S6 says
      the executor cannot read them; the executor block forbids reading them and `lint-artifacts`
      checks it. If no truly hidden place exists, the README says it is hidden by instruction only.
- [ ] `reviewer` (optional): quality pass with a model of a **different family** from the
      executor's; on by default only for writing and design.
- [ ] For each role: generated agent file (conditional, like `gsd-hyb-escalation.md`),
      `prompts/<role>.md`, routing blocks, config keys, wizard step, preset and quality-level values.

Quality levels (to be confirmed by the bench):

| | economy | balanced (default) | quality |
|---|---|---|---|
| plan-checker | off | on, cheap model | on |
| acceptance | script checks only | on | on, detailed rubrics |
| reviewer | off | writing/design only | all profiles |
| Claude models | Sonnet where the bench allows | as the bench says | Opus |
| max gap closures per phase | 1 | 2 | 3 |

**Exit:** bench C vs C + checker + acceptance on `t1` and `t4`; defaults only on a measured gain.

## Phase 6 — Artist and images ([?] S1–S3)

- [ ] `gsd-hyb-artist` agent: Gemini only, has the image tool; `set` rejects impossible routings.
- [ ] Contracts `ART_BIBLE.md` and `ASSETS.md`; one `checkpoint: human` to approve the reference
      assets (character sheets, key style frames); every later asset uses them as references.
- [ ] Post-processing script (crop, resize, format, palette) in Python with Pillow, or ImageMagick.
- [ ] `sync` and `cleanup` extended to the paths listed in `ASSETS.md`; setup suggests Git LFS for
      `assets/`.
- [ ] Multimodal verification against the art bible with the acceptance rubric; bounded retries.

**Exit:** 5-8 assets of one character in different scenes judged consistent by the verifier and
the user.

## Phase 7 — Mixed projects

- [ ] Cross-profile contracts (scene files, `STORY_BIBLE.md`, `DESIGN_TOKENS.json`, `ASSETS.md`)
      and phase-level integration checks in `precheck`.
- [?] Model per profile (`<role>@<profile>.*`) only if phase 2 shows a gain; a `route --plan <file>`
      command decides the agent or command, the exec block only runs it.
- [ ] Bench task `t5`: mini adventure with engine, scenes and assets.

**Exit:** `t5` complete with every integration check passing.

## Phase 8 — Release

- [ ] README, SKILL.md, CHANGELOG, presets per profile and quality level.
- [ ] Tags: `v1.1.0` after phase 3; `v1.2.0` after phases 4-7.

---

## Dependencies

```
0 ─► 1 (IDE spike) ─┬─► 5 ─► 6 ─► 7 ─► 8
                    │
0 ─► 2 (bench) ─────┤
0 ─► 3 ─► 4 ────────┘
```

Phases 0, 2a and 3 can start now, in parallel with the IDE spike.
