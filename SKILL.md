---
name: gsd-hyb
description: >-
  Installs GSD (Get Shit Done for Antigravity) from the upstream GitHub repo when the project
  lacks it, then configures hybrid model orchestration: per-role model and thinking level
  (research, planning, execution, verification, debugging, escalation) across Gemini native
  subagents and Claude via `claude -p`, billing (subscription / API / fallback), backups,
  work profiles (code, writing, research, data, design) that tell every role how that kind of
  work is done and checked, and subagent-worktree cleanup. Default is the token-optimized preset
  C. Use when the user runs /gsd-hyb, asks to set up or change GSD models or profiles, install
  GSD, clean GSD worktrees, or asks what GSD phases cost and how to spend less.
  Subcommands: /gsd-hyb status | verify | profile | tools | report | cleanup | sync | restore.
---

# /gsd-hyb

Set up GSD hybrid orchestration in the current project. All file changes are made by the
bundled scripts, which validate the config, back up every file before writing, verify the
result and roll back automatically on failure. Never edit GSD files by hand in this skill.

## The setup in short

`/gsd-hyb` without a subcommand runs these steps in order. **This file has about 400 lines and file
viewers may cut it: read it to the last line (step 10) before step 2.** `HYB` is the script command
from "Locating the scripts".

| Step | Do | Command |
|------|----|---------|
| 1 | Detect, before writing anything to the user; its `os.language:` line is the language to use | `HYB detect --remote` |
| 2 | Install GSD if missing, after asking | `HYB install` |
| 3 | Existing config: re-apply, change or restart; 3b profiles; 3c code tools | `HYB status` |
| 4 | Propose preset C; 4b quality level; 5 role by role only on request | none |
| 6, 7 | Ask the permission for Claude roles that write code, then the billing | none |
| 8 | Show the summary and wait for the user's yes | none |
| 9 | Write the config, then the changed values, then patch and commit, **in this order** | `HYB init-config ...`, `HYB set ...`, `HYB apply --commit` |
| 10 | Final report | none |

## Hard rules

1. **Language.** Talk to the user in the language they write in. Files and config stay in English.
   Commands, numbers and option letters (`/gsd-hyb`, `C`, `1`) carry no language: then use the
   language of the user's earlier messages, or else the one `detect` prints as `os.language:` (so
   run `detect` before your first sentence, and never open in English by default). Switch as soon
   as the user writes a real word (e.g. "si" → Italian).
   Translate the tables' prose too, and GSD's English status text (banners, "next steps");
   keep model ids, commands, paths and config keys as they are.
2. **Secrets.** Never ask the user to paste an API key in chat, never print, echo or store a key
   value, never write one to a file. Check presence only (`detect` prints `set` / `unset`).
   If the user pastes a key anyway: do not repeat it, do not use it, tell them to revoke it and
   create a new one, then continue with the guided setup below.
3. **One question per message** during the wizard. Offer numbered choices, mark the
   recommended one, accept "ok"/"default" as the recommended answer.
4. **No headless Gemini.** Gemini roles always run as native subagents (`invoke_subagent`);
   never use `agy -p`. Claude roles always run through `claude -p` (the `claude-run` command),
   never through Antigravity's own Claude models.
5. **Confirm before writing.** Nothing is installed or applied until the user approves the summary.
6. If a script prints `ERROR:`, show the message, explain it, and stop that step: the scripts
   never leave a half-applied state.

## Locating the scripts

- Skill runtime (`RT`): the `runtime/` folder next to this SKILL.md, normally
  `%USERPROFILE%\.gemini\config\skills\gsd-hyb\runtime` (Windows) or
  `~/.gemini/config/skills/gsd-hyb/runtime` (macOS/Linux).
- Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File "<RT>\gsd-hyb.ps1" <command>`
- macOS/Linux: `bash "<RT>/gsd-hyb.sh" <command>`
- Always run from the **project root** (the workspace folder).
- After the first `apply`, the runtime is copied into the project at `.agents/gsd-hyb/`;
  the project's workflows call that copy. In this document `HYB <command>` means the
  command above.

## Subcommands

If the user typed `/gsd-hyb <sub>`, run it directly and report, without the wizard:

| Sub | Command | Notes |
|-----|---------|-------|
| `status` | `HYB status` | Role table and billing. |
| `verify` | `HYB verify` | If patches are missing (e.g. after GSD `/update`), offer `HYB apply`. |
| `level` | `HYB set quality.level=<economy|balanced|quality>`, then `HYB apply` | Without an argument, show the current level (`HYB status`) and the three levels from setup step 4b; ask which one. Confirm before applying. A level rewrites the role models and plan-check options (engines stay); `custom` keeps the values as they are. |
| `deps-check` | `HYB deps-check --phase N` or `HYB deps-check --package npm:chalk@5.3.0` | The phase's researched packages (or the ones named) on their public registries and OSV.dev: exists, deprecated or abandoned, known vulnerabilities. No tokens. |
| `checkpoint` | `HYB checkpoint --phase N` | Plans stopped at a checkpoint and how to resume them. The answer is recorded with `HYB checkpoint --phase N --plan n --answer "<the user's words>"`. |
| `refactor` | `/refactor N` (the workflow) | Behaviour-preserving cleanup of a verified code phase from the scripts' findings: `HYB refactor --phase N` prepares (no findings: no tokens), the refactorer commits, the scripts undo what breaks a check. Needs `refactor=manual` or `auto`. |
| `index` | `HYB index --phase N` | Write `.gsd/CODE_INDEX.md`, the project's public definitions that the planner reuses (no tokens). |
| `tools` | `HYB tools` | The project's code tools (linter, type checker, tests, formatter): configured value and what `auto` detects. To change one, follow setup step 3c. |
| `profile` | see "Choosing profiles" below | Shows the current profiles, proposes new ones from SPEC.md, confirms, then `HYB set`. No `apply` needed: agents read the profiles at run time. |
| `report` | `HYB report` | Per phase: profiles, plans, gap-closure plans, verification, first pass, Claude runs and cost (list price), escalations, Gemini quota used. Then advice lines. Show the table as is. For each advice line ask whether to apply it; apply only the confirmed ones with `HYB set ...` then `HYB apply`. Never change the config on your own. |
| `cleanup` | `HYB cleanup --dry-run`, then `HYB cleanup` after the user confirms | Runs `sync` first, then removes only subagent worktrees that are merged and whose every changed file exists identically in the project (Antigravity copies the project's uncommitted files into each worktree; those do not block). Lists kept ones with the reason. Then commits GSD files left uncommitted under `.gsd/phases/` (plans, summaries, reports), committing only those paths, and writes `.gsd/HANDOFF.md` for the next chat. |
| `sync` | `HYB sync` | Brings `.gsd/` artifacts written by subagents into the project: missing files are copied; a newer rewrite replaces the project's copy after a backup in `.gsd-hyb/sync-backup/`; when the project's copy is newer it reports a conflict and changes nothing. |
| `restore` | `HYB restore` (last apply) or `HYB restore --all` (back to pre-gsd-hyb files) | Confirm first. The config in `.agents/gsd-hyb/` is kept. |

## Setup flow (`/gsd-hyb` with no subcommand)

### 1. Detect

Run `HYB detect --remote` (no cost, no model calls) before you write anything to the user. It
reports: the OS language (write in it, hard rule 1), GSD presence and version
(`--remote` adds the upstream version), git repo, `claude` CLI version, login, auth method and
plan, API-key **presence** for Claude and Gemini, Antigravity quota buckets (`agy usage`), and
whether a gsd-hyb config already exists.

Show a short summary (plans, quotas remaining, GSD state, keys set/unset).

- `claude.cli` missing or `claude.logged_in` false: Claude roles cannot run. Tell the user to
  install Claude Code and run `claude` once to log in (in their own terminal), or route all
  roles to Gemini.
- `agy.cli` missing: ask the user which Google AI plan they have instead of reading quotas.
- `git.repo: no`: recommend `git init` plus a first commit (Antigravity subagents and the
  worktree cleanup need git). Ask before running it. Antigravity looks for the repository only
  when it opens the folder: after a `git init`, remember to ask for the reopening in step 10, or
  every subagent worktree fails ("VCS type Unknown").

### 2. GSD install (only when `gsd.installed: no`)

Ask whether to install GSD now from the upstream repo
(`https://github.com/toonight/get-shit-done-for-antigravity`, always the newest version):

- Nothing GSD-like in the project: `HYB install` (mode `fresh`). In a git repository, commit the
  new files: `git add -- .agent .agents .gemini .gsd adapters docs scripts PROJECT_RULES.md
  GSD-STYLE.md model_capabilities.yaml`, then `git commit -m "chore: install GSD"`.
- Some GSD paths already exist (partial install): offer
  1. `--mode missing` (recommended): add only the missing files, keep everything existing;
  2. `--mode overwrite`: replace GSD files with upstream. Overwritten files are saved first in
     `.gsd-hyb/install-backup-<timestamp>/`; `.gsd/` (project state) is never overwritten.

If the user declines, stop: gsd-hyb needs GSD.

If GSD is installed but `--remote` shows a newer upstream version, mention it and offer
`HYB install --mode overwrite` followed by `apply` (same backups).

Check `gsd.upstream_anchors` before offering any upstream install or update. If it reports
problems, upstream GSD changed the places gsd-hyb patches, and `apply` would refuse the new files.
Show the listed problems and recommend keeping the current GSD until gsd-hyb is updated. A fresh
install is still possible, but say that `apply` will fail on it.

### 3. Existing config

If `hyb.config: present`, run `HYB status`, show the table and ask:
1. Re-apply the current config (recommended after GSD `/update`, which drops the patches);
2. Change some roles (go to step 5 with current values as defaults);
3. Start again from a preset (step 4).

A config without `project.profile` (written by gsd-hyb 1.0) works as `code`. With option 1 or 2,
also offer step 3b so the project gets explicit profiles.

### 3b. Profiles

A profile tells every role how one kind of work is done and what counts as evidence for it.
Built-in: `code` (tests and commands), `writing` (objective checks plus a rubric scored with
quotations; STYLE.md, GLOSSARY.md, CONTINUITY.md), `research` (every claim sourced in
SOURCES.md), `data` (numbers reproduced from raw data), `design` (files checked against
DESIGN_TOKENS.json and ASSETS.md). A project may use several; each plan has exactly one.

Follow "Choosing profiles" below. When there is no SPEC.md yet, keep `project.profile=auto` and tell the
user that `/new-project` will ask for the profiles right after writing SPEC.md.

### Choosing profiles (setup step 3b and `/gsd-hyb profile`)

1. Read `.gsd/SPEC.md` (only if its status is FINALIZED) and `.gsd/ARCHITECTURE.md` if present,
   plus the current `project.profiles` and `project.profile` (`HYB status` shows them).
2. Propose, in one message: the profiles the project needs, each with one line of reasons citing
   SPEC.md, and the default profile (the one most phases will use). Mixed projects are normal,
   e.g. a text adventure game is `code` + `writing` (+ `design`).
3. On confirmation run `HYB set project.profiles=<p1,p2> project.profile=<default>`
   (comma-separated, no spaces). A custom profile is a file
   `.agents/gsd-hyb/profiles/<name>.md` with the same sections as the built-in ones: offer to
   write it when no built-in profile fits.
4. When `design` is among the profiles, ask whether the project needs **generated raster
   images** (illustrations, characters, textures). Yes → `HYB set artist=on` (the Gemini subagent
   `gsd-hyb-artist`, the only agent with `generate_image`; images use the Gemini quota, about one
   short subagent each). Then check `python -c "import PIL"`: if it fails, tell the user the
   `asset` step needs `pip install pillow`. Suggest Git LFS for `assets/`
   (`git lfs track "assets/**"`). No → raster images stay checkpoint tasks for the user.

### 3c. Code tools (only when `code` or `data` is among the profiles)

gsd-hyb runs the project's own linter, type checker, test suite and formatter with scripts (no
tokens); it never installs or chooses them. Run `HYB tools` and show its four lines. Explain in
one message:
- `auto` (default) detects each tool from the project's config files every time, so tools added
  later (e.g. by the first phase of a new project) are picked up;
- lint and type problems fail the phase only when they are new since the phase started; the
  executor lints the files it changed before each commit;
- the formatter runs at the end of each wave on the phase's changed files, and only when the
  project has its own formatter config (for a new project: once the first phase adds it).
Ask once: keep `auto` (recommended), give a command for a tool (e.g. a monorepo:
`HYB set "code.test=npm --prefix web test"`), or turn one off (`HYB set code.format=off`). A
config written by gsd-hyb 1.1 or older has no `code.*` keys and runs no code tools: on re-apply,
offer `HYB set code.lint=auto code.typecheck=auto code.test=auto code.format=auto`. `HYB tools`
needs Python 3 to detect; without it, tell the user to install it or give the commands.
`code.reuse=on` (default) indexes the project's public definitions for the planner, checks each
task's `<reuse>` and fails precheck on new copies of existing code; a config without the key (1.1
and older) has it off: on re-apply, offer `HYB set code.reuse=on`.
`refactor=manual` (default; `auto` at the `quality` level) enables `/refactor N`: a cleanup of a
verified phase from the scripts' findings, on Gemini `flash`, with at most one more attempt on
Claude (`refactor.escalation`: off at economy, ask at balanced, auto at quality). With `manual`,
the chat asks at phase close when there is something to clean up. A config without the key (1.1
and older) has it off: on re-apply, offer `HYB set quality.level=<its level>` (it adds the keys)
or `HYB set refactor=manual refactorer.engine=gemini refactorer.model=flash`.

Dependencies, in the same message: with `deps.check=on` (default) new packages are chosen in
research and declared by one wave-1 plan (`deps:`); the executor stops and asks before adding any
other package, and a package added without approval fails the phase's precheck.
`deps.auto=dev` lets the executor add, without asking, the development tools (Dev = yes) that
research already listed; it stays `off` unless the user asks. `deps.registry=on` (default) checks
each researched package on its public registry and on OSV.dev (`HYB deps-check`, no tokens; only
the ecosystem, the name and the version are sent; private registries are skipped); `off` for a
project that must not reach the network, and `HYB set "deps.registry.skip=@acme/*"` for names
that must never be sent. A config without
the key (1.1 and older) runs no dependency checks: on re-apply, offer `HYB set deps.check=on`.

### 4. Proposal: preset C (default)

Present preset C as the token-optimized recommendation, with the labels exactly as below:

| Role | Runs as | Model | Thinking |
|------|---------|-------|----------|
| Research | Claude via `claude -p` | Claude Opus 5.5 | Medium |
| Planning | Claude via `claude -p` | Claude Sonnet 5.5 | Medium |
| Execution | Gemini native subagent (`flash`) | Gemini 4 Hydrogen | High |
| Verification | Gemini native subagent (`flash`) | Gemini 4 Hydrogen | High |
| Debugging | Gemini native subagent (`flash`) | Gemini 4 Hydrogen | High |
| Escalation (blocking bugs) | Claude via `claude -p` | Claude Opus 5.5 | Medium |

Chat (coordinator) model: **Gemini 4 Hydrogen (Low)**, selected by the user in Antigravity.

Why: benchmarked on 2026-12-12 against a Neon-based setup (preset B): same quality on execution,
verification and debugging, with 25-45% less Gemini quota. Claude does the reasoning-heavy and
rare steps on the Claude plan, and Gemini flash does the frequent ones. Planning is on Sonnet
because of the quality level `balanced` (step 4b): in bench 2a Sonnet planned as well as Opus at
50-60% of the cost.

Options: 1. Use preset C (recommended); 2. Customize role by role; 3. Preset B (verifier and
debugger on `inherit`, chat Gemini 4 Neon (Medium): more Gemini quota); 4. Preset A (executor
on `inherit` too).

### 4b. Quality level

Unless the user chose to customize role by role, ask one question (default `balanced`):

| Level | What it changes | When |
|-------|-----------------|------|
| `economy` | Sonnet for research, planning and escalation (Sonnet high), Haiku for a Claude executor, Gemini `flash` everywhere; plan-check without planner retry | Tight quota, simple projects |
| `balanced` (recommended) | Sonnet plans, Opus researches and handles escalations; plan-check with one planner retry | Most projects |
| `quality` | Opus for every judgement role, Gemini `pro` verifies; plan-check with one retry; acceptance checks (written without seeing the code) and a Claude quality review before the verifier; `/refactor` runs by itself after a passing verification | Critical work, quota to spare |

The level never changes the engines (Gemini or Claude) chosen by the preset. Choosing
"customize role by role" (step 5) means level `custom`.

Adapt the recommendation to what detect showed. For example: no Claude login → route
Research, Planning and Escalation to Gemini `pro`. Gemini weekly quota very low → mention it.

### 5. Role wizard (customize)

Ask about the roles in this order, one message per question: Research → Planning →
Execution → Verification → Debugging → Escalation. For each role, ask:

**a) Engine and model**, with the current or preset value as the recommended default:

- Gemini native subagent. The agent file only accepts these three aliases. Thinking is fixed by the alias and cannot be set separately:
  - `flash` → Gemini 4 Hydrogen (High) (measured)
  - `pro` → Gemini 4 Hydrogen (XHigh) (measured, costlier)
  - `inherit` → same model and level as the chat (e.g. pick Neon Medium in the chat)
- Claude via `claude -p`: `claude-opus-5-5`, `claude-sonnet-5-5`, `claude-haiku-5-5`, or any
  other model id the user's Claude plan allows (detect shows the plan). `claude-run` reports
  the models actually used and warns if one differs from the requested model.

**b) Thinking level**, for Claude roles only: `low | medium | high | xhigh | max`
(recommend `medium` for Opus; higher levels cost noticeably more quota).

Explain that Gemini thinking is set by the alias, and offer a different alias if the user wants a
different level.

Record each answer as config keys: `<role>.engine`, `<role>.model`, `<role>.effort`
(roles: `researcher planner executor verifier debugger escalation`).

### 6. Code-writing Claude roles: warning and permission

`executor`, `debugger` and `escalation` write code and run commands. If any of them is
on Claude (preset C puts escalation on Claude), show this warning:

> ⚠ A Claude subagent will modify code and run commands in this project without asking
> for each action (headless `claude -p`). It works on the current branch; GSD commits each
> task atomically, so changes can be reverted with git.

Then ask for `claude.permission.code`:
1. `auto` (recommended): edits and commands are allowed; Claude Code's safety classifier blocks risky actions;
2. `bypassPermissions`: everything is allowed with no checks; only for disposable environments;
3. `acceptEdits`: file edits only, and every command is denied. The role cannot run tests or commit, so
   expect `blocked` results.

Read-only roles (researcher, planner) keep `claude.permission.readonly=acceptEdits`
(they write only `.gsd/` documents).

### 7. Billing

Ask only for providers that have at least one role.

**Claude** (`claude.billing`):
1. `subscription` (recommended): uses the Claude plan login; any `ANTHROPIC_API_KEY` in the
   environment is ignored for these calls, so nothing is billed by accident;
2. `api`: pay-as-you-go with the key in `GSD_HYB_ANTHROPIC_API_KEY`;
3. `subscription-then-api`: plan first; when a call hits the plan's usage limit, it is retried once with the API key.

For `api` modes, optionally ask for a per-call spending cap (`claude.max_budget_usd`, e.g. `2`).

If an API mode is chosen and detect shows `GSD_HYB_ANTHROPIC_API_KEY: unset`, guide the user
**without asking for the key**:
1. Create a key at console.anthropic.com → API Keys (with billing enabled).
2. Store it as a user environment variable named `GSD_HYB_ANTHROPIC_API_KEY`:
   - Windows: Start menu → "Edit environment variables for your account" → New. Typing it in the dialog keeps it out of shell history.
   - macOS/Linux: add `export GSD_HYB_ANTHROPIC_API_KEY=...` to `~/.zshrc` or `~/.bashrc` with an editor.
3. Fully restart Antigravity so it sees the variable, then run `/gsd-hyb status` or re-run
   detect: it must show `set`.
You may write the config now: a missing key only stops `claude-run` with a clear error.

**Gemini** (`gemini.billing`, recorded for the report; Antigravity itself does the billing):
1. `subscription` (recommended): the Google AI plan quota;
2. `subscription-then-credits`: enable AI credits for when the plan quota runs out
   (Antigravity settings, "use AI credits");
3. `api`: Antigravity app → Settings → Models → API Keys (personal accounts; this is where
   Antigravity stores the key, never in chat or project files).
Say honestly that Google documents API keys and credits for Antigravity conversations, but not
explicitly for native subagents. Check the quota or billing page after the first runs.

### 8. Summary and confirmation

Show the final table (role, engine, model label, thinking, permission for Claude roles),
billing per provider, the recommended chat model, and what will change:
- workflow patches in `.agent/workflows/` (plan, research-phase, map, execute, verify, debug);
- `model:` lines in `.agents/agents/gsd-*.md`, a profile block in each of them, a precheck
  block in the verifier, and a guard in agents routed to Claude;
- a profile step in `/new-project` (after SPEC.md) and `/new-milestone`; `/resume` reads
  `.gsd/HANDOFF.md`;
- rule `.agents/rules/gsd-hybrid.md` (always on), `PROJECT_RULES.md` section, `.gemini/GEMINI.md` pointer, and `.gsd-hyb/` and `.gsd/HANDOFF.md` added to `.gitignore`;
- `.agents/agents/gsd-hyb-escalation.md`, only when escalation runs on Gemini;
- with `plan_check=on` (every level): a plan-check step in `/plan` (zero tokens; at most one
  planner retry when the level allows it);
- with `acceptance=on` or `reviewer` not `off` (level `quality`): steps before the verifier in
  `/execute` that run `claude-run --role acceptance` / `--role reviewer`;
- with `artist=on`: `.agents/agents/gsd-hyb-artist.md` and a step in `/execute` that sends plans
  marked `agent: artist` to it;
- with `refactor=manual` or `auto`: the workflow `.agent/workflows/refactor.md` (`/refactor N`),
  `.agents/agents/gsd-hyb-refactorer.md` when the refactorer runs on Gemini, and with `auto` a
  step after a passing verification in `/execute` and `/verify`.
Backups go to `.gsd-hyb/backups/`. Say that the setup files are committed at the end (leave out
`--commit` if the user does not want it). Ask for confirmation.

### 9. Write and apply

1. Config: `HYB init-config --preset <A|B|C> --level <economy|balanced|quality|custom>` (add
   `--force` if a config exists and the user chose to start again; `custom` after the role
   wizard), then one `HYB set key=value ...` with every value that differs
   from the preset (profiles, engines, models, efforts, billing, cap, permissions; e.g.
   `chat.recommended="Gemini 4 Neon (Medium)"` when roles use `inherit` with Neon).
   `set` validates everything (e.g. rejects full Gemini model ids) and changes nothing on error.
   Always before `apply`, which stops without a config.
2. `HYB apply --commit`: backup → patch → verify → GSD validators; it restores automatically on
   failure. `--commit` then commits only the setup files (`chore: gsd-hyb setup`).
   "already applied" means everything was already current.
3. Show the routing table that apply prints.

### 10. Final report

Tell the user:
- **Reopen the folder**, first of all, when `git init` ran during this setup: File → Close Folder,
  then open it again. Until then Antigravity does not see the repository and subagents cannot use
  worktrees.
- **Select the chat model** in Antigravity: the recommended one (Hydrogen Low for preset C).
  Avoid Carbon for the chat: it costs 5-7x more. The chat model only coordinates.
- **Automatic commits:** GSD's own commit steps no longer depend on the chat. After a successful
  `claude-run`, the script commits that phase's `.gsd/phases/N/` files (e.g. the plans). At phase
  close, `cleanup` commits any `.gsd/phases/` files still uncommitted (e.g. executor summaries).
  Both commit only those paths, so anything else the user has staged is left alone.
- **How runs look:** before every subagent the chat prints one line
  `▶ <role> → <model label>` and launches the subagent in the same response; Claude roles print
  their real model, duration and cost when they finish (`.gsd-hyb/claude-runs.log`).
- **Profiles:** which ones are set (or that `/new-project` will ask), and that each plan carries
  its own `profile:`. At the end of each wave `lint-artifacts` reports plans or reports with a
  missing or unknown profile.
- **Precheck:** before judging a phase, the verifier runs `precheck`: every plan's `<verify>`
  command plus the profile's checks (word counts, heading levels, local links, banned terms from
  `.gsd/checks/banned.txt`) and any script in `.gsd/checks/`. It reads the results in
  `PRECHECK.md` instead of running each command itself, so verification costs fewer tokens.
- **Code tools** (code and data plans): `plan-check` saves a baseline of the linter's output;
  the executor runs `lint` before each commit; `precheck` runs the test suite and fails only on
  new lint or type problems; the formatter (when the project has one) commits `style(phase-N)` at
  the end of each wave. `/gsd-hyb tools` shows what runs.
- **Dependencies** (code and data plans): new packages come from research and one plan's
  `deps:`; the executor asks you before adding any other, with alternatives (always including
  "no library"); `plan-check`, `lint` and `precheck` check it without tokens, and `deps-check`
  checks each researched package on its registry and on OSV.dev (made-up, deprecated, abandoned
  or vulnerable packages are errors before any code is written).
- **Report:** `/gsd-hyb report` shows cost, quota and first-pass rate per phase, with advice
  (e.g. a cheaper planner after 3 first-pass phases). Optional `report.phase_cost_usd` warns when
  a phase's Claude cost goes above it.
- **Cycle:** `/plan N` → `/execute N`. `/execute` already verifies the phase at its end, so
  `/verify N` is only needed to re-check later (it costs another verifier run).
- **Phase close:** after a verified phase merges, `cleanup` removes the merged subagent
  worktrees (`%USERPROFILE%\.gemini\antigravity\worktrees`) and writes `.gsd/HANDOFF.md`. Start
  the next phase in a new chat with `/resume`: it reads STATE.md and HANDOFF.md, so the chat starts
  small. If a subagent's file seems missing, run `sync`.
- **After GSD `/update`**, run `/gsd-hyb` again and choose re-apply: `/update` drops the patches.
- **Undo:** `/gsd-hyb restore` (last apply) or `restore --all` (original GSD files).
- The setup files are committed, so the setup is shared; `.gsd-hyb/` (backups, logs) stays
  ignored. If `apply` printed `setup: not committed yet`, offer `HYB apply --commit`.
- Start a **new chat** so the always-on rule is loaded from the first message.
