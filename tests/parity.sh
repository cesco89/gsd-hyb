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
# claude-run (model calls).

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

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
