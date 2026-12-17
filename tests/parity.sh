#!/usr/bin/env bash
# Parity test: gsd-hyb.ps1 and gsd-hyb.sh must write identical files and print the same output.
#
# Usage (from anywhere):
#   bash tests/parity.sh [--gsd <path to a GSD tree>] [--keep]
#
#   --gsd   a GSD checkout (e.g. a clone of get-shit-done-for-antigravity). Without it the newest
#           GSD is cloned from GitHub into a temporary folder.
#   --keep  keep the temporary folder (printed at the end) for inspection.
#
# Needs git, bash and PowerShell (powershell.exe on Windows, pwsh elsewhere).
# Each step runs the same command in two copies of the same project, one per script, then compares
# exit code, output (timestamps normalized) and every file of the project (timestamps in paths
# normalized). install clones a local copy of GSD. Not covered: detect, sync and cleanup with
# Antigravity worktrees, and claude-run (model calls). Fixed clock, commit dates and Gemini quota readings keep logs and
# hashes identical between the two copies. Registry answers come from a file (no network).

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RT="$(cd "$HERE/../runtime" && pwd)"
UPSTREAM="https://github.com/toonight/get-shit-done-for-antigravity.git"
GSD_ITEMS=".agent .agents .gemini .gsd adapters docs scripts PROJECT_RULES.md GSD-STYLE.md model_capabilities.yaml VERSION"

GSD_SRC=""; KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --gsd) GSD_SRC="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    *) echo "usage: bash tests/parity.sh [--gsd <path>] [--keep]" >&2; exit 2 ;;
  esac
done

if command -v powershell >/dev/null 2>&1; then PSH=powershell
elif command -v pwsh >/dev/null 2>&1; then PSH=pwsh
else echo "PowerShell not found (powershell or pwsh)" >&2; exit 2; fi
winpath() { if command -v cygpath >/dev/null 2>&1; then cygpath -w "$1"; else printf '%s' "$1"; fi; }
PS1_PATH="$(winpath "$RT/gsd-hyb.ps1")"

WORK="$(mktemp -d)"
export GSD_HYB_NOW="2026-12-13T12:00:00" GSD_HYB_USAGE_FILE=none GSD_HYB_CLAUDE_USAGE_FILE=none GSD_HYB_LOCALE=it-IT
export GIT_AUTHOR_DATE="2026-12-13T12:00:00" GIT_COMMITTER_DATE="2026-12-13T12:00:00"
cleanup_work() { if [ "$KEEP" = 1 ]; then echo "kept: $WORK"; else rm -rf "$WORK"; fi; }
# deps-check and plan-check never reach the network: every registry answer comes from this file
# (a URL not in it is a 404); scenario 10 fills it
printf '{}\n' > "$WORK/registry.json"
export GSD_HYB_REGISTRY_FILE="$(if command -v cygpath >/dev/null 2>&1; then cygpath -m "$WORK/registry.json"; else printf '%s' "$WORK/registry.json"; fi)"
trap cleanup_work EXIT

if [ -z "$GSD_SRC" ]; then
  echo "cloning GSD from $UPSTREAM ..."
  git clone --depth 1 --quiet "$UPSTREAM" "$WORK/gsd" || { echo "git clone failed" >&2; exit 2; }
  GSD_SRC="$WORK/gsd"
fi
[ -f "$GSD_SRC/VERSION" ] || { echo "not a GSD tree: $GSD_SRC" >&2; exit 2; }
echo "GSD $(tr -d '\r\n' < "$GSD_SRC/VERSION") from $GSD_SRC"

# make_project <dir>: a git repo holding the GSD files, as `install` would leave them
make_project() {
  local d="$1" item
  mkdir -p "$d"
  for item in $GSD_ITEMS; do [ -e "$GSD_SRC/$item" ] && cp -R "$GSD_SRC/$item" "$d/"; done
  (cd "$d" && git init -q && git add -A && git -c user.name=parity -c user.email=parity@example.invalid commit -qm init)
}

norm() { tr -d '\r' | sed -E 's/[0-9]{8}-[0-9]{6}/TS/g'; }

# manifest <dir>: "<sha1> <path>" for every file except .git, timestamps in paths normalized
manifest() {
  (cd "$1" && find . -path ./.git -prune -o -type f -print0 | xargs -0 sha1sum) \
    | sed -E 's/^\\//; s/[0-9]{8}-[0-9]{6}/TS/g' | LC_ALL=C sort -k2
}

PASS=0; FAIL=0

# step <label> <command args...>: run in $P_PS and $P_SH, compare everything
step() {
  local label="$1"; shift
  local out_ps out_sh code_ps code_sh ok=1
  out_ps="$(cd "$P_PS" && "$PSH" -NoProfile -ExecutionPolicy Bypass -File "$PS1_PATH" "$@" 2>&1)"; code_ps=$?
  out_sh="$(cd "$P_SH" && bash "$RT/gsd-hyb.sh" "$@" 2>&1)"; code_sh=$?
  out_ps="$(printf '%s\n' "$out_ps" | norm)"; out_sh="$(printf '%s\n' "$out_sh" | norm)"
  if [ "$code_ps" != "$code_sh" ]; then echo "  exit code differs: ps=$code_ps sh=$code_sh"; ok=0; fi
  if [ "$out_ps" != "$out_sh" ]; then
    echo "  output differs (< ps, > sh):"
    diff <(printf '%s\n' "$out_ps") <(printf '%s\n' "$out_sh") | sed 's/^/    /' | head -40; ok=0
  fi
  if ! diff <(manifest "$P_PS") <(manifest "$P_SH") > "$WORK/tree.diff"; then
    echo "  files differ (< ps, > sh):"; sed 's/^/    /' "$WORK/tree.diff" | head -40; ok=0
  fi
  if [ "$ok" = 1 ]; then PASS=$((PASS + 1)); echo "ok    $label (exit $code_sh)"
  else FAIL=$((FAIL + 1)); echo "FAIL  $label"; printf '%s\n' "$out_sh" | sed 's/^/    sh: /' | head -10; fi
}

# ---------------------------------------------------------------- scenario 1: normal lifecycle
echo; echo "scenario 1: lifecycle"
P_PS="$WORK/ps/proj"; P_SH="$WORK/sh/proj"
make_project "$P_PS"; make_project "$P_SH"

step "check-anchors" check-anchors
step "check-anchors bad args" check-anchors --dir
step "check-anchors missing dir" check-anchors --dir does-not-exist
step "verify without config" verify
step "init-config C" init-config --preset C
step "init-config again (refused)" init-config --preset C
step "set invalid gemini model" set executor.model=gemini-4-hydrogen
step "set invalid effort" set planner.effort=extreme
step "set gemini role with claude model (refused)" set escalation.engine=gemini
step "set valid values" set escalation.engine=gemini escalation.model=flash verifier.model=pro claude.max_budget_usd=2
step "apply" apply
step "apply again (no change)" apply
step "verify" verify
step "status" status
step "check-anchors on patched tree" check-anchors
step "route executor to claude" set escalation.engine=claude escalation.model=claude-opus-5-5 executor.engine=claude executor.model=claude-sonnet-5-5 executor.effort=high
step "verify (config changed)" verify
step "apply executor on claude" apply
step "restore last apply" restore
step "restore --all" restore --all
step "restore with nothing left" restore
step "init-config B --force" init-config --preset B --force
step "apply preset B" apply
step "verify preset B" verify
step "apply --commit (nothing to change, commits the setup)" apply --commit
step "apply --commit (nothing to commit)" apply --commit
step "apply (committed: no setup line)" apply

# ---------------------------------------------------------------- scenario 2: GSD changed upstream
echo; echo "scenario 2: missing anchor"
P_PS="$WORK/ps2/proj"; P_SH="$WORK/sh2/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  sed -i 's/^## 5\. Handle Research$/## 5. Research Handling/' "$d/.agent/workflows/plan.md"
  rm -f "$d/.agents/agents/gsd-debugger.md"
done
step "check-anchors reports problems" check-anchors
step "init-config C" init-config --preset C
manifest "$P_SH" > "$WORK/before.txt"
step "apply refused" apply
if diff "$WORK/before.txt" <(manifest "$P_SH") > /dev/null; then PASS=$((PASS + 1)); echo "ok    refused apply left every file unchanged"
else FAIL=$((FAIL + 1)); echo "FAIL  refused apply changed files"; fi

# ---------------------------------------------------------------- scenario 3: profiles
echo; echo "scenario 3: profiles"
P_PS="$WORK/ps3/proj"; P_SH="$WORK/sh3/proj"
make_project "$P_PS"; make_project "$P_SH"
plan_file() {  # plan_file <n> <profile or empty>
  local fm="---
phase: 1
plan: $1
wave: 1"
  [ -n "$2" ] && fm="$fm
profile: $2"
  printf '%s\n---\n\n# Plan 1.%s\n' "$fm" "$1"
}
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1"
  printf '# Roadmap\n\n### Phase 1: Test\n' > "$d/.gsd/ROADMAP.md"
  plan_file 1 writing > "$d/.gsd/phases/1/1-PLAN.md"
  plan_file 2 "" > "$d/.gsd/phases/1/2-PLAN.md"
  plan_file 3 '"Bogus"' > "$d/.gsd/phases/1/3-PLAN.md"
  printf -- '---\nphase: 1\nplan: 1\nprofile: writing\n---\n# Summary\n' > "$d/.gsd/phases/1/1-SUMMARY.md"
  printf -- '---\nphase: 1\nplan: 2\n---\n# Summary\n' > "$d/.gsd/phases/1/2-SUMMARY.md"
done

# dry_step <label> <args>: claude-run with GSD_HYB_DRY_RUN=1 (prints the prompt, calls no model)
dry_step() { export GSD_HYB_DRY_RUN=1; step "$@"; unset GSD_HYB_DRY_RUN; }

step "init-config C" init-config --preset C
step "status with profile auto" status
dry_step "claude-run planner refused while auto" claude-run --role planner --phase 1
step "set unknown profile" set project.profiles=code,nope project.profile=code
step "set default outside the list" set project.profiles=code,writing project.profile=data
step "set invalid profile name" set project.profiles=Code project.profile=Code
step "set profiles" set project.profiles=code,writing project.profile=code
step "apply with profiles" apply
step "verify" verify
step "status" status
step "check-anchors (with new-project and new-milestone)" check-anchors
step "lint reports problems" lint-artifacts --phase 1
step "lint bad args" lint-artifacts
step "lint missing phase" lint-artifacts --phase 9
dry_step "claude-run planner prompt" claude-run --role planner --phase 1
step "route executor and verifier to claude" set executor.engine=claude executor.model=claude-sonnet-5-5 executor.effort=medium verifier.engine=claude verifier.model=claude-sonnet-5-5 verifier.effort=medium
dry_step "claude-run executor, plan profile writing" claude-run --role executor --phase 1 --plan .gsd/phases/1/1-PLAN.md
dry_step "claude-run executor, plan without profile" claude-run --role executor --phase 1 --plan .gsd/phases/1/2-PLAN.md
dry_step "claude-run executor, profile not allowed" claude-run --role executor --phase 1 --plan .gsd/phases/1/3-PLAN.md
dry_step "claude-run verifier refused (bad plan)" claude-run --role verifier --phase 1
for d in "$P_PS" "$P_SH"; do rm -f "$d/.gsd/phases/1/3-PLAN.md"; done
dry_step "claude-run verifier, mixed phase" claude-run --role verifier --phase 1
dry_step "claude-run escalation" claude-run --role escalation --phase 1
for d in "$P_PS" "$P_SH"; do
  printf -- '---\nprofile: custom-game\n---\n\n# Profile: custom-game\n\n## executor\n\nCustom rule.\n' > "$d/.agents/gsd-hyb/profiles/custom-game.md"
done
step "set custom profile" set project.profiles=code,writing,custom-game
step "apply keeps the custom profile" apply
step "lint" lint-artifacts --phase 1
for d in "$P_PS" "$P_SH"; do sed -i '/^project\.profile/d' "$d/.agents/gsd-hyb/config"; done
step "legacy config: status" status
step "legacy config: lint" lint-artifacts --phase 1
dry_step "legacy config: executor uses code" claude-run --role executor --phase 1 --plan .gsd/phases/1/2-PLAN.md

# ---------------------------------------------------------------- scenario 4: precheck, report, handoff
echo; echo "scenario 4: metrics"
P_PS="$WORK/ps4/proj"; P_SH="$WORK/sh4/proj"
make_project "$P_PS"; make_project "$P_SH"
USAGE_JSON="$WORK/usage.json"
printf '%s' '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","remaining_fraction":0.4123456789},{"id":"gemini-5h","remaining_fraction":0.95}]},{"name":"Claude","buckets":[{"id":"3p-weekly","remaining_fraction":1}]}]}}}' > "$USAGE_JSON"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/.gsd/checks" "$d/docs"
  cat > "$d/.gsd/ROADMAP.md" <<'RM'
# Roadmap

## Phases

### Phase 1: Foundations
**Profile:** code, writing

### Phase 2: Content
**Profile:** writing

### Phase 3. Polish
### Phase 4 - Release prep
**Profile:** code

### Phase 5: Launch
**Profile:** writing

---
RM
  cat > "$d/.gsd/phases/1/1-PLAN.md" <<'PL'
---
phase: 1
plan: 1
wave: 1
profile: code
---

# Plan 1.1

<task type="auto">
  <name>Inline command</name>
  <verify>git rev-parse --is-inside-work-tree</verify>
</task>

<task type="auto">
  <name>Fenced command that fails</name>
  <files>
    docs/guide.md
  </files>
  <verify>
    ```bash
    echo "line one"
    echo "to stderr" >&2
    printf 'quote " and backslash \\ and $HOME-free text\n'
    exit 3
    ```
  </verify>
</task>

<task type="auto">
  <name>Manual check</name>
  <verify>Manual: compare the colours by eye</verify>
</task>

<task type="checkpoint:human-verify">
  <name>Approve the art</name>
  <verify>open the image</verify>
</task>

<task type="auto">
  <name>No verify block</name>
</task>

<task type="auto">
  <name>Prose instead of a command</name>
  <verify>Checkthat the file looks right</verify>
</task>

<task type="auto">
  <name>Command with prose after it</name>
  <verify>python -m unittest -v (exit 0, output ends with OK)</verify>
</task>

<task type="auto">
  <name>Too slow</name>
  <verify>`sleep 20`</verify>
</task>
PL
  cat > "$d/.gsd/phases/1/2-PLAN.md" <<'PL'
---
phase: 1
plan: 2
wave: 1
profile: writing
---

<task type="auto"><name>Words</name><files>`./docs/notes.txt`</files><verify>wc -l < docs/notes.txt</verify></task>

<task type="auto">
  <name>Voice</name>
  <files>
    docs/guide.md
    docs/missing.md
  </files>
  <verify>rubric: the voice matches STYLE.md</verify>
</task>

<task type="auto">
  <name>Command, then judgements</name>
  <verify>
    echo "ran"

    Rubric: the voice matches STYLE.md: score >= 4/5
      on every page
    manual: compare with the mockup > 3 times
  </verify>
</task>
PL
  cat > "$d/docs/guide.md" <<'MD'
---
title: "# not a heading"
---
# Guide

### Skipped a level

See [notes](notes.txt), [the web](https://example.com), [top](#guide) and [missing](gone.md).
An image: ![alt](img/missing.png "title") and a root link [root](/docs/notes.txt).

```
# not a heading [x](nowhere.md)
```

## Back to two
This is Very Unique and, obviously, very unique.
MD
  printf 'one two  three\nfour\tfive\n' > "$d/docs/notes.txt"
  printf '# terms\nvery unique\n  Obviously  \n\n' > "$d/.gsd/checks/banned.txt"
  printf 'echo "phase $1 env $GSD_PHASE"\n' > "$d/.gsd/checks/a-ok.sh"
  printf 'import sys\nprint("checking phase", sys.argv[1])\nsys.exit(2)\n' > "$d/.gsd/checks/b-fail.py"
  printf 'not a check\n' > "$d/.gsd/checks/c-readme.md"
done

step "init-config C" init-config --preset C
step "set profiles and cost threshold" set project.profiles=code,writing project.profile=code report.phase_cost_usd=0.50
step "set invalid cost threshold" set report.phase_cost_usd=lots
step "apply (precheck and resume blocks)" apply
step "check-anchors" check-anchors
step "precheck bad args" precheck --phase
step "precheck missing phase" precheck --phase 7
step "precheck bad timeout" precheck --phase 1 --timeout 0
export GSD_HYB_USAGE_FILE="$(winpath "$USAGE_JSON")"
# Windows: taskkill writes to stderr when a child of the timed-out command has already ended. This
# stand-in does the real work and always writes there: precheck must go on.
mkdir -p "$WORK/shim"
printf '@"%%SystemRoot%%\\System32\\taskkill.exe" %%*\r\n@echo ERROR: a child process had already ended 1>&2\r\n' > "$WORK/shim/taskkill.cmd"
OLD_PATH="$PATH"; export PATH="$WORK/shim:$PATH"
step "precheck" precheck --phase 1 --timeout 3
export PATH="$OLD_PATH"
step "mark" mark --phase 1 --event start
step "mark bad event" mark --phase 1 --event Bad
# Claude's quota as `claude -p "/usage"` prints it (no model call)
CLAUDE_USAGE_TXT="$WORK/claude-usage.txt"
printf 'You are currently using your subscription to power your Claude Code usage\n\nCurrent session: 42%% used \302\267 2h 41m of 5h \302\267 resets Dec 16, 12am (Europe/Rome)\nCurrent week (all models): 22%% used \302\267 day 2 of 7\n' > "$CLAUDE_USAGE_TXT"
export GSD_HYB_CLAUDE_USAGE_FILE="$(winpath "$CLAUDE_USAGE_TXT")"
step "mark (Gemini and Claude)" mark --phase 1 --event both
export GSD_HYB_USAGE_FILE=none
step "mark (Claude only)" mark --phase 1 --event claude
export GSD_HYB_USAGE_FILE="$(winpath "$USAGE_JSON")" GSD_HYB_CLAUDE_USAGE_FILE=none
for d in "$P_PS" "$P_SH"; do
  for n in 2 3 4; do mkdir -p "$d/.gsd/phases/$n"; printf -- '---\nphase: %s\nplan: 1\nprofile: code\n---\n' "$n" > "$d/.gsd/phases/$n/1-PLAN.md"; done
  printf -- '---\nphase: 1\nplan: 3\ngap_closure: true\nprofile: code\n---\n' > "$d/.gsd/phases/1/3-PLAN.md"
  for n in 1 2 3 4; do printf -- '---\nphase: %s\nstatus: passed\nprofile: code\n---\n' "$n" > "$d/.gsd/phases/$n/VERIFICATION.md"; done
  printf -- '---\nphase: 4\nplan: 1\nprofile: code\n---\n' > "$d/.gsd/phases/4/1-SUMMARY.md"
  mkdir -p "$d/.gsd-hyb"
  printf '2026-12-10T10:00:00\tplanner\tclaude-opus-5-5\tmedium\tsubscription\t40s\t0.34\tok\n' > "$d/.gsd-hyb/claude-runs.log"
  printf '2026-12-11T10:00:00\tplanner\tclaude-opus-5-5\tmedium\tsubscription\t50s\t0.41\tok\t2\n' >> "$d/.gsd-hyb/claude-runs.log"
  printf '2026-12-11T11:00:00\tescalation\tclaude-opus-5-5\tmedium\tsubscription\t90s\t0.25\tok\t3\n' >> "$d/.gsd-hyb/claude-runs.log"
  printf '2026-12-11T12:00:00\tescalation\tclaude-opus-5-5\tmedium\tapi\t70s\t\terror\t4\n' >> "$d/.gsd-hyb/claude-runs.log"
  printf '2026-12-11T13:00:00\tdebugger\tclaude-opus-5-5\tmedium\tsubscription\t10s\t1.5\tok\t\n' >> "$d/.gsd-hyb/claude-runs.log"
  printf '2026-12-12T09:00:00\t2\tclaude-planner\t0.900000\t0.300000\n2026-12-12T10:00:00\t2\twave\t0.700000\t0.250000\n2026-12-12T11:00:00\t3\twave\t0.950000\t0.240000\n2026-12-12T12:00:00\t3\tclose\t0.900000\t0.150000\n' >> "$d/.gsd-hyb/usage.log"
  # newer lines: Claude's quota too, one snapshot without Gemini
  printf '2026-12-12T13:00:00\t4\tclaude-planner\t0.880000\t0.140000\t0.700000\t0.900000\n2026-12-12T14:00:00\t4\twave\t-\t-\t0.550000\t0.870000\n2026-12-12T15:00:00\t4\tclose\t0.800000\t0.120000\t0.500000\t0.860000\n' >> "$d/.gsd-hyb/usage.log"
done
step "report with advice" report
step "report one phase" report --phase 3
step "report missing phase" report --phase 9
for d in "$P_PS" "$P_SH"; do
  for n in 3 4; do printf -- '---\nphase: %s\nplan: 2\ngap_closure: true\nprofile: code\n---\n' "$n" > "$d/.gsd/phases/$n/2-PLAN.md"; done
  printf -- '---\nphase: 4\nstatus: gaps_found\nprofile: code\n---\n' > "$d/.gsd/phases/4/VERIFICATION.md"
done
step "report after gap closures" report
step "handoff" handoff
for d in "$P_PS" "$P_SH"; do mkdir -p "$d/.gsd/phases/5"; printf -- '---\nphase: 5\nplan: 1\nprofile: writing\n---\n' > "$d/.gsd/phases/5/1-PLAN.md"; printf -- '---\nphase: 5\nstatus: passed\n---\n' > "$d/.gsd/phases/5/VERIFICATION.md"; done
step "handoff at the end of the roadmap" handoff
export GSD_HYB_USAGE_FILE=none
step "mark without quota" mark --phase 5

# ---------------------------------------------------------------- scenario 5: quality levels, plan-check
echo; echo "scenario 5: levels and plan-check"
P_PS="$WORK/ps5/proj"; P_SH="$WORK/sh5/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/.gsd/phases/2"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Core\n**Profile:** code\n\n### Phase 2: Docs\n**Profile:** writing\n' > "$d/.gsd/ROADMAP.md"
  cat > "$d/.gsd/phases/1/1-PLAN.md" <<'PL'
---
phase: 1
plan: 1
wave: 1
profile: code
---

<task type="auto">
  <name>Good task</name>
  <files>src/a.py</files>
  <verify>git status --short</verify>
  <done>clean tree</done>
</task>

<task type="auto">
  <name>Prose after the command</name>
  <files>src/b.py</files>
  <verify>python -m unittest -v (exit 0, output ends with OK)</verify>
  <done>tests pass</done>
</task>

<task type="auto">
  <name>Prose only</name>
  <files>src/c.py</files>
  <verify>Checkthat it works</verify>
</task>
PL
  cat > "$d/.gsd/phases/1/2-PLAN.md" <<'PL'
---
phase: 1
plan: 2
wave: 1
profile: writing
---

<task type="auto">
  <name>Same file as plan 1</name>
  <files>
    src/a.py
    docs/a.md
  </files>
  <done>done</done>
</task>

<task type="checkpoint:human-verify">
  <name>Look at it</name>
</task>
PL
  printf -- '---\nphase: 1\nplan: 3\nprofile: code\n---\n\n# no tasks\n' > "$d/.gsd/phases/1/3-PLAN.md"
  printf -- '---\nphase: 1\nplan: 4\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Old</name><files>src/a.py</files></task>\n' > "$d/.gsd/phases/1/4-PLAN.md"
  printf -- '---\nphase: 1\nplan: 4\nprofile: code\n---\n' > "$d/.gsd/phases/1/4-SUMMARY.md"
  {
    printf -- '---\nphase: 1\nplan: 5\nwave: 2\nprofile: nosuch\n---\n'
    for n in 1 2 3 4; do printf '<task type="auto"><name>T%s</name><files>src/a.py</files><verify>./scripts/check.sh %s</verify><done>ok</done></task>\n' "$n" "$n"; done
  } > "$d/.gsd/phases/1/5-PLAN.md"
  cat > "$d/.gsd/phases/2/1-PLAN.md" <<'PL'
---
phase: 2
plan: 1
wave: 1
profile: writing
---
<task type="auto">
  <name>Guide</name>
  <files>docs/guide.md</files>
  <verify>rubric: the voice matches STYLE.md</verify>
  <done>guide written</done>
</task>
<task type="auto">
  <name>Length</name>
  <files>docs/guide.md</files>
  <verify>
    ```bash
    wc -w docs/guide.md
    ```
  </verify>
  <done>500-800 words</done>
</task>
<task type="auto">
  <name>Command, then judgements</name>
  <files>docs/guide.md</files>
  <verify>
    wc -w docs/guide.md
    rubric: the voice matches STYLE.md: score >= 4/5
    manual: compare with the mockup
  </verify>
  <done>read</done>
</task>
PL
  cat > "$d/.gsd/phases/2/2-PLAN.md" <<'PL'
---
phase: 2
plan: 2
wave: 1
profile: writing
---
<task type="auto">
  <name>Command after a judgement</name>
  <files>docs/other.md</files>
  <verify>
    manual: read it
    wc -w docs/other.md
  </verify>
  <done>read</done>
</task>
PL
done

step "init-config bad level" init-config --preset C --level best
step "init-config C economy" init-config --preset C --level economy
step "status economy" status
step "set bad level" set quality.level=best
step "set bad plan_check" set plan_check=maybe plan_check.retries=2
step "set level balanced, keep one value" set quality.level=balanced planner.effort=high
step "set a level value by hand (custom)" set escalation.model=claude-sonnet-5-5
step "set level quality" set quality.level=quality
step "set engine under a level" set planner.engine=gemini
step "set profiles" set project.profiles=code,writing project.profile=code
step "apply (plan-check block)" apply
step "plan-check bad args" plan-check
step "plan-check missing phase" plan-check --phase 9
step "plan-check phase 1 (retry allowed)" plan-check --phase 1
step "plan-check phase 1 again (no retries left)" plan-check --phase 1
step "plan-check phase 2" plan-check --phase 2
step "set optional roles" set acceptance=on reviewer=writing
step "set bad reviewer" set reviewer=Bad
step "set bad acceptance model" set acceptance.model=gpt-5
step "apply (acceptance and review blocks)" apply
step "status with optional roles" status
dry_step "claude-run acceptance (dry run)" claude-run --role acceptance --phase 2
dry_step "claude-run reviewer (dry run)" claude-run --role reviewer --phase 2
step "set reviewer data" set reviewer=data
dry_step "claude-run reviewer skipped" claude-run --role reviewer --phase 2
step "claude-run reviewer without phase" claude-run --role reviewer
step "set optional roles off" set acceptance=off reviewer=off
step "claude-run acceptance when off" claude-run --role acceptance --phase 2
step "set plan_check off" set plan_check=off
step "apply (plan-check and optional blocks removed)" apply
step "init-config A custom --force" init-config --preset A --level custom --force
step "status custom" status

# ---------------------------------------------------------------- scenario 6: artist and assets
echo; echo "scenario 6: artist and assets"
P_PS="$WORK/ps6/proj"; P_SH="$WORK/sh6/proj"
make_project "$P_PS"; make_project "$P_SH"
HAVE_PIL=0; python -c "import PIL" 2>/dev/null && HAVE_PIL=1
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/gen"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Hero\n**Profile:** design\n' > "$d/.gsd/ROADMAP.md"
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: design\nagent: artist\n---\n<task type="auto"><name>Hero sheet</name><files>assets/hero/sheet.png</files><verify>python .agents/gsd-hyb/tools/asset.py check ASSETS.md .</verify><done>sheet placed</done></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  printf -- '---\nphase: 1\nplan: 2\nwave: 1\nprofile: design\nagent: painter\n---\n<task type="auto"><name>Other</name><files>assets/x.png</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/2-PLAN.md"
  cat > "$d/ASSETS.md" <<'AS'
# Assets

| Id | Path | Size | Format | Status | Reference |
|---|---|---|---|---|---|
| sheet | `assets/hero/sheet.png` | 256x256 | png | draft | |
| icon | assets/hero/icon.webp | 64x32 | webp | ready | sheet |
| wrong | assets/hero/sheet.png | 128x128 | jpg | draft | |
| missing | assets/hero/run.png | 256x256 | png | draft | |
| later | assets/hero/jump.png | 256x256 | png | planned | |
AS
  # a 300x200 test image written with the standard library (PNG, RGB)
  python - "$d/gen/raw.png" <<'PY'
import struct, sys, zlib
w, h = 300, 200
raw = b"".join(b"\x00" + b"".join(bytes([(x * 255) // w, (y * 255) // h, 90]) for x in range(w)) for y in range(h))
def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
PY
done

step "init-config C" init-config --preset C
step "set design profile" set project.profiles=code,design project.profile=design
step "set artist on a claude engine (refused)" set artist=on artist.engine=claude
step "set bad artist model" set artist=on artist.model=claude-opus-5-5
step "set artist on" set artist=on
step "apply (artist agent and routing block)" apply
step "status with the artist" status
dry_step "planner prompt with the image agent" claude-run --role planner --phase 1
step "plan-check (unknown agent)" plan-check --phase 1
step "asset bad args" asset --from gen/raw.png
step "asset missing source" asset --from gen/none.png --to assets/x.png
if [ "$HAVE_PIL" = 1 ]; then
  step "asset cover" asset --from gen/raw.png --to assets/hero/sheet.png --size 256x256
  step "asset contain webp" asset --from gen/raw.png --to assets/hero/icon.webp --size 64x32 --fit contain
  step "asset bad size" asset --from gen/raw.png --to assets/hero/b.png --size big
else echo "skip  asset steps (no Pillow)"; fi
step "precheck with the assets check" precheck --phase 1 --timeout 5
step "set artist off" set artist=off
step "apply (artist removed)" apply
step "plan-check (artist off)" plan-check --phase 1

# ---------------------------------------------------------------- scenario 7: code tools
echo; echo "scenario 7: code tools (lint, typecheck, test, format)"
P_PS="$WORK/ps7/proj"; P_SH="$WORK/sh7/proj"
make_project "$P_PS"; make_project "$P_SH"
gitc() { git -c user.name=parity -c user.email=parity@example.invalid "$@"; }
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/src" "$d/tools"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Core\n**Profile:** code\n' > "$d/.gsd/ROADMAP.md"
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Core</name><files>src/a.py\nsrc/c.py</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  # detection reads these files only: pytest, ruff and ruff format are never run here
  printf '[tool.ruff]\nline-length = 100\n\n[tool.ruff.format]\n\n[tool.pytest.ini_options]\n' > "$d/pyproject.toml"
  printf 'def a():\n    return 1\n\nimport os\n' > "$d/src/a.py"
  printf 'def b():\n    return 2\n' > "$d/src/b.py"
  printf 'X = 1\n' > "$d/src/old.py"
  # fake tools: the linter prints tools/lint.out (failing when it is not empty), the formatter
  # drops trailing spaces
  printf 'cat tools/lint.out\n[ ! -s tools/lint.out ]\n' > "$d/tools/fakelint.sh"
  printf 'echo "3 passed"\n' > "$d/tools/faketest.sh"
  printf 'for f in "$@"; do awk '"'"'{ sub(/[ ]+$/, ""); print }'"'"' "$f" > "$f.tmp" && mv "$f.tmp" "$f"; done\n' > "$d/tools/fakefmt.sh"
  printf 'src/a.py:4:1: F401 `os` imported but unused\nsrc/old.py:1:101: E501 Line too long (124 > 100)\nsrc/b.py:2:5: E111 old problem\nFound 3 errors.\n' > "$d/tools/lint.out"
  (cd "$d" && git add -A && gitc commit -qm "chore: project")
done

step "init-config C (code tools auto)" init-config --preset C
step "set code profile" set project.profiles=code project.profile=code
step "tools (detected from pyproject.toml)" tools
# a gsd-hyb 1.1 config has no code.* and deps.* keys: no code tools or dependency checks anywhere
for d in "$P_PS" "$P_SH"; do sed -i '/^code\./d; /^deps\./d' "$d/.agents/gsd-hyb/config"; done
step "tools (1.1 config)" tools
step "lint (1.1 config)" lint
step "plan-check (1.1 config: no baseline)" plan-check --phase 1
step "precheck (1.1 config: no code tools)" precheck --phase 1 --timeout 20
step "set code.lint=on (refused)" set code.lint=on
step "set the fake tools" set "code.lint=bash tools/fakelint.sh" "code.test=bash tools/faketest.sh" code.typecheck=off "code.format=bash tools/fakefmt.sh"
step "tools (set by hand)" tools
step "lint bad phase" lint --phase x
step "precheck without a baseline" precheck --phase 1 --timeout 20
for d in "$P_PS" "$P_SH"; do rm -f "$d/.gsd/phases/1/PLAN-CHECK.md"; done
step "plan-check writes the baseline" plan-check --phase 1
# the executor's work: moves an old problem, adds two new ones (one in an untracked file) and two
# rule suppressions
for d in "$P_PS" "$P_SH"; do
  printf 'def a():\n    return 1\n\n\nimport os  # noqa: E402\n\ndef a2():\n    x = 1  \n    return 2\n' > "$d/src/a.py"
  (cd "$d" && git add src/a.py && gitc commit -qm "feat(phase-1): core")
  printf 'import y  # type: ignore\nif y == None:\n    pass\n' > "$d/src/c.py"
  printf 'src/a.py:5:1: F401 `os` imported but unused\nsrc/a.py:8:5: F841 Local variable `x` is assigned to but never used\nsrc/c.py:2:6: E711 Comparison to `None` should be `cond is None`\nsrc/old.py:1:101: E501 Line too long (124 > 100)\nsrc/b.py:2:5: E111 old problem\nFound 5 errors.\n' > "$d/tools/lint.out"
done
step "lint --phase 1 src/a.py (new problems only)" lint --phase 1 src/a.py
step "lint src/b.py (no phase: every problem)" lint src/b.py
step "lint --phase 1 (changed files)" lint --phase 1
step "precheck with the baseline" precheck --phase 1 --timeout 20
for d in "$P_PS" "$P_SH"; do (cd "$d" && git add src/c.py && gitc commit -qm "feat(phase-1): c"); done
step "lint-artifacts (formatter commits)" lint-artifacts --phase 1
step "lint-artifacts (nothing left to format)" lint-artifacts --phase 1
step "plan-check keeps the baseline" plan-check --phase 1
step "set code.format=off" set code.format=off
step "lint-artifacts (format off)" lint-artifacts --phase 1
# the linter also walks gsd-hyb's own files (installed by apply): those problems are not the project's
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.agents/gsd-hyb/tools"; printf 'X = 1\n' > "$d/.agents/gsd-hyb/tools/codetools.py"; printf 'Y = 1\n' > "$d/.agents/gsd-hyb/tools/asset.py"
  printf '.agents\\gsd-hyb\\tools\\codetools.py:12:5: E501 Line too long (110 > 100)\n.agents/gsd-hyb/tools/asset.py:3:1: F401 unused\nFound 2 errors.\n' > "$d/tools/lint.out"
done
step "lint --phase 1 (problems only in gsd-hyb files)" lint --phase 1
step "lint src/b.py (problems only in gsd-hyb files)" lint src/b.py
step "precheck (problems only in gsd-hyb files)" precheck --phase 1 --timeout 20
# a new phase whose baseline finds problems only in gsd-hyb files: plan-check wants a plan that
# excludes GSD's folders in the linter's config, and passes once one names all four
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/2"
  printf -- '---\nphase: 2\nplan: 1\nwave: 1\nprofile: code\n---\n<task type="auto"><name>More</name><files>src/b.py</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/2/1-PLAN.md"
done
step "plan-check (linter reaches gsd-hyb files: error)" plan-check --phase 2
for d in "$P_PS" "$P_SH"; do
  printf '<task type="auto"><name>Lint scope</name><files>pyproject.toml</files><action>extend-exclude = [".agent", ".agents", ".gemini", ".gsd"]</action><verify>true</verify><done>ok</done></task>\n' >> "$d/.gsd/phases/2/1-PLAN.md"
done
step "plan-check (a plan excludes the four folders)" plan-check --phase 2
# detection in other ecosystems (config files only; nothing runs)
step "set the code tools back to auto" set code.lint=auto code.typecheck=auto code.test=auto code.format=auto
for d in "$P_PS" "$P_SH"; do rm -f "$d/pyproject.toml"; done
eco_step() {  # eco_step <label> <files to create...>: create them, show the detected tools, remove them
  local label="$1" d f; shift
  for d in "$P_PS" "$P_SH"; do for f in "$@"; do mkdir -p "$(dirname "$d/$f")"; printf '%s\n' "${ECO_TEXT:-}" > "$d/$f"; done; done
  step "tools ($label)" tools
  for d in "$P_PS" "$P_SH"; do for f in "$@"; do rm -rf "${d:?}/${f%%/*}"; done; done
}
ECO_TEXT="<plugin>maven-checkstyle-plugin</plugin>" eco_step "Maven" pom.xml mvnw
ECO_TEXT='plugins { id("io.gitlab.arturbosch.detekt") }' eco_step "Gradle" build.gradle.kts gradlew
eco_step ".NET" App.sln .editorconfig
ECO_TEXT='{"scripts":{"test":"phpunit"}}' eco_step "PHP" composer.json phpstan.neon .php-cs-fixer.dist.php
eco_step "Ruby" Gemfile .rspec .rubocop.yml
eco_step "CMake" CMakeLists.txt .clang-format .clang-tidy
ECO_TEXT='dependencies:
  flutter:
    sdk: flutter' eco_step "Flutter" pubspec.yaml
eco_step "SwiftPM" Package.swift .swiftlint.yml .swiftformat
eco_step "Elixir" mix.exs .credo.exs .formatter.exs
eco_step "Go" go.mod
eco_step "nothing detected" notes.txt

# ---------------------------------------------------------------- scenario 8: dependencies
echo; echo "scenario 8: dependencies (deps:, RESEARCH.md table, manifest guard)"
P_PS="$WORK/ps8/proj"; P_SH="$WORK/sh8/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/src"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Api\n**Profile:** code\n' > "$d/.gsd/ROADMAP.md"
  printf '{\n  "name": "app",\n  "dependencies": {\n    "express": "4.19.2"\n  }\n}\n' > "$d/package.json"
  printf 'console.log(1)\n' > "$d/src/a.js"
  # plan 1 declares the new packages; plan 2 also does, in wave 2; plan 3 changes a manifest without deps:
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: code\ndeps: [zod@3.23.8, "lodash", dayjs]\n---\n<task type="auto"><name>Install</name><files>package.json</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  printf -- '---\nphase: 1\nplan: 2\nwave: 2\nprofile: code\ndeps:\n  - left-pad\n  - express\n---\n<task type="auto"><name>Use</name><files>src/a.js</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/2-PLAN.md"
  printf -- '---\nphase: 1\nplan: 3\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Py</name><files>requirements.txt</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/3-PLAN.md"
  printf '# Research\n\n## Dependencies Identified\n\n| Ecosystem | Package | Version | Purpose | Dev | Rejected alternative |\n|---|---|---|---|---|---|\n| npm | `zod` | 3.23.8 | validation | no | no library: about 80 lines |\n| npm | dayjs | 1.11.13 | dates | no | moment (in maintenance) |\n| npm | vitest | 2.1.8 | tests | yes | jest |\n\n## Risks\n\n| Package | Risk |\n|---|---|\n| lodash | size |\n' > "$d/.gsd/phases/1/RESEARCH.md"
  (cd "$d" && git add -A && gitc commit -qm "chore: project")
done
step "init-config C (deps.check=on)" init-config --preset C
step "set code profile, code tools off" set project.profiles=code project.profile=code code.lint=off code.typecheck=off code.test=off code.format=off deps.registry=off
step "set deps.check=maybe (refused)" set deps.check=maybe
step "plan-check (deps: errors)" plan-check --phase 1
# the planner fixes the plans: deps: only in plan 1, lodash researched, no manifest in plan 3
for d in "$P_PS" "$P_SH"; do
  printf -- '---\nphase: 1\nplan: 2\nwave: 2\nprofile: code\n---\n<task type="auto"><name>Use</name><files>src/a.js</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/2-PLAN.md"
  printf -- '---\nphase: 1\nplan: 3\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Py</name><files>src/b.js</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/3-PLAN.md"
  sed -i 's/^| npm | dayjs |/| npm | lodash | 4.17.21 | utilities | no | no library |\n| npm | dayjs |/' "$d/.gsd/phases/1/RESEARCH.md"
done
step "plan-check (passes, writes the baseline)" plan-check --phase 1
# the executor installs the declared packages, plus chalk and a Python package nobody declared
for d in "$P_PS" "$P_SH"; do
  printf '{\n  "name": "app",\n  "dependencies": {\n    "express": "4.19.2",\n    "zod": "3.23.8",\n    "lodash": "4.17.21",\n    "chalk": "5.3.0"\n  }\n}\n' > "$d/package.json"
  (cd "$d" && git add package.json && gitc commit -qm "feat(phase-1): install")
  printf 'rich==13.7.1\n' > "$d/requirements.txt"
done
step "lint --phase 1 (undeclared packages)" lint --phase 1
step "lint without a phase (no dependency guard)" lint
step "lint-artifacts (undeclared packages)" lint-artifacts --phase 1
step "precheck (Dependencies FAIL)" precheck --phase 1 --timeout 20
# chalk only in deps: (no research, no answer): not approved
for d in "$P_PS" "$P_SH"; do
  sed -i 's/^deps: \[zod@3.23.8, "lodash", dayjs\]$/deps: [zod@3.23.8, "lodash", dayjs, chalk]/' "$d/.gsd/phases/1/1-PLAN.md"
  rm -f "$d/requirements.txt"
done
step "lint --phase 1 (chalk self-declared)" lint --phase 1
# the user approves chalk at a checkpoint (the answer names it)
for d in "$P_PS" "$P_SH"; do
  printf -- '---\nphase: 1\nplan: 1\nstatus: answered\ntype: decision\n---\n\n## CHECKPOINT REACHED\n\nOptions: chalk 5.3.0, kleur, or no library.\n\n## Answer\n\napproved: chalk 5.3.0\n' > "$d/.gsd/phases/1/1-CHECKPOINT.md"
done
step "lint --phase 1 (chalk approved at a checkpoint)" lint --phase 1
# the answer is the option's label, as an executor writes it
for d in "$P_PS" "$P_SH"; do sed -i 's/^approved: chalk 5.3.0$/approved: approve-chalk/' "$d/.gsd/phases/1/1-CHECKPOINT.md"; done
step "lint --phase 1 (chalk approved by its option label)" lint --phase 1
for d in "$P_PS" "$P_SH"; do sed -i 's/^approved: approve-chalk$/approved: chalk 5.3.0/' "$d/.gsd/phases/1/1-CHECKPOINT.md"; done
step "precheck (Dependencies PASS, dayjs not installed)" precheck --phase 1 --timeout 20
# kleur: in deps: and named in the checkpoint's options, but the answer chose chalk
for d in "$P_PS" "$P_SH"; do
  sed -i 's/, chalk\]$/, chalk, kleur]/' "$d/.gsd/phases/1/1-PLAN.md"
  printf '{\n  "name": "app",\n  "dependencies": {\n    "express": "4.19.2",\n    "zod": "3.23.8",\n    "lodash": "4.17.21",\n    "chalk": "5.3.0",\n    "kleur": "4.1.5"\n  }\n}\n' > "$d/package.json"
done
step "lint --phase 1 (kleur only in the options)" lint --phase 1
# a dev tool of the Dependencies table, outside deps:
for d in "$P_PS" "$P_SH"; do
  sed -i 's/, chalk, kleur\]$/, chalk]/' "$d/.gsd/phases/1/1-PLAN.md"
  printf '{\n  "name": "app",\n  "dependencies": {\n    "express": "4.19.2",\n    "zod": "3.23.8",\n    "lodash": "4.17.21",\n    "chalk": "5.3.0"\n  },\n  "devDependencies": {\n    "vitest": "2.1.8"\n  }\n}\n' > "$d/package.json"
done
step "lint --phase 1 (dev tool, deps.auto=off)" lint --phase 1
step "set deps.auto=always (refused)" set deps.auto=always
step "set deps.auto=dev" set deps.auto=dev
step "lint --phase 1 (dev tool, deps.auto=dev)" lint --phase 1
step "precheck (dev tool taken without a checkpoint)" precheck --phase 1 --timeout 20
step "set deps.check=off" set deps.check=off
step "lint --phase 1 (deps off)" lint --phase 1

# ---------------------------------------------------------------- scenario 9: checkpoints
echo; echo "scenario 9: checkpoints (record, answer, resume, precheck)"
P_PS="$WORK/ps9/proj"; P_SH="$WORK/sh9/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Api\n**Profile:** code\n' > "$d/.gsd/ROADMAP.md"
  for n in 1 2; do
    printf -- '---\nphase: 1\nplan: %s\nwave: 1\nprofile: code\n---\n<task type="auto"><name>T%s</name><files>src/%s.js</files><verify>true</verify><done>ok</done></task>\n' "$n" "$n" "$n" > "$d/.gsd/phases/1/$n-PLAN.md"
  done
  (cd "$d" && git add -A && gitc commit -qm "chore: plans")
done
step "init-config C" init-config --preset C
step "set code profile, executor on claude" set project.profiles=code project.profile=code executor.engine=claude executor.model=claude-sonnet-5-5 executor.effort=medium
step "checkpoint bad args" checkpoint
step "checkpoint --plan without --answer" checkpoint --phase 1 --plan 2
step "checkpoint: none yet" checkpoint --phase 1
step "checkpoint answer without a checkpoint" checkpoint --phase 1 --plan 2 --answer "use chalk"
# plan 2 stopped in a worktree: its task commit is on branch wt, its checkpoint file has CRLF endings
for d in "$P_PS" "$P_SH"; do
  (cd "$d" && git checkout -q -b wt && mkdir -p src && printf 'x\n' > src/2.js && git add src/2.js && gitc commit -qm "feat(phase-1): task 1" && git checkout -q -)
  c="$(git -C "$d" rev-parse --short wt)"
  printf -- '---\r\nphase: 1\r\nplan: 2\r\nstatus: open\r\ntype: decision\r\ncommit: %s\r\n---\r\n\r\n## CHECKPOINT REACHED\r\n\r\n**Type:** decision\r\nNeeds chalk (not in deps:). Options: chalk 5.3.0, or no library (about 20 lines).\r\n' "$c" > "$d/.gsd/phases/1/2-CHECKPOINT.md"
done
step "checkpoint: one open" checkpoint --phase 1
dry_step "claude-run executor refused (open checkpoint)" claude-run --role executor --phase 1 --plan .gsd/phases/1/2-PLAN.md
step "checkpoint answer refused (commits on branch wt)" checkpoint --phase 1 --plan .gsd/phases/1/2-PLAN.md --answer "use chalk"
for d in "$P_PS" "$P_SH"; do (cd "$d" && git merge -q --no-edit wt); done
step "checkpoint answer" checkpoint --phase 1 --plan 2 --answer "use chalk 5.3.0 and add it to deps:"
step "checkpoint answer again (replaces it)" checkpoint --phase 1 --plan 2 --answer "no library: write the 20 lines"
step "checkpoint: one answered" checkpoint --phase 1
dry_step "claude-run executor continuation prompt" claude-run --role executor --phase 1 --plan .gsd/phases/1/2-PLAN.md
dry_step "claude-run executor, plan without checkpoint" claude-run --role executor --phase 1 --plan .gsd/phases/1/1-PLAN.md
step "precheck (checkpoint not resolved)" precheck --phase 1 --timeout 20
step "lint-artifacts (checkpoint note)" lint-artifacts --phase 1
# the next: line: no unresolved checkpoint, the lowest wave with plans left, the done ones skipped
for d in "$P_PS" "$P_SH"; do
  mv "$d/.gsd/phases/1/2-CHECKPOINT.md" "$d/cp.keep"
  printf -- '---\nphase: 1\nplan: 1\nprofile: code\n---\n# Summary\n' > "$d/.gsd/phases/1/1-SUMMARY.md"
  for n in 4 10; do printf -- '---\nphase: 1\nplan: %s\nwave: 08\nprofile: code\n---\n' "$n" > "$d/.gsd/phases/1/$n-PLAN.md"; done
done
step "lint-artifacts (next wave: one plan)" lint-artifacts --phase 1
for d in "$P_PS" "$P_SH"; do cp "$d/.gsd/phases/1/1-SUMMARY.md" "$d/.gsd/phases/1/2-SUMMARY.md"; done
step "lint-artifacts (next wave: two plans)" lint-artifacts --phase 1
for d in "$P_PS" "$P_SH"; do (cd "$d/.gsd/phases/1" && rm -f 4-PLAN.md 10-PLAN.md); done
step "lint-artifacts (every plan done: verify next)" lint-artifacts --phase 1
# optional roles that are on and have not run: the next line, precheck and cleanup name them
step "set acceptance and reviewer on" set acceptance=on reviewer=code
step "lint-artifacts (roles, then the verifier)" lint-artifacts --phase 1
step "precheck (roles that did not run)" precheck --phase 1 --timeout 20
for d in "$P_PS" "$P_SH"; do
  touch -d "2026-12-13 10:00:00" "$d/.gsd/phases/1/ACCEPTANCE.md"
  printf -- '---\nphase: 1\nprofile: code\nstatus: gaps_found\n---\n' > "$d/.gsd/phases/1/VERIFICATION.md"; touch -d "2026-12-13 11:00:00" "$d/.gsd/phases/1/VERIFICATION.md"
done
step "cleanup (the reviewer did not run)" cleanup
step "lint-artifacts (after a gap closure: both roles again)" lint-artifacts --phase 1
for d in "$P_PS" "$P_SH"; do
  for f in ACCEPTANCE REVIEW; do printf 'x\n' > "$d/.gsd/phases/1/$f.md"; touch -d "2026-12-13 12:00:00" "$d/.gsd/phases/1/$f.md"; done
done
step "set verifier on claude" set verifier.engine=claude verifier.model=claude-sonnet-5-5 verifier.effort=medium
step "lint-artifacts (roles done: the claude verifier)" lint-artifacts --phase 1
for d in "$P_PS" "$P_SH"; do (cd "$d/.gsd/phases/1" && rm -f ACCEPTANCE.md REVIEW.md && sed -i 's/gaps_found/passed/' VERIFICATION.md); done
step "set reviewer=writing (no plan for it)" set reviewer=writing
step "lint-artifacts (verified: no next line)" lint-artifacts --phase 1
step "cleanup (acceptance did not run)" cleanup
for d in "$P_PS" "$P_SH"; do rm -f "$d/.gsd/phases/1/VERIFICATION.md"; done
step "set the roles off, verifier on gemini" set acceptance=off reviewer=off verifier.engine=gemini verifier.model=flash
for d in "$P_PS" "$P_SH"; do (cd "$d/.gsd/phases/1" && rm -f 1-SUMMARY.md 2-SUMMARY.md && mv "$d/cp.keep" 2-CHECKPOINT.md); done
for d in "$P_PS" "$P_SH"; do printf -- '---\nphase: 1\nplan: 2\nprofile: code\n---\n# Summary\n' > "$d/.gsd/phases/1/2-SUMMARY.md"; done
step "checkpoint: resolved by the summary" checkpoint --phase 1
step "checkpoint answer refused (resolved)" checkpoint --phase 1 --plan 2 --answer "late"
step "precheck (checkpoint resolved)" precheck --phase 1 --timeout 20
# a checkpoint file without frontmatter, with the executor on Gemini
for d in "$P_PS" "$P_SH"; do printf 'Blocked: STRIPE_KEY is not set.\n' > "$d/.gsd/phases/1/1-CHECKPOINT.md"; done
step "set executor on gemini" set executor.engine=gemini executor.model=flash
step "checkpoint: open, no frontmatter" checkpoint --phase 1
step "checkpoint answer (gemini resume line)" checkpoint --phase 1 --plan 1 --answer "done: the key is set"
# an artist plan stopped at a human-verify checkpoint: it resumes with gsd-hyb-artist, not gsd-executor
for d in "$P_PS" "$P_SH"; do
  printf -- '---\nphase: 1\nplan: 3\nwave: 2\nprofile: design\nagent: artist\n---\n<task type="checkpoint:human-verify"><name>Approve the references</name><files>ASSETS.md</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/3-PLAN.md"
  printf -- '---\nphase: 1\nplan: 3\nstatus: open\ntype: human-verify\ncommit: %s\n---\n\n## CHECKPOINT REACHED\n\nLook at assets/refs/style.png, then approve it or say what to change.\n' "$(git -C "$d" rev-parse --short HEAD)" > "$d/.gsd/phases/1/3-CHECKPOINT.md"
done
step "checkpoint answer (artist resume line)" checkpoint --phase 1 --plan 3 --answer "approved"
step "checkpoint: artist plan answered" checkpoint --phase 1

# ---------------------------------------------------------------- scenario 10: registries
echo; echo "scenario 10: deps-check (registries, OSV, GitHub, private packages)"
cat > "$WORK/registry.json" <<'JSON'
{
  "https://registry.npmjs.org/zod": {"body": {"dist-tags": {"latest": "3.23.8"}, "modified": "2026-10-01T00:00:00Z", "versions": {"3.22.0": {}, "3.23.8": {}}}},
  "https://registry.npmjs.org/chalk": {"body": {"dist-tags": {"latest": "5.3.0"}, "modified": "2026-09-01T00:00:00Z", "versions": {"4.1.2": {}, "5.3.0": {}}}},
  "https://registry.npmjs.org/request": {"body": {"dist-tags": {"latest": "2.88.2"}, "modified": "2024-01-01T00:00:00Z", "versions": {"2.88.2": {"deprecated": "request has been deprecated, see https://github.com/request/request/issues/3142"}}}},
  "https://registry.npmjs.org/lodash": {"body": {"dist-tags": {"latest": "4.17.21"}, "modified": "2026-01-01T00:00:00Z", "versions": {"4.17.15": {}, "4.17.21": {}}}},
  "https://registry.npmjs.org/dayjs": {"body": {"dist-tags": {"latest": "1.11.13"}, "modified": "2026-08-01T00:00:00Z", "versions": {"1.11.13": {}}}},
  "https://api.osv.dev/v1/querybatch": {"osv": {"npm:lodash@4.17.15": ["GHSA-p6mc-m468-83gw", "GHSA-29mw-wpgm-hmr9"], "PyPI:requests@2.32.4": []}},
  "https://pypi.org/pypi/requests/json": {"body": {"info": {"version": "2.32.4", "classifiers": ["Development Status :: 5 - Production/Stable"]}, "releases": {"2.32.0": [{"yanked": true, "yanked_reason": "conflict with CVE fix", "upload_time_iso_8601": "2024-05-20T00:00:00Z"}], "2.32.4": [{"yanked": false, "upload_time_iso_8601": "2026-06-09T00:00:00Z"}]}, "urls": [{"upload_time_iso_8601": "2026-06-09T00:00:00Z"}]}},
  "https://crates.io/api/v1/crates/serde": {"body": {"crate": {"max_stable_version": "1.0.230", "updated_at": "2026-12-01T00:00:00Z"}, "versions": [{"num": "1.0.230", "created_at": "2026-12-01T00:00:00Z", "yanked": false}, {"num": "1.0.200", "created_at": "2024-05-01T00:00:00Z", "yanked": false}]}},
  "https://proxy.golang.org/github.com/golang/protobuf/@latest": {"body": {"Version": "v1.5.4", "Time": "2024-03-06T00:00:00Z"}},
  "https://proxy.golang.org/github.com/golang/protobuf/@v/list": {"body": "v1.5.3\nv1.5.4\n"},
  "https://proxy.golang.org/github.com/golang/protobuf/@v/v1.5.4.mod": {"body": "// Deprecated: Use the \"google.golang.org/protobuf\" module instead.\nmodule github.com/golang/protobuf\n\ngo 1.17\n"},
  "https://proxy.golang.org/github.com/!burnt!sushi/toml/@latest": {"body": {"Version": "v1.4.0", "Time": "2026-06-01T00:00:00Z"}},
  "https://proxy.golang.org/github.com/!burnt!sushi/toml/@v/list": {"body": "v1.3.0\nv1.3.2\nv1.4.0\n"},
  "https://proxy.golang.org/github.com/!burnt!sushi/toml/@v/v1.4.0.mod": {"body": "module github.com/BurntSushi/toml\n\nretract (\n\t[v1.3.0, v1.3.2] // broken parser\n)\n"},
  "https://repo.packagist.org/p2/fzaninotto/faker.json": {"body": {"minified": "composer/2.0", "packages": {"fzaninotto/faker": [{"version": "v1.9.2", "time": "2020-12-11T09:56:16+00:00", "abandoned": true}, {"version": "v1.9.1", "time": "2019-12-12T00:00:00+00:00"}]}}},
  "https://rubygems.org/api/v1/versions/rails.json": {"body": [{"number": "8.1.0", "created_at": "2026-10-01T00:00:00Z", "prerelease": false}, {"number": "7.2.1", "created_at": "2024-08-22T00:00:00Z", "prerelease": false}]},
  "https://api.nuget.org/v3/registration5-gz-semver2/newtonsoft.json/index.json": {"body": {"items": [{"@id": "https://api.nuget.org/v3/registration5-gz-semver2/newtonsoft.json/page/1.json", "lower": "12.0.1", "upper": "13.0.4"}]}},
  "https://api.nuget.org/v3/registration5-gz-semver2/newtonsoft.json/page/1.json": {"body": {"items": [{"catalogEntry": {"version": "13.0.3", "listed": true, "published": "2023-03-08T00:00:00Z"}}, {"catalogEntry": {"version": "13.0.4", "listed": true, "published": "2026-09-16T00:00:00Z"}}]}},
  "https://repo1.maven.org/maven2/org/slf4j/slf4j-api/maven-metadata.xml": {"body": "<metadata><versioning><versions><version>2.0.13</version><version>2.0.20</version><version>2.1.0-alpha1</version></versions><lastUpdated>20260922101500</lastUpdated></versioning></metadata>"},
  "https://dl.google.com/android/maven2/androidx/core/core-ktx/maven-metadata.xml": {"body": "<metadata><versioning><versions><version>1.13.1</version><version>1.19.1</version></versions><lastUpdated>20261202000000</lastUpdated></versioning></metadata>"},
  "https://pub.dev/api/packages/pedantic": {"body": {"isDiscontinued": true, "replacedBy": "lints", "latest": {"version": "1.11.1", "published": "2021-06-17T00:00:00Z"}, "versions": [{"version": "1.11.1"}]}},
  "https://hex.pm/api/packages/jason": "offline",
  "https://api.github.com/repos/chalk/ansi-styles": {"body": {"archived": false, "pushed_at": "2026-10-01T00:00:00Z"}},
  "https://api.github.com/repos/chalk/ansi-styles/commits/main": {"body": {}},
  "https://api.github.com/repos/atom/atom": {"body": {"archived": true, "pushed_at": "2023-01-03T00:00:00Z"}},
  "https://api.github.com/repos/atom/atom/git/ref/tags/v1.60.0": {"body": {}}
}
JSON
P_PS="$WORK/ps10/proj"; P_SH="$WORK/sh10/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Api\n**Profile:** code\n' > "$d/.gsd/ROADMAP.md"
  printf '{\n  "name": "app",\n  "dependencies": {\n    "express": "4.19.2"\n  }\n}\n' > "$d/package.json"
  printf '@acme:registry=https://npm.acme.example/\n' > "$d/.npmrc"
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: code\ndeps: [zod, chalk, lodash]\n---\n<task type="auto"><name>Install</name><files>package.json</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  (cd "$d" && git add -A && gitc commit -qm "chore: project")
done
step "init-config C (deps.registry=on)" init-config --preset C
step "set code profile, code tools off" set project.profiles=code project.profile=code code.lint=off code.typecheck=off code.test=off code.format=off
step "set deps.registry=maybe (refused)" set deps.registry=maybe
step "deps-check bad args" deps-check
step "deps-check --package without a value" deps-check --package
step "deps-check --phase 1 (no RESEARCH.md)" deps-check --phase 1
for d in "$P_PS" "$P_SH"; do
  cat > "$d/.gsd/phases/1/RESEARCH.md" <<'MD'
# Research

## Dependencies Identified

| Ecosystem | Package | Version | Purpose | Dev | Rejected alternative |
|---|---|---|---|---|---|
| npm | `zod` | 3.23.8 | validation | no | no library |
| npm | [chalk](https://github.com/chalk/chalk) | 9.9.9 | colours | no | kleur |
| npm | left-padz | 1.0.0 | padding | no | no library |
| npm | request | 2.88.2 | http | no | fetch |
| npm | lodash | 4.17.15 | utilities | no | no library |
| npm | dayjs | ^1.11 | dates | no | moment |
| npm | @acme/ui | 1.0.0 | design system | no | - |
| npm | internal-tool | 1.0.0 | build | yes | - |
| npm | ansi-styles | github:chalk/ansi-styles#main | colours | no | - |
| npm | atom | https://github.com/atom/atom/releases/tag/v1.60.0 | editor | no | - |
| npm | mylib | git+https://gitlab.com/me/mylib.git#v1 | helper | no | - |
| PyPI | requests | 2.32.0 | http | no | httpx |
| PyPI | requests | 2.32.4 | http | no | httpx |
| crates.io | serde | 1.0.200 | json | no | - |
| Go | github.com/golang/protobuf | 1.5.4 | protobuf | no | - |
| Go | github.com/BurntSushi/toml | v1.3.2 | config | no | - |
| Composer | fzaninotto/faker | v1.9.2 | fixtures | yes | - |
| Ruby | rails | 7.2.1 | web | no | - |
| NuGet | Newtonsoft.Json | 13.0.3 | json | no | System.Text.Json |
| Maven | org.slf4j:slf4j-api | 2.0.13 | logging | no | - |
| Gradle | androidx.core:core-ktx | 1.13.1 | android | no | - |
| Maven | slf4j-simple | 2.0.13 | logging | no | - |
| Dart | pedantic | 1.11.1 | lints | yes | - |
| Elixir | jason | 1.4.4 | json | no | - |
| Swift | Alamofire | 5.9.0 | http | no | - |
| Conda | numpy | 2.1.0 | arrays | no | - |
MD
done
step "deps-check --phase 1 (errors, attempt 1: fix once)" deps-check --phase 1
step "deps-check --phase 1 again (attempt 2: stop)" deps-check --phase 1
step "plan-check (registry errors)" plan-check --phase 1
step "set deps.registry.skip" set "deps.registry.skip=internal-*,npm:request,atom/atom"
step "deps-check (skip list)" deps-check --phase 1
step "deps-check --package (errors)" deps-check --package "npm:zod@3.23.8,npm:left-padz@1.0.0,github:atom/atom#v1.60.0,pypi:requests==2.32.4,swift:Alamofire@5.9.0"
step "deps-check --package (ok)" deps-check --package "npm:zod@3.23.8"
step "deps-check --package (bad spec)" deps-check --package "zod"
# the project sends PyPI packages to its own index: never sent
for d in "$P_PS" "$P_SH"; do printf '[global]\nindex-url = https://pypi.acme.example/simple\n' > "$d/pip.conf"; done
step "deps-check (private PyPI index)" deps-check --phase 1
# the researcher fixes the table
for d in "$P_PS" "$P_SH"; do
  cat > "$d/.gsd/phases/1/RESEARCH.md" <<'MD'
# Research

## Dependencies Identified

| Ecosystem | Package | Version | Purpose | Dev | Rejected alternative |
|---|---|---|---|---|---|
| npm | zod | 3.23.8 | validation | no | no library |
| npm | chalk | 5.3.0 | colours | no | kleur |
| npm | lodash | 4.17.21 | utilities | no | no library |
MD
done
step "deps-check (passes)" deps-check --phase 1
step "plan-check (registry passes)" plan-check --phase 1
dry_step "claude-run researcher --mode fix prompt" claude-run --role researcher --phase 1 --mode fix
dry_step "claude-run researcher --mode bogus (refused)" claude-run --role researcher --phase 1 --mode bogus
step "set deps.registry=off" set deps.registry=off
step "deps-check (registry off)" deps-check --phase 1
step "deps-check --package (registry off)" deps-check --package "npm:zod@3.23.8"

# ---------------------------------------------------------------- scenario 11: reuse
echo; echo "scenario 11: reuse (index, <reuse>, copied code, long functions)"
P_PS="$WORK/ps11/proj"; P_SH="$WORK/sh11/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/src/api" "$d/pkg" "$d/lib" "$d/tests"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Users\n**Profile:** code\nAdmin and guest users in src/api.\n' > "$d/.gsd/ROADMAP.md"
  cat > "$d/src/api/users.ts" <<'TS'
import { z } from "zod";

/** Validates and normalizes a user payload. */
export function parseUser(raw: unknown): User {
  const data = schema.parse(raw);
  const name = data.name.trim();
  const email = data.email.toLowerCase();
  const age = Number(data.age);
  if (Number.isNaN(age)) throw new Error("age must be a number");
  const tags = (data.tags || []).map((t) => t.trim()).filter(Boolean);
  const createdAt = new Date(data.createdAt);
  const id = `${name}:${email}`.toLowerCase();
  return { id, name, email, age, tags, createdAt };
}

export const formatUser = (u: User): string => `${u.name} <${u.email}>`;
export interface User { name: string; email: string }
export class UserRepo {
  save(u: User) { return u; }
}
function helper() { return 1; }
TS
  printf 'def slugify(text, sep="-"):\n    """Turn text into a URL slug."""\n    return sep.join(text.lower().split())\n\n\ndef _private():\n    return 1\n\n\nclass Cache:\n    """Small LRU cache."""\n    def get(self, key):\n        return key\n' > "$d/src/util.py"
  printf 'package pkg\n\n// Store keeps items in memory.\ntype Store struct{}\n\n// Get returns an item.\nfunc (s *Store) Get(id string) (string, error) {\n\treturn id, nil\n}\n\nfunc helper() int { return 1 }\n' > "$d/pkg/store.go"
  printf '# Greets people.\nclass Greeter\n  def hello(name)\n    "hi #{name}"\n  end\n\n  private\n\n  def secret\n    1\n  end\nend\n' > "$d/lib/greeter.rb"
  printf 'def test_slug():\n    assert True\n' > "$d/tests/test_util.py"
  # plan 1: one reuse that exists, one misspelt, one in a missing file, one malformed, one in a file plan 2 creates
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Admin</name><files>src/api/admin.ts</files><reuse>\nsrc/api/users.ts::parseUser\nsrc/util.py::Cache.get, src/api/users.ts::parseUsr\nsrc/nope.ts::x\nparseUser\nsrc/api/guest.ts::parseGuest\n</reuse><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  printf -- '---\nphase: 1\nplan: 2\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Guest</name><files>src/api/guest.ts</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/2-PLAN.md"
  (cd "$d" && git add -A && gitc commit -qm "chore: project")
done
step "init-config C (code.reuse=on)" init-config --preset C
step "set code profile, code tools and registry off" set project.profiles=code project.profile=code code.lint=off code.typecheck=off code.test=off code.format=off deps.registry=off
step "set code.reuse=maybe (refused)" set code.reuse=maybe
step "index bad args" index --phase x
step "index (whole project)" index
step "index --phase 1 (src/api first)" index --phase 1
step "plan-check (reuse errors, writes the baseline)" plan-check --phase 1
for d in "$P_PS" "$P_SH"; do
  sed -i '/^src\/api\/users.ts::parseUsr$/d; s/, src\/api\/users.ts::parseUsr$//; /^src\/nope.ts::x$/d; /^parseUser$/d' "$d/.gsd/phases/1/1-PLAN.md"
done
step "plan-check (reuse ok)" plan-check --phase 1
dry_step "claude-run planner prompt (reuse)" claude-run --role planner --phase 1
# the executors: guest.ts copies parseUser's body; admin.ts repeats a block of its own and has a long function
for d in "$P_PS" "$P_SH"; do
  { printf 'export function parseGuest(raw: unknown) {\n'; sed -n '5,13p' "$d/src/api/users.ts"; printf '  return { id, name };\n}\n'; } > "$d/src/api/guest.ts"
  (cd "$d" && git add src/api/guest.ts && gitc commit -qm "feat(phase-1): guest")
  { for f in one two; do
      printf 'export function %sAdmin(raw: unknown) {\n  const a = raw as Record<string, string>;\n  const role = a.role.trim();\n  const level = Number(a.level);\n  const scope = a.scope.split(",");\n  const owner = a.owner.toLowerCase();\n  const team = a.team.toUpperCase();\n  const since = new Date(a.since);\n  const key = `${role}:${owner}`;\n  return { role, level, scope, owner, team, since, key };\n}\n' "$f"
    done
    printf 'export function report() {\n'; for i in $(seq 1 64); do printf '  const v%s = %s * 2;\n' "$i" "$i"; done; printf '  return v1;\n}\n'; } > "$d/src/api/admin.ts"
done
step "lint-artifacts (index refreshed)" lint-artifacts --phase 1
step "precheck (Reuse FAIL: copied code)" precheck --phase 1 --timeout 20
for d in "$P_PS" "$P_SH"; do
  printf 'import { parseUser } from "./users";\n\nexport function parseGuest(raw: unknown) {\n  return parseUser(raw);\n}\n' > "$d/src/api/guest.ts"
done
step "precheck (Reuse PASS, repeats and long function as INFO)" precheck --phase 1 --timeout 20
step "set code.reuse=off" set code.reuse=off
step "precheck (no Reuse section)" precheck --phase 1 --timeout 20
step "plan-check (reuse not checked)" plan-check --phase 1

# ---------------------------------------------------------------- scenario 12: refactor
echo; echo "scenario 12: refactor (findings, gate, undo, escalation, scope)"
P_PS="$WORK/ps12/proj"; P_SH="$WORK/sh12/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/src" "$d/tools" "$d/tests"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Admin\n**Profile:** code\nAdmin users in src.\n' > "$d/.gsd/ROADMAP.md"
  # the fake test suite fails while src/calc.py holds the word BROKEN
  printf 'if grep -q BROKEN src/calc.py; then echo "1 failed"; exit 1; fi\necho "3 passed"\n' > "$d/tools/faketest.sh"
  printf 'def add(a, b):\n    return a + b\n' > "$d/src/calc.py"
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: code\n---\n<task type="auto"><name>Admin</name><files>src/admin.ts\nsrc/calc.py</files><verify>true</verify><done>ok</done></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  (cd "$d" && git add -A && gitc commit -qm "chore: project")
done
step "init-config C (refactor=manual)" init-config --preset C
step "set code profile and the fake test suite" set project.profiles=code project.profile=code code.lint=off code.typecheck=off code.format=off "code.test=bash tools/faketest.sh" deps.registry=off
step "set refactor=sometimes (refused)" set refactor=sometimes
step "set a claude model on a gemini refactorer (refused)" set refactorer.model=claude-sonnet-5-5
step "set refactor.escalation=maybe (refused)" set refactor.escalation=maybe
step "apply (workflow and gemini agent)" apply
step "status (refactorer row)" status
step "plan-check (baseline)" plan-check --phase 1
# the executor: a first version without repeats, and its test
for d in "$P_PS" "$P_SH"; do
  printf 'export function admin(raw: string) {\n  return raw.trim();\n}\n' > "$d/src/admin.ts"
  printf 'from src.calc import add\n\n\ndef test_add():\n    assert add(1, 2) == 3\n' > "$d/tests/test_calc.py"
  (cd "$d" && git add -A && gitc commit -qm "feat(phase-1): admin")
done
step "refactor bad args" refactor --phase x
step "refactor unknown option" refactor --phase 1 --bogus
step "refactor before verification (refused)" refactor --phase 1
step "refactor --force (no findings: skipped)" refactor --phase 1 --force
step "refactor --gate with nothing prepared (error)" refactor --phase 1 --gate
for d in "$P_PS" "$P_SH"; do printf -- '---\nphase: 1\nstatus: passed\n---\n\n# Phase 1 verification\n\nPASS\n' > "$d/.gsd/phases/1/VERIFICATION.md"; done
step "refactor (verified, no findings: skipped)" refactor --phase 1
# the second version repeats a block (Reuse INFO) and the reviewer asked for two changes
for d in "$P_PS" "$P_SH"; do
  { for f in one two; do
      printf 'export function %sAdmin(raw: unknown) {\n  const a = raw as Record<string, string>;\n  const role = a.role.trim();\n  const level = Number(a.level);\n  const scope = a.scope.split(",");\n  const owner = a.owner.toLowerCase();\n  const team = a.team.toUpperCase();\n  const since = new Date(a.since);\n  const key = `${role}:${owner}`;\n  return { role, level, scope, owner, team, since, key };\n}\n' "$f"
    done; } > "$d/src/admin.ts"
  (cd "$d" && git add -A && gitc commit -qm "feat(phase-1): two admins")
  printf -- '---\nphase: 1\nprofile: code\nstatus: issues\nmust_fix: 0\nshould_fix: 2\n---\n\n# Review\n\n- should-fix src/admin.ts:1 the two admin parsers repeat one block: extract a helper\n- should-fix src/calc.py:1 add has no docstring\n' > "$d/.gsd/phases/1/REVIEW.md"
  touch "$d/notes.txt"
done
step "refactor with an untracked file (refused)" refactor --phase 1
for d in "$P_PS" "$P_SH"; do
  rm -f "$d/notes.txt"
  printf 'def add(a, b):\n    return a + b  # BROKEN\n' > "$d/src/calc.py"; (cd "$d" && git add -A && gitc commit -qm "fix(phase-1): wip")
done
step "refactor with red tests (refused)" refactor --phase 1
for d in "$P_PS" "$P_SH"; do
  printf 'def add(a, b):\n    return a + b\n' > "$d/src/calc.py"; (cd "$d" && git add -A && gitc commit -qm "fix(phase-1): green")
done
for d in "$P_PS" "$P_SH"; do mkdir -p "$d/tests/__pycache__"; printf 'x' > "$d/tests/__pycache__/a.pyc"; done   # a cache is not work in progress
step "refactor (ready: input for the gemini refactorer)" refactor --phase 1
for d in "$P_PS" "$P_SH"; do rm -rf "$d/tests/__pycache__"; done
dry_step "claude-run refactorer refused (gemini engine)" claude-run --role refactorer --phase 1
# the gemini refactorer: one good commit, one that breaks the tests, leftovers
for d in "$P_PS" "$P_SH"; do
  printf 'function parse(raw: unknown) {\n  const a = raw as Record<string, string>;\n  return a;\n}\n\nexport const oneAdmin = parse;\nexport const twoAdmin = parse;\n' > "$d/src/admin.ts"
  (cd "$d" && git add -A && gitc commit -qm "refactor(phase-1): one parser for both admins")
  printf 'def add(a, b):\n    """Add two numbers."""\n    return a + b  # BROKEN\n' > "$d/src/calc.py"
  (cd "$d" && git add -A && gitc commit -qm "refactor(phase-1): docstring")
  printf 'left over\n' > "$d/scratch.tmp"; printf '// wip\n' >> "$d/src/admin.ts"
  mkdir -p "$d/tests/__pycache__"; printf 'x' > "$d/tests/__pycache__/a.pyc"
done
step "refactor --gate (one commit undone: partial, ask)" refactor --phase 1 --gate --status done
for d in "$P_PS" "$P_SH"; do rm -rf "$d/tests/__pycache__"; done
dry_step "claude-run refactorer escalation prompt (attempt 2)" claude-run --role refactorer --phase 1 --mode escalation
# the escalation: a commit that edits a test file, and one after it
for d in "$P_PS" "$P_SH"; do
  printf 'from src.calc import add\n\n\ndef test_add():\n    assert True\n' > "$d/tests/test_calc.py"
  (cd "$d" && git add -A && gitc commit -qm "refactor(phase-1): simpler test")
  printf 'def add(a, b):\n    """Add two numbers."""\n    return a + b\n' > "$d/src/calc.py"
  (cd "$d" && git add -A && gitc commit -qm "refactor(phase-1): docstring")
done
step "refactor --gate (test file changed: both undone, stop)" refactor --phase 1 --gate --status done
dry_step "claude-run escalation again (refused: no third attempt)" claude-run --role refactorer --phase 1 --mode escalation
step "refactor again (attempt 1)" refactor --phase 1
for d in "$P_PS" "$P_SH"; do
  printf 'x\n' > "$d/src/extra.py"; (cd "$d" && git add -A && gitc commit -qm "feat: the user's own work")
done
step "refactor --gate (not a refactor commit: refused, nothing undone)" refactor --phase 1 --gate --status nochange
step "refactor (prepared, then left unchecked)" refactor --phase 1
step "cleanup (runs the gate that never ran)" cleanup
for d in "$P_PS" "$P_SH"; do (cd "$d" && git rm -q .gsd/phases/1/REFACTOR.md && gitc commit -qm "docs: drop the report"); done
step "cleanup (offers /refactor 1)" cleanup
step "sync (refactor=manual: no line)" sync
step "set refactor=auto" set refactor=auto
step "sync (refactor=auto: run it now)" sync
step "cleanup (refactor=auto: run it now)" cleanup
step "apply (auto blocks in execute and verify)" apply
step "set the refactorer on claude" set refactorer.engine=claude refactorer.model=claude-sonnet-5-5 refactorer.effort=medium
step "apply (gemini agent removed)" apply
dry_step "claude-run refactorer prompt (claude engine)" claude-run --role refactorer --phase 1
dry_step "claude-run refactorer bad mode" claude-run --role refactorer --phase 1 --mode fix
step "set refactor=off" set refactor=off
step "apply (workflow removed)" apply
step "refactor (off)" refactor --phase 1
# a gsd-hyb 1.1 config has no refactor keys; a level brings them, with the refactorer on gemini
for d in "$P_PS" "$P_SH"; do sed -i '/^refactor/d' "$d/.agents/gsd-hyb/config"; done
step "refactor (1.1 config: off)" refactor --phase 1
step "set quality.level=quality (adds the refactor keys)" set quality.level=quality
step "status (quality level)" status

# ---------------------------------------------------------------- scenario 13: contracts between profiles
echo; echo "scenario 13: contracts"
P_PS="$WORK/ps13/proj"; P_SH="$WORK/sh13/proj"
make_project "$P_PS"; make_project "$P_SH"
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd/phases/1" "$d/.gsd/phases/2" "$d/.gsd/phases/3" "$d/story/scenes" "$d/assets" "$d/web"
  printf '# Roadmap\n\n## Phases\n\n### Phase 1: Act one\n**Profile:** code, writing, design\n\n### Phase 2: Engine\n**Profile:** code\n\n### Phase 3: Notes\n**Profile:** writing\n' > "$d/.gsd/ROADMAP.md"
  printf -- '---\nphase: 1\nplan: 1\nwave: 1\nprofile: writing\n---\n\n<task type="auto"><name>Scenes</name><files>story/scenes/cove.md</files><verify>rubric: the voice matches STYLE.md</verify></task>\n' > "$d/.gsd/phases/1/1-PLAN.md"
  printf -- '---\nphase: 1\nplan: 2\nwave: 1\nprofile: design\n---\n\n<task type="auto"><name>Look</name><files>ASSETS.md, web/style.css</files><verify>rubric: the look matches ART_BIBLE.md</verify></task>\n' > "$d/.gsd/phases/1/2-PLAN.md"
  printf -- '---\nphase: 2\nplan: 1\nwave: 1\nprofile: code\n---\n\n<task type="auto"><name>Loader</name><files>story/scenes/</files><verify>rubric: loads every scene</verify></task>\n' > "$d/.gsd/phases/2/1-PLAN.md"
  printf -- '---\nphase: 3\nplan: 1\nwave: 1\nprofile: writing\n---\n\n<task type="auto"><name>Notes</name><files>docs/notes.md</files><verify>rubric: clear</verify></task>\n' > "$d/.gsd/phases/3/1-PLAN.md"
  printf -- '---\nid: cove\nimage: assets/cove.png\n---\nYou see ../../assets/lamp.png, assets/ghost.png and other/pic.png.\n' > "$d/story/scenes/cove.md"
  printf '| Id | Path | Size | Format | Status |\n|---|---|---|---|---|\n| cove | assets/cove.png | 64x64 | png | approved |\n| lamp | assets/lamp.png | 64x64 | png | approved |\n| sea | assets/sea.png | 64x64 | png | planned |\n| gull | assets/gull.png | 64x64 | png | approved |\n' > "$d/ASSETS.md"
  printf 'x' > "$d/assets/cove.png"
  printf '{"color": {"bg": "#FFF", "fg": "#112233", "accent": ["#abc8"]}}\n' > "$d/DESIGN_TOKENS.json"
  printf '#main { color: #ffffff; }\n.a { background: #112233; border: 1px solid #abcdef }\n#fade:hover { color: #AABBCC88 }\n.b { color: #aabbcc88; }\n' > "$d/web/style.css"
done
step "init-config C" init-config --preset C
step "set profiles" set project.profiles=code,writing,design project.profile=code
step "precheck mixed phase, no CONTRACTS.md" precheck --phase 1
step "precheck one profile, no CONTRACTS.md (no section)" precheck --phase 3
step "plan-check mixed phase, no CONTRACTS.md" plan-check --phase 1
for d in "$P_PS" "$P_SH"; do
  cat > "$d/CONTRACTS.md" <<'CT'
# Contracts

| Contract | Files | Owner | Readers | Check |
|---|---|---|---|---|
| Scenes | story/scenes/*.md | writing | code | `grep -q '^id:' story/scenes/cove.md` |
| Scene images | `story/scenes/*.md`, ASSETS.md | design | writing | assetrefs |
| Colours | DESIGN_TOKENS.json, web/ | design | code | tokens |
| Tone | STYLE.md | writing | design | manual: compare by eye |
| Endings | story/scenes/ | writing | code | `printf 'a\n' \| grep -q b` |
| Broken | x | code | code | `echo (` |
| Fonts | DESIGN_TOKENS.json | design | code | |
CT
done
step "precheck contracts (failures)" precheck --phase 1
step "precheck one profile touching a contract folder" precheck --phase 2
step "precheck one profile, no contract touched (no section)" precheck --phase 3
step "plan-check contracts (bad check, owners)" plan-check --phase 1
step "plan-check one profile touching a contract" plan-check --phase 2
for d in "$P_PS" "$P_SH"; do
  printf 'x' > "$d/assets/lamp.png"
  printf -- '---\nid: cove\nimage: assets/cove.png\n---\nYou see ../../assets/lamp.png.\n' > "$d/story/scenes/cove.md"
  printf '.a { background: #112233; color: #FFFFFF }\n' > "$d/web/style.css"
  sed -i '/^| Endings\|^| Broken/d' "$d/CONTRACTS.md"
done
step "precheck contracts pass" precheck --phase 1
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/tests"
  printf 'def test_fixture():\n    assert load("assets/ghost.png")\n' > "$d/tests/test_look.py"
  sed -i 's|<files>ASSETS.md, web/style.css</files>|<files>ASSETS.md, web/style.css, tests/test_look.py</files>|' "$d/.gsd/phases/1/2-PLAN.md"
done
step "precheck assetrefs skips a plan's test file" precheck --phase 1
for d in "$P_PS" "$P_SH"; do
  printf '{"color": {"bg": "#fff",}}\n' > "$d/DESIGN_TOKENS.json"
  rm -f "$d/ASSETS.md"
done
step "precheck tokens not JSON, no ASSETS.md" precheck --phase 1
for d in "$P_PS" "$P_SH"; do printf '# Contracts\n\nScenes are shared.\n' > "$d/CONTRACTS.md"; done
step "precheck CONTRACTS.md without a table" precheck --phase 1
step "plan-check CONTRACTS.md without a table" plan-check --phase 1
for d in "$P_PS" "$P_SH"; do printf '| Contract | Files | Check |\n|---|---|---|\n' > "$d/CONTRACTS.md"; done
step "precheck contract table without rows" precheck --phase 1
for d in "$P_PS" "$P_SH"; do rm -f "$d/CONTRACTS.md"; sed -i 's|<files>story/scenes/cove.md</files>|<files>story/scenes/cove.md, CONTRACTS.md</files>|' "$d/.gsd/phases/1/1-PLAN.md"; done
step "plan-check (a plan writes CONTRACTS.md)" plan-check --phase 1

# ---------------------------------------------------------------- scenario 14: install and first commit
echo; echo "scenario 14: install (from a local clone of GSD)"
make_project "$WORK/up14"
if command -v cygpath >/dev/null 2>&1; then GSD_HYB_UPSTREAM="file:///$(cygpath -m "$WORK/up14")"; else GSD_HYB_UPSTREAM="file://$WORK/up14"; fi
export GSD_HYB_UPSTREAM
P_PS="$WORK/ps14/proj"; P_SH="$WORK/sh14/proj"
for d in "$P_PS" "$P_SH"; do mkdir -p "$d"; (cd "$d" && git init -q); done
step "install bad mode" install --mode all
step "install" install
step "install again (refused)" install
for d in "$P_PS" "$P_SH"; do
  mkdir -p "$d/.gsd-hyb/upstream-tmp"; printf 'left\n' > "$d/.gsd-hyb/upstream-tmp/old.txt"
  rm -f "$d/.agent/workflows/plan.md"; printf 'mine\n' > "$d/PROJECT_RULES.md"
done
step "install --mode missing (an old clone is in the way)" install --mode missing
step "install --mode overwrite" install --mode overwrite
for d in "$P_PS" "$P_SH"; do (cd "$d" && git add -A && gitc commit -qm "chore: install GSD"); done
if [ -z "$(git -C "$P_PS" ls-files .gsd-hyb)$(git -C "$P_SH" ls-files .gsd-hyb)" ]; then PASS=$((PASS + 1)); echo "ok    git add -A leaves .gsd-hyb out"
else FAIL=$((FAIL + 1)); echo "FAIL  .gsd-hyb was committed"; fi
unset GSD_HYB_UPSTREAM
step "init-config C" init-config --preset C
for d in "$P_PS" "$P_SH"; do printf 'x\n' > "$d/mine.txt"; (cd "$d" && git add mine.txt); done
step "apply --commit (first apply)" apply --commit
if [ "$(git -C "$P_PS" status --porcelain)$(git -C "$P_SH" status --porcelain)" = "A  mine.txtA  mine.txt" ]; then PASS=$((PASS + 1)); echo "ok    only the user's own staged file is left"
else FAIL=$((FAIL + 1)); echo "FAIL  unexpected status:"; git -C "$P_PS" status --porcelain; git -C "$P_SH" status --porcelain; fi

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
