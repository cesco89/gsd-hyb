# Changelog

All notable changes to gsd-hyb. Versions follow [Semantic Versioning](https://semver.org/).
The plan for upcoming versions is in [docs/ROADMAP.md](docs/ROADMAP.md).

## [Unreleased]

## [1.2.0] - 2026-12-17

Code hygiene (the project's own tools, dependencies decided before the code, reuse, `/refactor`),
mixed projects with contracts between profiles, checkpoints that resume, and scripts that tell the
chat its next step. Measured in one complete IDE run and one retest
([docs/LIVE-TEST-v1.2.md](docs/LIVE-TEST-v1.2.md)).

### Added
- **Claude quota in the metrics**: each quota snapshot also reads the Claude subscription's
  5-hour and weekly usage with `claude -p "/usage"` (a built-in command: no model call, no
  tokens; only with `claude.billing=subscription`). `.gsd-hyb/usage.log` gains two columns
  (older lines stay valid), `report` shows `g5h gweek c5h cweek` per phase and `mark` prints
  both. `GSD_HYB_CLAUDE_USAGE_FILE` (a saved `/usage` text, or `none`) replaces the call in tests.
  `claude-run` also takes a `start` snapshot before the phase's first Claude run, so `report`
  counts that run's quota too.
- **Code tools** for plans with the `code` or `data` profile: the project's own linter, type
  checker, test suite and formatter, run by the scripts (no tokens). gsd-hyb never installs or
  chooses them. Config keys `code.lint`, `code.typecheck`, `code.test`, `code.format`: `auto`
  (detected from the project's config files each time, for npm/pnpm/yarn/bun, Python, Go, Rust,
  Maven/Gradle, .NET, PHP, Ruby, CMake, Dart/Flutter, SwiftPM and Elixir), `off`, or a command
  run in bash, for any other language. A config without the keys (1.1 and older)
  runs no code tools. Text work in `runtime/tools/codetools.py` (Python 3, standard library).
  - `plan-check` writes `.gsd/phases/N/BASELINE.md` once, before the phase's code changes: the
    base commit and the linter and type checker problems (file and message, no positions).
  - `precheck` adds a "Code tools" section: the test suite once, and the linter and type
    checker, failing only on problems that are new since the base in the files the phase
    changed; new rule suppressions (`noqa`, `eslint-disable`, `@ts-ignore`, ...) are listed.
  - New subcommand `lint [--phase N] [file...]`, run by the executor before each task commit;
    with `--phase`, only problems new since the phase started.
  - Problems that name only GSD's or gsd-hyb's own files (`.agent/`, `.agents/`, `.gemini/`,
    `.gsd/`, e.g. a project-wide `ruff check .` reaching gsd-hyb's Python tools) never fail
    `lint` or `precheck`: `lint` says ok, `precheck` writes INFO, both with a hint to exclude
    those folders from the linter. When the baseline finds such problems (`<kind>_gsd: N` in
    BASELINE.md), `plan-check` reports an error until a plan of the phase names all four folders
    (the task that excludes them in the tool's own config), so a project-wide lint run by a plan,
    an acceptance check or the reviewer does not fail on them.
  - In an Antigravity subagent worktree, `precheck` and `lint` link the project's `.venv`, `venv`
    and `node_modules` into it first (Antigravity does not copy ignored folders): a junction on
    Windows, a symlink elsewhere. `cleanup` removes the links before the worktree.
  - `code.format`: at the end of each wave (`lint-artifacts`) the formatter runs on the phase's
    changed files that have no uncommitted changes and commits `style(phase-N)`. `auto` runs it
    only when the project has its own formatter config (`gofmt` for Go needs none).
  - New subcommand `tools` (and `/gsd-hyb tools`): configured and detected tools; setup step 3c.
- **Dependencies decided in research and planning** (code and data plans, `deps.check=on|off`,
  on in the presets; a config without the key runs no checks). Text work in
  `runtime/tools/deptools.py` (Python 3, standard library; git read-only).
  - Researcher: existing dependencies, then the standard library, then a new package; every new
    package in the Dependencies table of RESEARCH.md (ecosystem, exact version, purpose, dev,
    rejected alternative) with a "Minimal use" note; no deprecated, archived or abandoned
    package; a "Toolchain" section when the project has no tools yet. For one well-known package
    the planner writes the table itself.
  - Planner: one wave-1 plan declares the new packages (`deps:` in the frontmatter); its first
    task installs them and registers the toolchain commands (`set code.test=...`).
  - Executor: a package outside `deps:` is a Rule 4 checkpoint (package, reason, alternatives
    including "no library"), not a Rule 3 auto-fix; an approved one is added to `deps:`.
  - `plan-check` errors: `deps:` in more than one plan or outside wave 1, a package missing from
    the Dependencies table. Warnings: a package already installed, a manifest or lockfile changed
    without `deps:`.
  - Manifest guard: `lint --phase N`, `lint-artifacts` and a new "Dependencies" section of
    PRECHECK.md report packages added to a manifest since the phase's base commit that no plan
    declares (a FAIL in precheck). Reads npm, Python (requirements, pyproject, Pipfile), Go, Rust,
    PHP, Ruby, Dart, Elixir, .NET, Maven, Gradle, SwiftPM, vcpkg and Conan manifests.
  - `BASELINE.md` is now written with `deps.check=on` even when the code tools are off.
- **Checkpoints that resume the same way on both engines.** An executor that stops (a checkpoint
  task, a Rule 4 decision, `blocked`) writes `.gsd/phases/N/<n>-CHECKPOINT.md`; new subcommand
  `checkpoint --phase N [--plan n --answer "..."]` lists them and records the user's answer
  (refused while the plan's commits are on an unmerged worktree branch). `claude-run --role
  executor` refuses a plan with an unanswered checkpoint before spending tokens and continues an
  answered one (before, a stopped Claude executor restarted the plan without the answer); a
  Gemini executor gets `continuation: <file>` and an agent block for it. Other plans of the wave
  finish first; resumed plans run one at a time in the project. `precheck` fails on an
  unresolved checkpoint and lists the answers of resolved ones; `lint-artifacts` notes pending
  ones; `/resume` checks them. An executor relaunched without `continuation:` still finds its
  unresolved checkpoint file and continues from it.
- The dependency guard approves a package in `deps:` only when it is also in the Dependencies
  table of RESEARCH.md or named in a checkpoint answer. New key `deps.auto=off|dev` (off in the
  presets): `dev` lets the executor add a package the table lists with Dev = yes without a
  checkpoint.
- **Registry check**: new subcommand `deps-check --phase N | --package <eco>:<name>@<version>`
  (no tokens) checks each package of the Dependencies table on its public registry (npm, PyPI,
  crates.io, Go proxy, Packagist, RubyGems, NuGet, Maven Central and Google Maven, pub.dev, Hex;
  GitHub for a `github:owner/repo#tag` source) and on OSV.dev, and writes
  `.gsd/phases/N/DEPS-CHECK.md`. Errors: a package or version that does not exist, deprecated,
  abandoned, yanked, retracted or retired, an archived repository or a missing tag, a known
  vulnerability. Warnings: last release older than 18 months, an old major version, a range
  instead of an exact version, a branch, a registry offline. It runs after research (`claude-run
  --role researcher` runs it and, on errors, the researcher once more with the new `--mode fix`;
  `claude-run --role planner` runs it when the planner wrote or changed `RESEARCH.md` itself;
  on Gemini a workflow block tells the chat to) and inside `plan-check`, so errors block
  `/execute`. New keys `deps.registry=on|off` (on in the presets) and `deps.registry.skip`
  (names or patterns never sent). Only ecosystem, name and version are sent; an ecosystem the
  project sends to its own registry (`.npmrc`, pip index, `NuGet.config`, ...) is skipped. Answers
  are cached for 24 hours in `.gsd-hyb/deps-cache.json`.
- **Reuse** (`code.reuse=on|off`, on in the presets; a config without the key has it off): new
  subcommand `index [--phase N]` writes `.gsd/CODE_INDEX.md` (public definitions, one line each:
  Python with `ast`; JS/TS, Go, Rust, Java, Kotlin, C#, PHP, Ruby, Dart, Swift, Elixir, C/C++ by
  patterns; other languages through universal-ctags), at most 400 lines with the phase's
  directories first; run before the planner and at the end of each wave, ignored by git. Tasks
  list the code they reuse in `<reuse>path::symbol</reuse>`, checked by `plan-check`; the
  executor reads only those definitions. A "Reuse" section of PRECHECK.md fails on new code that
  copies code that existed before the phase (8-line windows) and lists repeats among new code and
  functions over 60 lines. Text work in `runtime/tools/indextools.py`.
- **Refactor** (`/refactor N`, `refactor=off|manual|auto`; `manual` in the presets and at the
  `economy` and `balanced` levels, `auto` at `quality`; a config without the key has it off): a
  behaviour-preserving cleanup of a verified code or data phase. New subcommand
  `refactor --phase N [--force]` (no tokens) refuses without a passing verification, a test
  command, a clean project or a green test suite, runs precheck again and writes
  `.gsd/phases/N/REFACTOR-INPUT.md` from its findings (new lint and type problems, copied code,
  repeats in new code, `should-fix` entries of REVIEW.md; long functions and new suppressions are
  optional); no findings, no model call. New role `refactorer` (`refactorer.engine`, `.model`;
  Gemini `flash` by default, native subagent `gsd-hyb-refactorer`; on Claude through
  `claude-run --role refactorer`) commits one `refactor(phase-N)` change at a time.
  `refactor --phase N --gate` drops leftovers, undoes a commit that touches a file outside the
  phase or a test file (and every commit after it), then undoes, newest first, every commit that
  adds a precheck failure, and writes `REFACTOR.md`; a commit that is not a refactor commit stops
  it without undoing anything. At most two attempts: the refactorer, then one on Claude
  (`refactor.escalation=off|ask|auto`, `refactor.escalation.model`, `.effort`; Sonnet · high).
  New workflow `.agent/workflows/refactor.md`; with `auto` a block runs it after a passing
  verification in `/execute` and `/verify`, and `sync` and `cleanup` print a line that tells the
  chat to run it now while the passing phase has findings and no `REFACTOR.md`; with `manual`
  `cleanup` offers it when the closed phase has findings, and runs a gate the chat skipped. Text work in `runtime/tools/refactortools.py`.
  File patches accept `key!=value` and several conditions joined by `,`.
- **Contracts between profiles** (mixed projects): `CONTRACTS.md` at the project root lists the
  files one profile writes and another reads (Contract, Files, Owner, Readers, Check). `precheck`
  adds an "Integration checks" section when the phase's plans use two or more profiles or touch a
  contract's files: each contract's check is a command (e.g. the engine's own scene validator), a
  built-in (`assetrefs`: asset paths named in the files are rows of `ASSETS.md` and exist; test
  files that only a plan's `<files>` name are skipped, as their paths are fixtures;
  `tokens`: hex colours in stylesheets, SVG and HTML are values of `DESIGN_TOKENS.json`) or
  manual. Text work in `runtime/tools/contracts.py` (Python 3, standard library).
  `plan-check` warns when a mixed phase has no `CONTRACTS.md` and no plan writes it, when a plan
  changes a contract's files without being of its Owner profile, and when a contract has no Check
  or no Owner; a Check that is not valid bash is an error. The planner (Gemini block and Claude
  prompt) writes `CONTRACTS.md` in a wave-1 plan of a mixed phase.

### Changed
- Upgrading from 1.1: run `/gsd-hyb` and choose *re-apply*. A config without the new keys
  (`code.*`, `deps.*`, `refactor*`) keeps the 1.1 behaviour for them; the setup offers to add them.
- With `deps.check=on`, an executor that needs a package nobody planned stops at a checkpoint instead
  of installing it.
- `apply` ends with a `setup:` line while the setup files are not committed.
- The Claude researcher may read web pages: `claude-run --role researcher` allows `WebSearch` and
  `WebFetch` (only for that role).
- Clean-code rules in the `code` and `data` profiles: only what the task needs, plain code, reuse
  before extracting, no rule suppression without a reason; the reviewer looks for dead code and
  needless abstractions.

### Fixed
- `gsd-hyb.ps1` could stop in the middle of `precheck` when a check timed out: `taskkill` reports on
  stderr a child process that has already ended, and PowerShell 5.1 took that for a fatal error.
  `sync` outside a git repository stopped for the same reason.
- An artist that stopped for an approval wrote no `<n>-CHECKPOINT.md`, so the answer could not be
  recorded nor the plan resumed in a new chat (bench t5). It now follows the executor's protocol, and
  `checkpoint` names `gsd-hyb-artist` in its resume line.
- The chat sometimes skipped `lint-artifacts` after a wave (7 waves of about 32 in the IDE runs), so
  that wave's code was not formatted and the code index was not refreshed. `lint-artifacts` now
  ends with a `next:` line (the next wave, its plans, and the command to run after it), and the
  resume line of `checkpoint` names the same command.
- Images have a new status in `ASSETS.md`, `ready`: the artist checked the image and found it good.
  `draft` now means only an image that still fails after the retries; before, good images stayed
  `draft` too, and the verifier reported them (bench t5). `approved` stays reserved to the user.
- `cleanup` kept a verifier's worktree after `/refactor` because its `PRECHECK.md` differed from
  the project's, which the refactor's precheck had rewritten. A worktree `.gsd/` file no longer
  counts as a loss when `sync` already saved that exact version in `.gsd-hyb/sync-backup/`, or
  when gsd-hyb wrote it (`generated_by: gsd-hyb ...`) and the project's copy is newer.
- The dependency guard missed a package approved by its checkpoint option's label
  (`approved: approve-pyyaml`) and reported it as undeclared. In a checkpoint answer, a label
  made of a verb (`approve`, `add`, `use`, `install`, `keep`, `allow`, `accept`, `choose`), a
  dash and a name also approves that name.
- A new rule suppression (`# type: ignore`, `noqa`, ...) without its reason in the plan's summary
  was found only by the verifier, and its fix cost a whole gap round. `lint --phase N`, which the
  executor runs before each commit, now lists the new suppressions in the checked files and asks
  for their reasons in the SUMMARY (`## Rule Suppressions`). The list is information only: the
  exit code does not change. The `code` and `data` profiles say the same to the executor.
- The defects of the live test ([docs/LIVE-TEST-v1.2.md](docs/LIVE-TEST-v1.2.md)):
  - Antigravity often does not attach a command's workflow to the chat, which then worked from
    memory and skipped steps. The always-on rule now makes the chat read
    `.agent/workflows/<command>.md` first; `lint-artifacts` prints a `next:` line after the last
    wave too (acceptance and reviewer when they are on, then the verifier); `precheck` and `cleanup`
    print a `roles:` line when one of those roles is on and did not run.
  - The refactorer was launched without its script steps, so without a gate: the `refactor:` line of
    `sync` and `cleanup` now names the exact command to run first.
  - `/refactor` refused to start when the tests had left caches that git does not ignore
    (`__pycache__/`, `.pytest_cache/`, ...): it and its gate now skip them.
  - `precheck` ran the `rubric:` and `manual:` lines that follow a command in a `<verify>` (a `>` in
    one of them even created a file). From the first such line on, nothing is run: the lines are a
    MANUAL entry for the verifier. `plan-check` warns about commands placed after them.
  - `install` failed on Windows when another program held a file of its temporary clone: it now tries
    again for a few seconds, then only warns. `.gsd-hyb/` ignores itself from `install` on, so a
    `git add -A` before the first `apply` no longer commits the clone.
  - The setup was never committed: new `apply --commit` commits only the setup files
    (`chore: gsd-hyb setup`), and `apply` says when they are uncommitted.
  - After a `git init` during the setup Antigravity does not see the repository: the setup asks to
    reopen the folder, and without worktrees the plans of a wave run one at a time.
  - The setup opened in English on a system in another language: `detect` prints `os.language:`, and
    the skill uses it until the user writes a real word.
  - The chat read only the first part of `SKILL.md`: a table of the steps and their commands, in
    order, is now at the top.
  - Files named in the chat were plain text: the always-on rule asks for clickable links.

## [1.1.0] - 2026-12-13

Profiles for non-code work, quality levels, token-free checks and reports, optional acceptance and
reviewer roles, and an image agent. Configs written by 1.0 keep working: missing keys behave as
1.0 did (profile `code`, level `custom`, new roles off).

### Added
- **Profiles** (`runtime/profiles/`: `code`, `writing`, `research`, `data`, `design`, plus custom
  ones in `.agents/gsd-hyb/profiles/`). A profile tells every role how a kind of work is done and
  what counts as evidence. Config keys `project.profiles` and `project.profile` (`auto` until
  chosen); one profile per plan (`profile:` in its frontmatter). A config without the keys works
  as `code`.
  - Every `gsd-*` agent gets a profile block and reads its role's section at run time; the
    Gemini escalation agent too.
  - `claude-run` resolves the profiles (plan, phase or project default), stops before any model
    call when they are unset or not allowed, and adds only the needed sections to the prompt.
  - `/new-project` proposes the profiles right after SPEC.md; `/new-milestone` proposes new ones.
  - New subcommand in the skill: `/gsd-hyb profile`.
- `lint-artifacts --phase N`: plans and reports must carry a valid `profile:`. Run at the end of
  each wave and after each `claude-run`.
- `GSD_HYB_DRY_RUN=1` makes `claude-run` print the prompt it would send and exit; the parity test
  uses it to compare the prompts of the two scripts.
- `status` and `detect` show the profiles.
- **Precheck** (`precheck --phase N`): runs every task's `<verify>` command, the profile's checks
  (`words`, `headings`, `links`, `banned`; new `checks:` line in each profile) and the scripts in
  `.gsd/checks/`, and writes `.gsd/phases/N/PRECHECK.md`. The verifier gets a precheck block and
  cites a PASS instead of re-running the command; `claude-run --role verifier` runs precheck before
  the call. Commands run in bash (Git Bash on Windows) from both scripts, so results match.
- **Report** (`report [--phase N]`, `/gsd-hyb report`): per phase, profiles, plans, gap-closure
  plans, verification, first pass, Claude runs and cost, escalations, and Gemini quota used; then
  advice (cheaper planner, stronger executor or debugger, cost above `report.phase_cost_usd`, low
  Gemini quota). Suggestions only.
- Gemini quota snapshots (`agy usage`) in `.gsd-hyb/usage.log`, taken by `claude-run`,
  `lint-artifacts`, `precheck` and the handoff; `mark --phase N` takes one by hand.
  `claude-runs.log` gains a phase column.
- `report.phase_cost_usd` config key: `claude-run` warns when a phase's Claude cost goes above it.
- **Handoff** (`handoff`, and `cleanup` at phase close): writes `.gsd/HANDOFF.md` (git-ignored) with
  the closed phase, the next one, its profile, the command to start it, open items and metrics.
  GSD's `/resume` reads it after `STATE.md`.
- `docs/ROADMAP.md`: plan for profiles, quality levels, new roles and benchmarks (v1.1 → v1.2).
- `check-anchors [--dir <path>]`: checks that every anchor in `patches.txt` exists exactly once in a
  GSD tree. `detect --remote` runs it against the upstream repository (`gsd.upstream_anchors`).
- `tests/parity.sh`: runs the PowerShell and bash scripts on two copies of a GSD tree and checks
  that they write identical files and print the same output.
- **Quality levels** (`quality.level`: `economy`, `balanced`, `quality`, `custom`), in
  `runtime/levels/*.conf`. A level sets the role models and the plan check in one step; engines
  stay as the preset chose them. `init-config --level` (default `balanced`), `set quality.level=`,
  `/gsd-hyb level`. Changing one of the level's values by hand makes the level `custom`; changing a
  role's engine takes the level's model for it. Configs without the key work as before.
- **`plan-check --phase N`** (no tokens): frontmatter, every `<verify>` is valid bash, `<done>` and
  `<files>` present, files shared by plans of one wave, plan profile against the roadmap's
  `**Profile:**` line. Writes `.gsd/phases/N/PLAN-CHECK.md` and a `next:` line. Keys `plan_check`
  (`on|off`) and `plan_check.retries` (`0|1`). With `plan_check=on`, `/plan` gets a plan-check
  step, and `claude-run --role planner` runs it and, when allowed, re-runs the planner once with
  the new `--mode fix`.
- Manifest flag `if:<key>=<value>` (or `if:<key>!=<value>`, true only for a non-empty value): a
  block is present only while the condition holds.
- **Acceptance role** (`acceptance=on`, Claude only): `claude-run --role acceptance --phase N`
  runs Claude in a sandbox folder holding only SPEC, ROADMAP and the phase's plans
  (`--permission-mode dontAsk`, file tools only, writes allowed only there), so it cannot read
  the code. It writes `ACCEPTANCE.md` and `checks/` scripts, which `precheck` runs in a new
  section "Acceptance checks".
- **Reviewer role** (`reviewer=off|all|<profiles>`, Claude only): writes `REVIEW.md` with
  must-fix and should-fix findings; skipped without a call when no plan of the phase has a listed
  profile.
- Both run in `/execute` before the verifier (blocks present only when enabled); the verifier's
  precheck block and prompt explain how to use `ACCEPTANCE.md` and `REVIEW.md`. Profiles gained
  `## acceptance` and `## reviewer` sections. Level `quality` turns both on.
- **Artist** (`artist=on`, `artist.model`): generated agent `gsd-hyb-artist`, Gemini only (its
  `tools:` list adds `generate_image`; `set` refuses another engine). Plans with `agent: artist`
  go to it in `/execute`; `plan-check` rejects them while it is off. It works from `ART_BIBLE.md`
  and approved references, at most 2 regenerations per image.
- **`asset`** command (`runtime/tools/asset.py`, Python with Pillow, the same program for both
  scripts): crop or pad, resize and convert a generated image to its `ASSETS.md` size and format.
- **`assets` check** (design profile): precheck checks every `ASSETS.md` row that is not
  `planned` for presence, size and format (standard library only).
- Design profile: `ASSETS.md` table format, `ART_BIBLE.md`, reference approval checkpoint, a
  `## artist` section, and reference comparison for the verifier.

### Changed
- From bench 2a ([docs/BENCH-2A.md](docs/BENCH-2A.md)):
  - `precheck` checks each `<verify>` with `bash -n` first, so a command with prose after it is
    reported as NOT A COMMAND (bash syntax error), not as FAIL.
  - Planners take each plan's profile from the phase's `**Profile:**` line in the roadmap and
    explain any other; `<verify>` holds only commands (or one `manual:` / `rubric:` line).
  - The escalation prompt checks every part of the symptom before returning `fixed`, and reports
    causes it should not fix alone in `next:`.

### Fixed
- `apply` now copies `levels/` (and `tools/`) into `.agents/gsd-hyb/`: `set quality.level=` failed
  from the project copy.
- Chat language (IDE test of phase 6): the chat answered in Italian but kept GSD's English status
  text. The rule now names the OS language (`{{LANG}}`, e.g. `it-IT`, from `Get-UICulture`; the
  locale variables outside Windows; `GSD_HYB_LOCALE` overrides it) as the fallback, and asks to
  translate everything written in chat, GSD's templates included, except commands, paths, keys,
  code and the `▶` line.
- `.agents/gsd-hyb/tools/__pycache__/` is in the managed `.gitignore` block: a planner's
  `<verify>` imported `asset.py` and left the cache untracked.
Differences between the two scripts found by the new parity test:
- bash `detect --remote` printed an empty `gsd.upstream_version` when upstream could not be read;
  it now prints `unreachable`, like PowerShell.
- `apply` and `verify` list files in the same order in both scripts (sorted by path, then deletions).
- PowerShell wrote a newline into an empty backup `created.txt`; bash wrote an empty file.
- PowerShell error lines for patches that cannot be applied now use the bash format
  (`block|file|anchor: reason`), and a missing agent file reports `missing file` instead of a
  localized .NET exception.
- `init-config` reports the existing config as `.agents/gsd-hyb/config`, not as an absolute path.
- bash `claude-run` joined `_common.md` and the role prompt without the blank line between them
  (shell command substitution dropped it): the Claude agent read "...short lines.Agent
  definition: ...". Both scripts now send the same prompt.

Other fixes:
- `cleanup` kept every worktree of a parallel wave because of rebuildable caches (`__pycache__`,
  `*.pyc`, `.pytest_cache`, `.mypy_cache`, `.ruff_cache`, `.tox`, `node_modules`, `.DS_Store`,
  `Thumbs.db`): they always differ from the project's copies. `cleanup` and `sync` now ignore them.
- bash `cleanup` reported disk blocks (`du`) as the size freed; it now counts bytes, like PowerShell.
- A refused `apply` (patch errors) no longer copies the runtime into `.agents/gsd-hyb/`: it now
  writes nothing, as its message says.

## [1.0.0] - 2026-12-12

Initial release: GSD install, per-role routing (Gemini native subagents / Claude via `claude -p`),
presets A/B/C (C default), billing setup without handling keys, backups and restore, worktree
sync and cleanup, GSD-style automatic commits, PowerShell and bash runtimes with identical output.

[Unreleased]: https://github.com/cesco89/gsd-hyb/compare/v1.2.0...HEAD
[1.2.0]: https://github.com/cesco89/gsd-hyb/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/cesco89/gsd-hyb/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/cesco89/gsd-hyb/releases/tag/v1.0.0
