<p align="center">
  <img src="assets/banner.svg" alt="gsd-hyb" width="480">
</p>

# gsd-hyb — hybrid model orchestration for GSD in Antigravity

`gsd-hyb` is a global Antigravity skill (`/gsd-hyb`) built on top of
[GSD — Get Shit Done for Antigravity](https://github.com/toonight/get-shit-done-for-antigravity).
GSD gives the method: spec, plan, execute in waves, verify with evidence. gsd-hyb keeps that method
and changes two things: **which model does each step**, and **how much is checked by scripts
instead of being left to a model**.

## Why gsd-hyb

| Plain GSD | With gsd-hyb |
|---|---|
| Suggests a kind of model for each phase, but you switch by hand; its agents run on Gemini | Each role runs on the model you assign, Gemini or Claude, with no switching |
| Commits, syncs and checks are instructions the chat has to remember; a cheap chat model skips some | Scripts do those steps, or print the next one for the chat |
| The planner reviews its own plans | A script checks them before `/execute`, with one automatic fix |
| The executor may add a missing package on its own | Packages are decided in the plan and looked up on their registries; any other one needs your approval |
| "Done" is designed around software | [Profiles](#profiles) define the evidence for code, writing, research, data and design |
| After three failed attempts, the problem comes back to you | It first goes to a stronger model |
| No record of what a phase cost | Cost, quota and outcome for every phase |

## Principles

- **Quality and consistency first, then savings.** Tokens are cut only where the result does not
  suffer.
- **The right model for each job.** Strong models for the rare, hard decisions; fast ones for the
  frequent work.
- **If a script can answer, no model is asked.** Objective checks cost no tokens and give the same
  answer every time.
- **What must not be skipped lives in code, not in a prompt.**
- **Whoever does the work does not set its exam.** Optional acceptance checks are written without
  seeing the code.
- **You decide what matters.** New packages, images and spending on API keys need your consent.
- **Patches, not a fork.** Small marked blocks in GSD's files, backed up and reversible.
- **Measured, limits included.** Defaults change only when a test shows a gain
  ([Tests and benchmarks](#tests-and-benchmarks)).

## Features

- **Hybrid routing:** Gemini roles run as Antigravity native subagents (`invoke_subagent`), on your
  Google AI plan; Claude roles run through the Claude Code CLI (`claude -p`), on your Claude plan or
  API key. They never use Antigravity's own Claude quota.
- **[Presets](#presets) and [quality levels](#quality-levels):** `economy`, `balanced` or `quality` in
  one setting.
- **[Work profiles](#profiles):** code, writing, research, data, design, or your own;
  [contracts](#contracts-between-profiles) where two profiles meet.
- **[Checks without tokens](#checks-reports-and-handoff):** plans, `<verify>` commands, linter, types,
  tests, links, images.
- **[Dependency control](#dependencies):** existence, deprecation and known vulnerabilities, before the
  code is written.
- **[Reuse](#reuse) and [cleanup](#refactor-refactor-n):** an index of existing code, copied-code
  detection, and `/refactor` with automatic undo.
- **[Optional roles](#optional-roles-acceptance-and-reviewer):** acceptance, reviewer,
  [image artist](#images-the-artist).
- **[Checkpoints that resume](#checkpoints-when-an-executor-stops)**, even in a new chat.
- **[Reports and handoff](#report-and-handoff):** cost and quota per phase, and a short file to start the
  next chat.
- **[Safe setup](#what-the-setup-asks):** guided, with backup, verification, rollback and full restore.

*New in 1.2.0:* code tools, dependency control, reuse, `/refactor`, contracts and checkpoints. See
[CHANGELOG.md](CHANGELOG.md).

---

## Contents

- [Why gsd-hyb](#why-gsd-hyb)
- [Principles](#principles)
- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [How it runs: diagrams](#how-it-runs-diagrams)
- [Roles and presets](#roles-and-presets)
- [Profiles](#profiles)
- [What the setup asks](#what-the-setup-asks)
- [Day-to-day use](#day-to-day-use)
- [Subcommands](#subcommands)
- [How it works](#how-it-works)
- [Billing and API keys](#billing-and-api-keys)
- [Subagent worktrees: sync and cleanup](#subagent-worktrees-sync-and-cleanup)
- [Automatic commits](#automatic-commits)
- [Checks, reports and handoff](#checks-reports-and-handoff)
- [Backups and undo](#backups-and-undo)
- [Files it touches](#files-it-touches)
- [Script reference](#script-reference)
- [Config keys](#config-keys)
- [Troubleshooting](#troubleshooting)
- [Tests and benchmarks](#tests-and-benchmarks)
- [Known limitations](#known-limitations)
- [Repository layout](#repository-layout)
- [Development](#development)
- [License](#license)

---

## Requirements

| Need | Why | Notes |
|------|-----|-------|
| Antigravity IDE with subagents | Gemini roles run as native subagents | The skill is used inside the IDE, never headless (`agy -p` is not used) |
| `git` | GSD install, per-task commits, worktree cleanup | The project should be a git repository |
| Claude Code CLI (`claude`), logged in | Claude roles | Run `claude` once in a terminal to log in. Not needed if every role is on Gemini |
| Windows PowerShell 5.1+ **or** bash 3.2+ | The scripts | Windows uses `gsd-hyb.ps1`; macOS/Linux use `gsd-hyb.sh` |
| `python3`, `python` or `node` | bash only: reads Claude's JSON output | PowerShell needs nothing extra |
| `agy` CLI (optional) | Reads your Antigravity quota during setup | Without it the skill asks for your Google plan |
| Python 3 (optional) | Code tools: detects the project's linter, tests and formatter and compares linter output (`tools/codetools.py`); dependency checks read the manifests (`tools/deptools.py`); the code index, `/refactor` and `CONTRACTS.md` use it too. Standard library only | Projects with `code` or `data` plans, and mixed projects. Without it, those checks are skipped with a note |
| Python with Pillow (optional) | `asset`: places generated images at their size and format | Only for projects with generated images (`pip install pillow`). The `assets` check needs Python only |

Tested with GSD **1.6.0** on Windows 10 (PowerShell 5.1 and Git Bash). The two scripts produce
byte-identical files.

---

## Installation

Clone this repository into Antigravity's global skills directory, as `gsd-hyb`:

**Windows (PowerShell)**
```powershell
git clone https://github.com/cesco89/gsd-hyb.git "$env:USERPROFILE\.gemini\config\skills\gsd-hyb"
```

**macOS / Linux**
```bash
git clone https://github.com/cesco89/gsd-hyb.git "$HOME/.gemini/config/skills/gsd-hyb"
```

If a `gsd-hyb` folder already exists there, rename it first (for example to `gsd-hyb.old`).

Restart Antigravity (or open a new chat) and `/gsd-hyb` is available in every workspace.

**Updating the skill:** run `git pull` in that folder, then run `/gsd-hyb` in each project and
choose *re-apply*. `apply` also refreshes the project's copy of the runtime in `.agents/gsd-hyb/`.
A config from 1.1 stays valid: the features of 1.2 stay off until their keys are added, and
*re-apply* offers them.

---

## Quick start

1. Open your project in Antigravity and select **Gemini 4 Hydrogen (Low)** as the chat model.
2. Type `/gsd-hyb`.
3. Answer the questions; the defaults are the recommended values.
4. Open a **new chat**, so the always-on rule is loaded from the first message.
5. Use GSD as usual: `/new-project` for a new project, then `/plan 1`, `/execute 1`,
   `/debug <symptom>`, …

Each time a subagent starts, the chat shows one line with the model it uses, followed immediately
by the launch:

```
▶ planner → Claude Opus 5.5 (Medium) · claude -p
▶ gsd-executor → Gemini 4 Hydrogen (High) [flash]
```

---

## How it runs: diagrams

Colours mean the same in every diagram:

| Colour | Meaning |
|---|---|
| 🟦 blue | a command you type, or a step you take |
| 🟧 orange | Claude, through `claude -p` (your Claude plan) |
| 🟪 purple | a Gemini native subagent (your Google AI plan) |
| 🟩 green | a script step: no tokens |
| 🟨 yellow | a decision or a check |
| 🟥 red | a stop, a rollback or an escalation |
| dashed border | an optional step: it runs only when it is enabled or needed |

The engines shown are those of preset C. Every diagram names its steps as the scripts and the chat do.

### Who runs each role (preset C, level `balanced`)

```mermaid
flowchart LR
    CH(["chat: Hydrogen Low"]) --> CL["<b>Claude</b> · claude -p<br/>research, planning, escalation<br/><i>optional:</i> acceptance, reviewer"]
    CH --> GE["<b>Gemini</b> · subagents<br/>execution, verification, debugging<br/><i>optional:</i> artist, refactorer"]
    CH --> SC["<b>Scripts</b> · no tokens<br/>checks, dependencies, index,<br/>reports, sync, commits"]

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef claude fill:#ffedd5,stroke:#ea580c,stroke-width:2px,color:#7c2d12
    classDef gemini fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#4c1d95
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    class CH you
    class CL claude
    class GE gemini
    class SC script
```

Models: Opus for research and escalation, Sonnet for planning, Gemini `flash` for the subagents.
The level `quality` moves planning to Opus and verification to `pro`, and turns on acceptance, the
reviewer and the automatic refactor. Every assignment can be changed with `set` or `/gsd-hyb`.

### Setup (`/gsd-hyb`)

```mermaid
flowchart LR
    A(["/gsd-hyb"]) --> B[detect] --> C{GSD?}
    C -- no --> D[install GSD] --> E
    C -- yes --> E([wizard]) --> F([you confirm]) --> G[apply] --> H{verify}
    H -- ok --> K[commit the setup] --> I([new chat])
    H -- fail --> J[roll back]

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef stop fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
    class A,E,F,I you
    class B,D,G,K script
    class C,H check
    class J stop
```

`detect` reads the shells, GSD and the `claude` CLI login. The wizard asks, one question at a
time: profiles (from SPEC.md), code tools, preset, quality level, the artist (design only),
permissions and billing. `apply` backs up every file, then inserts the marked blocks and generates
the agents and the rule; the setup files get their own commit. Details:
[What the setup asks](#what-the-setup-asks).

### A phase: plan (`/plan N`)

```mermaid
flowchart LR
    P(["/plan N"]) --> R[researcher] --> DC{deps-check} -- ok --> IX[index] --> PL[planner] --> PC{plan-check}
    DC -- "errors, 1 fix" --> R
    PC -- "errors, 1 fix" --> PL
    PC -- ok --> X(["/execute N"])
    PC -- "still errors" --> ST[stop: you decide]

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef claude fill:#ffedd5,stroke:#ea580c,stroke-width:2px,color:#7c2d12
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef stop fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
    classDef opt stroke-dasharray:6 4
    class P,X you
    class R,PL claude
    class IX script
    class DC,PC check
    class ST stop
    class R opt
```

Research runs only when GSD asks for it. `deps-check` looks up every new package on its registry;
`index` lists the code that can be reused; `plan-check` checks the plans and, before any code
changes, records the phase's starting point in `BASELINE.md`. None of them costs tokens. At level
`economy` the planner gets no second try.

### A phase: execute (`/execute N`)

```mermaid
flowchart LR
    X(["/execute N"]) --> W{next wave}
    W -- plan --> EX[executor]
    W -- "agent: artist" --> AR[artist]
    EX --> S[sync and commit]
    AR --> S
    S --> L[lint-artifacts] -- "waves left" --> W
    L -- "last wave done" --> V([verify and close])
    EX -. "needs you" .-> CP[checkpoint]
    AR -. "needs you" .-> CP

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef gemini fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#4c1d95
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef stop fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
    classDef opt stroke-dasharray:6 4
    class X,V you
    class EX,AR gemini
    class S,L script
    class W check
    class CP stop
    class AR opt
```

Each plan of a wave goes to its own Gemini subagent: two or more plans run in parallel, each in its
worktree. `lint-artifacts` closes the wave: it runs the project's formatter, refreshes the index,
checks the dependencies, and its last line (`next:`) tells the chat what to run next.

### A plan that stops: checkpoint

```mermaid
flowchart LR
    EX[executor or artist] --> CF[CHECKPOINT.md: open] --> O[the wave's other plans finish]
    O --> Y([your answer]) --> A[checkpoint --answer] --> RS[same role resumes the plan]
    RS --> SU[SUMMARY.md: resolved] --> NW([next wave])

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef gemini fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#4c1d95
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    class Y,NW you
    class EX,O,RS gemini
    class CF,A,SU script
```

A plan stops when it needs a package nobody planned, an approval (images, for example) or something
only you have. The file keeps the stop and your answer, so the plan also resumes in a new chat.
Details: [Checkpoints](#checkpoints-when-an-executor-stops).

### A phase: verify and close

```mermaid
flowchart LR
    E([waves done]) --> A[acceptance] --> RV[reviewer] --> PR[precheck] --> V[verifier] --> Q{passed?}
    Q -- yes --> RF[refactor] --> C[cleanup and handoff] --> N(["new chat: /resume"])
    Q -- gaps --> G["planner: gap plans"] --> X(["/execute N --gaps-only"]) --> PR
    Q -- "same gap again" --> ES[escalation] --> U([you decide])

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef claude fill:#ffedd5,stroke:#ea580c,stroke-width:2px,color:#7c2d12
    classDef gemini fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#4c1d95
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef stop fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
    classDef opt stroke-dasharray:6 4
    class E,N,X,U you
    class A,RV,G claude
    class V,RF gemini
    class PR,C script
    class Q check
    class ES stop
    class A,RV,RF opt
```

Acceptance and reviewer run only when enabled (level `quality`). Acceptance writes checks without
seeing the code; `precheck` runs every `<verify>` command, the profile's checks, the project's
linter and tests, and those checks, and writes `PRECHECK.md` for the verifier. With `refactor=auto`
(level `quality`) a passing phase is cleaned up before it closes; with `manual` (the other levels)
`cleanup` offers it when the scripts found something. `cleanup` removes worktrees, commits
`.gsd/phases/N` and writes `HANDOFF.md`. Escalation runs on Claude Opus.

### Cleaning up a phase (`/refactor N`)

```mermaid
flowchart LR
    R(["/refactor N"]) --> P[prepare: tests and findings] --> F{findings?}
    F -- none --> K[skipped, no model call]
    F -- yes --> RF[refactorer] --> G{gate}
    G -- green --> M[REFACTOR.md]
    G -- "a commit undone" --> ES[one attempt on Claude] --> G2{gate} --> M

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef claude fill:#ffedd5,stroke:#ea580c,stroke-width:2px,color:#7c2d12
    classDef gemini fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#4c1d95
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef opt stroke-dasharray:6 4
    class R you
    class P,K,M script
    class RF gemini
    class F,G,G2 check
    class ES claude
    class ES opt
```

The gate runs the same checks as the verification and undoes every commit that breaks one. The
attempt on Claude depends on `refactor.escalation`. Details: [Refactor](#refactor-refactor-n).

### A bug (`/debug`)

```mermaid
flowchart LR
    D(["/debug symptom"]) --> DB[debugger] --> F{fixed?}
    F -- yes --> C[regression test and commit]
    F -- "3 failed attempts" --> ES[escalation] --> F2{fixed?}
    F2 -- yes --> C
    F2 -- no --> U([you decide])

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef gemini fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#4c1d95
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef stop fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
    class D,U you
    class DB,C gemini
    class F,F2 check
    class ES stop
```

The debugger records each hypothesis in `.gsd/DEBUG.md`; the escalation role (Claude Opus) starts from
the ones already ruled out.

### A Claude role: `claude-run`

```mermaid
flowchart LR
    A([claude-run]) --> B{"arguments and<br/>profile ok?"}
    B -- no --> Z[error, no tokens]
    B -- yes --> I["index, precheck<br/>or sandbox"] --> C[build prompt] --> D["claude -p"] --> E[log and commit]
    E --> K["deps-check<br/>or plan-check"] --> F([Return Contract])
    K -. "errors, 1 fix" .-> C

    classDef you fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
    classDef claude fill:#ffedd5,stroke:#ea580c,stroke-width:2px,color:#7c2d12
    classDef script fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#14532d
    classDef check fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#713f12
    classDef stop fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
    classDef opt stroke-dasharray:6 4
    class A,F you
    class D claude
    class I,C,E script
    class B,K check
    class Z stop
    class I,K opt
```

The prompt is `_common.md`, the role's prompt and only the profile section for that role. Some roles
have script steps around the call: `index` before the planner, `precheck` before the verifier, a
sandbox folder for acceptance; `deps-check` after the researcher and `plan-check` after the planner,
which can each re-run their role once with `--mode fix`. The log records model, duration and
list-price cost.

*Seen in the IDE:* the main path of every diagram, plus the planner's fix, gap closure and
checkpoints. Not seen yet: the escalations, the refactor attempt on Claude, the researcher's fix and
the setup's rollback. See [Tests and benchmarks](#tests-and-benchmarks).

---

## Roles and presets

The default (**preset C**, quality level **balanced**) is tuned to save tokens. Claude does the
rare, reasoning-heavy work: Opus for research and blocking bugs, Sonnet for planning. Gemini flash
does the frequent work: execution, verification and debugging. A cheap Gemini model in the chat
only coordinates, and scripts do every step that has an objective answer, at no token cost.

| Role | GSD agent | What it does |
|------|-----------|--------------|
| Research | `gsd-researcher` | Phase research (`/plan`, `/research-phase`) and codebase mapping (`/map`) |
| Planning | `gsd-planner` | Writes the `PLAN.md` files of a phase |
| Execution | `gsd-executor` | Executes one plan, one commit per task, writes `SUMMARY.md` |
| Verification | `gsd-verifier` | Checks the phase must-haves against the code, writes `VERIFICATION.md` |
| Debugging | `gsd-debugger` | `/debug`: hypothesis-driven fixes, 3-strike rule |
| Escalation | `gsd-hyb-escalation` (Gemini) or `claude -p` | Blocking problems: the 3-strike rule is hit, a must-have fails again after gap closure, or an architectural issue is reported |
| Acceptance (optional) | `claude -p` only | Writes acceptance checks from SPEC and the plans, without seeing the code |
| Reviewer (optional) | `claude -p` only | Reviews the quality of the finished work, writes `REVIEW.md` |
| Artist (optional) | `gsd-hyb-artist` (Gemini only) | Generates the images of a `design` project |
| Refactorer (optional) | `gsd-hyb-refactorer` (Gemini) or `claude -p` | `/refactor`: cleans up a verified phase without changing what it does |

### Presets

| Role | **C (default)** | B | A |
|------|-----------------|---|---|
| Research | Claude Opus 5.5 · medium | Claude Opus 5.5 · medium | Claude Opus 5.5 · medium |
| Planning | Claude Opus 5.5 · medium | Claude Opus 5.5 · medium | Claude Opus 5.5 · medium |
| Execution | Gemini `flash` | Gemini `flash` | Gemini `inherit` |
| Verification | Gemini `flash` | Gemini `inherit` | Gemini `flash` |
| Debugging | Gemini `flash` | Gemini `inherit` | Gemini `flash` |
| Escalation | Claude Opus 5.5 · medium | Claude Opus 5.5 · medium | Claude Opus 5.5 · medium |
| Recommended chat | Gemini 4 Hydrogen (Low) | Gemini 4 Neon (Medium) | Gemini 4 Hydrogen (Low) |

These are the preset files' own values (quality level `custom`). Setup and `init-config` then
apply the default [quality level](#quality-levels) `balanced`, which moves Claude planning to
Sonnet 5.5.

**Why C is the default.** A benchmark compared B and C on execution, verification
and debugging tasks with hidden acceptance tests and planted defects. Quality was the same, and
C used 25–45% less Gemini quota. A full plan → execute → verify cycle of a small phase used about
0.2–0.4% of the weekly Gemini quota, plus about 0.35 USD at list price for one Opus planning call
on the Claude subscription. That comparison (2026-12-12) has no report in this repository; the later
runs on preset C are in [Tests and benchmarks](#tests-and-benchmarks).

### Quality levels

A preset chooses the **engines** (which roles run on Gemini and which on Claude). A **quality
level** then chooses the models and the plan check, in one step:

| | economy | **balanced** (default) | quality |
|---|---|---|---|
| Claude research | Sonnet · medium | Opus · medium | Opus · high |
| Claude planning | Sonnet · medium | Sonnet · medium | Opus · medium |
| Claude executor | Haiku · medium | Sonnet · medium | Sonnet · high |
| Claude verifier, debugger | Sonnet · medium | Sonnet · medium | Opus · medium (verifier), Sonnet · high (debugger) |
| Claude escalation | Sonnet · high | Opus · medium | Opus · high |
| Gemini research, planning | `flash` | `pro` | `pro` |
| Gemini execution, debugging | `flash` | `flash` | `flash` |
| Gemini verification | `flash` | `flash` | `pro` |
| Plan check | on, no planner retry | on, one retry | on, one retry |
| Acceptance, reviewer | off | off | on (Sonnet; reviewer Opus, all profiles) |
| Artist's alias, when on | `flash` | `flash` | `pro` |
| Refactor | `manual`, no escalation | `manual`, escalation after asking | `auto`, escalation automatic |

The values come from bench 2a ([docs/BENCH-2A.md](docs/BENCH-2A.md)): Sonnet planned as well as
Opus at 50–60% of the cost; Haiku executes well but writes unusable `<verify>` commands, so it
never plans; neither model clearly won on escalation, so it stays on Opus from `balanced` up. The level
`quality` ran end to end in the IDE twice ([notes, section 2.2](docs/NEXT-v1.2.0.md)); `economy` has not
been run in the IDE.

- `init-config --preset C` uses `balanced`; `--level economy|balanced|quality|custom` picks another.
- `set quality.level=<level>` rewrites the values of the table; engines never change.
- Changing one of those values by hand turns the level into `custom` (the values stay as written).
  Changing a role's engine under a level gives that role the level's model for the new engine.
- A config without `quality.level` (gsd-hyb 1.0) works as `custom`, with the plan check off.
- The refactor models (refactorer on Gemini `flash`, escalation on Claude Sonnet · high) were not
  compared with others in a bench.

### Optional roles: acceptance and reviewer

Two Claude roles can run in `/execute` after the last wave and before the verifier. Both are off
by default (no tokens) and run through `claude-run`.

When one of them is on and did not run, `precheck` and `cleanup` say so in a `roles:` line.

- **Acceptance** (`acceptance=on`): writes `.gsd/phases/N/ACCEPTANCE.md` and check scripts in
  `.gsd/phases/N/checks/` from SPEC, ROADMAP and the plans. It runs in a **sandbox folder** that
  holds only those files, and Claude's file tools cannot reach outside it, so it cannot see the
  code it judges. `precheck` runs the scripts, and the verifier treats a failing one as a failing
  must-have unless it shows that the check is wrong.
- **Reviewer** (`reviewer=all` or a list of profiles, e.g. `writing,design`): reviews the quality
  of the executed work (what tests miss) and writes `.gsd/phases/N/REVIEW.md` with `must-fix` and
  `should-fix` findings. It changes no other file; the verifier confirms each must-fix. For a
  phase whose plans have none of the listed profiles it returns `status: skipped` without a call.

Keys: `acceptance`, `acceptance.model`, `acceptance.effort`, `reviewer`, `reviewer.model`,
`reviewer.effort`. The level `quality` turns both on; the others keep them off until a bench shows
a gain (see [docs/ROADMAP.md](docs/ROADMAP.md), phase 5).

*Tests:* the acceptance checks caught 9 of 9 planted defects in code, but so did the executor's own
tests ([bench 5](docs/BENCH-5.md)), and 6 of 6 in a text adventure ([bench 2b](docs/BENCH-2B.md)). In the
two `quality` runs the reviewer found real crashes that the tests had missed
([notes, section 2.2](docs/NEXT-v1.2.0.md)).

### Images: the artist

With the `design` profile and `artist=on`, raster images are generated by **`gsd-hyb-artist`**, a
Gemini subagent whose `tools:` list adds `generate_image` to the GSD tools. Only native Gemini
subagents have that tool, so the artist cannot run on Claude (`set` refuses it), and no other
agent can generate images.

- The planner marks image plans with `agent: artist`; `/execute` sends them to the artist instead
  of the executor. `plan-check` rejects `agent: artist` while the artist is off.
- `ART_BIBLE.md` (style, palette, characters, prompt prefix) and `ASSETS.md` (one row per asset:
  path, size, format, status, references) at the project root are the contracts. The first image
  plan writes the art bible and the reference sheets, then stops at a checkpoint for **you to
  approve them**; every later image uses the approved references. An image's status is `ready`
  when the artist checked it and found it good, `draft` when it still fails after the retries (the
  verifier reports it to you), and `approved` only when you said so.
- `generate_image` always writes a 1024x1024 JPEG in Antigravity's own folder. The artist places
  it with `asset --from <file> --to <path> --size WxH [--fit cover|contain]` (Python with Pillow),
  and it may regenerate an image at most twice.
- `precheck` runs the `assets` check of the design profile: every row of `ASSETS.md` that is not
  `planned` must exist with its size and format. The verifier compares new images with their
  references.
- Images use the normal Gemini quota (about one short subagent per image, measured in the
  spike). Consider Git LFS for `assets/` (`git lfs track "assets/**"`).

Off by default (`artist=off`): raster images are then `checkpoint:human-verify` tasks, and you
provide the files.

*Tests:* 7 of 7 images consistent, none regenerated ([ROADMAP, phase 6](docs/ROADMAP.md)); 4 scene
illustrations with their checkpoint ([bench t5](docs/BENCH-T5.md)); checkpoint file, resume and
`ready` status ([live test](docs/LIVE-TEST-v1.2.md)).

### Gemini model aliases

The `model:` field of Antigravity agent files accepts **only** `flash`, `pro` and `inherit`. A full
model id makes the agent silently unavailable. Measured in Antigravity (not documented by Google):

| Alias | Runs as |
|-------|---------|
| `flash` | Gemini 4 Hydrogen (High) |
| `pro` | Gemini 4 Hydrogen (XHigh), which costs more |
| `inherit` | Exactly the chat model, including its thinking level |

You cannot set a separate thinking level for Gemini subagents: the alias sets it. For a specific
model and level, use `inherit` and select that model in the chat. The measured labels are kept
in the config (`gemini.alias.*`) and shown in announcements. The measures come from the Antigravity
spike ([ROADMAP, phase 1](docs/ROADMAP.md)).

### Claude models

Any Claude model id your plan allows works (`claude-opus-5-5`, `claude-sonnet-5-5`,
`claude-haiku-5-5`, …), with effort `low | medium | high | xhigh | max`. Every `claude-run` prints
the models that actually answered and warns if the configured one is not among them.

---

## Profiles

GSD was designed for software, where "done" means a command passes. Other kinds of work need other
evidence. A **profile** tells every role how one kind of work is done and what counts as proof
that it is done. Every project lists the profiles it uses; every plan has exactly one.

| Profile | Evidence | Shared files that keep the work consistent |
|---------|----------|------------------------------------------|
| `code` | A command and its real output: tests, build, lint | — |
| `writing` | Objective checks (length, structure, required and forbidden terms, links) plus a rubric where every score cites a quotation | `STYLE.md`, `GLOSSARY.md`, `CONTINUITY.md` |
| `research` | Every factual claim cites a source that supports it | `SOURCES.md` |
| `data` | Every reported number is reproduced by re-running the pipeline from raw data | `DATA_DICTIONARY.md` |
| `design` | Format, size, token and contrast checks, plus a rubric on rendered output | `DESIGN_TOKENS.json`, `ASSETS.md` |

**Who decides.** The chat proposes the profiles from `SPEC.md`; you confirm them. This happens in
the setup if `SPEC.md` exists, otherwise inside `/new-project` right after `SPEC.md` is written,
before the roadmap. `/new-milestone` proposes new ones when a milestone needs them, and
`/gsd-hyb profile` changes them at any time. The planner never invents a profile: it picks one per
plan from the allowed list.

**Config.** `project.profiles=code,writing` (allowed) and `project.profile=code` (default for a
plan without `profile:`). `auto` means "not chosen yet": Claude roles stop before spending tokens,
and Gemini agents return `blocked`, until it is set. A config from gsd-hyb 1.0, with no profile
keys, works as `code`.

**Mixed projects.** A phase may contain plans of different profiles, e.g. a text adventure game:
engine plans on `code`, scene plans on `writing`. The verifier applies each plan's own profile.
The files where two profiles meet are listed in `CONTRACTS.md` (see
[Contracts between profiles](#contracts-between-profiles)).

**How agents get it.** Each GSD agent file has a fixed block that tells the agent to read its role's
section of `.agents/gsd-hyb/profiles/<profile>.md` at run time (the executor uses its plan's
`profile:`, the verifier the profiles of the phase's plans, the planner all allowed profiles). For
Claude roles, `claude-run` resolves the profile itself and adds only the needed sections to the
prompt. Changing a profile needs no `apply`.

**Your own profile.** Copy a built-in profile to `.agents/gsd-hyb/profiles/<name>.md`, keep the
role sections (`## researcher`, `## planner`, `## executor`, `## verifier`, `## debugger`,
`## escalation`), set its `checks:` line (see [Checks, reports and handoff](#checks-reports-and-handoff))
and add `<name>` to `project.profiles`. `apply` refreshes the built-in files and
keeps yours.

*Tests:* Gemini subagents picked the right profile section 3 times out of 3
([ROADMAP, phase 1](docs/ROADMAP.md)); plans for a `writing` project
([bench 2b](docs/BENCH-2B.md)); `code`, `writing` and `design` in one project
([bench t5](docs/BENCH-T5.md), [live test](docs/LIVE-TEST-v1.2.md)). `research` and `data` have not been
run in the IDE.

---

## What the setup asks

`/gsd-hyb` with no argument runs a guided setup. It asks one question per message, in your
language:

1. **Detect** (no cost): checks GSD presence and version (also upstream), git, Claude CLI login
   and plan, Antigravity quotas, and API keys (whether they are set, never their values).
2. **Install GSD** if it is missing. It clones the newest upstream into the project:
   - `fresh` for an empty project;
   - `missing` to add only the missing files;
   - `overwrite` to replace GSD files. Overwritten files are saved to
     `.gsd-hyb/install-backup-<time>/`, and `.gsd/` (your project state) is never overwritten.
3. **Existing config:** re-apply it (for example after GSD `/update`), change some roles, or start over.
   **Profiles:** proposed from your `SPEC.md` and confirmed by you (see [Profiles](#profiles)). With no
   SPEC yet, `/new-project` asks right after writing it.
   **Code tools** (with `code` or `data`): the linter, type checker, tests and formatter it found;
   keep `auto` or give your own commands (see [Code tools](#code-tools)).
4. **Proposal:** preset C, or B, A, or role-by-role customization, then the
   [quality level](#quality-levels) (`balanced` recommended).
5. **Role wizard:** for each role, the engine and model, then the effort for Claude roles.
6. **Code-writing Claude roles** (executor, debugger, escalation): an explicit warning, then the
   permission mode. `auto` is recommended; `bypassPermissions` is only for disposable environments;
   `acceptEdits` cannot run commands. Read-only roles (research, planning) use `acceptEdits`.
7. **Billing** for each provider (see [Billing and API keys](#billing-and-api-keys)).
8. **Summary**, then your confirmation. Nothing is written before you confirm.
9. **Apply**, a commit of the setup files only (`chore: gsd-hyb setup`), and a final report: the
   routing table, the chat model to select, and how to undo. If the setup ran `git init`, close and
   reopen the folder in Antigravity, or subagents cannot use worktrees.

*Tests:* run twice from an empty folder in the [live test](docs/LIVE-TEST-v1.2.md); its setup defects
were fixed and checked in the second run.

---

## Day-to-day use

| You type | What happens |
|----------|--------------|
| `/new-project` | GSD writes `SPEC.md`; gsd-hyb then proposes the project's profiles, before the roadmap. `/new-milestone` does the same for a new milestone. |
| `/resume` | In a new chat: reads `STATE.md` and `HANDOFF.md`, and shows the next phase and the open items. |
| `/research-phase N` | Research only, routed to the research role, then `deps-check`. |
| `/plan N` | Research runs only if GSD's discovery level requires it (level 0 skips it). The planner runs on Claude, and the plans are **committed automatically**. With `plan_check=on`, `plan-check` then checks the plans at no token cost; on errors the planner fixes them once (if the level allows), otherwise `/plan` stops before `/execute`. |
| `/execute N` | One executor subagent per plan, waves without pauses, then the verifier runs automatically. A failure that repeats goes to escalation. At phase close, `cleanup` runs. |
| `/verify N` | Re-checks a phase. `/execute` already verifies, so this is only for later re-checks. |
| `/debug <symptom>` | Always delegated to the debugger. Without a symptom, the chat asks for one first. After 3 failed attempts it goes to escalation. |
| `/refactor N` | Cleans up a verified phase without changing what it does ([Refactor](#refactor-refactor-n)). |
| `/map` | Codebase mapping, routed to the research role. |

Tips:
- Start a **new chat per phase** with `/resume`: it reads `STATE.md` and the `HANDOFF.md` written
  at phase close, so the coordinator's context stays small and cheap.
- Avoid expensive chat models (Carbon cost 5–7x more in the benchmark). The chat model only
  coordinates; it never replaces the subagents' models.
- If an announcement appears without a launch (a cheap chat model occasionally ends its turn too
  early), send any message, for example "go". The rule tells the chat to launch it immediately.

*Tests:* a two-phase project and a `/debug` from start to finish, with times and costs, in the
[live test](docs/LIVE-TEST-v1.2.md).

---

## Subcommands

| Command | What it does |
|---------|--------------|
| `/gsd-hyb` | Guided setup (see above). |
| `/gsd-hyb status` | Routing table, billing, recommended chat model. |
| `/gsd-hyb verify` | Checks that every patch is in place; offers `apply` if not (for example after GSD `/update`). |
| `/gsd-hyb level` | Shows the quality level and switches it (`economy`, `balanced`, `quality`) after you confirm. |
| `/gsd-hyb profile` | Shows the project's profiles, proposes changes from `SPEC.md`, and sets them after you confirm. |
| `/gsd-hyb tools` | The project's linter, type checker, tests and formatter: configured and detected. |
| `/gsd-hyb deps-check` | Checks a phase's packages, or the ones you name, on their public registries and OSV.dev. |
| `/gsd-hyb index` | Writes the index of reusable code. |
| `/gsd-hyb checkpoint` | Lists the plans stopped at a checkpoint and how to resume them. |
| `/gsd-hyb refactor` | Same as `/refactor N`. |
| `/gsd-hyb report` | Cost, quota and verification per phase, with advice you can accept one by one. |
| `/gsd-hyb sync` | Brings `.gsd/` artifacts that subagents wrote in their worktrees into the project. |
| `/gsd-hyb cleanup` | Dry run first, then removes the subagent worktrees that hold nothing new, commits leftover GSD phase files and writes `.gsd/HANDOFF.md`. |
| `/gsd-hyb restore` | Undoes the last apply; `restore --all` goes back to the original GSD files. |

---

## How it works

All file changes are made by two bundled scripts with the same behaviour, `gsd-hyb.ps1` and
`gsd-hyb.sh`. They validate the configuration, back up every file before writing, verify the
result and roll back on failure.

### Patches, not forks

`runtime/patches.txt` is a manifest of small, marked blocks inserted into GSD's own files
(`<!-- gsd-hyb:begin id -->` … `<!-- gsd-hyb:end id -->`). Re-applying replaces each block in
place, so blocks are never duplicated. A block changes only **who** runs a step. The step's own
conditions still apply: flags such as `--skip-research` or `--gaps`, existing files, discovery
levels and banners.

| Where | Patch |
|-------|-------|
| `.agent/workflows/{plan,research-phase,map,execute,verify,debug}.md` | Notice under the frontmatter, plus a routing block before each delegation step |
| `.agent/workflows/{plan,research-phase}.md` | `deps-check`, and in `plan.md` also `index` and `plan-check` |
| `.agent/workflows/execute.md` | The wave close, the optional roles before the verifier, the artist, the phase close |
| `.agent/workflows/{execute,verify}.md` | The refactor step, with `refactor=auto` |
| `.agent/workflows/resume.md` | Reads `HANDOFF.md` and the open checkpoints |
| `.agent/workflows/refactor.md` | The `/refactor` workflow (unless `refactor=off`) |
| `.agents/agents/gsd-*.md` | `model:` set to the chosen alias; a profile block (see [Profiles](#profiles)); the checkpoint protocol (executor) and `precheck` (verifier); a guard block in agents routed to Claude, so they refuse to run as native subagents |
| `.agent/workflows/{new-project,new-milestone}.md` | A step that proposes the project's profiles (after SPEC.md) or new ones for a milestone |
| `.agents/rules/gsd-hybrid.md` | Always-on rule: routing table, launch protocol, mandatory delegation, waves, escalation criteria, cleanup |
| `.agents/agents/gsd-hyb-escalation.md` | Gemini escalation agent (only when escalation runs on Gemini) |
| `.agents/agents/gsd-hyb-artist.md` | Image agent (only with `artist=on`) |
| `.agents/agents/gsd-hyb-refactorer.md` | Gemini refactorer (only when `refactor` is not `off` and it runs on Gemini) |
| `PROJECT_RULES.md`, `.gemini/GEMINI.md` | A short section and a pointer to the rule |
| `.gitignore` | `.gsd-hyb/` (backups, logs), `.gsd/HANDOFF.md`, `.gsd/CODE_INDEX.md`, the Python cache of the runtime's tools |

### Launch protocol

The announcement line and the launch go in **one message**: the line is the caption of the tool
call. Delegated roles are never done inline by the chat, and that includes `/debug`.

### `claude-run`: Claude roles through `claude -p`

The workflows call `claude-run --role <role> --phase N …`. The script builds the prompt itself
from `prompts/_common.md` and `prompts/<role>.md`. The Claude agent follows the same GSD agent
file and Return Contract as the native subagent would.

- **Strict arguments.** Unknown options, missing `--phase`/`--plan`, a non-existent plan file or a
  phase that is not in `ROADMAP.md` stop the call **before any token is spent**. The script prints
  `status: error` with a `usage:` line, so the chat can correct the call.
- **Headers.** Every call prints the role, model, effort, permission and billing; then duration,
  cost (list price), the models actually used and any model mismatch; then `----` and the agent's
  reply, which ends with its Return Contract.
- **Log.** Each call is appended to `.gsd-hyb/claude-runs.log`.
- **Commits.** See [Automatic commits](#automatic-commits).

### Why some steps live in code

In tests, a cheap chat model followed the delegation blocks reliably but sometimes skipped what
came *after* a subagent returned (GSD's commit steps), or improvised command arguments. Anything
that must not be skipped is therefore done by the scripts, not left to the chat: argument checks,
GSD's commit steps, and the artifact sync. Where the chat has to act, the scripts print the next
step: the `next:`, `roles:`, `checkpoints:` and `refactor:` lines.

*Tests:* in the [live test](docs/LIVE-TEST-v1.2.md) the chat skipped steps of one phase when
Antigravity did not give it the workflow; after the fix it followed all of them in the second run.

---

## Billing and API keys

| Provider | Options | Where the key lives |
|----------|---------|---------------------|
| Claude (`claude.billing`) | `subscription` (default): the Claude plan login; any `ANTHROPIC_API_KEY` in the environment is removed for these calls, so nothing is billed by accident<br>`api`: pay-as-you-go<br>`subscription-then-api`: when a call hits the plan's usage limit, it is retried once with the API key | User environment variable **`GSD_HYB_ANTHROPIC_API_KEY`**. Optional per-call cap: `claude.max_budget_usd` |
| Gemini (`gemini.billing`) | `subscription` (default), `subscription-then-credits` (AI credits once the plan quota runs out), `api` | Antigravity app → Settings → Models → API Keys. Recorded in the config for the report; Antigravity itself does the billing |

**Security.** The skill never asks for a key in chat and never prints or stores a key value. It
only checks whether a key is set. To add the Claude key:

1. Create a key at console.anthropic.com → API Keys.
2. Windows: Start → "Edit environment variables for your account" → New →
   `GSD_HYB_ANTHROPIC_API_KEY`. macOS/Linux: add `export GSD_HYB_ANTHROPIC_API_KEY=…` to
   `~/.zshrc` or `~/.bashrc` with an editor.
3. Restart Antigravity, then run `/gsd-hyb status`.

If a key is ever pasted into a chat, revoke it and create a new one.

Note: Google documents API keys and credits for Antigravity conversations, but not explicitly for
native subagents. Check your quota or billing page after the first runs.

---

## Subagent worktrees: sync and cleanup

Antigravity creates a git worktree for **every** subagent, even in `share` mode, under
`~/.gemini/antigravity/worktrees/<conversation>/subagent-…`. It copies the project's uncommitted
files into it, but not the environment folders git ignores (`.venv`, `node_modules`), and never
removes it. A subagent sometimes writes its report only there.

**Environment folders.** Inside such a worktree, `precheck` and `lint` first link the project's
`.venv`, `venv` and `node_modules` into it (a directory junction on Windows, which needs no admin
rights; a symlink elsewhere, also listed in `.git/info/exclude`). Without them the project's test
suite and linter cannot run there: in a real run every `.venv/...` command of the verifier failed
with exit 127. Only missing folders are linked, and `cleanup` removes the links (never what they
point to) before it removes the worktree.

**`sync`** brings `.gsd/` artifacts into the project:
- a file missing in the project is copied;
- a file the subagent rewrote is copied if it is newer than the project's copy, and the old copy is
  saved to `.gsd-hyb/sync-backup/<time>/`;
- if the project's copy is newer, it is reported as a conflict and nothing changes.

**`cleanup`** runs `sync`, then removes a worktree only when **nothing would be lost**:
- its commits are already in the current branch;
- every file the subagent changed exists identically in the project. These do not count as
  changes:
  - the copies Antigravity made when the worktree was created, if the project has a newer version;
  - files identical to the version committed in the project;
  - caches that tools rebuild (`__pycache__`, `*.pyc`, `.pytest_cache`, `.mypy_cache`,
    `.ruff_cache`, `.tox`, `node_modules`, `.DS_Store`, `Thumbs.db`).

GSD's `/execute` runs a wave of two or more plans in `branch` mode: each executor works in its
own worktree and the chat merges the branches at the end of the wave. A single subagent usually
works in the project itself.

Any other worktree is kept, and the reason is printed (for example
`has changes not present in the project: src/app.py`). `cleanup --dry-run` shows what would
happen. Only folders inside the Antigravity worktrees directory are ever removed.

*Tests:* three plans in parallel worktrees, merged cleanly, and 4 worktrees removed at the end
([bench t5](docs/BENCH-T5.md)).

---

## Automatic commits

GSD's workflows include commit steps. A cheap chat model sometimes skipped them, so the scripts now
make them with GSD's own messages. Each commit includes **only** the listed paths (`git commit
--only`): anything else you have staged stays staged. Paths ignored by git are skipped.

| When | Commit |
|------|--------|
| `apply --commit` (the setup runs it) | `chore: gsd-hyb setup`: only `.agent/`, `.agents/`, `.gemini/`, GSD's root files and `.gitignore` |
| After a successful `claude-run` for research | `docs(phase-N): research complete` |
| After a successful `claude-run` for planning | `docs(phase-N): create execution plans` (also `.gsd/STATE.md` when it is not ignored) |
| After a successful `claude-run` for verification | `docs(phase-N): verification report` |
| After a successful `claude-run` for execution (executor on Claude) | `docs(phase-N): plan summary` |
| After a successful `claude-run` for acceptance, reviewer | `docs(phase-N): acceptance criteria`, `docs(phase-N): quality review` |
| `cleanup` at phase close | `docs(phase-N): plans, summaries and reports`, one commit per phase with uncommitted `.gsd/phases/N/` files |
| End of a wave, with a formatter (`code.format`) | `style(phase-N): format changed files`: only the phase's changed files that had no uncommitted changes |

Code commits stay the executor's job: one `feat(phase-N): …` commit per task, as GSD requires. The
refactorer makes one `refactor(phase-N): …` commit per change.
Calls that end with `blocked`, `needs_input`, `checkpoint` or `error` commit nothing.

---

## Checks, reports and handoff

**Precheck.** Before judging a phase, the verifier runs `precheck --phase N`. For Claude, `claude-run`
runs it before the call. It writes `.gsd/phases/N/PRECHECK.md` with:
- every task's `<verify>` command, run from the project root in bash (Git Bash on Windows, for both
  scripts), with its exit code and the end of its output. The default timeout is 300 s per
  command. Tasks of type `checkpoint:*`, and in a `<verify>` everything from the first line that
  starts with `manual:` or `rubric:`, are never run and left to the verifier; a line that is not a command, or not valid bash (a command with prose
  after it), shows up as NOT A COMMAND;
- the checks of the phase's profiles (the `checks:` line of each profile) on the text files listed
  in the plans' `<files>`:

  | Check | What it does |
  |-------|--------------|
  | `words` | Word count per file (information only) |
  | `headings` | Heading levels must not jump (h1 → h3) |
  | `links` | Relative Markdown links and images must exist |
  | `banned` | Terms from `.gsd/checks/banned.txt`, one per line, matched without case |

  Built-in profiles: `writing` uses all four, `research` uses headings, links and words, `design`
  uses links; `code` and `data` rely on their verify commands;
- every script in `.gsd/checks/` (`.sh`, `.py`, `.ps1`), run with the phase number as its argument
  (also in `GSD_PHASE`). Exit code 0 means pass. Use it for project rules, for example a checker
  that every scene of a game is reachable;
- the **integration checks** of `CONTRACTS.md` (next section), when the phase's plans use two or
  more profiles or touch a contract's files.

The verifier cites a PASS instead of running the command again, as long as `commit:` in the file
matches HEAD, and looks into every FAIL. It still judges every must-have itself. Commands cost no
model tokens, so the verifier spends its tokens on judgement.

### Contracts between profiles

A mixed project (an engine, the scenes it loads, the images the scenes show) breaks where one
profile's files meet another's. `CONTRACTS.md` at the project root lists those meeting points, one
row per contract:

```markdown
| Contract | Files | Owner | Readers | Check |
|---|---|---|---|---|
| Scenes | story/scenes/*.md | writing | code | `python -m advengine check story/scenes` |
| Scene images | story/scenes/*.md, ASSETS.md | writing, design | code | assetrefs |
| Colours | DESIGN_TOKENS.json, web/ | design | code | tokens |
| Tone | STYLE.md | writing | design | manual: the verifier compares |
```

- **Files**: paths, folders (ending in `/`) or globs, separated by commas. **Owner** is the
  profile (or profiles, comma-separated) that writes them, **Readers** the profiles that depend
  on them.
- **Check**: a command (run from the project root like a `<verify>`; write a `|` inside it as
  `\|`), a built-in, or empty / `-` / `manual: ...` for the verifier. Built-ins:

  | Check | What it does |
  |-------|--------------|
  | `assetrefs` | Every asset path named in the contract's files and the plans' `<files>` (images, sounds, fonts under a folder of `ASSETS.md`) is a row of `ASSETS.md` and exists. Test files that only the plans' `<files>` name (`tests/`, `test_*.py`, `*.test.js`, …) are skipped: their paths are fixtures. Rows that no file names are listed as information |
  | `tokens` | Every hex colour in those `.css`, `.scss`, `.less`, `.svg` and `.html` files is a value of `DESIGN_TOKENS.json` (`#fff` and `#ffffff` are the same). Named and `rgb()` colours are not checked |

- `precheck` adds the section "Integration checks" when the phase's plans use two or more
  profiles, or when a plan's `<files>` touch a contract's Files. Every contract is then checked,
  also when the phase changed only one side of it. A mixed phase without `CONTRACTS.md` gets a
  SKIP that says so. Needs Python 3 (`runtime/tools/contracts.py`, standard library).
- A project-specific format (scene files, level data) is checked by the project's own validator,
  named as the contract's command: gsd-hyb has no built-in for formats it does not know.
- The planner writes `CONTRACTS.md` in a wave-1 plan of the first mixed phase. `plan-check` then
  warns when a mixed phase has no `CONTRACTS.md` (and no plan writes it), when a plan changes a
  contract's files but its profile is not the Owner, and when a contract has no Check or no
  Owner; a Check that is not valid bash is an error.

*Tests:* the planner wrote the contracts on its own and all of them held in a game with engine,
scenes and images ([bench t5](docs/BENCH-T5.md)) and in the [live test](docs/LIVE-TEST-v1.2.md).

### Code tools

For plans with the `code` or `data` profile, gsd-hyb runs the **project's own** linter, type
checker, test suite and formatter. It never installs or chooses them: research and planning
decide the toolchain, and a new project gets it in its first phase like any other dependency.

| Key | Values | Run by |
|-----|--------|--------|
| `code.lint` | `auto`, `off` or a command | `lint` (the executor, before each task commit) and `precheck` |
| `code.typecheck` | `auto`, `off` or a command | the same |
| `code.test` | `auto`, `off` or a command | `precheck`, once per phase |
| `code.format` | `auto`, `off` or a command | the end of each wave (`lint-artifacts`) |

`auto` detects the tool from the project's config files **each time** it is needed, so a tool
added during a phase is used in that phase. `gsd-hyb tools` shows the result:

| Project | test | lint | typecheck | format (only with the project's own config) |
|---------|------|------|-----------|--------------------------------------------|
| `package.json` (npm, pnpm, yarn, bun) | `scripts.test` | `scripts.lint`, or eslint / biome | `scripts.typecheck`, or `tsc --noEmit` with `tsconfig.json` | prettier or biome config |
| Python (`pyproject.toml`, `setup.cfg`, …; runs through `uv run`, `poetry run` or `.venv`) | pytest config | ruff or flake8 config | mypy or pyright config | `[tool.ruff.format]` or `[tool.black]` |
| `go.mod` | `go test ./...` | `golangci-lint run` with its config, else `go vet ./...` | — | `gofmt -w` (Go's standard, no config needed) |
| `Cargo.toml` | `cargo test` | `cargo clippy` | — | `rustfmt` with `rustfmt.toml` |
| `pom.xml` / `build.gradle(.kts)` (wrapper when present) | `mvn -q test` / `gradle test` | checkstyle, detekt or ktlint when configured | — | — |
| `.sln`, `.csproj` | `dotnet test` | — | `dotnet build` (the compiler) | `dotnet format` with `.editorconfig` |
| `composer.json` | `scripts.test`, or phpunit | `scripts.lint` | phpstan or psalm config | php-cs-fixer config |
| `Gemfile` | `rspec`, or `rake test` | rubocop config | — | — |
| `CMakeLists.txt` | configure, build, `ctest` | clang-tidy config | — | `clang-format` with `.clang-format` |
| `pubspec.yaml` | `dart test` / `flutter test` | `dart analyze` / `flutter analyze` | — | `dart format` (Dart's standard) |
| `Package.swift` | `swift test` | swiftlint config | — | swiftformat config |
| `mix.exs` | `mix test` | credo config | — | `mix format` with `.formatter.exs` |

Commands run from the project root in bash. **Any other language** works the same way: set the
commands yourself, or let the first phase do it (research picks the toolchain, the setup task runs
`set code.test=<command>`). The same applies to a monorepo, e.g.
`set "code.test=npm --prefix web test"`. A config written by gsd-hyb 1.1 or older has no
`code.*` keys and runs no code tools.

- **Baseline.** `plan-check` writes `.gsd/phases/N/BASELINE.md` once, before the phase's code
  changes: the base commit and the linter's problems as file plus message, without line numbers.
- **New problems only.** `precheck` and `lint --phase N` compare the linter's output with the
  baseline and keep only problems that are new, in files changed since the base commit. A problem
  that only moved to another line is not new; old debt never blocks a phase. Each new problem is
  a gap for the verifier.
- **Suppressions.** New lines that silence a rule (`noqa`, `type: ignore`, `eslint-disable`,
  `@ts-ignore`, `nolint`, …) are listed in PRECHECK.md; the summary must give the reason.
- **Formatter.** At the end of each wave it runs on the phase's changed files that have no
  uncommitted changes, then commits `style(phase-N)`. With `auto` it runs only when the project
  has its own formatter config, so no style is guessed. If it fails, the files are restored.

*Tests:* compared with v1.1 on one two-phase task ([bench 7b](docs/BENCH-7B.md)) and used in the
[live test](docs/LIVE-TEST-v1.2.md). Only Python tools have run in the IDE.

### Reuse

With `code.reuse=on` (the default in the presets; a config without the key leaves it off) the
planner works from what the code already has, and copied code is caught without a model:

- **Index.** `index` writes `.gsd/CODE_INDEX.md`: the public definitions of the project's source
  files, one line each (line, signature, first line of the doc comment), grouped by file. Python
  is read with `ast`; JS/TS, Go, Rust, Java, Kotlin, C#, PHP, Ruby, Dart, Swift, Elixir and C/C++
  by patterns (a definition written over several lines may be missed); other languages through
  universal-ctags when it is installed, otherwise listed as not indexed. Tests, generated,
  vendored and ignored files are left out. It is limited to 400 lines (about 6,000 tokens): the
  directories the phase names in ROADMAP.md or RESEARCH.md come first, the rest is summed up per
  directory. It runs before the planner (`claude-run` does it; on Gemini a block in `/plan` step 6)
  and at the end of each wave; it is ignored by git (a derived file).
- **`<reuse>`.** Each task lists the definitions it uses, one `path::symbol` per line.
  `plan-check` fails on one that does not exist (unless a plan of the phase creates its file);
  the executor reads only those lines, not the whole index.
- **PRECHECK.md, Reuse.** Code added since the phase's base is compared, in windows of 8 lines
  (blank lines, comments and imports ignored), with the code at the base: a new copy of code that
  already existed is a FAIL (reuse it, or extract a shared function), a gap for the verifier.
  Repeats among the new code and functions over 60 lines that the phase added or changed are
  INFO for the reviewer.

*Tests:* code of phase 1 was reused in phase 2 ([live test](docs/LIVE-TEST-v1.2.md)). Against v1.1 the
difference could not be measured: neither version wrote duplicates on that task
([bench 7b](docs/BENCH-7B.md)).

### Refactor (`/refactor N`)

A verified phase can be cleaned up without changing what it does. The scripts find what to clean
(zero tokens), a `refactorer` changes the code, and the scripts check every change with the same
tests and undo the ones that break something. Only for phases with `code` or `data` plans.

1. **Prepare** (`refactor --phase N`, no model). Refused unless the phase is verified
   (`VERIFICATION.md` `status: passed`; `/refactor N --force` skips this), `code.test` gives a test
   command (no tests, no refactor), the project has no uncommitted changes (GSD's own files
   excepted) and the test suite passes. It runs `precheck` again and collects the findings: new
   lint and type problems, `copied:` code, repeats in new code and the `should-fix` entries of
   `REVIEW.md`; long functions and new rule suppressions are optional. **No findings, no model
   call.** Otherwise it writes `.gsd/phases/N/REFACTOR-INPUT.md` with the findings, the test
   command and the files the refactorer may change: the files the phase's commits and plans name,
   without test files and GSD's files.
2. **Refactor.** One commit `refactor(phase-N): …` per change, tests run before each commit; never
   a test file, a manifest or a new dependency; one pass over the list.
3. **Gate** (`refactor --phase N --gate`, no model). Leftover uncommitted files are dropped. A
   commit that changes a file outside the list, or a test file, is undone with every commit after
   it. Then `precheck` runs again: a commit that adds a failure (or makes one worse) is undone,
   newest first, until the checks pass. A commit that is not a refactor commit stops the gate
   without undoing anything. The result (`green`, `partial`, `red`, `nochange`, `blocked`) goes
   to `.gsd/phases/N/REFACTOR.md`. No new verification: what is kept passed the same checks as
   the verified code.

At most **two attempts**: the refactorer (key `refactorer.engine`, `refactorer.model`; Gemini
`flash` by default, a native subagent `gsd-hyb-refactorer` in workspace `inherit`), then, when the
first undid a commit or was blocked, one attempt on Claude (`refactor.escalation.model`,
`.effort`; Sonnet · high), which reads what the first attempt did. `refactor.escalation=off|ask|auto`
decides whether it never happens, the chat asks you first (it uses Claude quota), or it runs.

Keys: `refactor=off|manual|auto` (a config without it: off). `manual`: you run `/refactor N`, and
at phase close `cleanup` prints a `refactor:` line when the closed phase has findings, so the chat
asks you whether to run it. `auto`: it runs after a passing verification, before the phase closes.
Besides the workflow blocks, `sync` and `cleanup` print a `refactor: ... refactor=auto: ... run the
command refactor --phase N now` line while the passing phase has findings and no `REFACTOR.md`,
because in the quality IDE run the chat skipped the block.
If the chat skips the gate, the next `cleanup` runs it.

*Tests:* green both times with the gate: 3 commits kept in a `quality` run
([notes, section 2.2](docs/NEXT-v1.2.0.md)) and 1 in the second run of the
[live test](docs/LIVE-TEST-v1.2.md).

### Dependencies

New packages are decided before the code is written, so the executor never has to pick one in the
middle of a task. With `deps.check=on` (the default in the presets; `off` turns every check below
off) gsd-hyb checks that contract without a model, for plans with the `code` or `data` profile:

| Step | Who | What |
|------|-----|------|
| Research | researcher | Existing dependencies first, then the standard library, then a new package. Every new package goes in the `## Dependencies Identified` table of `RESEARCH.md` (`Ecosystem \| Package \| Version \| Purpose \| Dev \| Rejected alternative`), with a "Minimal use" note; no deprecated, archived or abandoned package, each candidate checked with `deps-check --package`. A new project without a test runner, linter or formatter gets a "Toolchain" section. For one well-known package the planner may write the table itself. On Claude the researcher may read web pages (`WebSearch`, `WebFetch`) |
| `deps-check` | script | Each row of the Dependencies table checked on its public registry and on OSV.dev (see below): after research (on Claude automatically, with one researcher fix on errors, and also when the Claude planner writes or changes `RESEARCH.md` itself; on Gemini the chat runs it) and again in `plan-check`, whose errors block `/execute` |
| Planning | planner | One wave-1 plan lists the new packages in its frontmatter, `deps: [zod, dayjs]`. Its first task installs them, writes the configs of new tools and runs `set code.test=<command>` (and the other `code.*` keys) for the toolchain |
| `plan-check` | script | Errors: `deps:` in more than one plan or outside wave 1; a package of `deps:` not in the Dependencies table. Warnings: a package already installed; a plan that changes a manifest or lockfile without `deps:` |
| Execution | executor | Installs only what `deps:` lists. Any other package is an architectural decision (GSD Rule 4, not Rule 3): it stops at a checkpoint with the package, the reason and the alternatives, always including "no library". A package you approve is added to the plan's `deps:`. With `deps.auto=dev`, a package the Dependencies table lists with Dev = yes (test, lint, format, type tools) needs no checkpoint |
| `lint --phase N`, end of each wave, `precheck` | script | Compares the project's manifests with the phase's base commit (BASELINE.md). A new package is approved when it is in a plan's `deps:` **and** in the Dependencies table or named in a checkpoint answer (so `deps:` alone, written by the executor, is not enough), or, with `deps.auto=dev`, when the table lists it with Dev = yes. Any other new package is reported; in PRECHECK.md it is a FAIL and a gap for the verifier. A package in `deps:` that was never installed is listed as information |

Manifests read (anywhere in the repository): `package.json`, `requirements*.txt`, `pyproject.toml`,
`Pipfile`, `go.mod` (direct requirements only), `Cargo.toml`, `composer.json`, `Gemfile`,
`pubspec.yaml`, `mix.exs`, `*.csproj` / `*.fsproj` / `*.vbproj`, `Directory.Packages.props`,
`pom.xml`, `build.gradle(.kts)`, `libs.versions.toml`, `Package.swift`, `vcpkg.json`,
`conanfile.txt`. Names compare without case and `-` / `_` / `.` differences; a Maven or Gradle
package may be written as `group:artifact` or as the artifact alone. A config written by gsd-hyb
1.1 or older has no `deps.check` key and runs no dependency checks.

#### Registry check (`deps-check`)

A model can name a package that does not exist, a version that was never published, or a library
that was abandoned years ago. `deps-check` asks the registries, without a model and without
tokens, and writes `.gsd/phases/N/DEPS-CHECK.md`:

| Ecosystem column | Registry asked |
|------------------|----------------|
| npm (yarn, pnpm, bun) | registry.npmjs.org |
| PyPI (pip, poetry, uv) | pypi.org |
| crates.io (cargo) | crates.io |
| Go | proxy.golang.org |
| Packagist (composer) | repo.packagist.org |
| RubyGems | rubygems.org |
| NuGet | api.nuget.org |
| Maven, Gradle | Maven Central, then Google Maven and the Gradle plugin portal |
| pub.dev (Dart, Flutter) | pub.dev |
| Hex (Elixir, Erlang) | hex.pm |
| a `github:` or `github.com/...` Version | api.github.com |
| all of the above except GitHub | OSV.dev, for known vulnerabilities in that version |

- **Errors** (block `/execute` through `plan-check`): the package or the version does not exist;
  the package is deprecated, abandoned or discontinued; the version is yanked, retracted, retired
  or unlisted; a known vulnerability in that version; a GitHub repository that is archived or a
  tag that does not exist.
- **Warnings** (for the researcher to judge): last release older than 18 months; an older major
  version than the latest; a version that is a range rather than an exact one; a GitHub source
  pinned to a branch or to nothing; a registry that cannot be reached (offline never blocks).
- **Not checked**, with the reason: Swift, vcpkg, Conan and other ecosystems without a central
  registry, git sources outside GitHub, a Maven package without its group.
- **Packages from GitHub.** The researcher uses one only when the package is not on its registry,
  or when you ask for it, and writes Version as `github:<owner>/<repo>#<tag or commit>`. The check
  then asks GitHub instead of the registry: the repository exists and is not archived, the tag or
  commit exists (a branch is a warning: it moves), the last push. OSV has no data for git sources.
  The manifest still names the package as usual, so the dependency guard works the same way.
- **A package you asked for by name** stays in the table even when a check fails: the researcher
  names the problem, and after its one fix `deps-check` stops with the errors for you. Choose
  another package, or keep it with `set "deps.registry.skip=<name>"`.
- **Privacy.** Only the ecosystem, the package name and the version are sent, with a generic
  User-Agent; nothing about the project. An ecosystem the project sends to its own registry is
  never sent: `.npmrc` / `.yarnrc.yml` registries (whole npm, or only the scopes that have one),
  `pip.conf`, a pip index in `requirements*.txt`, `pyproject.toml` or `Pipfile`, `NuGet.config`,
  `.cargo/config.toml` registries, `composer.json` repositories, another `Gemfile` source, a
  private Maven repository, a pub `hosted:` URL, a Hex organization, `GOPRIVATE`. Names or
  patterns in `deps.registry.skip` (`@acme/*,internal-*,npm:left-pad`) are never sent either.
- Answers are cached for 24 hours in `.gsd-hyb/deps-cache.json`; each request times out after 10
  seconds. `deps.registry=off` turns the network off (the dependency guard keeps working).
- During research, `deps-check --package npm:chalk@5.3.0,pypi:requests@2.32.4` checks candidates
  before they are written (also `maven:org.slf4j:slf4j-api@2.0.13`, `github:owner/repo#v1.2.0`).

*Tests:* on the same task v1.1 added a runtime package without asking, v1.2 asked both times a
package was not planned ([bench 7b](docs/BENCH-7B.md)); `deps-check` ran in both phases of the
[live test](docs/LIVE-TEST-v1.2.md).

### Checkpoints: when an executor stops

An executor stops before its plan is done at a `checkpoint:*` task, at a decision it must not take
alone (GSD Rule 4, e.g. a package outside `deps:`), or when it is `blocked` (e.g. a missing key).
gsd-hyb makes the stop and the resume the same on both engines, and keeps them in a file:

1. The executor writes `.gsd/phases/N/<n>-CHECKPOINT.md` (`status: open`): completed tasks with
   their commits, the current task, what stops it, the options. On Claude, `claude-run` writes it
   from the reply when the agent did not.
2. The orchestrator lets the other plans of the wave finish (parallel subagents keep running;
   with `claude -p` it runs the wave's remaining plans), then runs `checkpoint --phase N` and
   shows you every open checkpoint.
3. Your answer is recorded with `checkpoint --phase N --plan <n> --answer "..."`
   (`status: answered`). If the plan ran in a worktree whose commits are not merged yet, the
   command refuses and names the branch to merge first.
4. Each answered plan resumes **one at a time, in the project** (no worktree, so two resumed
   plans never edit the same manifest in parallel). `claude-run` adds the continuation itself
   and refuses a plan whose checkpoint has no answer, before spending tokens; a Gemini executor
   gets `continuation: <file>` in its invocation and does nothing if the file has no answer. The
   resumed executor does not redo committed tasks.
5. The plan's SUMMARY makes the checkpoint `resolved`. `precheck` fails while one is unresolved
   and lists the answers of resolved ones, so the verifier knows the decisions taken. The next
   wave starts only when every plan of the current one has its SUMMARY.

In a new chat, `checkpoint --phase N` shows what is pending before `/execute N`.

*Tests:* package approvals on the executor ([bench 7b](docs/BENCH-7B.md)); image approval, a blocked
test and a final look at the site, all resumed ([live test](docs/LIVE-TEST-v1.2.md)).

### Report and handoff

**Report.** `report` reads `.gsd/phases/`, `.gsd-hyb/claude-runs.log` and `.gsd-hyb/usage.log`. The numbers of
the [live test](docs/LIVE-TEST-v1.2.md):

```
phase  profile          plans gaps verification 1st-pass runs     usd esc    g5h  gweek    c5h  cweek
1      code,writing         6    0 passed       yes         4    1.12   0   ~8.8   ~2.8   12.0    0.0
2      code,design          8    0 passed       yes         2    0.76   0  ~12.4   ~3.8    9.0    1.0
total                      14    0              2/2         6    1.88   0   21.2    6.6   21.0    1.0
```

- `gaps`: gap-closure plans;
- `1st-pass`: verified with no gap plans;
- `runs` / `usd`: Claude calls and their cost at list price (covered by the subscription when you
  use one);
- `esc`: escalations;
- `g5h` / `gweek`: Gemini quota used, in % of the bucket;
- `c5h` / `cweek`: Claude subscription quota used, in % of the 5-hour and weekly limits.

gsd-hyb takes a quota snapshot whenever it runs for a phase: `claude-run`, `lint-artifacts` at the
end of a wave, `precheck`, and the handoff at phase close. Gemini comes from `agy usage`; Claude
from `claude -p "/usage"`, a built-in command that calls no model and spends no tokens (only with
`claude.billing=subscription`, about 2 seconds). A phase's quota is the difference between the
snapshot before it and its last one. Other use of the same account in the meantime is counted too
(for Claude, any Claude Code session); `~` marks a bucket that refilled during the phase.

Then come advice lines, only suggestions:

| Situation | Suggestion |
|-----------|------------|
| The last 3 verified phases passed first time with an Opus planner | Try Sonnet as the planner |
| 2 of the last 3 needed gap closure with the flash executor | Try `executor.model=pro` |
| 2 or more escalations in the last 3 | A stronger debugger |
| A phase's Claude cost is above `report.phase_cost_usd` | Shown as a warning (also by `claude-run`) |
| Gemini weekly quota below 20% | Route the executor to Claude until it refills |

`/gsd-hyb report` asks before applying any of them.

**Handoff.** At phase close `cleanup` writes `.gsd/HANDOFF.md` (ignored by git, regenerated each
time). It holds:
- the phase that closed and how it was verified;
- the next phase with its profile and the command to start it (`/plan N` or `/execute N`);
- what to read first;
- open items (missing summaries, lint problems, unfinished gap closure);
- the phase's metrics row.

GSD's `/resume` reads it after `STATE.md`, so a new chat starts from one short file instead of
earlier phases. `handoff` writes it on demand.

---

## Backups and undo

- Every `apply` first saves the files it will change to `.gsd-hyb/backups/<time>/`. An apply that
  changes nothing creates no backup.
- If verification or GSD's validators fail after writing, the backup is restored automatically.
- `restore` undoes the last apply (the backup is renamed `*.restored`); `restore --all` goes back
  to the files from before the first apply. The config in `.agents/gsd-hyb/` is kept.
- `install --mode overwrite` saves the files it replaces to `.gsd-hyb/install-backup-<time>/` and
  retires older apply backups, so `restore` cannot bring back files from the old GSD version.

**Removing gsd-hyb from a project:** run `/gsd-hyb restore --all`, which brings back GSD's files and
deletes the ones gsd-hyb generated, then delete `.agents/gsd-hyb/` and `.gsd-hyb/`. The reports in
`.gsd/phases/` stay. To remove the skill itself, delete `~/.gemini/config/skills/gsd-hyb/`.

---

## Files it touches

| Path | Content | Commit it? |
|------|---------|------------|
| `.agents/gsd-hyb/` | Project copy of the runtime plus `config` | Yes: shares the setup with the team |
| `.agents/rules/gsd-hybrid.md` | Always-on rule (generated) | Yes |
| GSD workflows and agents (patched) | See [How it works](#how-it-works) | Yes |
| `.gsd-hyb/` | Backups, sync backups, `claude-runs.log`, `usage.log`, registry answers, refactor state | No (ignored) |
| `.gsd/phases/N/PLAN-CHECK.md` | Plan check results | Yes, with the phase |
| `.gsd/phases/N/ACCEPTANCE.md`, `checks/` | Acceptance criteria and their check scripts (`acceptance=on`) | Yes, with the phase |
| `.gsd/phases/N/REVIEW.md` | The reviewer's findings (`reviewer` not `off`) | Yes, with the phase |
| `.gsd/phases/N/PRECHECK.md` | Precheck results | Yes, with the phase (`cleanup` and `claude-run` commit it) |
| `.gsd/phases/N/<n>-CHECKPOINT.md` | Where a stopped plan stopped, and your answer | Yes, with the phase |
| `.gsd/phases/N/DEPS-CHECK.md` | The Dependencies table checked on the registries and OSV.dev | Yes, with the phase |
| `.gsd/phases/N/BASELINE.md` | The phase's base commit and the linter problems before it (code tools, dependency guard) | Yes, with the phase |
| `.gsd/phases/N/REFACTOR-INPUT.md`, `REFACTOR.md` | `/refactor`: the findings, then what was kept and undone | Yes, with the phase (`refactor` commits them) |
| `.agent/workflows/refactor.md` | The `/refactor` workflow, with `refactor` not `off` (generated) | Yes |
| `.agents/agents/gsd-hyb-refactorer.md` | The Gemini refactorer, with `refactorer.engine=gemini` (generated) | Yes |
| `.gsd/HANDOFF.md` | Handoff for the next chat | No (ignored; regenerated) |
| `.gsd/CODE_INDEX.md` | The project's public definitions, for reuse | No (ignored; regenerated) |
| `.gsd/checks/` | Your project checks and `banned.txt` | Yes |
| `.agents/agents/gsd-hyb-artist.md` | Image agent, only with `artist=on` (generated) | Yes |
| `ART_BIBLE.md`, `ASSETS.md`, `assets/` | Image contracts and the images (design projects) | Yes (consider Git LFS for `assets/`) |
| `CONTRACTS.md` | Files shared between profiles and how `precheck` checks them (mixed projects) | Yes |

The config is a plain `key=value` file. Change it with `/gsd-hyb`, or with `set` followed by
`apply`. Every value is validated; for example, full Gemini model ids are rejected, and an invalid
`set` changes nothing.

**After GSD `/update`:** `/update` overwrites GSD's files and drops the patches. Run `/gsd-hyb` and
choose *re-apply*, or run `verify` and then `apply`.

---

## Script reference

Run from the project root:

- Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1 <command>`
- macOS/Linux: `bash .agents/gsd-hyb/gsd-hyb.sh <command>`

Before the first `apply`, use the copy in the skill folder (`~/.gemini/config/skills/gsd-hyb/runtime/`).

| Command | Purpose |
|---------|---------|
| `detect [--remote]` | Environment, plans, quotas, key presence, GSD state (`--remote` adds the upstream GSD version and checks its anchors) |
| `check-anchors [--dir <path>]` | Check that every anchor in `patches.txt` exists exactly once in a GSD tree (default: the project) |
| `install [--mode fresh\|missing\|overwrite]` | Clone the newest GSD from GitHub into the project |
| `init-config --preset A\|B\|C [--level L] [--force]` | Write `.agents/gsd-hyb/config` from a preset and a quality level (default `balanced`) |
| `set key=value …` | Change config values (validated; nothing changes on error) |
| `apply [--commit]` | Back up, patch, verify, run GSD validators, auto-restore on failure; `--commit` then commits only the setup files |
| `verify` | Check that every patch is in place |
| `status` | Routing table |
| `restore [--all \| --id <backup>]` | Undo an apply |
| `sync` | Bring `.gsd/` artifacts back from subagent worktrees |
| `lint-artifacts --phase N` | Check that the phase's plans and reports carry a valid `profile:` (run at the end of each wave and after each `claude-run`); at the end of a wave also the formatter and the dependency guard; a last `next:` line names the next wave to run or, after the last one, the optional roles and the verifier |
| `precheck --phase N [--timeout S]` | Run the phase's verify commands, profile checks and `.gsd/checks/` scripts; write `PRECHECK.md` |
| `lint [--phase N] [file...]` | The project's linter and type checker on the files (default: the files changed since the phase's base, or since HEAD); with `--phase`, only problems new since the phase started, and packages added to a manifest without a plan's `deps:`; exit 1 on problems |
| `tools` | The code tools: configured value and what `auto` detects |
| `index [--phase N]` | Write `.gsd/CODE_INDEX.md`, the project's public definitions (the phase's directories first) |
| `refactor --phase N [--force]` \| `refactor --phase N --gate [--status S]` | `/refactor`: check the phase and gather the findings into `REFACTOR-INPUT.md` (no findings: `status: skipped`); after the refactorer, check its commits, undo the failing ones and write `REFACTOR.md`. Its last lines say what to run next |
| `checkpoint --phase N [--plan n --answer "..."]` | List the phase's plans stopped at a checkpoint, or record the user's answer to one (refused while its commits sit on an unmerged branch) |
| `asset --from F --to P [--size WxH] [--fit cover\|contain] [--format png\|jpg\|webp]` | Place a generated image in the project at its size and format (Python with Pillow) |
| `plan-check --phase N` | Check the phase's plans before `/execute` (frontmatter, `<verify>` is valid bash, `<done>`, same-wave file conflicts, roadmap profile, `deps:`, `CONTRACTS.md`); write `PLAN-CHECK.md`; exit 1 on errors. The last line says whether the planner may fix them once |
| `deps-check --phase N` \| `--package <eco>:<name>@<version>[,...]` | Check the packages of the phase's Dependencies table (or the ones named) on their public registries and OSV.dev; write `DEPS-CHECK.md` (`--phase`); exit 1 on errors. The last line says whether the researcher may fix them once |
| `report [--phase N]` | Cost, quota and verification per phase, then advice |
| `handoff` | Write `.gsd/HANDOFF.md` for the last verified phase |
| `mark --phase N [--event name]` | Record a Gemini and Claude quota snapshot by hand |
| `cleanup [--dry-run]` | Sync, remove worktrees that hold nothing new, commit leftover phase artifacts, write the handoff |
| `claude-run --role <role> [--phase N] [--plan P] [--mode research\|map\|standard\|gaps\|fix\|escalation] [--debug-state F]` | Run a Claude role (called by the workflows); `acceptance`, `reviewer` and `refactorer` too when enabled (`refactorer --mode escalation`: its one attempt on Claude) |

---

## Config keys

In `.agents/gsd-hyb/config`. Change them with `set key=value`, then `apply`. Roles: `researcher`,
`planner`, `executor`, `verifier`, `debugger`, `escalation`.

| Key | Values | What it sets |
|-----|--------|--------------|
| `project.profiles`, `project.profile` | profile names; `auto` | The project's profiles and the default one ([Profiles](#profiles)) |
| `quality.level` | `economy`, `balanced`, `quality`, `custom` | Models and checks in one step ([Quality levels](#quality-levels)) |
| `<role>.engine`, `<role>.model`, `<role>.effort` | `gemini`, `claude`; alias or model id; effort (Claude only) | Who runs the role |
| `plan_check`, `plan_check.retries` | `on`, `off`; `0`, `1` | Plan check, and the planner's fix |
| `acceptance`, `acceptance.model`, `acceptance.effort` | `on`, `off`; model id; effort | Acceptance role |
| `reviewer`, `reviewer.model`, `reviewer.effort` | `off`, `all` or profiles; model id; effort | Reviewer role |
| `artist`, `artist.model` | `on`, `off`; `flash`, `pro`, `inherit` | Image agent |
| `code.lint`, `code.typecheck`, `code.test`, `code.format` | `auto`, `off` or a command | [Code tools](#code-tools) |
| `code.reuse` | `on`, `off` | Code index and copied-code check ([Reuse](#reuse)) |
| `deps.check` | `on`, `off` | Dependency checks ([Dependencies](#dependencies)) |
| `deps.auto` | `off`, `dev` | `dev`: researched development tools need no approval |
| `deps.registry`, `deps.registry.skip` | `on`, `off`; names or patterns | Registry lookups, and the packages never sent |
| `refactor` | `off`, `manual`, `auto` | [Refactor](#refactor-refactor-n) |
| `refactorer.engine`, `refactorer.model`, `refactorer.effort` | as for the roles | Who runs the refactor |
| `refactor.escalation`, `refactor.escalation.model`, `refactor.escalation.effort` | `off`, `ask`, `auto`; model id; effort | The second attempt, on Claude |
| `claude.billing`, `claude.max_budget_usd`, `gemini.billing` | see [Billing](#billing-and-api-keys) | Plan, API key or credits |
| `claude.permission.readonly`, `claude.permission.code` | `acceptEdits`, `auto`, `bypassPermissions` | Permission mode of Claude's read-only and code-writing roles |
| `chat.recommended`, `gemini.alias.{flash,pro,inherit}` | text | Labels shown in reports and announcements |
| `report.phase_cost_usd` | a number, or empty | Warn above this Claude cost per phase |

---

## Troubleshooting

| Symptom | Cause and fix |
|---------|---------------|
| `status: error` … `usage: claude-run …` | The chat built a wrong command. It normally fixes it on its own; otherwise run the command shown in the workflow block. |
| `phase N is not in .gsd/ROADMAP.md` | Wrong phase number, or the roadmap lacks that phase. Nothing ran; fix the roadmap or the number. |
| Announcement line, but no subagent started | The chat ended its turn early. Send any message; the rule makes it launch immediately. |
| `role X is not routed to claude` | The workflow and the config disagree: run `/gsd-hyb verify`, then `apply`. |
| `verify` reports missing patches | GSD `/update` overwrote the files: run `apply`. |
| `gsd.upstream_anchors: N problem(s)` in `detect --remote` | Upstream GSD changed a heading or file that gsd-hyb patches. Keep the current GSD until gsd-hyb supports the new version; `apply` would refuse it. |
| `WARNING: configured model … does not appear in the models used` | Your Claude plan did not serve that model. Pick a model your plan allows. |
| A worktree is kept by `cleanup` | Read the reason. Unmerged commits or real changes are kept on purpose: merge or copy what you need, then run `cleanup` again. |
| A subagent's `VERIFICATION.md` or `SUMMARY.md` is missing | Run `/gsd-hyb sync`. |
| `NOT A COMMAND` in `PRECHECK.md` | A `<verify>` holds prose, or a command with prose after it (`pytest (exit 0)`: bash syntax error). Keep only the command and put the expected result in `<done>`, or start the line with `manual:` (or `rubric:` for a judgement) so precheck leaves it to the verifier. |
| `TIMEOUT` in `PRECHECK.md` | The command did not end within the timeout (e.g. it starts a server). Make it finish, or run `precheck --timeout <seconds>`. |
| Claude call fails with a usage-limit error | Plan limit reached. Wait, or use `subscription-then-api` with `GSD_HYB_ANTHROPIC_API_KEY` set. |

---

## Tests and benchmarks

Every test so far, with its report. The runs are small (often one per variant), so they show that a
feature works and roughly what it costs, not a statistic.

| Test | What it checked | Result |
|------|-----------------|--------|
| Antigravity spike ([ROADMAP, phase 1](docs/ROADMAP.md)) | What native subagents can do: aliases, images, profiles, worktrees | The limits this design is built on |
| [Bench 2a](docs/BENCH-2A.md) | Claude models for planning and escalation | Sonnet plans as well as Opus at 50–60% of the cost; Haiku cannot plan |
| [Bench 5](docs/BENCH-5.md) | Acceptance role, 9 planted defects | 9 of 9 caught; the executor's own tests also caught 9 of 9, so it stays optional |
| Image run ([ROADMAP, phase 6](docs/ROADMAP.md)) | Artist: one character in several scenes | 7 of 7 images consistent, 0 regenerated |
| `quality` level, two runs ([notes, section 2.2](docs/NEXT-v1.2.0.md)) | Acceptance, reviewer and refactor in the IDE | Right order, final state green; the reviewer found real crashes |
| [Bench 7b](docs/BENCH-7B.md) | v1.2 against v1.1, same two-phase task | Both 16 of 16 hidden tests. v1.2 asked before adding packages, v1.1 did not. No measured gain in code quality, and v1.2 used more Gemini quota because of two defects, since fixed |
| [Bench 2b](docs/BENCH-2B.md) | Planning and acceptance on a writing project | 6 of 6 planted defects caught; only the reduced scope was run |
| [Bench t5](docs/BENCH-T5.md) | Mixed project: engine, scenes, images | 16 of 16 hidden checks, 14 of 14 must-haves, contracts respected |
| [Live test](docs/LIVE-TEST-v1.2.md) | Everything together, from an empty folder | 24 of 24 hidden checks; 9 defects in the process, all fixed |
| [Second run](docs/LIVE-TEST-v1.2.md#retest-after-the-fixes-2026-12-17-evening) | The nine fixes, one phase | 6 of 6 must-haves at the first attempt |
| [Parity test](#development) | The two scripts against each other | 14 scenarios, 332 steps, no difference |

### Live test and performance

Measured on 2026-12-17 with the v1.2 candidate: one complete run in the IDE, from an empty folder
to a finished two-phase project (a Python tool with written content and generated images). Preset
C, level `balanced`, plus the artist, acceptance, reviewer and `refactor=auto`.

| | Phase 1 (code, writing) | Phase 2 (code, design) |
|---|---|---|
| Plans | 6 | 8 |
| Verification | passed, first attempt | passed, first attempt |
| Claude cost at list price | 1.12 USD | 0.76 USD |
| Time, plan to closure (with your answers) | about 20 min | about 28 min |

- The finished project passed 24 of 24 checks that no agent had seen.
- `/debug` fixed a bug that the project's 78 tests did not catch, in under 2 minutes.
- The whole session, setup included, took 64 minutes and about 6% of the weekly Gemini quota.
- In phase 2 the chat did not receive the workflow's text and skipped acceptance and the reviewer.
  This and the other eight defects of the run are fixed in v1.2.0: a second, one-phase run in the IDE
  went through every step.

The table comes from one run on one small project, so the numbers are indicative. What was exercised, the
defects found and the planned improvements are in [docs/LIVE-TEST-v1.2.md](docs/LIVE-TEST-v1.2.md).

---

## Known limitations

- Gemini subagents cannot get a separate thinking level: the alias sets it, and the alias → model
  mapping was measured, not documented. If Antigravity changes it, update `gemini.alias.*`.
- A cheap chat model (Hydrogen Low) occasionally announces a subagent without launching it. Rules
  and blocks make this rare, and any follow-up message recovers. A Medium chat model is more
  reliable but costs more.
- If the executor runs on Claude, plans run one at a time even within a wave: `claude -p` cannot
  use Antigravity's isolated worktrees. GSD itself describes this sequential mode as its fallback.
- The escalation role is an addition to GSD, which on its own would hand a blocked problem back to
  you. GSD's 3-strike rule still decides when escalation happens.
- The worktree cleanup assumes Antigravity's copies are written at worktree creation (measured:
  within ~0.2 s). When unsure, it keeps the worktree.
- Gemini API-key billing for native subagents is not documented by Google.
- `generate_image` cannot choose a size or folder (always a 1024x1024 JPEG in Antigravity's
  folder), hence the `asset` step. Consistency between images relies on references and the art
  bible; the largest set checked so far has 7 images.
- `sync` does not copy images an artist left uncommitted in a worktree; `cleanup` keeps such a
  worktree and reports it, so nothing is lost. The artist commits each task.
- Never seen in an IDE run so far: escalation, the researcher's fix after `deps-check`, and the level
  `economy`. The parity test covers their script side, and bench 2a ran the escalation on Claude outside
  the IDE.
- Every IDE run so far used a small project on Windows, with Python as the only programming
  language. Other languages are covered only by the parity test; longer projects are not tested.
- `gsd-hyb.sh` is tested with Git Bash on Windows; it has not been run on macOS or Linux yet.
- When `git init` runs while the folder is open in Antigravity, subagents get no worktrees until you
  close and reopen it; until then the plans of a wave run one at a time.
- Antigravity often does not attach a command's workflow to the chat. The always-on rule makes the
  chat read it first; a chat opened before the setup does not have that rule, so start a new one.
- The setup's and the rule's instructions are followed by a cheap chat model: what must not be
  skipped is checked or printed by the scripts, the rest (links, language) can still slip.
- `/refactor` ran for real with the Gemini refactorer and its gate twice, both times green. The
  Claude escalation is covered only by the parity test. The refactorer may not change test files,
  so a reviewer `should-fix` about a test is left for you to fix. Test files are recognized by name and folder
  (`tests/`, `test_*.py`, `*.test.ts`, `*Test.java`, ...); a test file named otherwise is not
  protected from the refactorer.
- Claude roles run headless without a shell, so the researcher and the reviewer cannot run
  commands. The scripts run the checks instead: `deps-check` after research, and `precheck` for
  the verifier.
- `spec-review` (a Claude pass over SPEC.md before the roadmap) is not implemented; it waits for a
  measurement that shows fewer gap closures.
- Gemini quota per phase is measured from `agy usage` snapshots: it includes any other Gemini use
  in the same period, and `agy` readings can lag by a few minutes. Claude quota per phase comes
  from `claude -p "/usage"` in whole percent, so a small phase can show 0 or 1, and it includes
  every Claude session of the account in the same period.

---

## Repository layout

```
gsd-hyb/
├── SKILL.md              # the skill read by Antigravity (setup flow and rules), English only
├── README.md             # this file
├── CHANGELOG.md          # release notes
├── LICENSE               # MIT
├── assets/banner.svg     # README header image
├── docs/                 # ROADMAP.md, bench results (BENCH-*.md), live test, notes for the next version
├── tests/parity.sh       # PowerShell vs bash parity test
└── runtime/
    ├── gsd-hyb.ps1       # Windows PowerShell 5.1+ / 7 (pure ASCII)
    ├── gsd-hyb.sh        # bash 3.2+ (macOS, Linux, Git Bash); same behaviour, same output
    ├── patches.txt       # manifest: which block goes where
    ├── blocks/           # templates inserted into GSD files ({{PLACEHOLDERS}} filled from the config)
    ├── prompts/          # prompts for claude -p roles (_common.md + one per role)
    ├── profiles/         # code, writing, research, data, design: per-role rules and evidence
    ├── tools/            # Python tools shared by both scripts: asset.py (images), codetools.py (code
    │                     #   tools), contracts.py, deptools.py (dependencies), indextools.py (reuse),
    │                     #   refactortools.py
    ├── levels/           # economy.conf, balanced.conf (default), quality.conf
    └── presets/          # A.conf, B.conf, C.conf (default)
```

---

## Development

The two scripts must keep the same behaviour. After changing either one, run the parity test from
the repository root (needs git, bash and PowerShell; on Windows use Git Bash):

```bash
bash tests/parity.sh                       # clones the newest GSD from GitHub
bash tests/parity.sh --gsd ../path/to/gsd  # or uses a local GSD checkout
```

It runs the same commands with both scripts on two copies of a project (14 scenarios, 332 steps)
and compares exit codes, output and every project file. `install` clones a local copy of GSD
(`GSD_HYB_UPSTREAM=<git URL>`). `detect`, and `sync` and `cleanup` with Antigravity worktrees, are
not covered. `claude-run` is covered up to the model call: with `GSD_HYB_DRY_RUN=1` it validates its
arguments and the profiles, prints the prompt it would send and exits. The test also fixes the clock (`GSD_HYB_NOW`), the Gemini quota
reading (`GSD_HYB_USAGE_FILE=<saved agy usage JSON>`, or `none` to skip snapshots), the Claude
quota reading (`GSD_HYB_CLAUDE_USAGE_FILE=<saved /usage text>`, or `none`), the OS
language written into the rule (`GSD_HYB_LOCALE`) and git commit dates, so logs and `PRECHECK.md` match
byte for byte.

| Scenario | Covers |
|---|---|
| 1, 2 | Setup, apply, restore, invalid input; a GSD version with a missing anchor |
| 3, 5 | Profiles; quality levels and `plan-check` |
| 4 | `precheck`, quota snapshots, `report`, `handoff` |
| 6, 13 | Artist and assets; contracts between profiles |
| 7, 11, 12 | Code tools; reuse; refactor |
| 8, 9, 10 | Dependencies; checkpoints; registries (saved answers, no network) |
| 14 | GSD installation and the setup commit |

What comes next is in [docs/ROADMAP.md](docs/ROADMAP.md) and in the improvements listed at the end of the
[live test](docs/LIVE-TEST-v1.2.md).

---

## License

[MIT](LICENSE) © 2026 cesco89. GSD itself is a separate project with its own license:
see [get-shit-done-for-antigravity](https://github.com/toonight/get-shit-done-for-antigravity).
