# gsd-hyb roadmap

Goal: the best trade-off between **result quality** and **token use**, for any kind of GSD project
(code, writing, research, data, design, or a mix), with results that stay consistent from run to run.

Status: `[ ]` todo · `[~]` in progress · `[x]` done · `[?]` depends on a measurement

Where we are (2026-12-17): v1.2.0 closes phases 7 (mixed projects) and 7b (code hygiene), after
v1.1.0 (phases 0, 1, 2a, 3, 4, 5 and 6). The benches 7b and 2b ran in a reduced scope
(`docs/BENCH-7B.md`, `docs/BENCH-2B.md`), `t5` met phase 7's exit (`docs/BENCH-T5.md`), and a
complete live test found nine defects, all fixed before the release (`docs/LIVE-TEST-v1.2.md`).
Next: the improvements listed in that report, then the items still marked `[ ]`, `[~]` or `[?]`.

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
| Image generation | Confirmed by the spike (phase 1): a dedicated `gsd-hyb-artist` subagent with `generate_image` in its `tools:` list |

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

## Phase 1 — Antigravity spike (run by the user in the IDE) — done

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

### Results (2026-12-13, Hydrogen Low chat, `flash` subagents; harness in `../spike-harness/`)

| Id | Result | Consequence |
|----|--------|-------------|
| S1 | `generate_image` works in a native subagent **only if listed in `tools:`**. A `tools:` list without it removes it (the agent reports no image tool). No `tools:` field gives `generate_image` but **no file or shell tools**. The Hydrogen Low main chat said it had no `generate_image` tool. GSD tool names (`view_file`, `write_to_file`, ...) map to `read_file`, `write_file`, `edit_file`. | `gsd-hyb-artist` is feasible as a subagent with an explicit `tools:` list (GSD tools + `generate_image`). Other GSD agents cannot generate images: the separation is enforced by Antigravity, not by prompts. |
| S2 | Parameters: `Prompt`, `ImagePaths` (reference images), `ImageName`, `AspectRatio`. One run with a reference kept shape, colours and details of the character. | Reference-based consistency (art bible + approved references) is the right design. More samples needed for a consistency rate. |
| S3 | The tool always writes a **1024x1024 JPEG** to `~/.gemini/antigravity/brain/<conversation>/<name>_<timestamp>.jpg`. No path or pixel size can be chosen, only the aspect ratio. The agent moved and resized the image with a shell command it wrote itself. | The deterministic post-processing step (copy, resize, format) is needed. On Windows, PowerShell's System.Drawing is enough; bash needs Python+Pillow or ImageMagick. |
| S4 | No separate image bucket: images use the normal Gemini quota. One image subagent: about 0.6% of the 5 h bucket. The weekly readings were noisy (they lag by one step). Images cost about as much as a short subagent. | Affordable. Measure precisely with `report` in phase 6. |
| S5 | **3/3 correct**: the agent read the plan, found `profile: writing`, ignored the config default (`code`) and followed the right section. It also read the config needlessly. | **Dynamic profiles confirmed** for Gemini roles. The block should read the config only when the plan has no `profile:`. |
| S6 | A subagent can read **everything**: files ignored by git, files outside the project, files in the home folder. `read_file` needs absolute paths. There were no permission prompts. | Acceptance criteria **cannot be hidden by location**. Phase 5 changes: see below. |
| S7 (new) | Answered on 2026-12-13 with a real `/execute` (3 parallel executors, Hydrogen Low chat). GSD's workflow picks `Workspace: branch` for a wave of 2+ plans, so each executor got a worktree; a single subagent uses `share`, which is why the earlier spike saw none. The verifier (`share`) still got a worktree. The chat merged the three branches itself, with no `index.lock` errors; tests passed; 3% of the 5-hour Gemini quota. `cleanup` kept all four worktrees because of `__pycache__` files. | `sync`/`cleanup` stay. Fixed: `cleanup` and `sync` ignore rebuildable caches; bash measures worktree size in bytes, as PowerShell does. |

## Phase 2 — Bench extension

**2a. Claude-role bench, automated (no IDE needed: `claude-run` runs headless) — run on
2026-12-13, results in [BENCH-2A.md](BENCH-2A.md).** Scaled down to save quota: 11 calls, about
7 minutes. Gemini agents are never run headless (`agy -p`); only `claude -p`.
- [x] Planner (code: Opus medium, Sonnet medium x2, Haiku high; writing: Sonnet medium) and
      escalation (Sonnet high, Opus medium).
- [x] Planners judged statically and **downstream**: one fixed Haiku executor, then hidden tests
      and `precheck`.
- [x] Escalation: a prepared debug state with two planted causes.
- [x] Fixes from the results: `precheck` syntax check, planner rules (profile from the roadmap,
      command-only `<verify>`, file names), escalation prompt (check every symptom).
- [ ] Not covered: researcher, variance (3 runs per variant), a harder downstream task, escalation
      re-run after the prompt change.

**2b. Writing task `t4` (mini text adventure, text only).**
- [~] Engine and scene format given; task: write one act from a spec. Kit built; v1.2.0 ran only
      scope A: the planner and the acceptance role, 2 Claude calls (`docs/BENCH-2B.md`).
- [~] Hidden grading: deterministic scene-graph checks (targets exist, endings reachable, flags set
      before read): done, 6 of 6 planted defects caught. A rubric scored by a fixed, blind Claude
      grader, with its agreement measured by grading the same output twice: not run.

**Exit:** role × model × domain table → recommended presets per profile and per quality level.
Cost to plan for: ~72 short Claude runs plus grader passes; the Gemini runs of t4 are manual.

## Phase 3 — Profiles core (release v1.1) — implemented

- [x] Config: `project.profiles` (allowed list), `project.profile` (default or `auto`). Validated
      by `set`; old configs stay valid (no key = `code`). `quality.level` moved to phase 5: it only
      makes sense once the roles it switches exist.
- [x] `runtime/profiles/`: `code`, `writing`, `research`, `data`, `design`, plus custom ones in
      `.agents/gsd-hyb/profiles/`. Each has a header (`summary`, `artifacts`, `commit_type`; the
      `checks` list comes with `precheck` in phase 4) and one section per
      role (`## researcher`, `## planner`, `## executor`, `## verifier`, `## debugger`, ...).
- [x] Block `profile.md` in every `gsd-*` agent and the escalation agent (dynamic loading).
- [x] `claude-run`: resolves the plan's profile (frontmatter `profile:` → config default) and adds
      only the role's section to the prompt; stops before any token is spent when the profile is
      `auto` or not allowed.
- [x] Plan template: `profile:` in the frontmatter; planner prompt: one plan = one profile.
- [x] Wizard (`SKILL.md`): profile step proposed from SPEC (step 3b and `/gsd-hyb profile`). The
      quality-level step comes with phase 5.
- [x] Block in `/new-project` after SPEC.md and before the roadmap (anchor on GSD 1.6.0:
      `## Phase 5: Research Decision`): propose profiles, then
      `set` + `apply`; roadmap phases get their profile. Same block in `/new-milestone`.
- [x] Brownfield: proposal also uses `.gsd/ARCHITECTURE.md` from `/map`.
- [x] `lint-artifacts`: plan frontmatter (valid profile), SUMMARY/VERIFICATION declare the profile
      applied. Run by `close-wave` and after every `claude-run`.
- [?] Optional `spec-review` (`claude-run --role planner --mode spec-review`): one Opus call per
      project that checks SPEC for vague or contradictory points and unverifiable success criteria
      before the roadmap. Kept only if the bench shows fewer gap closures.

**Exit:** parity test, apply/restore on a scratch project, v1.0 configs upgrade cleanly,
bench `t1` re-run with no regression.

Status 2026-12-13: implemented except `spec-review`. Parity test 56/56 (the profiles scenario
compares the prompts of both scripts with `GSD_HYB_DRY_RUN=1`). Open: an IDE run on a real
project and the bench `t1` re-run.

## Phase 4 — Deterministic checks and metrics — implemented

- [x] `precheck --phase N`: runs the plans' `<verify>` commands, the profiles' `checks` and the
      scripts in `.gsd/checks/`, writes `.gsd/phases/N/PRECHECK.md`; the verifier cites its PASS
      results (precheck block in `gsd-verifier`; `claude-run` runs it before a Claude verifier).
      Commands run in bash from both scripts (Git Bash on Windows), with a timeout.
- [x] Built-in checks in both scripts: `words`, `headings`, `links`, `banned`
      (`.gsd/checks/banned.txt`). Project-specific checks are `.sh`, `.py` or `.ps1` scripts in
      `.gsd/checks/`, called with the phase number.
- [x] `report`: per phase, Claude runs and cost, escalations, Gemini quota delta (snapshots of
      `agy usage` taken by the commands that already run for a phase), first-pass verification,
      gap closures. Moved out: "announcements without launch" needs the Antigravity transcripts;
      it goes to the bench harness (phase 2a), which already reads them.
- [x] Advisor: `report` suggests config changes (cheaper planner after 3 first-pass phases,
      `pro` executor after repeated gap closures, stronger debugger after escalations, low Gemini
      quota). `/gsd-hyb report` applies only what the user confirms.
- [x] Optional per-phase cost threshold (`report.phase_cost_usd`) with a warning.
- [x] `HANDOFF.md` written by `cleanup` at phase close; GSD's `/resume` reads it (block in
      `resume.md`).

**Exit:** on `t4`, `precheck` catches every planted graph defect.

Status 2026-12-13: implemented; parity test covers precheck (pass, fail, manual, checkpoint,
timeout, not a command, profile checks, project checks), report with advice and handoff. Open:
the `t4` exit check (needs the bench project of phase 2a/7) and an IDE run of a full phase.

## Phase 5 — New roles (S5 ok; acceptance redesigned after S6) — implemented

- [x] `plan-checker` → **`plan-check` script** (2026-12-13). Bench 2a showed that every planner
      defect was objective (prose in `<verify>`, file names, profile), so a script finds them at no
      token cost; a model checker would add cost without a measured gain. One planner retry at most
      (`plan_check.retries`), done by `claude-run` itself for Claude planners.
- [x] `quality.level` with `runtime/levels/*.conf`, `init-config --level`, `/gsd-hyb level`.
      `gaps.max` dropped: the verify-results block already escalates when a must-have fails again
      after its gap closure, which bounds the loop.
- [x] `acceptance` (2026-12-13): Claude only, run in a sandbox folder with SPEC, ROADMAP and the
      phase's plans; Claude's file tools cannot leave it (`--permission-mode dontAsk`, tested), so
      the transcript check below is not needed. Scripts go to `.gsd/phases/N/checks/`, run by
      `precheck`.
- [x] `reviewer` (2026-12-13): Claude only (the executors run on Gemini in every preset, so it is
      a different family); `reviewer=all|<profiles>`.
- Original notes: `acceptance`: S6 showed that no location is hidden from a subagent. Criteria are therefore
      written **after execution**: the executor cannot read what does not exist yet. The agent
      works from SPEC, ROADMAP and PLAN only, and its prompt forbids reading the source code.
      `precheck` runs the criteria and the verifier uses them.
      Order in `/execute`: waves → acceptance → precheck → verifier.
      Extra check from the transcripts (they are local): the acceptance agent must not have read
      source files. A violation is reported by `lint-artifacts`.
- [x] For each role: `prompts/<role>.md`, a `## <role>` section in every profile, routing blocks
      in `/verify`, config keys, presets and quality-level values. Acceptance and reviewer run
      through `claude-run`, so they need no generated agent file.
- Original plan, not kept: reviewer on by default for writing and design; max gap closures per
  level; acceptance on in `balanced`. The bench gave no gain that justifies them.

Quality levels as implemented (`runtime/levels/*.conf`; a key set by hand turns the level into
`custom`):

| | economy | balanced (default) | quality |
|---|---|---|---|
| plan-check (script) | on, no retry | on, 1 retry | on, 1 retry |
| acceptance | off | off | on |
| reviewer | off | off | all profiles, Opus |
| Claude models | Sonnet, Haiku executor | Sonnet; Opus researcher and escalation | Opus planner, verifier, escalation; Sonnet executor (high) |
| Gemini models | flash; pro escalation | pro plan/research, flash execute/verify | pro except executor and debugger |
| artist model (phase 6) | flash | flash | pro |

**Exit:** bench C vs C + checker + acceptance on `t1` and `t4`; defaults only on a measured gain.

Status 2026-12-13: implemented (plan-check, quality levels, acceptance, reviewer). Bench on `t1`
([BENCH-5.md](BENCH-5.md)): acceptance checks written without the code caught 9 of 9 planted
defects with no false failures, but the executor's own tests also caught 9 of 9, so there is no
measured gain and acceptance stays on only in `quality`. Open: the `t4` bench (phase 2b/7), where
own tests are weak, and an IDE run of the new blocks.

## Phase 6 — Artist and images (S1–S3 positive: go) — implemented

- [x] `gsd-hyb-artist` agent: Gemini only. Its `tools:` list holds the GSD tools plus
      `generate_image` (without the list it gets no file tools). `set` rejects impossible routings.
- [x] Contracts `ART_BIBLE.md` and `ASSETS.md`; one `checkpoint: human` to approve the reference
      assets (character sheets, key style frames); every later asset uses them as references.
- [x] Post-processing script (crop, resize, format) in Python with Pillow: `asset` command.
      Palette reduction not done (no need found yet).
- [~] Setup suggests Git LFS for `assets/` (done); `sync` and `cleanup` extended to the paths
      listed in `ASSETS.md` (deferred, see status).
- [x] Multimodal verification against the art bible and the reference images (design profile
      verifier); `assets` precheck check for path, size and format; at most 2 regenerations.

**Exit:** 5-8 assets of one character in different scenes judged consistent by the verifier and
the user.

Status 2026-12-13: implemented: `artist=on` generates `gsd-hyb-artist`; `agent: artist` routing in
`/execute`; `asset` command (Pillow; same bytes from both scripts); `assets` precheck check;
design profile with `ART_BIBLE.md`, reference approval checkpoint and at most 2 regenerations.
Deferred: `sync` copying uncommitted images from worktrees (`cleanup` already keeps such a
worktree, and the artist commits each task).

Exit check passed 2026-12-13 (IDE run by the user, kit in `../artist-test/`, Hydrogen Low chat,
`artist.model=flash`): character sheet and style frame approved at the checkpoint, then 5 scenes;
7 of 7 images judged consistent by the user, verifier 5/5 on every scene, 0 regenerations,
`assets: PASS` in both phases, every subagent announced and launched. 2 Claude planner runs,
0.91 USD list price; Gemini quota 6.6% of the 5 h bucket, 2.4% of the week. Found and fixed: chat
text partly in English, an untracked `__pycache__/`.

## Phase 7 — Mixed projects

- [x] Cross-profile contracts (scene files, `STORY_BIBLE.md`, `DESIGN_TOKENS.json`, `ASSETS.md`)
      and phase-level integration checks in `precheck` (2026-12-16): `CONTRACTS.md` (Contract,
      Files, Owner, Readers, Check); built-ins `assetrefs` and `tokens`, a command for formats
      the project owns (the scene graph is the engine's own validator, not a built-in).
- [x] `plan-check` rules for contracts (a mixed phase without `CONTRACTS.md`, a plan writing a
      contract it does not own, a contract without a check) and the planner's instruction
      (2026-12-16; warnings, except a Check that is not valid bash).
- [?] Model per profile (`<role>@<profile>.*`) only if phase 2 shows a gain; a `route --plan <file>`
      command decides the agent or command, the exec block only runs it. **Out of v1.2.0**
      (bench 2b scope A showed no reason to add it).
- [x] Bench task `t5`: mini adventure with engine, scenes and assets (kit 2026-12-16, IDE run
      2026-12-16/17, `docs/BENCH-T5.md`): hidden checks 16/16, 0 gap closures, Claude 1.61 USD
      list price. The planner wrote `CONTRACTS.md` unprompted.

**Exit:** `t5` complete with every integration check passing. **Met** (2026-12-17): 3 contracts
PASS (a command, `assetrefs`, `tokens`) and 1 manual contract checked by the verifier, with no FAIL
or SKIP. Defect found: the artist's checkpoint wrote no `CHECKPOINT.md` (fixed 2026-12-17, NEXT 2.5).

## Phase 7b — Code hygiene: dependencies, reuse, clean code, refactor

Goal: consistent, short and readable code across phases, with the evidence gathered by scripts
(zero tokens) so that models spend tokens only on judgement. Applies to the `code` and `data`
profiles; other profiles are unchanged. gsd-hyb never installs or chooses tools: it uses the
project's own. One commit per step, each with a new parity scenario.

**A. Clean-code rules, linter and tests** (small; ~0 tokens at runtime) — implemented 2026-12-14
- [x] Profile rules (`code` and `data`: planner, executor, verifier, reviewer): only what the task
      needs, no speculative functions or abstractions, plain names, a short comment only where the
      purpose is not obvious. Reconciled with B/C: reuse what exists; extract a helper only at the
      second real use.
- [x] Keys `code.lint`, `code.typecheck`, `code.test`, `code.format` (`auto` | `off` |
      `<command>`). `code.typecheck` was added to the plan so that a failing linter cannot hide
      type errors (each has its own baseline). `auto` is resolved each time a command is needed
      (decided 2026-12-14, instead of re-detecting at the end of a wave), so tools added during a
      phase are used in that phase. A config without the keys (gsd-hyb 1.0/1.1) means `off`.
      Detection and comparison live in `runtime/tools/codetools.py` (one implementation for both
      scripts; Python 3, standard library); `tools` shows what runs; setup step 3c asks once.
      Ecosystems detected (decided 2026-12-14: the skill must not depend on the language):
      npm/pnpm/yarn/bun, Python, Go, Rust, Maven/Gradle, .NET, PHP, Ruby, CMake, Dart/Flutter,
      SwiftPM, Elixir; any other language sets its commands (step B). Spotless (Maven/Gradle) is
      not used as a formatter: it cannot take a list of files.
- [x] Subcommand `lint [--phase N] [file...]`: the executor runs it before each task commit; the
      script filters, so the model reads a short output. New rule suppressions (`noqa`,
      `eslint-disable`, `@ts-ignore`, ...) are listed in PRECHECK.md and need a reason in the
      summary.
- [x] Baseline written once by `plan-check` (code still untouched): base commit and the linter
      and type checker problems (file + message, no positions) in `.gsd/phases/N/BASELINE.md`; a
      gap-closure re-plan keeps it. The test suite is not run at baseline (it would slow `/plan`):
      a failing suite is judged by the verifier.
- [x] `precheck` "Code tools" section: full test suite once, linter and type checker. Only **new**
      problems (a problem that moved to another line is not new) in files changed since the base
      commit are FAIL; old debt is information. A new problem is a gap for the verifier (decided
      2026-12-14). Without a baseline, every problem in the plans' files counts.
- [x] Formatter (`code.format`): `auto` = active only when the project has its own formatter
      config (prettier, biome, `[tool.ruff.format]`, `[tool.black]`, `rustfmt.toml`; `gofmt` for Go
      needs none), so no style is guessed. Run at the end of a wave (`lint-artifacts`) on the
      phase's changed files without uncommitted changes; commit `style(phase-N)`; files restored
      if it fails.
- [x] Parity scenario 7 (fake linter, tests and formatter, detection in 11 ecosystems): 34 steps;
      full parity 158/158.

**B. Dependencies decided in research and planning** (medium; ~0 tokens). Goal: research and
planning find the right libraries up front, so the executor is never blocked (principle 3). Two
commits: B-a (rules and local checks, implemented 2026-12-14), B-c (checkpoint and resume,
added 2026-12-14, before B-b) and B-b (registry check).
Decided 2026-12-14: research is needed for every new package, except that for **one well-known
package** (GSD discovery level 1) the planner may write the Dependencies table itself; key
`deps.check=on|off`, on in the presets, a config without it runs no checks.
- [x] Researcher (`code` and `data` profiles): existing dependencies, then the standard library,
      then new packages. The `## Dependencies Identified` table of RESEARCH.md gets the columns
      `Ecosystem | Package | Version | Purpose | Dev | Rejected alternative` (exact version; "no
      library: about N lines" is a valid alternative), plus a "Minimal use" note per package
      (imports and calls for that version), the most common cause of executor blocks.
- [x] **No obsolete or abandoned libraries** (role rule): not deprecated, archived or abandoned,
      not an old major without a reason, checked on the registry and the repository; prefer the
      ecosystem's recommended package. The objective check is B-b.
- [x] Planner: **`deps: [a, b]` in the frontmatter of one wave-1 plan** (changed from `<deps>` per
      plan: one place, installed before the parallel plans). Its first task installs the packages
      and the configs of new tools, with a `<verify>` that imports each package; other tasks follow
      the "Minimal use" notes.
- [x] **Any language**: when the project has no tools yet, the researcher adds a "Toolchain"
      section (ecosystem standard, commands) and the setup task registers the commands with
      `gsd-hyb set code.<kind>=<command>`; from then on they work as detected ones.
- [x] `plan-check` (zero tokens, `runtime/tools/deptools.py`): errors for `deps:` in more than one
      plan or outside wave 1, and for a `deps:` package missing from the Dependencies table;
      warnings for a package already installed and for a plan that changes a manifest or lockfile
      without `deps:` (a warning, not an error: editing `scripts` in `package.json` is legitimate).
- [x] Executor: a package outside `deps:` overrides GSD's Rule 3 (auto-fix "missing dependency")
      with Rule 4: a checkpoint with the package, the reason, at least one alternative (always
      "no library: about N lines") and the cost. An approved package is added to the plan's
      `deps:`, so the guard accepts it.
- [x] Manifest guard (script): packages added since the phase's base commit (BASELINE.md, now
      written also when only `deps.check` is on) and in no plan's `deps:`. Reported by
      `lint --phase N` (the executor sees it before committing), at the end of each wave
      (`lint-artifacts`), and in a "Dependencies" section of PRECHECK.md (FAIL, a gap for the
      verifier; a declared package never installed is INFO). Manifests: npm, requirements,
      pyproject (PEP 621, Poetry, uv, PDM, dependency groups), Pipfile, go.mod (direct only),
      Cargo, composer, Gemfile, pubspec, mix, .NET projects and central packages, Maven, Gradle
      (scripts and version catalogs), SwiftPM, vcpkg, Conan.
- [x] Parity scenario 8 (13 steps); scenario 7 now strips `deps.*` too for its 1.1 config; full
      parity 171/171.
- [x] **B-c** Checkpoint and resume, the same on both engines (added 2026-12-14: with B-a a
      package outside `deps:` stops the executor, and today a stopped Claude executor cannot be
      resumed: `claude-run` has no way to pass the completed tasks or the user's answer; on Gemini
      the answer travels only if the chat copies it into the prompt).
      - The executor writes `.gsd/phases/N/<n>-CHECKPOINT.md` when it stops (`checkpoint` or
        `blocked`): GSD's "CHECKPOINT REACHED" block, the HEAD commit, `status: open`. On Claude,
        `claude-run` writes it from the reply when the agent did not.
      - New subcommand `checkpoint --phase N [--plan P --answer "<text>"]`: lists open checkpoints,
        or records the user's answer (`status: answered`). Refuses when the stop commit is not in
        HEAD (a worktree of a 2+ plan wave not merged yet) and names the branch to merge.
      - `claude-run --role executor` refuses an `open` checkpoint before spending tokens, and with
        an `answered` one builds the continuation prompt (the file, the completed tasks' commits,
        "do not redo them", the answer). Gemini: the route block relaunches `gsd-executor` with
        `continuation: <file>`; an agent block says to return the checkpoint again, doing nothing,
        when the file has no answer. The file becomes `status: resolved` when the plan's SUMMARY
        exists.
      - `precheck`: an open checkpoint of the phase is a FAIL; resolved ones are listed with their
        answer (the decisions the verifier must respect). The handoff lists open checkpoints, so
        `/resume` in a new chat continues from them.
      - Waves with parallel subagents (decided 2026-12-14): the other plans of the wave finish
        first (with `claude -p`, the wave's remaining plans run), then every checkpoint is asked
        together; answered plans resume one at a time, in the project (workspace `inherit`), so
        two resumed plans never edit a manifest in parallel; `blocked` is handled like a
        checkpoint. Instead of the handoff, `lint-artifacts` notes pending checkpoints at the end
        of a wave and the `/resume` block runs `checkpoint --phase N`.
      - The executor also resumes when the chat relaunches it without `continuation:`: it looks
        for its own unresolved `<n>-CHECKPOINT.md` first (fix 2026-12-14).
      - Guard tightened with B-c: a package in `deps:` is approved only when it is also in the
        Dependencies table or named in a checkpoint answer (the chat records the option chosen),
        so an executor cannot approve a package by adding it to `deps:` itself. New key
        `deps.auto=off|dev` (off in the presets; the bench decides): `dev` lets the executor take
        a Dev = yes package of the table without a checkpoint.
      - Implemented 2026-12-14: parity scenario 9 (22 steps: checkpoint command, refusal and
        continuation prompt via `GSD_HYB_DRY_RUN`, unmerged branch, precheck, a file without
        frontmatter); full parity 193/193, then 200/200 with the fixes below. The Gemini path and the worktree merge are checked in the
        IDE run (2.2).
- [x] **B-b** `deps-check`: each row of the Dependencies table against its public registry (npm,
      PyPI, crates.io, Go proxy, Packagist, RubyGems, NuGet, Maven Central, pub.dev, Hex) and
      OSV.dev. Errors: package not found (a name the model invented), deprecated, archived or
      yanked, a known vulnerability in that version. Warnings: last release older than 18 months,
      an old major, registry unreachable (never blocking). Only names and versions are sent.
      Run by `plan-check`, and by `claude-run` right after a Claude researcher (one researcher
      retry on errors). Registry answers in tests from `GSD_HYB_REGISTRY_FILE`.
      - Decided 2026-12-14: a separate key `deps.registry=on|off` (on; offline projects turn off
        only the network, the manifest guard stays), one automatic `--mode fix` of the Claude
        researcher on errors (Gemini: a workflow block after research), `deps.registry.skip` for
        names never sent, and ecosystems with a private registry skipped by themselves.
      - Also: GitHub sources (`github:owner/repo#tag` in Version) are checked on api.github.com
        (exists, archived, tag or commit, branch = warning); another git host is not checked. A
        package the user asked for by name stays in the table: after the one fix the user
        decides (another package, or `deps.registry.skip`). Answers cached 24 h.
      - Implemented 2026-12-14: live smoke test on the real registries with well-known packages
        (all formats as expected; hex.pm unreachable here: reported as a warning); parity
        scenario 10 (22 steps, fixtures for every registry, OSV, GitHub, private scope, pip
        index, skip list, `--mode fix` prompt); full parity 222/222.
- [x] B-b: WebSearch/WebFetch for the Claude researcher: one Haiku `claude -p` call (2026-12-14,
      `--permission-mode acceptEdits --allowedTools WebFetch WebSearch`, 0.018 USD list price)
      fetched an npm page and ran a search with no denial; `claude-run` now allows both tools for
      the researcher only.

**C. Reuse index and duplicates** (medium; likely saves tokens)
- [x] `index` command, a Python tool in `runtime/tools/` (as `asset.py`, so one implementation for
      both scripts; skipped with a notice without Python): public definitions (Python, JS/TS
      first) → `.gsd/CODE_INDEX.md`, one line per symbol (`file:line`, signature, first doc line).
      Regenerated at the end of every wave.
- [x] Planner reads the index and lists `<reuse>` symbols per task; `plan-check` checks they
      exist. The executor reads only those, not the whole index.
- [x] Duplicate detector (normalized N-line windows, hashed) and long-function warnings
      (> N lines): reported in PRECHECK for the verifier and the reviewer.
      - Decided 2026-12-14: index capped at 400 lines (phase directories first, the rest summed up
        per directory); `.gsd/CODE_INDEX.md` ignored by git; FAIL only for new code that copies
        code existing before the phase (repeats in new code and long functions are INFO); windows
        of 8 lines, long = over 60 lines; key `code.reuse=on|off` (on in the presets, missing =
        off). Python via `ast`, 12 more languages by patterns, the rest via universal-ctags.
      - Implemented 2026-12-14 (`runtime/tools/indextools.py`): parity scenario 11 (15 steps);
        full parity 237/237.

**D. `/refactor N`** (medium-large; tokens only when there is something to fix) — implemented 2026-12-15
- [x] Key `refactor=off|manual|auto`: `manual` in the presets and at `economy`/`balanced`, `auto`
      only at level `quality` (after a passing verifier); a config without it is off. New workflow
      `.agent/workflows/refactor.md` through a `file|` patch (file conditions now accept `!=` and
      several conditions joined by `,`), new role `refactorer` on either engine
      (`refactorer.engine`, `.model`, `.effort`; native subagent `gsd-hyb-refactorer`).
      - Decided 2026-12-15 with the user: `balanced` is never automatic: with `manual`, `cleanup`
        prints a `refactor:` line when the closed phase has findings and the chat asks the user.
        Refactorer on Gemini `flash` by default; at most **two attempts**: the refactorer, then one
        escalation on Claude (`refactor.escalation=off|ask|auto`: economy off, balanced ask,
        quality auto; `refactor.escalation.model=claude-sonnet-5-5`, `.effort=high`) when the
        first attempt undid a commit or was blocked. **All refactor models are provisional: the
        hygiene bench chooses them.**
- [x] Script baseline: refused without `status: passed` in VERIFICATION.md (`--force` skips it),
      without a `code.test` command (no tests, no refactor), with uncommitted changes outside
      GSD's files, or with a red test suite. New lint problems are findings, not a refusal.
- [x] Script input (`refactor --phase N`, `runtime/tools/refactortools.py`): a fresh precheck;
      findings = new lint/type problems, `copied:` FAIL, repeats in new code, `should-fix` of
      REVIEW.md (long functions and new suppressions are optional and never trigger a call); the
      files the phase's commits and plans name, without test files and GSD's files. **No
      findings, no model call.**
- [x] Behaviour-preserving changes only, one `refactor(phase-N)` commit each. Script gate
      (`refactor --phase N --gate`; `claude-run` runs it itself; `cleanup` runs a skipped one):
      leftovers dropped; a commit touching a file outside the list or a test file is undone with
      every commit after it; then precheck again (tests, lint, reuse, acceptance checks) and every
      commit that adds a failure is undone, newest first (decided 2026-12-15: keep the longest
      green prefix instead of resetting everything); a non-refactor commit stops the gate without
      undoing anything; `git reset --keep`, so GSD's uncommitted files are never touched.
      `REFACTOR.md` records each attempt. No new verifier run.
- [x] Parity scenario 12 (39 steps: refusals, skipped, input, gemini and claude paths, partial
      gate with a red commit, escalation prompt, scope violation on a test file, no third attempt,
      foreign commit, cleanup gate and offer, auto blocks, 1.1 config); full parity
      276/276; check-anchors ok (50 checks). The Gemini path and a real refactorer run are checked in the IDE run (2.2).

**Hygiene bench (targeted matrix, decided 2026-12-14).** One code task with 2 phases, phase 2
designed to need phase 1's functions. Preset C; Claude roles headless (`claude -p`), Gemini roles
run by the user from the IDE (a kit like `../artist-test/`). Run together with bench 2b, sharing
the harness.

| Variant | Runs | Question |
|---|---|---|
| v1.1 balanced | 2 | baseline |
| v1.2 balanced | 2 | does 7b improve consistency and quality? |
| v1.2 economy | 2 | does economy + 7b match balanced (savings)? |
| v1.2 quality | 1 | are refactor and the `pro` verifier worth their cost? (repeat only if borderline) |
| v1.2 balanced, `deps.auto=dev` | 1 (2 if borderline) | does auto-approving the Dev tools of RESEARCH.md save checkpoints without letting in a package that should have been asked? (added 2026-12-14) |

- Task design for the deps rows: phase 1 starts from a project without a test runner or linter,
  so research picks the toolchain (Dev = yes rows), and its plans leave one dev tool out of
  `deps:` (e.g. a types package), so the executor meets it; phase 2 needs one package nobody
  planned, so a real checkpoint happens in every variant.

- Metrics, all by scripts: hidden tests, planted defects caught, gap closures, escalations,
  dependency checkpoints (a measure of research quality), packages taken by `deps.auto=dev` and
  how many of them were not development tools (must be 0); duplicates, new lint problems,
  undeclared dependencies, long functions; Claude list USD, Gemini quota (5 h and week), number
  of calls.
- Decision rules written **before** the runs (as in 2a), e.g. "economy + 7b replaces balanced if
  it loses at most 1 hidden test, has no more duplicates and costs at least 30% less".
- Estimate: 16 IDE cycles, ~12–18 USD Claude list price, ~7–11% of the weekly Gemini quota.
  Calibrate list USD against the Claude Pro weekly percentage during the `quality` IDE run.
- After the matrix: decide whether more runs are needed (more repeats, a third phase, more variants).

**Exit:** 7b implemented with parity passing; the `quality` IDE run shows deps checkpoint, index,
`<reuse>` and refactor working (done 2026-12-15; the deps checkpoint fired in the hygiene bench); the targeted matrix done, presets
and levels updated only where it shows a gain. Results in `docs/BENCH-7B.md`.
**Met in scope A** (2026-12-16): one v1.1 and one v1.2 run, no default changed; the rest of the
matrix is deferred.

## Phase 8 — Release

- [x] `v1.1.0` (2026-12-13): phases 0, 2a and 3-6, released from `dev/v1.1` to `main` and
      GitHub; README with flow diagrams; CHANGELOG; global skill re-installed.
- [x] `v1.2.0` (2026-12-17): phases 7 and 7b, benches 7b and 2b in scope A, `t5`, the live test and
      its fixes, from `dev/v1.2`. Working notes in `docs/NEXT-v1.2.0.md`.
- [ ] Next version: the improvements in `docs/LIVE-TEST-v1.2.md`.

---

## Dependencies

```
0 ─► 1 (IDE spike) ─┬─► 5 ─► 6 ─► 7b ─► 7 ─► 8
                    │
0 ─► 2 (bench) ─────┤
0 ─► 3 ─► 4 ────────┘
```

Every phase is done; what is left of phase 2 and the `[?]` items wait for a measurement.
