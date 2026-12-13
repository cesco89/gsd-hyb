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
# normalized). Not covered: detect, install (network), sync, cleanup (Antigravity worktrees) and
# claude-run (model calls). Fixed clock, commit dates and Gemini quota readings keep logs and
# hashes identical between the two copies.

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
export GSD_HYB_NOW="2026-12-13T12:00:00" GSD_HYB_USAGE_FILE=none GSD_HYB_LOCALE=it-IT
export GIT_AUTHOR_DATE="2026-12-13T12:00:00" GIT_COMMITTER_DATE="2026-12-13T12:00:00"
cleanup_work() { if [ "$KEEP" = 1 ]; then echo "kept: $WORK"; else rm -rf "$WORK"; fi; }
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
step "precheck" precheck --phase 1 --timeout 3
step "mark" mark --phase 1 --event start
step "mark bad event" mark --phase 1 --event Bad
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
| icon | assets/hero/icon.webp | 64x32 | webp | draft | sheet |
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

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
