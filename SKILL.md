---
name: gsd-hyb
description: >-
  Installs GSD (Get Shit Done for Antigravity) from the upstream GitHub repo when the project
  lacks it, then configures hybrid model orchestration: per-role model and thinking level
  (research, planning, execution, verification, debugging, escalation) across Gemini native
  subagents and Claude via `claude -p`, billing (subscription / API / fallback), backups,
  and subagent-worktree cleanup. Default is the token-optimized preset C. Use when the user
  runs /gsd-hyb, asks to set up or change GSD models, install GSD, or clean GSD worktrees.
  Subcommands: /gsd-hyb status | verify | cleanup | sync | restore.
---

# /gsd-hyb

Set up GSD hybrid orchestration in the current project. All file changes are made by the
bundled scripts, which validate the config, back up every file before writing, verify the
result and roll back automatically on failure. Never edit GSD files by hand in this skill.

## Hard rules

1. **Language.** Talk to the user in the language they write in. Files and config stay in English.
   Commands, numbers and option letters (`/gsd-hyb`, `C`, `1`) carry no language: then use the
   language of the user's earlier messages, of the workspace (README, `.gsd/` docs, comments), or
   of the OS locale, and switch as soon as the user writes a real word (e.g. "si" → Italian).
   Translate the tables' prose too; keep model ids, commands and config keys as they are.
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
| `cleanup` | `HYB cleanup --dry-run`, then `HYB cleanup` after the user confirms | Runs `sync` first, then removes only subagent worktrees that are merged and whose every changed file exists identically in the project (Antigravity copies the project's uncommitted files into each worktree; those do not block). Lists kept ones with the reason. Finally commits GSD files left uncommitted under `.gsd/phases/` (plans, summaries, reports), committing only those paths. |
| `sync` | `HYB sync` | Brings `.gsd/` artifacts written by subagents into the project: missing files are copied; a newer rewrite replaces the project's copy after a backup in `.gsd-hyb/sync-backup/`; when the project's copy is newer it reports a conflict and changes nothing. |
| `restore` | `HYB restore` (last apply) or `HYB restore --all` (back to pre-gsd-hyb files) | Confirm first. The config in `.agents/gsd-hyb/` is kept. |

## Setup flow (`/gsd-hyb` with no subcommand)

### 1. Detect

Run `HYB detect --remote` (no cost, no model calls). It reports: GSD presence and version
(`--remote` adds the upstream version), git repo, `claude` CLI version, login, auth method and
plan, API-key **presence** for Claude and Gemini, Antigravity quota buckets (`agy usage`), and
whether a gsd-hyb config already exists.

Show a short summary (plans, quotas remaining, GSD state, keys set/unset).

- `claude.cli` missing or `claude.logged_in` false: Claude roles cannot run. Tell the user to
  install Claude Code and run `claude` once to log in (in their own terminal), or route all
  roles to Gemini.
- `agy.cli` missing: ask the user which Google AI plan they have instead of reading quotas.
- `git.repo: no`: recommend `git init` plus a first commit (Antigravity subagents and the
  worktree cleanup need git). Ask before running it.

### 2. GSD install (only when `gsd.installed: no`)

Ask whether to install GSD now from the upstream repo
(`https://github.com/toonight/get-shit-done-for-antigravity`, always the newest version):

- Nothing GSD-like in the project: `HYB install` (mode `fresh`).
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

### 4. Proposal: preset C (default)

Present preset C as the token-optimized recommendation, with the labels exactly as below:

| Role | Runs as | Model | Thinking |
|------|---------|-------|----------|
| Research | Claude via `claude -p` | Claude Opus 5.5 | Medium |
| Planning | Claude via `claude -p` | Claude Opus 5.5 | Medium |
| Execution | Gemini native subagent (`flash`) | Gemini 4 Hydrogen | High |
| Verification | Gemini native subagent (`flash`) | Gemini 4 Hydrogen | High |
| Debugging | Gemini native subagent (`flash`) | Gemini 4 Hydrogen | High |
| Escalation (blocking bugs) | Claude via `claude -p` | Claude Opus 5.5 | Medium |

Chat (coordinator) model: **Gemini 4 Hydrogen (Low)**, selected by the user in Antigravity.

Why: benchmarked on 2026-12-12 against a Neon-based setup (preset B): same quality on execution,
verification and debugging, with 25-45% less Gemini quota. Opus does the reasoning-heavy and
rare steps on the Claude plan, and Gemini flash does the frequent ones.

Options: 1. Use preset C (recommended); 2. Customize role by role; 3. Preset B (verifier and
debugger on `inherit`, chat Gemini 4 Neon (Medium): more Gemini quota); 4. Preset A (executor
on `inherit` too).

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
- `model:` lines in `.agents/agents/gsd-*.md` and a guard in agents routed to Claude;
- rule `.agents/rules/gsd-hybrid.md` (always on), `PROJECT_RULES.md` section, `.gemini/GEMINI.md` pointer, and `.gsd-hyb/` added to `.gitignore`;
- `.agents/agents/gsd-hyb-escalation.md`, only when escalation runs on Gemini.
Backups go to `.gsd-hyb/backups/`. Ask for confirmation.

### 9. Write and apply

1. Config: `HYB init-config --preset <A|B|C>` (add `--force` if a config exists and the
   user chose to start again), then one `HYB set key=value ...` with every value that differs
   from the preset (engines, models, efforts, billing, cap, permissions; e.g.
   `chat.recommended="Gemini 4 Neon (Medium)"` when roles use `inherit` with Neon).
   `set` validates everything (e.g. rejects full Gemini model ids) and changes nothing on error.
2. `HYB apply`: backup → patch → verify → GSD validators; it restores automatically on failure.
   "already applied" means everything was already current.
3. Show the routing table that apply prints.

### 10. Final report

Tell the user:
- **Select the chat model** in Antigravity: the recommended one (Hydrogen Low for preset C).
  Avoid Carbon for the chat: it costs 5-7x more. The chat model only coordinates.
- **Automatic commits:** GSD's own commit steps no longer depend on the chat. After a successful
  `claude-run`, the script commits that phase's `.gsd/phases/N/` files (e.g. the plans). At phase
  close, `cleanup` commits any `.gsd/phases/` files still uncommitted (e.g. executor summaries).
  Both commit only those paths, so anything else the user has staged is left alone.
- **How runs look:** before every subagent the chat prints one line
  `▶ <role> → <model label>` and launches the subagent in the same response; Claude roles print
  their real model, duration and cost when they finish (`.gsd-hyb/claude-runs.log`).
- **Cycle:** `/plan N` → `/execute N`. `/execute` already verifies the phase at its end, so
  `/verify N` is only needed to re-check later (it costs another verifier run).
- **Phase close:** after a verified phase merges, `cleanup` removes the merged subagent
  worktrees (`%USERPROFILE%\.gemini\antigravity\worktrees`). If a subagent's file seems missing,
  run `sync`.
- **After GSD `/update`**, run `/gsd-hyb` again and choose re-apply: `/update` drops the patches.
- **Undo:** `/gsd-hyb restore` (last apply) or `restore --all` (original GSD files).
- Suggest committing `.agents/gsd-hyb/`, `.agents/rules/gsd-hybrid.md` and the patched GSD
  files so the setup is shared; `.gsd-hyb/` (backups, logs) stays ignored.
- Start a **new chat** so the always-on rule is loaded from the first message.
