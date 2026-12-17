#!/usr/bin/env bash
# gsd-hyb - hybrid model orchestration for GSD (Get Shit Done for Antigravity). Bash edition.
#
# Run from the project root:
#   gsd-hyb.sh detect [--remote]                  environment, plans, keys (presence only), GSD state
#   gsd-hyb.sh check-anchors [--dir <path>]       check that every patches.txt anchor exists in a GSD tree
#   gsd-hyb.sh lint-artifacts --phase <N>         check the profile of a phase's plans and reports
#   gsd-hyb.sh precheck --phase <N> [--timeout S]  run the plans' verify commands and profile checks
#   gsd-hyb.sh plan-check --phase <N>             check a phase's plans before /execute (no tokens)
#   gsd-hyb.sh deps-check --phase <N> | --package <eco>:<name>@<version>[,...]   packages on their registries
#   gsd-hyb.sh lint [--phase <N>] [file...]       linter, type checker and dependency guard on these files
#   gsd-hyb.sh tools                              the project's code tools: configured and detected
#   gsd-hyb.sh index [--phase <N>]                public definitions for reuse -> .gsd/CODE_INDEX.md
#   gsd-hyb.sh checkpoint --phase <N> [--plan <n> --answer "<text>"]   list or answer stopped plans
#   gsd-hyb.sh refactor --phase <N> [--force] | --phase <N> --gate [--status S]   /refactor: findings, checks
#   gsd-hyb.sh asset --from <img> --to <path> [--size WxH] [--fit cover|contain]   place a generated image
#   gsd-hyb.sh report [--phase <N>]               cost, quota, verification per phase, and advice
#   gsd-hyb.sh handoff                            write .gsd/HANDOFF.md for the next chat
#   gsd-hyb.sh mark --phase <N> [--event <name>]  record a Gemini quota snapshot
#   gsd-hyb.sh install [--mode fresh|missing|overwrite]   clone GSD from GitHub into the project
#   gsd-hyb.sh init-config --preset A|B|C [--force]       write .agents/gsd-hyb/config
#   gsd-hyb.sh set key=value [key=value ...]              change config values (validated)
#   gsd-hyb.sh apply [--commit]                  backup, patch GSD files from the config, verify; commit the setup
#   gsd-hyb.sh verify | status
#   gsd-hyb.sh restore [--all | --id <backup-id>]
#   gsd-hyb.sh sync                              copy .gsd/ artifacts left only in subagent worktrees
#   gsd-hyb.sh cleanup [--dry-run]               remove merged Antigravity subagent worktrees
#   gsd-hyb.sh claude-run --role <role> [--phase N] [--plan P] [--mode M] [--debug-state F]
#
# Mirrors gsd-hyb.ps1 exactly (same manifest, same blocks, same output files). Bash 3.2+.
# claude-run and detect need python3, python or node to read JSON.

set -u
shopt -u patsub_replacement 2>/dev/null || true

RUNTIME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(pwd)"
HYB_DIR="$ROOT/.agents/gsd-hyb"
CONF="$HYB_DIR/config"
STATE_DIR="$ROOT/.gsd-hyb"
UPSTREAM="${GSD_HYB_UPSTREAM:-https://github.com/toonight/get-shit-done-for-antigravity.git}"   # the variable is for tests
UPSTREAM_RAW="https://raw.githubusercontent.com/toonight/get-shit-done-for-antigravity/main"
ROLES="researcher planner executor verifier debugger escalation"
CODE_ROLES=" executor debugger escalation refactorer "
# optional role on either engine, off unless its key enables it (refactor=manual|auto)
OPT_ROLES="refactorer"
# optional Claude-only roles, off unless their key enables them (acceptance=on, reviewer=<profiles>|all)
EXTRA_ROLES="acceptance reviewer"
PS_CMD="powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1"
SH_CMD="bash .agents/gsd-hyb/gsd-hyb.sh"
CMD="${1:-help}"; [ $# -gt 0 ] && shift

fail() { echo "ERROR: $*" >&2; exit 1; }
agent_of() { case "$1" in researcher) echo gsd-researcher;; planner) echo gsd-planner;; executor) echo gsd-executor;;
  verifier) echo gsd-verifier;; debugger) echo gsd-debugger;; escalation) echo gsd-hyb-escalation;;
  refactorer) echo gsd-hyb-refactorer;; acceptance|reviewer) echo "claude -p";; esac; }
title_of() { case "$1" in researcher) echo Research;; planner) echo Planning;; executor) echo Execution;;
  verifier) echo Verification;; debugger) echo Debugging;; escalation) echo Escalation;;
  refactorer) echo Refactor;; acceptance) echo Acceptance;; reviewer) echo Review;; esac; }
# role_engine <role>: claude or gemini; the optional roles always run on Claude
role_engine() { if in_list "$1" "$EXTRA_ROLES"; then echo claude; else get_c "$1.engine"; fi; }
# role_enabled <role>: true for the six core roles, and for an optional role its key turns on
role_enabled() {
  case "$1" in
    acceptance) [ "$(get_c acceptance)" = on ] ;;
    reviewer) local v; v="$(get_c reviewer)"; [ -n "$v" ] && [ "$v" != off ] ;;
    refactorer) local v; v="$(get_c refactor)"; [ -n "$v" ] && [ "$v" != off ] ;;
    *) return 0 ;;
  esac
}
cap() { printf '%s' "$1" | awk '{ print toupper(substr($0,1,1)) substr($0,2) }'; }

# read a whole file into stdout-safe variable (keeps trailing newlines)
slurp() { local t; t="$(cat "$1"; printf x)"; t="${t%x}"; t="${t#$'\xef\xbb\xbf'}"; printf '%s' "$t"; }

opt() {  # opt <name> args...  -> value of --name (or "1" for a flag), empty if absent
  local name="$1"; shift
  while [ $# -gt 0 ]; do
    if [ "$1" = "--$name" ]; then
      if [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; then printf '%s' "$2"; else printf '1'; fi; return
    fi; shift
  done
}

get_c() {  # get_c <key> [conf file]
  local f="${2:-$CONF}"; [ -f "$f" ] || return 0
  awk -v k="$1" '{ sub(/\r$/, "") } /^[ \t]*#/ || !/=/ { next }
    { i = index($0, "="); key = substr($0, 1, i-1); gsub(/^[ \t]+|[ \t]+$/, "", key)
      if (key == k) { v = substr($0, i+1); gsub(/^[ \t]+|[ \t]+$/, "", v); val = v } }
    END { printf "%s", val }' "$f"
}

in_list() { case " $2 " in *" $1 "*) return 0;; esac; return 1; }

# ------------------------------------------------------------------ profiles
PROFILE_RX='^[a-z][a-z0-9-]*$'
BOM="$(printf '\357\273\277')"

has_key() { [ -f "${2:-$CONF}" ] && awk -v k="$1" '{ sub(/\r$/, "") } /^[ \t]*#/ || !/=/ { next }
  { i = index($0, "="); key = substr($0, 1, i-1); gsub(/^[ \t]+|[ \t]+$/, "", key); if (key == k) f = 1 } END { exit !f }' "${2:-$CONF}"; }
# default profile; a config without the key (gsd-hyb 1.0) means code
prof_default() { local p; p="$(get_c project.profile "${1:-$CONF}")"; [ -n "$p" ] || p=code; printf '%s' "$p"; }
# allowed profiles, space-separated; empty list = the default (unless it is auto)
prof_allowed() {
  local l d; l="$(get_c project.profiles "${1:-$CONF}" | tr ',' ' ')"; l="$(printf '%s' "$l" | awk '{ $1 = $1; print }')"
  if [ -z "$l" ]; then d="$(prof_default "${1:-$CONF}")"; [ "$d" = auto ] || l="$d"; fi
  printf '%s' "$l"
}
prof_file() {  # path of a profile file (project copy first), empty when missing
  if [ -f "$HYB_DIR/profiles/$1.md" ]; then printf '%s' "$HYB_DIR/profiles/$1.md"
  elif [ -f "$RUNTIME_DIR/profiles/$1.md" ]; then printf '%s' "$RUNTIME_DIR/profiles/$1.md"; fi
}
builtin_profiles() { (cd "$RUNTIME_DIR/profiles" 2>/dev/null && ls -1 *.md 2>/dev/null | sed 's/\.md$//' | LC_ALL=C sort | paste -sd, - | sed 's/,/, /g'); }
commas() { printf '%s' "$1" | sed 's/ /, /g'; }
# front_value <file> <key>: value of key in the file's YAML frontmatter (quotes removed), empty when absent
front_value() {
  [ -f "$1" ] || return 0
  LC_ALL=C awk -v K="$2" -v BOM="$BOM" '{ if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, K ":") == 1 { v = substr($0, length(K) + 2); gsub(/["\047]/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit }' "$1"
}
# profile_section <profile> <role>: the text under "## <role>" of the profile file, blank lines trimmed
profile_section() {
  LC_ALL=C awk -v H="## $2" -v BOM="$BOM" '{ if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); sub(/\r$/, "") }
    f && /^## / { exit } f { L[++n] = $0 } $0 == H { f = 1 }
    END { s = 1; while (s <= n && L[s] ~ /^[ \t]*$/) s++; e = n; while (e >= s && L[e] ~ /^[ \t]*$/) e--
          for (i = s; i <= e; i++) print L[i] }' "$(prof_file "$1")"
}
phase_files() {  # phase_files <phase> <suffix pattern>: matching files of the phase, byte order
  [ -d "$ROOT/.gsd/phases/$1" ] || return 0
  (cd "$ROOT/.gsd/phases/$1" && ls -1 2>/dev/null | grep -E -e "$2" | LC_ALL=C sort)
}
# run_profiles <role> <phase> <plan>: profiles for a claude-run, space-separated; prints the reason and returns 1 on error
run_profiles() {
  local role="$1" phase="$2" plan="$3" d allowed p f list=""
  d="$(prof_default)"; allowed="$(prof_allowed)"
  case "$role" in
    planner) list="$allowed"; [ "$d" = auto ] && list=auto ;;
    executor) p="$(front_value "$ROOT/$plan" profile)"; [ -n "$p" ] || p="$d"; list="$p" ;;
    verifier|acceptance|reviewer|refactorer)
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        p="$(front_value "$ROOT/.gsd/phases/$phase/$f" profile)"; [ -n "$p" ] || p="$d"
        in_list "$p" "$list" || list="${list:+$list }$p"
      done <<EOF
$(phase_files "$phase" '-PLAN\.md$')
EOF
      [ -n "$list" ] || list="$d" ;;
    *) list="$d" ;;
  esac
  for p in $list; do
    if [ "$p" = auto ]; then echo "project profile not set (project.profile=auto): run /gsd-hyb profile first"; return 1; fi
    in_list "$p" "$allowed" || { echo "profile '$p' is not in project.profiles ($(commas "$allowed"))"; return 1; }
    [ -n "$(prof_file "$p")" ] || { echo "profile file not found: .agents/gsd-hyb/profiles/$p.md"; return 1; }
  done
  printf '%s' "$list"
}
profile_prompt() {  # profile_prompt <role> <profiles...>: text appended to a claude-run prompt
  local role="$1" p; shift
  printf '\n\n## Profiles (gsd-hyb)\n\nThe GSD-HYB profile block of the agent file is already resolved: the sections below are the\nprofile rules for this task. On what counts as evidence or as done, they win over generic rules.\nWrite `profile: <name>` in the frontmatter of every `.gsd/` file you create.\n'
  if [ "$role" = planner ]; then
    printf '\nAllowed profiles: %s. Default for a plan without `profile:`: %s. Give every plan exactly one\n`profile:` in its frontmatter; split work that needs two profiles into two plans.\n' "$(commas "$(prof_allowed)")" "$(prof_default)"
    if in_list design "$(prof_allowed)"; then
      if [ "$(get_c artist)" = on ]; then printf 'Image agent: on. A plan that produces raster images gets `agent: artist` in its frontmatter.\n'
      else printf 'Image agent: off. Raster images are `checkpoint:human-verify` tasks for the user; never use `agent: artist`.\n'; fi
    fi
  fi
  for p in "$@"; do
    printf '\n### Profile `%s`, section `%s`\n\n%s\n' "$p" "$role" "$(profile_section "$p" "$role")"
  done
}

check_conf() {  # check_conf <file> -> prints errors
  local f="$1" r e m x
  for r in $ROLES; do
    e="$(get_c "$r.engine" "$f")"; m="$(get_c "$r.model" "$f")"
    if [ "$e" = gemini ]; then
      in_list "$m" "flash pro inherit" || echo "$r.model must be flash, pro or inherit for a gemini role (got '$m')"
    elif [ "$e" = claude ]; then
      printf '%s' "$m" | grep -Eq '^claude-[a-z0-9.-]+$' || echo "$r.model must be a claude model id like claude-opus-5-5 (got '$m')"
      x="$(get_c "$r.effort" "$f")"; in_list "$x" "low medium high xhigh max" || echo "$r.effort must be low|medium|high|xhigh|max (got '$x')"
    else echo "$r.engine must be gemini or claude (got '$e')"; fi
  done
  in_list "$(get_c claude.billing "$f")" "subscription api subscription-then-api" || echo "claude.billing must be subscription|api|subscription-then-api"
  in_list "$(get_c gemini.billing "$f")" "subscription api subscription-then-credits" || echo "gemini.billing must be subscription|api|subscription-then-credits"
  x="$(get_c claude.max_budget_usd "$f")"
  [ -z "$x" ] || printf '%s' "$x" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || echo "claude.max_budget_usd must be empty or a number"
  x="$(get_c report.phase_cost_usd "$f")"
  [ -z "$x" ] || printf '%s' "$x" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || echo "report.phase_cost_usd must be empty or a number"
  x="$(get_c quality.level "$f")"
  [ -z "$x" ] || in_list "$x" "$LEVELS custom" || echo "quality.level must be economy|balanced|quality|custom (got '$x')"
  x="$(get_c plan_check "$f")"; [ -z "$x" ] || in_list "$x" "on off" || echo "plan_check must be on|off (got '$x')"
  x="$(get_c acceptance "$f")"; [ -z "$x" ] || in_list "$x" "on off" || echo "acceptance must be on|off (got '$x')"
  x="$(get_c artist "$f")"; [ -z "$x" ] || in_list "$x" "on off" || echo "artist must be on|off (got '$x')"
  if [ "$x" = on ]; then
    m="$(get_c artist.model "$f")"; in_list "$m" "flash pro inherit" || echo "artist.model must be flash, pro or inherit (got '$m')"
  fi
  x="$(get_c artist.engine "$f")"; [ -z "$x" ] || [ "$x" = gemini ] || echo "artist runs only on Gemini: generate_image exists only in native subagents"
  x="$(get_c reviewer "$f")"
  if [ -n "$x" ] && [ "$x" != off ] && [ "$x" != all ]; then
    for m in $(printf '%s' "$x" | tr ',' ' '); do
      printf '%s' "$m" | grep -Eq "$PROFILE_RX" || echo "reviewer must be off, all or a list of profiles (got '$x')"
    done
  fi
  for r in $EXTRA_ROLES; do
    x="$(get_c "$r" "$f")"; [ -n "$x" ] && [ "$x" != off ] || continue
    m="$(get_c "$r.model" "$f")"
    printf '%s' "$m" | grep -Eq '^claude-[a-z0-9.-]+$' || echo "$r.model must be a claude model id like claude-sonnet-5-5 (got '$m')"
    x="$(get_c "$r.effort" "$f")"; in_list "$x" "low medium high xhigh max" || echo "$r.effort must be low|medium|high|xhigh|max (got '$x')"
  done
  x="$(get_c plan_check.retries "$f")"; [ -z "$x" ] || in_list "$x" "0 1" || echo "plan_check.retries must be 0 or 1 (got '$x')"
  x="$(get_c refactor "$f")"; [ -z "$x" ] || in_list "$x" "off manual auto" || echo "refactor must be off|manual|auto (got '$x')"
  if [ -n "$x" ] && [ "$x" != off ]; then
    e="$(get_c refactorer.engine "$f")"; m="$(get_c refactorer.model "$f")"
    if [ "$e" = gemini ]; then
      in_list "$m" "flash pro inherit" || echo "refactorer.model must be flash, pro or inherit for a gemini role (got '$m')"
    elif [ "$e" = claude ]; then
      printf '%s' "$m" | grep -Eq '^claude-[a-z0-9.-]+$' || echo "refactorer.model must be a claude model id like claude-sonnet-5-5 (got '$m')"
      x="$(get_c refactorer.effort "$f")"; in_list "$x" "low medium high xhigh max" || echo "refactorer.effort must be low|medium|high|xhigh|max (got '$x')"
    else echo "refactorer.engine must be gemini or claude (got '$e')"; fi
    x="$(get_c refactor.escalation "$f")"; [ -z "$x" ] || in_list "$x" "off ask auto" || echo "refactor.escalation must be off|ask|auto (got '$x')"
    if [ -n "$x" ] && [ "$x" != off ]; then
      m="$(get_c refactor.escalation.model "$f")"
      printf '%s' "$m" | grep -Eq '^claude-[a-z0-9.-]+$' || echo "refactor.escalation.model must be a claude model id like claude-sonnet-5-5 (got '$m')"
      x="$(get_c refactor.escalation.effort "$f")"; in_list "$x" "low medium high xhigh max" || echo "refactor.escalation.effort must be low|medium|high|xhigh|max (got '$x')"
    fi
  fi
  x="$(get_c deps.check "$f")"; [ -z "$x" ] || in_list "$x" "on off" || echo "deps.check must be on|off (got '$x')"
  x="$(get_c deps.auto "$f")"; [ -z "$x" ] || in_list "$x" "off dev" || echo "deps.auto must be off|dev (got '$x')"
  x="$(get_c deps.registry "$f")"; [ -z "$x" ] || in_list "$x" "on off" || echo "deps.registry must be on|off (got '$x')"
  x="$(get_c code.reuse "$f")"; [ -z "$x" ] || in_list "$x" "on off" || echo "code.reuse must be on|off (got '$x')"
  for m in lint typecheck test format; do
    x="$(get_c "code.$m" "$f")"; in_list "$x" "on yes true" && echo "code.$m must be auto, off or a command (got '$x')"
  done
  for x in claude.permission.readonly claude.permission.code; do
    in_list "$(get_c "$x" "$f")" "acceptEdits auto bypassPermissions" || echo "$x must be acceptEdits|auto|bypassPermissions"
  done
  local d p allowed
  d="$(prof_default "$f")"; allowed="$(prof_allowed "$f")"
  [ "$d" = auto ] || printf '%s' "$d" | grep -Eq "$PROFILE_RX" || echo "project.profile must be auto or a profile name (got '$d')"
  for p in $allowed; do
    if ! printf '%s' "$p" | grep -Eq "$PROFILE_RX"; then echo "project.profiles: '$p' is not a valid profile name"
    elif [ -z "$(prof_file "$p")" ]; then echo "project.profiles: no profile '$p' (built-in: $(builtin_profiles); a custom one goes in .agents/gsd-hyb/profiles/$p.md)"; fi
  done
  if [ "$d" != auto ] && ! in_list "$d" "$allowed"; then echo "project.profile '$d' must be one of project.profiles ($(commas "$allowed"))"; fi
}

claude_name() {
  local rest="${1#claude-}" first tail
  first="${rest%%-*}"; tail=""
  [ "$first" != "$rest" ] && tail=" $(printf '%s' "${rest#*-}" | tr '-' '.')"
  printf 'Claude %s%s' "$(cap "$first")" "$tail"
}

label_of() {
  local r="$1" m e a
  m="$(get_c "$r.model")"; e="$(role_engine "$r")"
  if [ "$e" = claude ]; then printf '%s (%s)' "$(claude_name "$m")" "$(cap "$(get_c "$r.effort")")"; return; fi
  a="$(get_c "gemini.alias.$m")"; [ -n "$a" ] || a="Gemini"
  printf '%s [%s]' "$a" "$m"
}

table() {
  local r
  printf '%s\n%s' "| Role | Runs as | Model | Launch |" "|------|---------|-------|--------|"
  for r in $ROLES $OPT_ROLES $EXTRA_ROLES; do
    role_enabled "$r" || continue
    if [ "$(role_engine "$r")" = claude ]; then
      printf '\n| %s | Claude via `claude -p` | %s | `claude-run --role %s` |' "$(title_of "$r")" "$(label_of "$r")" "$r"
    else
      printf '\n| %s | native subagent `%s` | %s | `invoke_subagent` |' "$(title_of "$r")" "$(agent_of "$r")" "$(label_of "$r")"
    fi
  done
  if [ "$(get_c artist)" = on ]; then
    local a; a="$(get_c "gemini.alias.$(get_c artist.model)")"; [ -n "$a" ] || a="Gemini"
    printf '\n| Images | native subagent `gsd-hyb-artist` | %s [%s] | `invoke_subagent` |' "$a" "$(get_c artist.model)"
  fi
}

# os_language: the OS display language as a tag like it-IT (GSD_HYB_LOCALE overrides it).
# On Windows it asks PowerShell, as gsd-hyb.ps1 does; elsewhere it reads the locale variables.
os_language() {
  local l="${GSD_HYB_LOCALE:-}"
  if [ -z "$l" ]; then
    case "$(uname -s 2>/dev/null)" in
      MINGW*|MSYS*|CYGWIN*) command -v powershell.exe >/dev/null 2>&1 &&
        l="$(powershell.exe -NoProfile -Command '(Get-UICulture).Name' 2>/dev/null | tr -d '\r')" ;;
    esac
  fi
  [ -n "$l" ] || l="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
  l="${l%%.*}"; l="${l%%@*}"; l="${l//_/-}"
  case "$l" in ""|C|POSIX) l="en-US" ;; esac
  printf '%s' "$l"
}

# expand <template file> [KEY=VALUE ...]: config keys, TABLE, PS, SH, LANG and the given pairs
expand() {
  local t k v pair
  t="$(slurp "$1"; printf x)"; t="${t%x}"; shift
  for pair in "$@"; do k="${pair%%=*}"; v="${pair#*=}"; t="${t//"{{$k}}"/$v}"; done
  case "$t" in *"{{TABLE}}"*) [ -n "${TABLE_CACHE:-}" ] || TABLE_CACHE="$(table)"; t="${t//"{{TABLE}}"/$TABLE_CACHE}";; esac
  t="${t//"{{PS}}"/$PS_CMD}"; t="${t//"{{SH}}"/$SH_CMD}"
  case "$t" in *"{{LANG}}"*) t="${t//"{{LANG}}"/$(os_language)}";; esac
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    case "$t" in *"{{$k}}"*) t="${t//"{{$k}}"/$(get_c "$k")}";; esac
  done <<EOF
$(awk '{ sub(/\r$/, "") } /^[ \t]*#/ || !/=/ { next } { k = substr($0, 1, index($0, "=")-1); gsub(/^[ \t]+|[ \t]+$/, "", k); print k }' "$CONF")
EOF
  if printf '%s' "$t" | grep -Eq '\{\{[A-Za-z0-9_.]+\}\}'; then
    echo "unresolved placeholder $(printf '%s' "$t" | grep -Eo '\{\{[A-Za-z0-9_.]+\}\}' | head -1)" >&2; return 1
  fi
  printf '%s' "$t"
}

# true when the file contains a CR byte (grep with \r patterns is unreliable on Git for Windows)
has_crlf() { [ -f "$1" ] && [ "$(LC_ALL=C tr -cd '\r' < "$1" | head -c 1 | wc -c)" -gt 0 ]; }

# Line engine shared by set_block and set_model. Mirrors the PowerShell implementation:
# text is split on LF after CRLF->LF; a trailing newline is an empty last line; CRLF is restored.
AWK_LINES='
function rtrim(s) { sub(/[ \t\r]+$/, "", s); return s }
function emit(   i, out) { out = ""; for (i = 1; i <= n; i++) out = out (i > 1 ? nl : "") L[i]; printf "%s", out }
function ins(at, cnt,   i) { for (i = n; i >= at; i--) L[i + cnt] = L[i]; n += cnt }
function del(at, cnt,   i) { for (i = at; i + cnt <= n; i++) L[i] = L[i + cnt]; n -= cnt }
function find(v, from,   i) { for (i = from; i <= n; i++) if (rtrim(L[i]) == v) return i; return 0 }
BEGIN { n = 0 }
{ sub(/\r$/, ""); L[++n] = $0 }
'

set_block() {  # set_block <text file> <file label> <anchor> <id> <body file>  -> new text on stdout
  local tf="$1" label="$2" anchor="$3" id="$4" bf="$5" b e crlf=0 trail=0
  case "$label" in *.md) b="<!-- gsd-hyb:begin $id -->"; e="<!-- gsd-hyb:end $id -->";; *) b="# gsd-hyb:begin $id"; e="# gsd-hyb:end $id";; esac
  has_crlf "$tf" && crlf=1
  { [ ! -s "$tf" ] || [ "$(tail -c1 "$tf" | od -An -c | tr -d ' ')" = '\n' ]; } && trail=1
  awk -v B="$b" -v E="$e" -v A="$anchor" -v F="$label" -v crlf="$crlf" -v trail="$trail" -v BF="$bf" "$AWK_LINES"'
    END {
      if (trail) L[++n] = ""
      nl = crlf ? "\r\n" : "\n"
      bn = 0; while ((getline x < BF) > 0) { sub(/\r$/, "", x); body[++bn] = x }
      while (bn > 0 && body[bn] ~ /^[ \t]*$/) bn--
      hasbody = 0; for (i = 1; i <= bn; i++) if (body[i] !~ /^[ \t]*$/) hasbody = 1
      if (!hasbody) bn = 0
      blk[1] = B; for (i = 1; i <= bn; i++) blk[i + 1] = body[i]; blk[bn + 2] = E; bl = bn + 2
      s = find(B, 1)
      if (s) {
        t = find(E, s); if (!t) { print F " has \"" B "\" without its end marker" > "/dev/stderr"; exit 2 }
        del(s, t - s + 1)
        if (bn > 0) { ins(s, bl); for (i = 1; i <= bl; i++) L[s + i - 1] = blk[i] }
        else if (s > 1 && L[s - 1] ~ /^[ \t]*$/) del(s - 1, 1)
      } else if (bn > 0) {
        if (A == "@end") {
          while (n > 0 && L[n] ~ /^[ \t]*$/) n--
          if (n > 0) L[++n] = ""
          for (i = 1; i <= bl; i++) L[++n] = blk[i]; L[++n] = ""
        } else {
          if (A == "@frontmatter") {
            if (n == 0 || rtrim(L[1]) != "---") { print F " has no YAML frontmatter" > "/dev/stderr"; exit 2 }
            at = find("---", 2); if (!at) { print F " frontmatter is not closed" > "/dev/stderr"; exit 2 }
          } else {
            c = 0; for (i = 1; i <= n; i++) if (rtrim(L[i]) == A) c++
            if (c != 1) { print "anchor \x27" A "\x27 found " c " times in " F " (expected 1: GSD may have changed)" > "/dev/stderr"; exit 2 }
            at = find(A, 1)
          }
          ins(at + 1, bl + 1); L[at + 1] = ""; for (i = 1; i <= bl; i++) L[at + 1 + i] = blk[i]
        }
      }
      emit()
    }' "$tf"
}

set_model() {  # set_model <text file> <file label> <alias> -> new text on stdout
  local tf="$1" label="$2" alias="$3" crlf=0 trail=0
  has_crlf "$tf" && crlf=1
  { [ ! -s "$tf" ] || [ "$(tail -c1 "$tf" | od -An -c | tr -d ' ')" = '\n' ]; } && trail=1
  awk -v F="$label" -v M="model: $alias" -v crlf="$crlf" -v trail="$trail" "$AWK_LINES"'
    END {
      if (trail) L[++n] = ""
      nl = crlf ? "\r\n" : "\n"
      if (rtrim(L[1]) != "---") { print F " has no YAML frontmatter" > "/dev/stderr"; exit 2 }
      c = find("---", 2); if (!c) { print F " frontmatter is not closed" > "/dev/stderr"; exit 2 }
      done = 0; for (i = 2; i < c; i++) if (L[i] ~ /^model:/) { L[i] = M; done = 1; break }
      if (!done) { ins(c, 1); L[c] = M }
      emit()
    }' "$tf"
}

# ------------------------------------------------------------------ plan (staging)
# STAGE/files/<rel> = desired content; STAGE/delete = rel paths to delete; STAGE/created = rel paths created
build_plan() {
  STAGE="$(mktemp -d)"; mkdir -p "$STAGE/files"; : > "$STAGE/delete"; : > "$STAGE/created"; : > "$STAGE/errors"
  local kind f1 f2 f3 f4 f5 f6 f7 cur dst tpl role eng body vars alias cond k v c ok
  while IFS='|' read -r kind f1 f2 f3 f4 f5 f6 f7; do
    kind="${kind%$'\r'}"; f7="${f7%$'\r'}"
    case "$kind" in ''|\#*) continue;; esac
    dst="$STAGE/files/$f1"
    case "$kind" in
      block)
        if [ -f "$dst" ]; then cur="$dst"
        elif [ -f "$ROOT/$f1" ]; then cur="$ROOT/$f1"
        elif [ "$f7" = optional ]; then continue
        elif [ "$f7" = create ]; then cur="$STAGE/empty"; : > "$cur"; echo "$f1" >> "$STAGE/created"
        else echo "block|$f1|$f2: missing file $f1" >> "$STAGE/errors"; continue; fi
        eng=""; [ -n "$f5" ] && eng="$(role_engine "$f5")"
        tpl="${f4//\{engine\}/$eng}"
        case "$f7" in
          if:*!=*) k="${f7#if:}"; v="${k#*!=}"; k="${k%%!=*}"; { [ -n "$(get_c "$k")" ] && [ "$(get_c "$k")" != "$v" ]; } || tpl="" ;;
          if:*) k="${f7#if:}"; v="${k#*=}"; k="${k%%=*}"; [ "$(get_c "$k")" = "$v" ] || tpl="" ;;
        esac
        if [ -z "$tpl" ]; then body=""
        elif [ -n "$f5" ]; then
          body="$(expand "$RUNTIME_DIR/blocks/$tpl" "ROLE=$f5" "AGENT=$(agent_of "$f5")" "TITLE=$(title_of "$f5")" "LABEL=$(label_of "$f5")" "ARGS=$f6" 2>"$STAGE/err")" \
            || { echo "block|$f1|$f2: $(cat "$STAGE/err")" >> "$STAGE/errors"; continue; }
        else
          body="$(expand "$RUNTIME_DIR/blocks/$tpl" 2>"$STAGE/err")" || { echo "block|$f1|$f2: $(cat "$STAGE/err")" >> "$STAGE/errors"; continue; }
        fi
        printf '%s' "$body" > "$STAGE/body"
        mkdir -p "$(dirname "$dst")"
        if set_block "$cur" "$f1" "$f2" "$f3" "$STAGE/body" > "$STAGE/out" 2>"$STAGE/err"; then mv "$STAGE/out" "$dst"
        else echo "block|$f1|$f2: $(cat "$STAGE/err")" >> "$STAGE/errors"; fi ;;
      model)
        if [ -f "$dst" ]; then cur="$dst"; else cur="$ROOT/$f1"; fi
        [ -f "$cur" ] || { echo "model|$f1: missing file" >> "$STAGE/errors"; continue; }
        alias="$(get_c "$f2.model")"; [ "$(get_c "$f2.engine")" = gemini ] || alias="flash"
        mkdir -p "$(dirname "$dst")"
        if set_model "$cur" "$f1" "$alias" > "$STAGE/out" 2>"$STAGE/err"; then mv "$STAGE/out" "$dst"
        else echo "model|$f1: $(cat "$STAGE/err")" >> "$STAGE/errors"; fi ;;
      file)
        # one or more key=value / key!=value conditions joined by "," (all must hold), or always
        cond="$f3"; ok=1
        if [ "$cond" != always ]; then
          for c in $(printf '%s' "$cond" | tr ',' ' '); do
            case "$c" in
              *!=*) k="${c%%!=*}"; v="${c#*!=}"; { [ -n "$(get_c "$k")" ] && [ "$(get_c "$k")" != "$v" ]; } || ok=0 ;;
              *) k="${c%%=*}"; v="${c#*=}"; [ "$(get_c "$k")" = "$v" ] || ok=0 ;;
            esac
          done
        fi
        if [ "$ok" = 1 ]; then
          [ -f "$ROOT/$f1" ] || echo "$f1" >> "$STAGE/created"
          mkdir -p "$(dirname "$dst")"
          expand "$RUNTIME_DIR/blocks/$f2" > "$dst" 2>"$STAGE/err" || echo "file|$f1: $(cat "$STAGE/err")" >> "$STAGE/errors"
        elif [ -f "$ROOT/$f1" ]; then echo "$f1" >> "$STAGE/delete"; fi ;;
    esac
  done < "$RUNTIME_DIR/patches.txt"
}

plan_paths() { (cd "$STAGE/files" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); cat "$STAGE/delete"; }

changed_paths() {
  local p
  ( cd "$STAGE/files" && find . -type f | sed 's|^\./||' | LC_ALL=C sort ) | while IFS= read -r p; do
    cmp -s "$STAGE/files/$p" "$ROOT/$p" 2>/dev/null || echo "$p"
  done
  while IFS= read -r p; do [ -n "$p" ] && [ -f "$ROOT/$p" ] && echo "$p"; done < "$STAGE/delete"
}

assert_gsd() {
  local m="" p
  for p in .gsd PROJECT_RULES.md .agents/agents .agent/workflows; do [ -e "$ROOT/$p" ] || m="$m $p"; done
  [ -z "$m" ] || fail "GSD is not installed here (missing:$m). Run: install"
}

copy_runtime() {
  local src dst item
  src="$(cd "$RUNTIME_DIR" && pwd -P)"; mkdir -p "$HYB_DIR"; dst="$(cd "$HYB_DIR" && pwd -P)"
  [ "$src" = "$dst" ] && return
  for item in gsd-hyb.ps1 gsd-hyb.sh patches.txt blocks prompts presets levels tools; do
    [ -e "$src/$item" ] || continue
    rm -rf "${dst:?}/$item"; cp -R "$src/$item" "$dst/$item"
  done
  # profiles: refresh the built-in files, keep the user's own profiles in the same folder
  if [ -d "$src/profiles" ]; then mkdir -p "$dst/profiles"; cp "$src/profiles/"*.md "$dst/profiles/"; fi
}

run_validators() {
  local v
  for v in scripts/validate-agents.sh scripts/validate-workflows.sh; do
    [ -f "$ROOT/$v" ] || continue
    (cd "$ROOT" && bash "$v" > "$STAGE/val.out" 2>&1) || { echo "$v failed:"; cat "$STAGE/val.out"; }
  done
}

# ------------------------------------------------------------------ commands

LEVELS="economy balanced quality"
# conf_put <file> <key> <value>: replace the key's line or append it
conf_put() {
  if grep -q "^$2=" "$1"; then
    awk -v k="$2" -v v="$3" 'BEGIN { p = k "=" } index($0, p) == 1 { $0 = k "=" v } { print }' "$1" > "$1.n" && mv "$1.n" "$1"
  else printf '%s=%s\n' "$2" "$3" >> "$1"; fi
}
# level_lines <level>: "<engine or *>\t<key>\t<value>" for every line of runtime/levels/<level>.conf
level_lines() {
  awk '{ sub(/\r$/, "") } /^[ \t]*#/ || !/=/ { next }
    { e = "*"; l = $0; if (match(l, /^(claude|gemini):/)) { e = substr(l, 1, RLENGTH - 1); l = substr(l, RLENGTH + 1) }
      k = substr(l, 1, index(l, "=") - 1); print e "\t" k "\t" substr(l, index(l, "=") + 1) }' "$RUNTIME_DIR/levels/$1.conf"
}
# apply_level <conf file> <level> [keys to keep...]: write the level's values, except the kept keys
apply_level() {
  local f="$1" lv="$2" e k v; shift 2
  if [ -z "$(get_c refactorer.engine "$f")" ] && level_lines "$lv" | awk -F '\t' '$2 == "refactor" { f = 1 } END { exit !f }'; then
    conf_put "$f" refactorer.engine gemini
  fi
  while IFS='	' read -r e k v; do
    [ -n "$k" ] || continue
    in_list "$k" "$*" && continue
    [ "$e" = "*" ] || [ "$(get_c "${k%%.*}.engine" "$f")" = "$e" ] || continue
    conf_put "$f" "$k" "$v"
  done <<EOF
$(level_lines "$lv")
EOF
  conf_put "$f" quality.level "$lv"
}

cmd_init_config() {
  local preset level; preset="$(opt preset "$@")"; preset="$(printf '%s' "${preset:-C}" | tr a-z A-Z)"
  level="$(opt level "$@")"; level="${level:-balanced}"
  [ -f "$RUNTIME_DIR/presets/$preset.conf" ] || fail "unknown preset $preset (A, B or C)"
  in_list "$level" "$LEVELS custom" || fail "unknown level $level (economy, balanced, quality or custom)"
  [ -f "$CONF" ] && [ -z "$(opt force "$@")" ] && fail ".agents/gsd-hyb/config exists. Use --force to replace it."
  mkdir -p "$HYB_DIR"; cp "$RUNTIME_DIR/presets/$preset.conf" "$CONF"
  [ "$level" = custom ] || apply_level "$CONF" "$level"
  echo "config written from preset $preset, quality level $level -> .agents/gsd-hyb/config"
}

cmd_set() {
  [ -f "$CONF" ] || fail "no config yet: run init-config first"
  local tmp pair k v errs keys="" lv="" cur note=""; tmp="$(mktemp)"; cp "$CONF" "$tmp"
  for pair in "$@"; do
    case "$pair" in *=*) ;; *) rm -f "$tmp"; fail "expected key=value, got '$pair'";; esac
    k="${pair%%=*}"; v="${pair#*=}"
    conf_put "$tmp" "$k" "$v"
    if [ "$k" = quality.level ]; then lv="$v"; else keys="$keys $k"; fi
  done
  # quality level: a new level writes its values (except keys given in this call); a hand-set
  # value of the current level makes it custom; a new engine takes the level's model for it
  cur="$(get_c quality.level "$tmp")"
  if [ -n "$lv" ]; then
    in_list "$lv" "$LEVELS custom" || { rm -f "$tmp"; fail "quality.level must be economy, balanced, quality or custom (got '$lv')"; }
    # shellcheck disable=SC2086
    [ "$lv" = custom ] || apply_level "$tmp" "$lv" $keys
  elif in_list "$cur" "$LEVELS"; then
    for k in $keys; do
      case "$k" in *.engine) continue ;; esac
      if level_lines "$cur" | awk -F '\t' -v k="$k" '$2 == k { f = 1 } END { exit !f }'; then
        conf_put "$tmp" quality.level custom; note="quality.level is now custom ($k set by hand)"; break
      fi
    done
    # shellcheck disable=SC2086
    case "$keys" in *.engine*) [ -n "$note" ] || apply_level "$tmp" "$cur" $keys ;; esac
  fi
  errs="$(check_conf "$tmp")"
  if [ -n "$errs" ]; then rm -f "$tmp"; fail "invalid config, nothing changed:
$(printf '%s\n' "$errs" | sed 's/^/  /')"; fi
  mv "$tmp" "$CONF"; echo "config updated."; [ -z "$note" ] || echo "$note"
}

verify_problems() {  # prints problems for the current STAGE
  local p
  cat "$STAGE/errors"
  ( cd "$STAGE/files" && find . -type f | sed 's|^\./||' | LC_ALL=C sort ) | while IFS= read -r p; do
    if [ ! -f "$ROOT/$p" ]; then echo "missing: $p"; elif ! cmp -s "$STAGE/files/$p" "$ROOT/$p"; then echo "not up to date: $p"; fi
  done
  while IFS= read -r p; do [ -n "$p" ] && [ -f "$ROOT/$p" ] && echo "should not exist: $p"; done < "$STAGE/delete"
}

restore_backup() {
  local id="$1" b="$STATE_DIR/backups/$1" f rel
  [ -d "$b" ] || fail "backup $id not found"
  (cd "$b" && find . -type f ! -path ./created.txt | sed 's|^\./||') | while IFS= read -r rel; do
    mkdir -p "$(dirname "$ROOT/$rel")"; cp "$b/$rel" "$ROOT/$rel"
  done
  if [ -f "$b/created.txt" ]; then while IFS= read -r rel; do rel="${rel%$'\r'}"; [ -n "$rel" ] && rm -f "$ROOT/$rel"; done < "$b/created.txt"; fi
  mv "$b" "$b.restored"
}

# setup_commit [--commit]: the files the setup writes (GSD and gsd-hyb, no project state). With
# --commit, commit only those; without it, one line while some are uncommitted.
SETUP_PATHS=".agent .agents .gemini PROJECT_RULES.md GSD-STYLE.md model_capabilities.yaml .gitignore"
setup_commit() {
  local n c
  [ "$(git -C "$ROOT" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || return 0
  if [ -n "$(opt commit "$@")" ]; then
    c="$(save_gsd_artifacts "chore: gsd-hyb setup" 0 $SETUP_PATHS)"; echo "setup: ${c:-nothing to commit}"; return 0
  fi
  n="$(git -C "$ROOT" status --porcelain -- $SETUP_PATHS 2>/dev/null | sed '/^$/d' | wc -l | tr -d ' ')"
  [ "$n" -eq 0 ] || echo "setup: not committed yet ($n path(s)): run apply --commit, which commits only the setup files"
}

cmd_apply() {
  assert_gsd
  [ -f "$CONF" ] || fail "no config: run init-config --preset C first"
  local errs id b p n=0 changed probs
  errs="$(check_conf "$CONF")"; [ -z "$errs" ] || fail "invalid config:
$(printf '%s\n' "$errs" | sed 's/^/  /')"
  build_plan
  if [ -s "$STAGE/errors" ]; then fail "nothing was changed, these patches cannot be applied:
$(sed 's/^/  /' "$STAGE/errors")"; fi
  copy_runtime   # only once the patches are known to apply: a refused apply writes nothing
  changed="$(changed_paths)"
  if [ -z "$changed" ]; then
    echo "gsd-hyb: already applied, nothing to change (preset $(get_c preset))."; echo; table; echo; rm -rf "$STAGE"; setup_commit "$@"; return
  fi
  id="$(date +%Y%m%d-%H%M%S)"; b="$STATE_DIR/backups/$id"; mkdir -p "$b"; : > "$b/created.txt"
  while IFS= read -r p; do
    if [ -f "$ROOT/$p" ]; then mkdir -p "$(dirname "$b/$p")"; cp "$ROOT/$p" "$b/$p"; else echo "$p" >> "$b/created.txt"; fi
  done <<EOF
$changed
EOF
  while IFS= read -r p; do
    if grep -qxF "$p" "$STAGE/delete"; then rm -f "$ROOT/$p"
    else mkdir -p "$(dirname "$ROOT/$p")"; cp "$STAGE/files/$p" "$ROOT/$p"; fi
    n=$((n + 1))
  done <<EOF
$changed
EOF
  probs="$(verify_problems; run_validators)"
  if [ -n "$probs" ]; then restore_backup "$id"; rm -rf "$STAGE"; fail "verification failed, the backup was restored:
$(printf '%s\n' "$probs" | sed 's/^/  /')"; fi
  echo "gsd-hyb applied (preset $(get_c preset)): $n file(s) changed, backup $id."
  printf '%s\n' "$changed" | sed 's/^/  - /'
  echo; table; echo; rm -rf "$STAGE"; setup_commit "$@"
}

cmd_verify() {
  [ -f "$CONF" ] || fail "no config"
  build_plan; local probs; probs="$(verify_problems)"; rm -rf "$STAGE"
  if [ -n "$probs" ]; then echo "NOT APPLIED:"; printf '%s\n' "$probs" | sed 's/^/  /'; exit 1; fi
  echo "gsd-hyb: all patches in place."
}

cmd_status() {
  [ -f "$CONF" ] || fail "no config"
  echo "preset: $(get_c preset)   claude.billing: $(get_c claude.billing)   gemini.billing: $(get_c gemini.billing)"
  echo "recommended chat model: $(get_c chat.recommended)"
  echo "quality level: $(get_c quality.level)   plan_check: $(get_c plan_check) (retries: $(get_c plan_check.retries))"
  echo "profiles: $(commas "$(prof_allowed)")   default: $(prof_default)"; table; echo
}

cmd_restore() {
  local base="$STATE_DIR/backups" ids id
  [ -d "$base" ] || fail "no active backups to restore"
  ids="$(ls -1 "$base" | grep -v '\.restored$' | sort -r)"
  [ -n "$ids" ] || fail "no active backups to restore"
  if [ -n "$(opt all "$@")" ]; then :
  elif [ -n "$(opt id "$@")" ]; then ids="$(opt id "$@")"
  else ids="$(printf '%s\n' "$ids" | head -1)"; fi
  for id in $ids; do restore_backup "$id"; echo "restored backup $id."; done
  [ -n "$(opt all "$@")" ] && echo "GSD files are back to their state before the first gsd-hyb apply (config kept in .agents/gsd-hyb/)."
  return 0
}

# ------------------------------------------------------------------ worktrees

winpath() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

# prints "path<TAB>branch<TAB>head" for Antigravity subagent worktrees of this repo
worktrees() {
  local ag main
  ag="$(winpath "$HOME/.gemini/antigravity/worktrees")"; main="$(winpath "$ROOT")"
  git -C "$ROOT" worktree list --porcelain 2>/dev/null | awk -v ag="$ag/" -v main="$main" '
    function low(s) { return tolower(s) }
    /^worktree / { p = substr($0, 10); b = ""; h = "" }
    /^HEAD / { h = substr($0, 6) }
    /^branch / { b = substr($0, 8); sub(/^refs\/heads\//, "", b) }
    /^$/ { if (p != "" && low(p) != low(main) && index(low(p), low(ag)) == 1) print p "\t" b "\t" h; p = "" }
    END { if (p != "" && low(p) != low(main) && index(low(p), low(ag)) == 1) print p "\t" b "\t" h }'
}

# Caches that tools rebuild on their own (Python bytecode, test and linter caches, node_modules,
# OS files). They differ between worktree and project by nature and are never worth keeping.
CACHE_RX='(^|/)(__pycache__|\.pytest_cache|\.mypy_cache|\.ruff_cache|\.tox|node_modules)/|\.py[co]$|(^|/)(\.DS_Store|Thumbs\.db)$'

# wt_changed <worktree>: files the subagent changed relative to the worktree's own HEAD
# (tracked files modified or deleted, plus untracked files that are not ignored), without caches
wt_changed() {
  { git -c core.quotepath=off -C "$1" diff --name-only HEAD 2>/dev/null
    git -c core.quotepath=off -C "$1" ls-files --others --exclude-standard 2>/dev/null; } | sed '/^$/d' \
    | LC_ALL=C grep -Ev -e "$CACHE_RX" | LC_ALL=C sort -u
}

# sync_one <worktree>: bring .gsd/ artifacts written by a subagent into the project. Missing files
# are copied; a rewritten file is copied only when it is newer than the project's copy (the old
# one goes to .gsd-hyb/sync-backup/<stamp>/). Prints "copied|updated|conflict <rel>" lines.
# wt_ignored_gsd <worktree>: .gsd/ files git ignores (GSD ignores STATE.md, ROADMAP.md, ...).
# Antigravity copies them into each worktree, so only timestamps tell a rewrite from a stale copy.
wt_ignored_gsd() {
  git -c core.quotepath=off -C "$1" ls-files --others --ignored --exclude-standard -- .gsd 2>/dev/null | sed '/^$/d' | LC_ALL=C sort -u
}

# save_gsd_artifacts <message> <dry 0|1> <path>...: commit GSD artifacts under the given paths only
# (git commit --only): other staged changes stay staged and untouched. Prints one line, or nothing
# when there was nothing to commit.
save_gsd_artifacts() {
  local msg="$1" dry="$2" n h p
  shift 2
  [ "$(git -C "$ROOT" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || return 0
  # keep existing paths that git does not ignore (GSD's .gitignore ignores e.g. .gsd/STATE.md)
  set -- $(for p in "$@"; do [ -e "$ROOT/$p" ] && ! git -C "$ROOT" check-ignore -q -- "$p" 2>/dev/null && printf '%s\n' "$p"; done)
  [ $# -gt 0 ] || return 0
  n="$(git -C "$ROOT" status --porcelain -- "$@" 2>/dev/null | sed '/^$/d' | wc -l | tr -d ' ')"
  [ "$n" -gt 0 ] || return 0
  if [ "$dry" = 1 ]; then echo "would commit $n GSD file(s): $msg"; return 0; fi
  if git -C "$ROOT" add -A -- "$@" >/dev/null 2>&1 && git -C "$ROOT" commit -q -m "$msg" -- "$@" >/dev/null 2>&1; then
    h="$(git -C "$ROOT" rev-parse --short HEAD)"; echo "committed $n GSD file(s): $msg ($h)"
  else echo "WARNING: could not commit GSD files under $* (commit them yourself)"; fi
}

# stale_copy <worktree> <wt file> <project file>: true when Antigravity copied the file in at
# worktree creation (written within 20 s of the worktree's .git file) and the project's copy has
# changed since (is newer). Subagent edits come later, so they are never treated as stale.
stale_copy() {
  local c t
  [ -f "$2" ] && [ -f "$3" ] && [ -e "$1/.git" ] || return 1
  c="$(date -r "$1/.git" +%s 2>/dev/null)"; t="$(date -r "$2" +%s 2>/dev/null)"
  [ -n "$c" ] && [ -n "$t" ] || return 1
  [ "$t" -le $((c + 20)) ] && [ "$3" -nt "$2" ]
}

# in_head <rel> <wt file>: true when the worktree file is identical to the version committed in
# the project's HEAD (already safe in history, e.g. an older VERIFICATION.md a later run replaced)
in_head() {
  local h m
  [ -f "$2" ] || return 1
  h="$(git -C "$ROOT" rev-parse --verify --quiet "HEAD:$1" 2>/dev/null)" || return 1
  m="$(git -C "$ROOT" hash-object --path="$1" "$2" 2>/dev/null)" || return 1
  [ -n "$h" ] && [ "$h" = "$m" ]
}

# superseded <rel> <wt file> <project file>: true when dropping the worktree's .gsd/ file loses
# nothing: sync already saved this exact version in .gsd-hyb/sync-backup/, or gsd-hyb's scripts
# wrote it (generated_by: gsd-hyb ...) and the project's copy is newer (a later run rewrote it,
# e.g. the precheck of /refactor after the verifier's)
superseded() {
  local k
  case "$1" in .gsd/*) ;; *) return 1 ;; esac
  [ -f "$2" ] || return 1
  for k in "$STATE_DIR"/sync-backup/*/"$1"; do [ -f "$k" ] && cmp -s "$k" "$2" && return 0; done
  [ -f "$3" ] && [ "$3" -nt "$2" ] || return 1
  case "$(front_value "$2" generated_by)" in "gsd-hyb "*) return 0 ;; esac
  return 1
}

sync_one() {
  local wt="$1" rel bak ign
  ign="$(wt_ignored_gsd "$wt")"
  while IFS= read -r rel; do
    case "$rel" in .gsd/*) ;; *) continue ;; esac
    [ -f "$wt/$rel" ] || continue
    if [ ! -e "$ROOT/$rel" ]; then
      mkdir -p "$(dirname "$ROOT/$rel")"; cp -p "$wt/$rel" "$ROOT/$rel"; echo "copied $rel"
    elif ! cmp -s "$wt/$rel" "$ROOT/$rel"; then
      if [ "$wt/$rel" -nt "$ROOT/$rel" ]; then
        bak="$STATE_DIR/sync-backup/$SYNC_STAMP/$rel"; mkdir -p "$(dirname "$bak")"; cp -p "$ROOT/$rel" "$bak"
        cp -p "$wt/$rel" "$ROOT/$rel"; echo "updated $rel"
      elif ! printf '%s\n' "$ign" | grep -Fxq -- "$rel" && ! stale_copy "$wt" "$wt/$rel" "$ROOT/$rel" && ! in_head "$rel" "$wt/$rel"; then echo "conflict $rel"
      fi  # an ignored file older than the project's copy is a stale copy: nothing to bring back
    fi
  done <<EOF
$( { wt_changed "$wt"; printf '%s\n' "$ign"; } | sed '/^$/d' | LC_ALL=C sort -u)
EOF
}

print_rec() {  # print_rec <sync_one output> <worktree name>
  local line
  while IFS= read -r line; do
    case "$line" in
      copied\ *) echo "  recovered ${line#copied } from $2" ;;
      updated\ *) echo "  updated ${line#updated } from $2 (previous in .gsd-hyb/sync-backup/$SYNC_STAMP/)" ;;
    esac
  done <<EOF
$1
EOF
}

cmd_sync() {
  local n=0 p b h line
  SYNC_STAMP="$(date +%Y%m%d-%H%M%S)"
  while IFS="$(printf '\t')" read -r p b h; do
    [ -n "$p" ] && [ -d "$p" ] || continue
    while IFS= read -r line; do
      case "$line" in
        copied\ *) echo "$line  (from $b)"; n=$((n + 1)) ;;
        updated\ *) echo "$line  (newer copy from $b; previous saved in .gsd-hyb/sync-backup/$SYNC_STAMP/)"; n=$((n + 1)) ;;
        conflict\ *) echo "$line  (differs in $b and the project's copy is newer: left as is)" ;;
      esac
    done <<EOF
$(sync_one "$p")
EOF
  done <<EOF
$(worktrees)
EOF
  echo "sync: $n file(s) copied or updated."
  [ -f "$CONF" ] && ref_offer auto
  return 0
}

cmd_cleanup() {
  local dry=0 removed=0 freed=0 kept="" head p b h name reasons rel kb parent rec first cnt a bb ag
  [ -n "$(opt dry-run "$@")" ] && dry=1
  SYNC_STAMP="$(date +%Y%m%d-%H%M%S)"
  ag="$(winpath "$HOME/.gemini/antigravity/worktrees")"
  head="$(git -C "$ROOT" rev-parse HEAD)"
  while IFS="$(printf '\t')" read -r p b h; do
    [ -n "$p" ] && [ -d "$p" ] || continue
    name="$b"; [ -n "$name" ] || name="(detached ${h:0:7})"
    rec=""; [ $dry -eq 0 ] && rec="$(sync_one "$p")"
    reasons=""
    git -C "$ROOT" merge-base --is-ancestor "$h" "$head" 2>/dev/null || reasons="has commits not merged into the current branch"
    # Removing loses nothing when every file the subagent changed exists identically in the project
    # (Antigravity copies the project's uncommitted changes into each worktree).
    first=""; cnt=0
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      a="$p/$rel"; bb="$ROOT/$rel"
      [ ! -f "$a" ] && [ ! -f "$bb" ] && continue
      [ -f "$a" ] && [ -f "$bb" ] && cmp -s "$a" "$bb" && continue
      stale_copy "$p" "$a" "$bb" && continue
      in_head "$rel" "$a" && continue
      superseded "$rel" "$a" "$bb" && continue
      # dry run: a .gsd/ file that sync would copy (missing or older in the project) is not a loss
      if [ $dry -eq 1 ] && [ -f "$a" ]; then
        case "$rel" in .gsd/*) if [ ! -f "$bb" ] || [ "$a" -nt "$bb" ]; then continue; fi ;; esac
      fi
      [ -n "$first" ] || first="$rel"; cnt=$((cnt + 1))
    done <<EOF
$(wt_changed "$p")
EOF
    if [ $cnt -gt 0 ]; then
      [ $cnt -gt 1 ] && first="$first (+$((cnt - 1)) more)"
      reasons="${reasons:+$reasons; }has changes not present in the project: $first"
    fi
    if [ -n "$reasons" ]; then
      print_rec "$rec" "$name"
      kept="$kept
  kept $name -> $reasons"; continue; fi
    # the environment links precheck made: removed first, never followed
    if [ $dry -eq 0 ]; then [ -n "$CODE_PY" ] || CODE_PY="$(check_python)"; [ -z "$CODE_PY" ] || codetools envunlink "$p"; fi
    # size in bytes, as PowerShell counts it (du would count disk blocks)
    kb="$(find "$p" -type f -exec wc -c {} + 2>/dev/null | awk '$2 != "total" { s += $1 } END { printf "%d", s }')"; kb="${kb:-0}"
    if [ $dry -eq 1 ]; then awk -v n="$name" -v k="$kb" 'BEGIN { printf "would remove %s (%.1f MB)\n", n, k / 1048576 }'
      removed=$((removed + 1)); freed=$((freed + kb)); continue; fi
    if ! git -C "$ROOT" worktree remove --force "$p" >/dev/null 2>&1; then kept="$kept
  kept $name -> git worktree remove failed"; continue; fi
    [ -n "$b" ] && git -C "$ROOT" branch -d "$b" >/dev/null 2>&1
    # remove the per-conversation folder only when it is now empty and inside the worktrees root
    parent="$(dirname "$p")"
    case "$(winpath "$parent")" in "$ag"/?*) rmdir "$parent" 2>/dev/null ;; esac
    removed=$((removed + 1)); freed=$((freed + kb))
    print_rec "$rec" "$name"
  done <<EOF
$(worktrees)
EOF
  [ $dry -eq 0 ] && git -C "$ROOT" worktree prune >/dev/null 2>&1
  # a refactor whose commits were never checked (the chat skipped the gate): check them now
  if [ $dry -eq 0 ] && [ -f "$CONF" ] && [ -d "$STATE_DIR" ]; then
    for p in $(cd "$STATE_DIR" && ls -1 2>/dev/null | sed -n 's/^refactor-\(.*\)\.state$/\1/p' | LC_ALL=C sort); do
      [ "$(get_c status "$(ref_state "$p")")" = prepared ] || continue
      echo "gsd-hyb > the refactor of phase $p was never checked: running its gate"
      ref_gate "$p" unknown | sed 's/^/gsd-hyb > /'
    done
  fi
  # Phase close: commit GSD phase artifacts the workflow left uncommitted (plans, summaries, reports)
  # one commit per phase: GSD-STYLE scopes phase work with the phase number
  if [ -d "$ROOT/.gsd/phases" ]; then
    for p in $(cd "$ROOT/.gsd/phases" && for d in *; do [ -d "$d" ] && printf '%s\n' "$d"; done | LC_ALL=C sort); do
      rec="$(save_gsd_artifacts "docs(phase-$p): plans, summaries and reports" "$dry" ".gsd/phases/$p")"
      [ -n "$rec" ] && echo "gsd-hyb > $rec"
    done
  fi
  local nk; nk="$(printf '%s' "$kept" | grep -c 'kept ')"
  awk -v v="$([ $dry -eq 1 ] && echo 'would remove' || echo removed)" -v r="$removed" -v k="$freed" -v nk="$nk" \
    'BEGIN { printf "gsd-hyb cleanup: %s %d subagent worktree(s), %.1f MB freed; %d kept.\n", v, r, k / 1048576, nk }'
  [ -n "$kept" ] && printf '%s\n' "$kept" | sed '/^$/d'
  [ $dry -eq 0 ] && [ -f "$CONF" ] && [ -f "$ROOT/.gsd/ROADMAP.md" ] && handoff_write
  [ $dry -eq 0 ] && [ -f "$CONF" ] && { roles_offer; ref_offer; }
  return 0
}

# ------------------------------------------------------------------ JSON helper

json_tool() {
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import json' >/dev/null 2>&1; then echo python3; return; fi
  if command -v python >/dev/null 2>&1 && python -c 'import json' >/dev/null 2>&1; then echo python; return; fi
  if command -v node >/dev/null 2>&1; then echo node; return; fi
}

# claude_json <file>: prints is_error, cost, models, then "----" and the result text
claude_json() {
  local tool; tool="$(json_tool)"
  case "$tool" in
    python3|python) "$tool" - "$1" <<'PY'
import json, sys
# write UTF-8 whatever the console code page is (Windows Python defaults to cp1252 on a pipe)
try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("parse_error=1"); sys.exit(0)
print("is_error=%s" % ("1" if d.get("is_error") else "0"))
c = d.get("total_cost_usd")
print("cost=%s" % ("" if c is None else "%.2f" % float(c)))
print("models=%s" % ", ".join((d.get("modelUsage") or {}).keys()))
print("----")
sys.stdout.write(str(d.get("result") or ""))
PY
    ;;
    node) node -e '
const fs=require("fs"); let d;
try { d=JSON.parse(fs.readFileSync(process.argv[1],"utf8")) } catch(e) { console.log("parse_error=1"); process.exit(0) }
console.log("is_error="+(d.is_error?"1":"0"));
console.log("cost="+(d.total_cost_usd==null?"":Number(d.total_cost_usd).toFixed(2)));
console.log("models="+Object.keys(d.modelUsage||{}).join(", "));
console.log("----"); process.stdout.write(String(d.result||""));' "$1" ;;
    *) echo "no_json_tool=1" ;;
  esac
}

# ------------------------------------------------------------------ claude-run

claude_once() {  # claude_once <billing> <prompt file> <out> <err> args...
  local billing="$1" pf="$2" out="$3" err="$4"; shift 4
  ( cd "${CLAUDE_CWD:-$ROOT}" || exit 1
    if [ "$billing" = api ]; then ANTHROPIC_API_KEY="${GSD_HYB_ANTHROPIC_API_KEY:-}" claude "$@" < "$pf" > "$out" 2> "$err"
    else env -u ANTHROPIC_API_KEY claude "$@" < "$pf" > "$out" 2> "$err"; fi )
}

# Strict arguments: claude-run builds the prompt itself, so a wrong call must fail before any tokens are spent.
check_run_args() {
  local role="$1" mode="$2" phase="$3" plan="$4" errs="" usage k has_dbg=0 rx
  shift 4
  add_err() { if [ -n "$errs" ]; then errs="$errs; $1"; else errs="$1"; fi; }
  while [ $# -gt 0 ]; do
    case "$1" in
      --*)
        k="${1#--}"
        if ! in_list "$k" "role phase plan mode debug-state"; then
          add_err "unknown option --$k (claude-run writes the prompt itself; pass only the options shown)"
        fi
        [ "$k" = debug-state ] && has_dbg=1
        if [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; then shift 2; else
          in_list "$k" "role phase plan mode debug-state" && add_err "option --$k needs a value"; shift; fi ;;
      *) add_err "unexpected argument '$1'"; shift ;;
    esac
  done
  if [ -n "$phase" ] && ! printf '%s' "$phase" | grep -Eq '^[0-9]+(\.[0-9]+)?$'; then add_err "--phase must be a phase number (got '$phase')"; fi
  case "$role" in
    researcher) usage="claude-run --role researcher --phase <N> [--mode fix]   |   claude-run --role researcher --mode map"
      in_list "$mode" "research map fix" || add_err "--mode must be research, map or fix"
      [ "$mode" != map ] && [ -z "$phase" ] && add_err "--phase is required" ;;
    planner) usage="claude-run --role planner --phase <N> [--mode gaps|fix]"
      in_list "$mode" "standard gaps fix" || add_err "--mode must be standard, gaps or fix"
      [ -z "$phase" ] && add_err "--phase is required" ;;
    executor) usage="claude-run --role executor --phase <N> --plan .gsd/phases/<N>/<n>-PLAN.md"
      [ -z "$phase" ] && add_err "--phase is required"
      if [ -z "$plan" ]; then add_err "--plan is required"; elif [ ! -f "$ROOT/$plan" ]; then add_err "plan file not found: $plan"; fi ;;
    verifier) usage="claude-run --role verifier --phase <N>"
      [ -z "$phase" ] && add_err "--phase is required" ;;
    debugger) usage="claude-run --role debugger [--debug-state .gsd/DEBUG.md]" ;;
    acceptance|reviewer) usage="claude-run --role $role --phase <N>"
      [ -z "$phase" ] && add_err "--phase is required" ;;
    refactorer) usage="claude-run --role refactorer --phase <N> [--mode escalation]"
      in_list "$mode" "standard escalation" || add_err "--mode must be standard or escalation"
      [ -z "$phase" ] && add_err "--phase is required" ;;
    escalation) usage="claude-run --role escalation --phase <N>   |   claude-run --role escalation --debug-state .gsd/DEBUG.md"
      [ -z "$phase" ] && [ $has_dbg -eq 0 ] && add_err "--phase or --debug-state is required" ;;
  esac
  if [ -z "$errs" ] && [ -n "$phase" ] && ! { [ "$role" = researcher ] && [ "$mode" = map ]; }; then
    rx="phase[[:space:]]+0*${phase//./\\.}([^0-9.]|$)"
    if [ ! -f "$ROOT/.gsd/ROADMAP.md" ]; then add_err ".gsd/ROADMAP.md not found"
    elif ! tr -d '\r' < "$ROOT/.gsd/ROADMAP.md" | grep -Eiq "$rx"; then
      add_err "phase $phase is not in .gsd/ROADMAP.md: stop and tell the user (do not pick another phase)"; fi
  fi
  if [ -n "$errs" ]; then echo "status: error"; echo "error: $errs"; echo "usage: $usage"; exit 1; fi
  return 0
}

cmd_claude_run() {
  local role model effort perm mode billing_mode billing phase plan dbg prompt pf out err code budget
  local parsed is_err cost models result errtext started secs limit_rx st msg c
  role="$(opt role "$@")"
  in_list "$role" "$ROLES $OPT_ROLES $EXTRA_ROLES" || { echo "status: error"; echo "error: --role must be one of $ROLES $OPT_ROLES $EXTRA_ROLES"; exit 1; }
  role_enabled "$role" || { echo "status: error"; echo "error: role $role is off in .agents/gsd-hyb/config"; exit 1; }
  # the refactorer's one escalation always runs on Claude (refactor.escalation=ask|auto)
  local resc=""; [ "$role" = refactorer ] && [ "$(opt mode "$@")" = escalation ] && resc=1
  if [ -n "$resc" ]; then
    [ "$(ref_esc)" != off ] || { echo "status: error"; echo "error: refactor.escalation is off in .agents/gsd-hyb/config"; exit 1; }
  else
    [ "$(role_engine "$role")" = claude ] || { echo "status: error"; echo "error: role $role is not routed to claude in .agents/gsd-hyb/config"; exit 1; }
  fi
  command -v claude >/dev/null 2>&1 || { echo "status: error"; echo "error: the claude CLI is not installed or not on PATH"; exit 1; }
  [ -n "$(json_tool)" ] || { echo "status: error"; echo "error: claude-run needs python3, python or node to read Claude's JSON output"; exit 1; }
  model="$(get_c "$role.model")"; effort="$(get_c "$role.effort")"
  if [ -n "$resc" ]; then model="$(get_c refactor.escalation.model)"; effort="$(get_c refactor.escalation.effort)"; fi
  perm="$(get_c claude.permission.readonly)"; in_list "$role" "$CODE_ROLES" && perm="$(get_c claude.permission.code)"
  [ "$role" = acceptance ] && perm=dontAsk   # sandboxed: it may read and write only its own folder
  billing_mode="$(get_c claude.billing)"; budget="$(get_c claude.max_budget_usd)"
  phase="$(opt phase "$@")"; plan="$(opt plan "$@")"; dbg="$(opt debug-state "$@")"; mode="$(opt mode "$@")"
  if [ -z "$mode" ]; then [ "$role" = researcher ] && mode=research; in_list "$role" "planner refactorer" && mode=standard; fi
  check_run_args "$role" "$mode" "$phase" "$plan" "$@"
  local profs
  profs="$(run_profiles "$role" "$phase" "$plan")" || { echo "status: error"; echo "error: $profs"; exit 1; }
  [ -n "$dbg" ] || dbg=".gsd/DEBUG.md"
  # a plan stopped at a checkpoint: refused until the user's answer is recorded, then continued
  local cpid="" cprel="" cpf="" cont=""
  if [ "$role" = executor ]; then
    cpid="$(plan_id "$plan")"; cprel=".gsd/phases/$phase/$cpid-CHECKPOINT.md"; cpf="$ROOT/$cprel"
    cp_refresh "$phase"
    if [ -f "$cpf" ]; then
      case "$(cp_status "$cpf")" in
        open) echo "status: checkpoint"; echo "checkpoint: $cprel"
              echo "error: plan $cpid stopped at a checkpoint that has no answer yet (no tokens used): show $cprel to the user, then run checkpoint --phase $phase --plan $cpid --answer \"<the user's answer>\" and run this command again"
              exit 1 ;;
        answered) cont="
continuation: $cprel   (the user answered this plan's checkpoint: see GSD-HYB checkpoints in your agent definition)" ;;
      esac
    fi
  fi
  if [ "$role" = reviewer ] && [ "$(get_c reviewer)" != all ]; then
    local want p hit=""
    want="$(get_c reviewer | tr ',' ' ')"
    for p in $profs; do in_list "$p" "$want" && hit=1; done
    if [ -z "$hit" ]; then
      echo "gsd-hyb > reviewer: no plan of phase $phase has a profile in reviewer=$(get_c reviewer): skipped, no tokens used"
      echo "----"; echo "status: skipped"; exit 0
    fi
  fi
  # the refactorer works from the findings the scripts gathered: none, no call
  if [ "$role" = refactorer ]; then
    local ratt=1 rsf rtmp; [ -n "$resc" ] && ratt=2
    rsf="$(ref_state "$phase")"
    if [ "$(get_c status "$rsf")" != prepared ] || [ "$(get_c attempt "$rsf")" != "$ratt" ] \
        || [ "$(get_c pre "$rsf")" != "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" ]; then
      rtmp="$(mktemp)"; ref_prep "$phase" "$ratt" 0 > "$rtmp"; sed 's/^/gsd-hyb > /' "$rtmp"; rm -f "$rtmp"
      case "$REF_ST" in
        skipped) echo "----"; echo "status: skipped"; exit 0 ;;
        refused) echo "----"; echo "status: refused"; echo "error: $REF_ERR"; exit 1 ;;
      esac
    fi
  fi
  # build the prompt in a file: command substitution would drop the newlines between the parts
  pf="$(mktemp)"; out="$(mktemp)"; err="$(mktemp)"
  if in_list "$role" "$EXTRA_ROLES"; then slurp "$RUNTIME_DIR/prompts/$role.md" > "$out"
  elif [ "$role" = refactorer ]; then
    { printf 'Invocation:\n\n```\nphase: {{PHASE}}\ninput: .gsd/phases/{{PHASE}}/REFACTOR-INPUT.md\n```\n\n'
      slurp "$RUNTIME_DIR/prompts/refactorer.md"; } > "$out"
  else { slurp "$RUNTIME_DIR/prompts/_common.md"; slurp "$RUNTIME_DIR/prompts/$role.md"; } > "$out"; fi
  # shellcheck disable=SC2086
  profile_prompt "$role" $profs >> "$out"
  prompt="$(cat "$out"; printf x)"; prompt="${prompt%x}"
  prompt="${prompt//"{{PHASE}}"/$phase}"; prompt="${prompt//"{{PLAN}}"/$plan}"
  prompt="${prompt//"{{MODE}}"/$mode}"; prompt="${prompt//"{{DEBUG_STATE}}"/$dbg}"
  prompt="${prompt//"{{CONTINUATION}}"/$cont}"
  printf '%s' "$prompt" > "$pf"; : > "$out"
  if [ -n "${GSD_HYB_DRY_RUN:-}" ]; then
    echo "gsd-hyb > dry run role=$role model=$model effort=$effort permission=$perm profile=$(printf '%s' "$profs" | tr ' ' ',')"
    echo "----"; cat "$pf"; rm -f "$pf" "$out" "$err"; exit 0
  fi
  # the planner reads what the code already has (code.reuse=on)
  if [ "$role" = planner ] && reuse_phase_on "$phase"; then index_run "$phase" | sed 's/^/gsd-hyb > /'; fi
  # the planner may write RESEARCH.md itself when it skips research: remember the version before
  local rsum=""; [ "$role" = planner ] && [ -n "$phase" ] && rsum="$(research_sum "$phase")"
  if [ "$role" = verifier ] && [ -n "$phase" ]; then
    usage_snapshot "$phase" precheck > /dev/null
    precheck_run "$phase" 300 | sed 's/^/gsd-hyb > /'
  fi
  set -- -p --model "$model" --effort "$effort" --output-format json --permission-mode "$perm" --no-session-persistence
  # the researcher reads documentation, changelogs and registry pages
  if [ "$role" = researcher ]; then set -- "$@" --allowedTools WebSearch WebFetch; fi
  local sb="" CLAUDE_CWD=""
  if [ "$role" = acceptance ]; then
    # sandbox: a folder with SPEC, ROADMAP and the phase's plans only, so the code cannot be read
    sb="$(mktemp -d)"; mkdir -p "$sb/.gsd/phases/$phase"
    for c in SPEC.md ROADMAP.md; do [ -f "$ROOT/.gsd/$c" ] && cp "$ROOT/.gsd/$c" "$sb/.gsd/$c"; done
    while IFS= read -r c; do [ -n "$c" ] && cp "$ROOT/.gsd/phases/$phase/$c" "$sb/.gsd/phases/$phase/$c"; done <<EOF
$(phase_files "$phase" '-PLAN\.md$')
EOF
    CLAUDE_CWD="$sb"
    set -- "$@" --tools Read,Write,Edit,Glob,Grep --allowedTools "Write(./**)" "Edit(./**)"
  fi
  billing=subscription; [ "$billing_mode" = api ] && billing=api
  if [ "$billing" = api ] && [ -z "${GSD_HYB_ANTHROPIC_API_KEY:-}" ]; then
    echo "status: error"; echo "error: claude.billing=api but GSD_HYB_ANTHROPIC_API_KEY is not set (rerun /gsd-hyb for setup help)"; exit 1; fi
  limit_rx='(usage|session|weekly|5-hour)[^.]{0,20}limit|limit[^.]{0,20}(reached|exceeded)|hit your limit|quota|(^|[^0-9])429([^0-9]|$)'
  # the phase's first snapshot before its first Claude run, so report counts that run too
  if [ -n "$phase" ] && ! usage_has_phase "$phase"; then usage_snapshot "$phase" start > /dev/null; fi
  started="$(date +%s)"
  echo "gsd-hyb > claude-run role=$role model=$model effort=$effort permission=$perm billing=$billing profile=$(printf '%s' "$profs" | tr ' ' ',')"
  if [ "$billing" = api ] && [ -n "$budget" ]; then claude_once api "$pf" "$out" "$err" "$@" --max-budget-usd "$budget"; else claude_once "$billing" "$pf" "$out" "$err" "$@"; fi
  code=$?
  parsed="$(claude_json "$out")"
  is_err=0; { [ $code -ne 0 ] || printf '%s' "$parsed" | grep -q '^parse_error=1' || printf '%s' "$parsed" | grep -q '^is_error=1'; } && is_err=1
  result="$(printf '%s' "$parsed" | awk 'f { print } /^----$/ { f = 1 }')"
  errtext=""; if [ $is_err -eq 1 ]; then errtext="$result"; [ -n "$errtext" ] || errtext="$(cat "$err" "$out")"; fi
  if [ $is_err -eq 1 ] && [ "$billing_mode" = subscription-then-api ] && printf '%s' "$errtext" | grep -Eiq "$limit_rx"; then
    if [ -n "${GSD_HYB_ANTHROPIC_API_KEY:-}" ]; then
      echo "gsd-hyb > subscription limit reached: retrying the same call with API billing"
      billing=api
      if [ -n "$budget" ]; then claude_once api "$pf" "$out" "$err" "$@" --max-budget-usd "$budget"; else claude_once api "$pf" "$out" "$err" "$@"; fi
      code=$?; parsed="$(claude_json "$out")"
      is_err=0; { [ $code -ne 0 ] || printf '%s' "$parsed" | grep -q '^parse_error=1' || printf '%s' "$parsed" | grep -q '^is_error=1'; } && is_err=1
      result="$(printf '%s' "$parsed" | awk 'f { print } /^----$/ { f = 1 }')"
      errtext=""; if [ $is_err -eq 1 ]; then errtext="$result"; [ -n "$errtext" ] || errtext="$(cat "$err" "$out")"; fi
    else errtext="$errtext (fallback to API billing skipped: GSD_HYB_ANTHROPIC_API_KEY is not set)"; fi
  fi
  secs=$(( $(date +%s) - started ))
  if [ -n "$sb" ]; then
    # bring back only what the acceptance role may write; old checks are replaced
    if [ -f "$sb/.gsd/phases/$phase/ACCEPTANCE.md" ]; then cp "$sb/.gsd/phases/$phase/ACCEPTANCE.md" "$ROOT/.gsd/phases/$phase/ACCEPTANCE.md"; fi
    if [ -d "$sb/.gsd/phases/$phase/checks" ]; then
      rm -rf "$ROOT/.gsd/phases/$phase/checks"; cp -R "$sb/.gsd/phases/$phase/checks" "$ROOT/.gsd/phases/$phase/checks"
    fi
    rm -rf "$sb"
  fi
  cost="$(printf '%s' "$parsed" | sed -n 's/^cost=//p')"; models="$(printf '%s' "$parsed" | sed -n 's/^models=//p')"
  mkdir -p "$STATE_DIR"
  printf '%s\t%s\t%s\t%s\t%s\t%ss\t%s\t%s\t%s\n' "$(now_iso)" "$role" "$model" "$effort" "$billing" "$secs" "$cost" \
    "$([ $is_err -eq 1 ] && echo error || echo ok)" "$phase" >> "$STATE_DIR/claude-runs.log"
  [ -n "$phase" ] && usage_snapshot "$phase" "claude-$role" > /dev/null
  rm -f "$pf" "$out" "$err"
  printf 'gsd-hyb > billing=%s duration=%ss cost_usd=%s%s\n' "$billing" "$secs" "$cost" "$([ "$billing" = subscription ] && echo ' (list price, covered by the subscription)')"
  [ -n "$phase" ] && phase_cost_warning "$phase" | sed 's/^/gsd-hyb > /'
  if [ -n "$models" ]; then
    echo "gsd-hyb > models used: $models"
    case ", $models, " in *", $model, "*) ;; *) echo "gsd-hyb > WARNING: configured model $model does not appear in the models used";; esac
  fi
  # the refactorer's commits are checked by the gate whatever the reply says (even on an error)
  if [ "$role" = refactorer ]; then
    st=error
    if [ $is_err -eq 0 ]; then
      st="$(printf '%s\n' "$result" | sed -n 's/^[[:space:]]*`*[[:space:]]*status:[[:space:]]*\([A-Za-z_-]*\).*/\1/p' | tail -n 1 | tr 'A-Z' 'a-z')"
      [ -n "$st" ] || st=unknown
    fi
    c="$(mktemp)"; ref_gate "$phase" "$st" > "$c"; sed 's/^/gsd-hyb > /' "$c"; rm -f "$c"
    echo "----"
    if [ $is_err -eq 1 ]; then echo "error: $(printf '%s' "$errtext" | tr -s '\r\n\t ' ' ')"; else printf '%s\n' "$result"; fi
    ref_contract "$phase"
    if [ "$REF_NEXT" = escalate ] && [ -z "$resc" ]; then
      echo "gsd-hyb > refactor.escalation=auto: one more attempt on $(ref_esc_label)"
      exec "${BASH:-bash}" "$RUNTIME_DIR/gsd-hyb.sh" claude-run --role refactorer --phase "$phase" --mode escalation
    fi
    [ "$REF_NEXT" != error ] || exit 1
    exit 0
  fi
  if [ $is_err -eq 1 ]; then echo "----"; echo "status: error"; echo "error: $(printf '%s' "$errtext" | tr -s '\r\n\t ' ' ')"; exit 1; fi
  st="$(printf '%s\n' "$result" | sed -n 's/^[[:space:]]*`*[[:space:]]*status:[[:space:]]*\([A-Za-z_-]*\).*/\1/p' | tail -n 1 | tr 'A-Z' 'a-z')"
  if [ -z "$st" ]; then
    echo "----"; printf '%s\n' "$result"
    echo "status: error"
    echo "error: Claude finished but its reply has no Return Contract (status: line); check the files it was asked to write"
    exit 1
  fi
  # the executor stopped: its checkpoint file is the record the next run continues from
  if [ "$role" = executor ] && [ -n "$phase" ]; then
    if in_list "$st" "checkpoint blocked needs_input"; then
      if [ ! -f "$cpf" ] || [ "$(cp_status "$cpf")" != open ]; then cp_write "$cpf" "$phase" "$cpid" "$st" "$result"; fi
      echo "gsd-hyb > checkpoint: $cprel (open): show it to the user, then run checkpoint --phase $phase --plan $cpid --answer \"<the user's answer>\""
    else cp_refresh "$phase"; fi
  fi
  # GSD's own commit steps (e.g. /plan step 9) are done here, so they cannot be skipped
  if [ -n "$phase" ] && ! in_list "$st" "error blocked needs_input checkpoint"; then
    # messages and paths as in GSD's own workflows (research-phase step 5, plan step 9, verify)
    case "$role" in
      researcher) msg="docs(phase-$phase): research complete" ;;
      planner) msg="docs(phase-$phase): create execution plans" ;;
      verifier) msg="docs(phase-$phase): verification report" ;;
      executor) msg="docs(phase-$phase): plan summary" ;;
      acceptance) msg="docs(phase-$phase): acceptance criteria" ;;
      reviewer) msg="docs(phase-$phase): quality review" ;;
      *) msg="docs(phase-$phase): $role report" ;;
    esac
    if [ "$role" = planner ]; then c="$(save_gsd_artifacts "$msg" 0 ".gsd/phases/$phase" .gsd/STATE.md)"
    else c="$(save_gsd_artifacts "$msg" 0 ".gsd/phases/$phase")"; fi
    [ -n "$c" ] && echo "gsd-hyb > $c"
    lint_phase "$phase" | sed 's/^/gsd-hyb > /'
    # the Dependencies table on the public registries (no tokens); errors: one researcher fix
    if [ "$role" = researcher ] && [ "$mode" != map ] && deps_registry_on; then
      c="$(deps_check_run "$phase")"
      printf '%s\n' "$c" | sed 's/^/gsd-hyb > /'
      case "$c" in
        *"next: fix the research once"*)
          if [ "$mode" = research ]; then
            echo "----"; printf '%s\n' "$result"
            echo "gsd-hyb > deps-check found errors: running the researcher once more with --mode fix"
            exec "${BASH:-bash}" "$RUNTIME_DIR/gsd-hyb.sh" claude-run --role researcher --phase "$phase" --mode fix
          fi ;;
      esac
    fi
    # a RESEARCH.md the planner wrote or changed: its Dependencies table on the registries too
    # (errors: plan-check below blocks /execute and gives the planner its one fix)
    if [ "$role" = planner ] && [ "$(research_sum "$phase")" != "$rsum" ] && [ -f "$ROOT/.gsd/phases/$phase/RESEARCH.md" ] \
       && deps_registry_on; then
      deps_check_run "$phase" | sed '/^next: fix the research once/d; s/^/gsd-hyb > /'
    fi
    if [ "$role" = planner ] && [ "$(get_c plan_check)" = on ]; then
      c="$(plan_check_run "$phase")"
      printf '%s\n' "$c" | sed 's/^/gsd-hyb > /'
      case "$c" in
        *"next: fix the plans once"*)
          echo "----"; printf '%s\n' "$result"
          echo "gsd-hyb > plan-check found errors: running the planner once more with --mode fix"
          exec "${BASH:-bash}" "$RUNTIME_DIR/gsd-hyb.sh" claude-run --role planner --phase "$phase" --mode fix ;;
      esac
    fi
  fi
  echo "----"
  printf '%s\n' "$result"
}

# ------------------------------------------------------------------ lint

# lint_phase <phase>: check the profile frontmatter of the phase's plans and reports; prints a
# report and returns 1 when there are problems
lint_phase() {
  local phase="$1" d allowed f p n=0 probs="" legacy=0 rel
  d="$(prof_default)"; allowed="$(prof_allowed)"
  has_key project.profile || legacy=1   # gsd-hyb 1.0 config: reports may predate profiles
  add_p() { probs="${probs}$1
"; }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$((n + 1)); rel=".gsd/phases/$phase/$f"
    p="$(front_value "$ROOT/$rel" profile)"
    if [ -z "$p" ]; then
      case "$f" in
        *-PLAN.md) [ "$d" = auto ] && add_p "$rel: no profile: and project.profile is auto" ;;
        *) [ $legacy -eq 1 ] || add_p "$rel: does not declare the profile it applied (profile: in the frontmatter)" ;;
      esac
    elif ! in_list "$p" "$allowed"; then add_p "$rel: profile '$p' is not in project.profiles ($(commas "$allowed"))"
    elif [ -z "$(prof_file "$p")" ]; then add_p "$rel: profile file not found: .agents/gsd-hyb/profiles/$p.md"; fi
  done <<EOF
$(phase_files "$phase" '(-PLAN|-SUMMARY|^VERIFICATION)\.md$')
EOF
  if [ -z "$probs" ]; then echo "lint: ok ($n files)"; return 0; fi
  echo "lint: $(printf '%s' "$probs" | grep -c .) problem(s) in $n files"
  printf '%s' "$probs" | sed 's/^/  - /'
  return 1
}

cmd_lint_artifacts() {
  local phase="" usage="usage: lint-artifacts --phase <N>"
  while [ $# -gt 0 ]; do
    case "$1" in
      --phase) { [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; } || fail "$usage"; phase="$2"; shift 2 ;;
      *) fail "$usage" ;;
    esac
  done
  printf '%s' "$phase" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || fail "$usage"
  [ -f "$CONF" ] || fail "no config"
  [ -d "$ROOT/.gsd/phases/$phase" ] || fail "phase directory not found: .gsd/phases/$phase"
  usage_snapshot "$phase" wave > /dev/null
  code_format "$phase"
  local rc=0
  deps_guard "$phase" || rc=1
  if reuse_phase_on "$phase"; then index_run "$phase"; fi
  cp_sync "$phase"; cp_refresh "$phase"; cp_note "$phase"
  lint_phase "$phase" || rc=1
  wave_next "$phase"
  [ $rc -eq 0 ] || exit 1
}

# ------------------------------------------------------------------ metrics and checks

now_iso() { if [ -n "${GSD_HYB_NOW:-}" ]; then printf '%s' "$GSD_HYB_NOW"; else date +%Y-%m-%dT%H:%M:%S; fi; }

# phase_arg <usage> args...: the value of --phase (a phase number), or fail with the usage line
phase_arg() {
  local u="$1" p=""; shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --phase) { [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; } || fail "$u"; p="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  printf '%s' "$p" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || fail "$u"
  printf '%s' "$p"
}

# phases: phase folders under .gsd/phases, in numeric order (1, 2, 2.1, 10)
phases() {
  [ -d "$ROOT/.gsd/phases" ] || return 0
  (cd "$ROOT/.gsd/phases" && ls -1 2>/dev/null) | grep -E '^[0-9]+(\.[0-9]+)?$' \
    | awk -F. '{ printf "%012d %012d %s\n", $1, ($2 == "" ? -1 : $2) + 1, $0 }' | LC_ALL=C sort | awk '{ print $3 }'
}

# usage_values: "<gemini 5h remaining> <gemini weekly remaining>" (fractions) from `agy usage`,
# empty when unavailable. GSD_HYB_USAGE_FILE=<json> reads a saved reply instead; =none disables.
usage_values() {
  local f="${GSD_HYB_USAGE_FILE:-}" tool tmp=""
  [ "$f" = none ] && return 0
  tool="$(json_tool)"; [ -n "$tool" ] || return 0
  if [ -z "$f" ]; then
    command -v agy >/dev/null 2>&1 || return 0
    tmp="$(mktemp)"; agy usage --output-format json > "$tmp" 2>/dev/null; f="$tmp"
  fi
  if [ -f "$f" ]; then
    case "$tool" in
      python3|python) "$tool" -c '
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8-sig"))
    b = {x["id"]: x.get("remaining_fraction") for g in d["command"]["data"]["groups"] for x in g["buckets"]}
    a, w = b.get("gemini-5h"), b.get("gemini-weekly")
    if a is not None and w is not None:
        print("%.6f %.6f" % (float(a), float(w)))
except Exception:
    pass' "$f" 2>/dev/null ;;
      node) node -e '
try {
  let t = require("fs").readFileSync(process.argv[1], "utf8").replace(/^﻿/, "");
  const b = {}; for (const g of JSON.parse(t).command.data.groups) for (const x of g.buckets) b[x.id] = x.remaining_fraction;
  const a = b["gemini-5h"], w = b["gemini-weekly"];
  if (a != null && w != null) console.log(Number(a).toFixed(6) + " " + Number(w).toFixed(6));
} catch (e) {}' "$f" 2>/dev/null ;;
    esac
  fi
  [ -n "$tmp" ] && rm -f "$tmp"
  return 0
}

# pct <fraction>: percentage with one decimal, rounded half up (same rule as the PowerShell script)
pct() { awk -v x="$1" 'BEGIN { t = int(x * 1000 + 0.5); printf "%d.%d", int(t / 10), t % 10 }'; }

# claude_usage_values: "<5h left> <week left>" of the Claude subscription as fractions, read from
# `claude -p "/usage"` (built-in command: no model call, no tokens), or from the text file in
# GSD_HYB_CLAUDE_USAGE_FILE (none = off). Only with claude.billing=subscription.
claude_usage_values() {
  local f="${GSD_HYB_CLAUDE_USAGE_FILE:-}" txt tmo=""
  [ "$f" = none ] && return 0
  if [ -n "$f" ]; then [ -f "$f" ] || return 0; txt="$(cat "$f")"
  else
    [ -f "$CONF" ] && [ "$(get_c claude.billing)" = subscription ] || return 0
    command -v claude >/dev/null 2>&1 || return 0
    command -v timeout >/dev/null 2>&1 && tmo="timeout 60"
    # shellcheck disable=SC2086
    txt="$(cd "$ROOT" && MSYS_NO_PATHCONV=1 env -u ANTHROPIC_API_KEY $tmo claude -p "/usage" --output-format text \
      --no-session-persistence < /dev/null 2>/dev/null)"
  fi
  printf '%s\n' "$txt" | tr -d '\r' | LC_ALL=C awk '
    /^Current session: [0-9]+% used/ { s = $3; sub(/%/, "", s) }
    /^Current week \(all models\): [0-9]+% used/ { w = $5; sub(/%/, "", w) }
    END { if (s != "" && w != "") printf "%.6f %.6f\n", (100 - s) / 100, (100 - w) / 100 }'
}

# usage_snapshot <phase> <event>: append a quota snapshot to .gsd-hyb/usage.log: time, phase,
# event, Gemini 5h and weekly left, Claude 5h and weekly left ("-" when unknown); prints the 4 values
# (time, phase, event, 5h remaining, weekly remaining); prints the values, nothing when unavailable
usage_snapshot() {
  local g c g5=- gw=- c5=- cw=-
  g="$(usage_values)"; c="$(claude_usage_values)"
  [ -n "$g$c" ] || return 0
  [ -n "$g" ] && { g5="${g% *}"; gw="${g#* }"; }
  [ -n "$c" ] && { c5="${c% *}"; cw="${c#* }"; }
  mkdir -p "$STATE_DIR"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(now_iso)" "$1" "$2" "$g5" "$gw" "$c5" "$cw" >> "$STATE_DIR/usage.log"
  printf '%s %s %s %s' "$g5" "$gw" "$c5" "$cw"
}

# usage_has_phase <phase>: true when .gsd-hyb/usage.log already has a snapshot of the phase
usage_has_phase() {
  [ -f "$STATE_DIR/usage.log" ] || return 1
  tr -d '\r' < "$STATE_DIR/usage.log" | awk -F '\t' -v p="$1" '$2 == p { f = 1; exit } END { exit !f }'
}

cmd_mark() {
  local phase event v m
  phase="$(phase_arg "usage: mark --phase <N> [--event <name>]" "$@")" || exit 1
  event="$(opt event "$@")"; event="${event:-mark}"
  printf '%s' "$event" | grep -Eq '^[a-z0-9-]+$' || fail "--event must be lowercase letters, digits or -"
  v="$(usage_snapshot "$phase" "$event")"
  if [ -z "$v" ]; then echo "mark: no quota available (agy and claude /usage gave no reply): nothing recorded"; return 0; fi
  # shellcheck disable=SC2086
  set -- $v
  m=""
  [ "$1" != - ] && m="Gemini 5h $(pct "$1")% left, weekly $(pct "$2")% left"
  [ "$3" != - ] && m="${m:+$m; }Claude 5h $(pct "$3")% left, weekly $(pct "$4")% left"
  echo "mark: phase $phase, $event: $m"
}

# ---- precheck

# verify_split <cmd|judge> <verify text>: the command lines, or everything from the first manual: or
# rubric: line on (for the verifier: prose, never run)
verify_split() {
  printf '%s\n' "$2" | LC_ALL=C awk -v w="$1" 'BEGIN { j = 0; want = (w == "judge") }
    !j && tolower($0) ~ /^[ \t]*(manual|rubric):/ { j = 1 } j == want { print }'
}
# plan_tasks <plan file>: per task "T<TAB>type<TAB>name", then "C<TAB>line" for each line of its
# <verify> command (blank edges, common indent, a code fence or single backticks removed), then
# "F<TAB>path" for each entry of <files>
plan_tasks() {
  LC_ALL=C awk -v BOM="$BOM" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function inner(buf, tag,   o, s, c) {
      o = index(buf, "<" tag ">"); if (!o) return ""
      s = substr(buf, o + length(tag) + 2); c = index(s, "</" tag ">"); if (c) s = substr(s, 1, c - 1)
      return s
    }
    function emitcmd(v,   n, L, s, e, i, m, t) {
      n = split(v, L, "\n")
      s = 1; while (s <= n && L[s] ~ /^[ \t]*$/) s++
      e = n; while (e >= s && L[e] ~ /^[ \t]*$/) e--
      if (s > e) return
      if (e > s && trim(L[s]) ~ /^(```|~~~)/ && trim(L[e]) ~ /^(```|~~~)$/) {
        s++; e--
        while (s <= e && L[s] ~ /^[ \t]*$/) s++
        while (e >= s && L[e] ~ /^[ \t]*$/) e--
      }
      m = -1
      for (i = s; i <= e; i++) if (L[i] !~ /^[ \t]*$/) { match(L[i], /^[ \t]*/); if (m < 0 || RLENGTH < m) m = RLENGTH }
      for (i = s; i <= e; i++) {
        t = substr(L[i], m + 1); sub(/[ \t]+$/, "", t)
        if (s == e && t ~ /^`[^`]+`$/) t = substr(t, 2, length(t) - 2)
        print "C\t" t
      }
    }
    function emit(   nm, f, n, L, i) {
      nm = inner(buf, "name"); gsub(/\n/, " ", nm); print "T\t" ty "\t" trim(nm)
      print "D\t" (inner(buf, "done") ~ /[^ \t\n]/ ? 1 : 0)
      emitcmd(inner(buf, "verify"))
      f = inner(buf, "files"); n = split(f, L, "\n")
      for (i = 1; i <= n; i++) { t = trim(L[i]); gsub(/`/, "", t); sub(/^\.\//, "", t); if (t != "") print "F\t" t }
    }
    { if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); sub(/\r$/, "") }
    !intask && /<task[ >]/ {
      intask = 1; buf = ""; ty = ""
      if (match($0, /type="[^"]*"/)) ty = substr($0, RSTART + 6, RLENGTH - 7)
    }
    intask { buf = buf $0 "\n" }
    intask && /<\/task>/ { intask = 0; emit() }' "$1"
}

# run_check <out file> <timeout s> <program> args...: run from the project root with stdin closed,
# output (stdout and stderr) to the file; prints the exit code (124 = timed out)
run_check() {
  local out="$1" t="$2" rc; shift 2
  if command -v timeout >/dev/null 2>&1; then
    (cd "$ROOT" && PYTHONIOENCODING=utf-8 PYTHONUTF8=1 timeout "$t" "$@" < /dev/null > "$out" 2>&1); rc=$?
  else (cd "$ROOT" && PYTHONIOENCODING=utf-8 PYTHONUTF8=1 "$@" < /dev/null > "$out" 2>&1); rc=$?; fi
  echo "$rc"
}

# out_tail <file> <lines>: the last lines of a command's output (CR and ANSI colours removed,
# trailing blank lines dropped)
out_tail() {
  tr -d '\r' < "$1" | sed "s/$(printf '\033')\[[0-9;]*[A-Za-z]//g" \
    | awk '{ L[++n] = $0 } END { while (n > 0 && L[n] ~ /^[ \t]*$/) n--; s = n - '"$2"' + 1; if (s < 1) s = 1; for (i = s; i <= n; i++) print L[i] }'
}

# check_python: a Python interpreter that works (python3 first), empty when none
check_python() {
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then echo python3
  elif command -v python >/dev/null 2>&1 && python -c 'import sys' >/dev/null 2>&1; then echo python; fi
}
check_powershell() { if command -v powershell >/dev/null 2>&1; then echo powershell; elif command -v pwsh >/dev/null 2>&1; then echo pwsh; fi; }

# fm_skip: awk prologue that drops a BOM, CRs and a leading YAML frontmatter (sets SKIP for those lines)
FM_AWK='{ if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); sub(/\r$/, "") }
  NR == 1 && $0 == "---" { infm = 1; next }
  infm { if ($0 == "---") infm = 0; next }'
FENCE_AWK='{ match($0, /^ */); if (RLENGTH <= 3 && substr($0, RLENGTH + 1) ~ /^(```|~~~)/) { fence = !fence; next } }'

text_words() { LC_ALL=C awk -v BOM="$BOM" "$FM_AWK"' { n += NF } END { print n + 0 }' "$1"; }
text_headings() {
  LC_ALL=C awk -v BOM="$BOM" -v F="$2" "$FM_AWK $FENCE_AWK"'
    !fence && /^#+([ \t]|$)/ { match($0, /^#+/); l = RLENGTH
      if (l <= 6) { if (p && l > p + 1) print F ":" NR ": heading jumps from h" p " to h" l; p = l } }' "$1"
}
text_links() {  # prints "<line><TAB><target>" for every relative link target
  LC_ALL=C awk -v BOM="$BOM" "$FM_AWK $FENCE_AWK"'
    !fence { s = $0
      while ((i = index(s, "](")) > 0) {
        s = substr(s, i + 2); c = index(s, ")"); if (!c) break
        t = substr(s, 1, c - 1); s = substr(s, c + 1); gsub(/^[ \t]+|[ \t]+$/, "", t)
        if (substr(t, 1, 1) == "<") { t = substr(t, 2); sub(/>.*$/, "", t) } else sub(/[ \t].*$/, "", t)
        if (t == "" || t ~ /^#/ || t ~ /^[A-Za-z][A-Za-z0-9+.-]*:/) continue
        sub(/[#?].*$/, "", t); gsub(/%20/, " ", t); if (t != "") print NR "\t" t
      } }' "$1"
}
text_banned() {  # text_banned <file> <rel> <terms file>
  LC_ALL=C awk -v BOM="$BOM" -v F="$2" -v TF="$3" '
    BEGIN { while ((getline l < TF) > 0) { sub(/\r$/, "", l); if (NR0++ == 0 && index(l, BOM) == 1) l = substr(l, 4)
              gsub(/^[ \t]+|[ \t]+$/, "", l); if (l != "" && substr(l, 1, 1) != "#") { T[++nt] = l; LT[nt] = tolower(l) } } }
    '"$FM_AWK"'
    { low = tolower($0); for (i = 1; i <= nt; i++) if (index(low, LT[i])) print F ":" NR ": banned term \047" T[i] "\047" }' "$1"
}

# precheck_run <phase> <timeout>: runs the checks and writes .gsd/phases/<N>/PRECHECK.md; prints the
# summary line and one line per failure
precheck_run() {
  local phase="$1" to="$2" dir="$ROOT/.gsd/phases/$1" md body tmp out f rec kind ty name cmd files="" rc st n
  local np=0 nf=0 nm=0 ns=0 have=0 fails="" profs="" p d chk checks="" commit py psh tf rel rels ext probs cnt rels_now
  md="$(mktemp)"; body="$(mktemp)"; tmp="$(mktemp)"; out="$(mktemp)"
  commit="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"; commit="${commit:-none}"
  env_link
  add_fail() { fails="${fails}  - $1
"; }
  # result section of one command: status line, command, output tail
  emit_run() {  # emit_run <title> <command text> <exit code> <output file>
    local title="$1" ctext="$2" code="$3" lines=20
    case "$code" in
      0) st="PASS"; np=$((np + 1)); lines=5 ;;
      124) st="TIMEOUT (after ${to}s)"; nf=$((nf + 1)); add_fail "TIMEOUT $title" ;;
      127) st="NOT A COMMAND (exit 127)"; ns=$((ns + 1)); add_fail "NOT A COMMAND $title" ;;
      258) st="NOT A COMMAND (bash syntax error: keep only the command in <verify>, the expected output in <done>)"
           ns=$((ns + 1)); add_fail "NOT A COMMAND $title (bash syntax error)" ;;
      *) st="FAIL (exit $code)"; nf=$((nf + 1)); add_fail "FAIL $title (exit $code)" ;;
    esac
    { printf '### %s: %s\n\n~~~~\n%s\n~~~~\n\n' "$title" "$st" "$ctext"
      if [ -s "$4" ] && [ -n "$(out_tail "$4" "$lines")" ]; then printf 'Output (last %s lines):\n\n~~~~\n%s\n~~~~\n\n' "$lines" "$(out_tail "$4" "$lines")"
      else printf 'Output: none.\n\n'; fi; } >> "$body"
  }
  # --- task commands
  printf '## Task commands\n\n' >> "$body"
  run_task() {
    [ "$have" = 1 ] || return 0
    local title="$f: $name"
    case "$ty" in
      *checkpoint*) nm=$((nm + 1)); printf '### %s: MANUAL (%s task)\n\n' "$title" "$ty" >> "$body"; return 0 ;;
    esac
    if [ -z "$cmd" ]; then nm=$((nm + 1)); printf '### %s: NO VERIFY\n\nThe task has no <verify> command.\n\n' "$title" >> "$body"; return 0; fi
    local judge; judge="$(verify_split judge "$cmd")"; cmd="$(verify_split cmd "$cmd")"
    if [ -n "$judge" ]; then nm=$((nm + 1)); printf '### %s: MANUAL\n\n~~~~\n%s\n~~~~\n\n' "$title" "$judge" >> "$body"; fi
    [ -n "$cmd" ] || return 0
    # a <verify> that mixes the command with prose (e.g. "pytest (exit 0)") is not valid shell
    if ! "${BASH:-bash}" -n -c "$cmd" < /dev/null > "$out" 2>&1; then rc=258
    else rc="$(run_check "$out" "$to" "${BASH:-bash}" -c "exec 2>&1
$cmd")"; fi
    emit_run "$title" "$cmd" "$rc" "$out"
  }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    name=""; ty=""; cmd=""; have=0
    plan_tasks "$dir/$f" > "$tmp"
    while IFS= read -r rec; do
      kind="${rec%%	*}"; rec="${rec#*	}"
      case "$kind" in
        T) run_task; have=1; ty="${rec%%	*}"; name="${rec#*	}"; cmd="" ;;
        C) cmd="${cmd:+$cmd
}$rec" ;;
        F) case "
$files
" in *"
$rec
"*) ;; *) files="${files:+$files
}$rec" ;; esac ;;
      esac
    done < "$tmp"
    run_task
  done <<EOF
$(phase_files "$phase" '-PLAN\.md$')
EOF
  # --- profile checks
  d="$(prof_default)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    p="$(front_value "$dir/$f" profile)"; [ -n "$p" ] || p="$d"
    in_list "$p" "$profs" || profs="${profs:+$profs }$p"
  done <<EOF
$(phase_files "$phase" '-PLAN\.md$')
EOF
  [ -n "$profs" ] || profs="$d"
  for p in $profs; do
    [ "$p" = auto ] && continue
    [ -n "$(prof_file "$p")" ] || continue
    for chk in $(front_value "$(prof_file "$p")" checks | tr ',[]' '   '); do in_list "$chk" "$checks" || checks="${checks:+$checks }$chk"; done
  done
  printf '## Profile checks\n\n' >> "$body"
  if [ -z "$checks" ]; then printf 'None: the profiles of this phase (%s) define no checks.\n\n' "$(commas "$profs")" >> "$body"; fi
  # text files listed in the plans' <files>
  rels=""
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case "$rel" in /*|[A-Za-z]:*|*'*'*) continue ;; esac
    [ -f "$ROOT/$rel" ] || continue
    rels="${rels:+$rels
}$rel"
  done <<EOF
$files
EOF
  for chk in $checks; do
    probs="$(mktemp)"; : > "$probs"; cnt=0
    case "$chk" in
      words|headings|links|banned|assets) ;;
      *) ns=$((ns + 1)); printf '### %s: SKIP (unknown check; built-in: words, headings, links, banned, assets)\n\n' "$chk" >> "$body"; rm -f "$probs"; continue ;;
    esac
    if [ "$chk" = banned ] && [ ! -f "$ROOT/.gsd/checks/banned.txt" ]; then
      ns=$((ns + 1)); printf '### banned: SKIP (no .gsd/checks/banned.txt: one term per line)\n\n' >> "$body"; rm -f "$probs"; continue
    fi
    if [ "$chk" = assets ]; then
      # every asset row of ASSETS.md: file present, size and format as listed (tools/asset.py)
      py="$(check_python)"
      if [ ! -f "$ROOT/ASSETS.md" ]; then ns=$((ns + 1)); printf '### assets: SKIP (no ASSETS.md at the project root)\n\n' >> "$body"; rm -f "$probs"; continue; fi
      if [ -z "$py" ]; then ns=$((ns + 1)); printf '### assets: SKIP (no python)\n\n' >> "$body"; rm -f "$probs"; continue; fi
      (cd "$ROOT" && "$py" "$RUNTIME_DIR/tools/asset.py" check ASSETS.md . 2>&1) | tr -d '\r' > "$out"
      grep -v '^#assets ' "$out" | grep . >> "$probs"
      cnt="$(sed -n 's/^#assets \([0-9]*\) .*/\1/p' "$out")"; [ -n "$cnt" ] || cnt=0
      [ "$cnt" -eq 0 ] && [ -s "$probs" ] && cnt=1
      if [ "$cnt" -eq 0 ]; then ns=$((ns + 1)); printf '### assets: SKIP (no rows with a Path and a Size or Format column in ASSETS.md)\n\n' >> "$body"; rm -f "$probs"; continue; fi
      rels_now=""
    else rels_now="$rels"; fi
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      ext="$(printf '%s' "${rel##*.}" | tr 'A-Z' 'a-z')"
      case "$chk:$ext" in
        words:md|words:markdown|words:txt) printf '%s words  %s\n' "$(text_words "$ROOT/$rel")" "$rel" >> "$probs"; cnt=$((cnt + 1)) ;;
        headings:md|headings:markdown) text_headings "$ROOT/$rel" "$rel" >> "$probs"; cnt=$((cnt + 1)) ;;
        links:md|links:markdown) cnt=$((cnt + 1))
          while IFS="$(printf '\t')" read -r n t; do
            [ -n "$n" ] || continue
            case "$t" in /*) tf="$ROOT$t" ;; *) tf="$(dirname "$ROOT/$rel")/$t" ;; esac
            [ -e "$tf" ] || printf '%s:%s: broken link %s\n' "$rel" "$n" "$t" >> "$probs"
          done <<EOF2
$(text_links "$ROOT/$rel")
EOF2
          ;;
        banned:md|banned:markdown|banned:txt) text_banned "$ROOT/$rel" "$rel" "$ROOT/.gsd/checks/banned.txt" >> "$probs"; cnt=$((cnt + 1)) ;;
      esac
    done <<EOF
$rels_now
EOF
    if [ "$cnt" -eq 0 ]; then ns=$((ns + 1)); printf '### %s: SKIP (no matching text file in the plans'"'"' <files>)\n\n' "$chk" >> "$body"
    elif [ "$chk" = words ]; then printf '### words: INFO\n\n~~~~\n%s\n~~~~\n\n' "$(cat "$probs")" >> "$body"
    elif [ -s "$probs" ]; then
      nf=$((nf + 1)); n="$(grep -c . "$probs")"; add_fail "FAIL $chk ($n problem(s))"
      { printf '### %s: FAIL (%s problem(s) in %s file(s))\n\n' "$chk" "$n" "$cnt"
        head -n 20 "$probs" | sed 's/^/- /'
        [ "$n" -gt 20 ] && printf -- '- (+%s more)\n' "$((n - 20))"
        printf '\n'; } >> "$body"
    else np=$((np + 1)); printf '### %s: PASS (%s file(s))\n\n' "$chk" "$cnt" >> "$body"; fi
    rm -f "$probs"
  done
  # --- files shared between profiles (CONTRACTS.md)
  precheck_contracts
  # --- the project's own test suite, linter and type checker (code and data plans)
  precheck_code "$phase"
  precheck_deps "$phase"
  precheck_reuse "$phase"
  precheck_checkpoints "$phase"
  local rnote; rnote="$(roles_note "$phase")"
  [ -z "$rnote" ] || printf '## Optional roles\n\n%s: there is no evidence from them, say so in the verification.\n\n' "$rnote" >> "$body"
  # --- project checks, then the phase's acceptance checks (written by the acceptance role)
  run_scripts() {  # run_scripts <dir relative to the root>: run its .sh, .py and .ps1 scripts; sets n
    local rdir="$1"
    n=0
    [ -d "$ROOT/$rdir" ] || return 0
    py="$(check_python)"; psh="$(check_powershell)"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      n=$((n + 1)); rel="$rdir/$f"
      case "$f" in
        *.sh) rc="$(GSD_PHASE="$phase" run_check "$out" "$to" "${BASH:-bash}" "$rel" "$phase")" ;;
        *.py) if [ -z "$py" ]; then ns=$((ns + 1)); printf '### %s: SKIP (no python)\n\n' "$f" >> "$body"; continue; fi
              rc="$(GSD_PHASE="$phase" run_check "$out" "$to" "$py" "$rel" "$phase")" ;;
        *.ps1) if [ -z "$psh" ]; then ns=$((ns + 1)); printf '### %s: SKIP (no PowerShell)\n\n' "$f" >> "$body"; continue; fi
              rc="$(GSD_PHASE="$phase" run_check "$out" "$to" "$psh" -NoProfile -ExecutionPolicy Bypass -File "$rel" "$phase")" ;;
      esac
      emit_run "$f" "$rel $phase" "$rc" "$out"
    done <<EOF
$( (cd "$ROOT/$rdir" && ls -1 2>/dev/null) | grep -E '\.(sh|py|ps1)$' | LC_ALL=C sort)
EOF
  }
  printf '## Project checks (.gsd/checks/)\n\n' >> "$body"
  run_scripts .gsd/checks
  [ "$n" -gt 0 ] || printf 'None (scripts .sh, .py or .ps1 in .gsd/checks/ run here with the phase number).\n\n' >> "$body"
  if [ -d "$dir/checks" ]; then
    printf '## Acceptance checks (.gsd/phases/%s/checks/)\n\nWritten from SPEC, ROADMAP and the plans by the acceptance role, which could not see the code.\n\n' "$phase" >> "$body"
    run_scripts ".gsd/phases/$phase/checks"
    [ "$n" -gt 0 ] || printf 'None.\n\n' >> "$body"
  fi
  # --- write
  { printf -- '---\nphase: %s\ngenerated_by: gsd-hyb precheck\ncommit: %s\nshell: bash\nresult: %s\n---\n\n' \
      "$phase" "$commit" "$([ "$nf" -gt 0 ] && echo fail || echo pass)"
    printf '# Phase %s precheck\n\n' "$phase"
    printf 'Evidence gathered by running commands, not by a model (gsd-hyb precheck, %s).\n' "$(now_iso | cut -c1-10)"
    printf 'While `commit:` matches HEAD, a PASS is evidence for the task it names: cite it instead of\n'
    printf 'running the command again. Every FAIL, TIMEOUT and NOT A COMMAND needs a look. Must-haves are\n'
    printf 'still judged by the verifier.\n\n'
    printf 'Summary: %s pass, %s fail, %s manual, %s skipped.\n\n' "$np" "$nf" "$nm" "$ns"
    awk '{ L[++n] = $0 } END { while (n > 0 && L[n] == "") n--; for (i = 1; i <= n; i++) print L[i] }' "$body"; } > "$md"
  mkdir -p "$dir"; cp "$md" "$dir/PRECHECK.md"
  rm -f "$md" "$body" "$tmp" "$out"
  echo "precheck: $np pass, $nf fail, $nm manual, $ns skipped -> .gsd/phases/$phase/PRECHECK.md"
  printf '%s' "$fails"
}

cmd_precheck() {
  local phase to
  phase="$(phase_arg "usage: precheck --phase <N> [--timeout <seconds>]" "$@")" || exit 1
  to="$(opt timeout "$@")"; to="${to:-300}"
  printf '%s' "$to" | grep -Eq '^[1-9][0-9]*$' || fail "--timeout must be a number of seconds"
  [ -f "$CONF" ] || fail "no config"
  [ -d "$ROOT/.gsd/phases/$phase" ] || fail "phase directory not found: .gsd/phases/$phase"
  usage_snapshot "$phase" precheck > /dev/null
  precheck_run "$phase" "$to"
  local rnote; rnote="$(roles_note "$phase")"
  [ -z "$rnote" ] || echo "$rnote: there is no evidence from them, say so in the verification"
}

# ---- plan-check: zero-token checks of a phase's plans before /execute
# roadmap_profiles <phase>: the phase's **Profile:** list from ROADMAP.md, space-separated
roadmap_profiles() {
  roadmap_phases | awk -F '\t' -v p="$1" '$1 == p { s = $3; gsub(/[,[\]]/, " ", s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); print s; exit }'
}
# plan_check_run <phase>: writes .gsd/phases/<N>/PLAN-CHECK.md, prints the summary and one line
# per problem; returns 1 when there are errors
plan_check_run() {
  local phase="$1" dir="$ROOT/.gsd/phases/$1" f tmp rec kind ty name cmd files have hd w p d allowed rp
  local np=0 nt=0 errs="" warns="" ne=0 nw=0 tasks first seen wave_files="" status attempt retries bl ctf cpf cpy
  tmp="$(mktemp)"; ctf="$(mktemp)"; d="$(prof_default)"; allowed="$(prof_allowed)"; rp="$(roadmap_profiles "$phase")"
  add_e() { errs="${errs}- $1
"; ne=$((ne + 1)); }
  add_w() { warns="${warns}- $1
"; nw=$((nw + 1)); }
  check_task() {
    [ "$have" = 1 ] || return 0
    local t="$f / $name"
    tasks=$((tasks + 1)); nt=$((nt + 1))
    case "$ty" in *checkpoint*) return 0 ;; esac
    [ "$hd" = 1 ] || add_w "$t: no <done>"
    [ -n "$files" ] || add_w "$t: no <files>"
    if [ -z "$cmd" ]; then add_e "$t: no <verify>"; return 0; fi
    local judge; judge="$(verify_split judge "$cmd")"; cmd="$(verify_split cmd "$cmd")"
    printf '%s\n' "$judge" | LC_ALL=C awk 'NF && tolower($0) !~ /^[ \t]*(manual|rubric):/ { f = 1 } END { exit !f }' &&
      add_w "$t: lines after a manual: or rubric: line are never run (put the commands before it)"
    [ -n "$cmd" ] || return 0
    if ! "${BASH:-bash}" -n -c "$cmd" < /dev/null > /dev/null 2>&1; then
      add_e "$t: <verify> is not valid bash (keep only the command there; the expected result goes in <done>)"; return 0
    fi
    first="$(printf '%s\n' "$cmd" | awk 'NF { print $1; exit }')"
    case "$first" in */*|*=*|*\\*) ;; *)
      (cd "$ROOT" && "${BASH:-bash}" -c 'command -v "$1"' _ "$first" < /dev/null > /dev/null 2>&1) || add_w "$t: '$first' is not a command on this machine" ;;
    esac
  }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$dir/${f%-PLAN.md}-SUMMARY.md" ] && continue   # already executed
    np=$((np + 1)); tasks=0
    w="$(front_value "$dir/$f" wave)"; p="$(front_value "$dir/$f" profile)"
    cpf="${p:-$d}"; [ "$cpf" = auto ] && cpf=""
    printf '%s\t%s\t\n' "$f" "$cpf" >> "$ctf"
    [ -n "$w" ] || add_e "$f: no wave: in the frontmatter"
    case "$(front_value "$dir/$f" agent)" in
      "") ;;
      artist) [ "$(get_c artist)" = on ] || add_e "$f: agent: artist, but the image agent is off (artist=on in the config, or make the images checkpoint tasks)" ;;
      *) add_e "$f: unknown agent: '$(front_value "$dir/$f" agent)' (only artist)" ;;
    esac
    if [ -z "$p" ]; then [ "$d" = auto ] && add_e "$f: no profile: and project.profile is auto"
    elif ! in_list "$p" "$allowed"; then add_e "$f: profile '$p' is not in project.profiles ($(commas "$allowed"))"
    elif [ -n "$rp" ] && ! in_list "$p" "$rp"; then add_w "$f: profile '$p' is not on the roadmap's Profile line for phase $phase ($(commas "$rp")): the objective should say why"; fi
    name=""; ty=""; cmd=""; files=""; have=0; hd=0
    plan_tasks "$dir/$f" > "$tmp"
    while IFS= read -r rec; do
      kind="${rec%%	*}"; rec="${rec#*	}"
      case "$kind" in
        T) check_task; have=1; ty="${rec%%	*}"; name="${rec#*	}"; cmd=""; files=""; hd=0 ;;
        C) cmd="${cmd:+$cmd
}$rec" ;;
        D) hd="$rec" ;;
        F) files="${files:+$files
}$rec"
           printf '%s\t%s\t%s\n' "$f" "$cpf" "$rec" >> "$ctf"
           seen="$(printf '%s' "$wave_files" | awk -F '\t' -v w="$w" -v x="$rec" -v f="$f" '$1 == w && $2 == x && $3 != f { print $3; exit }')"
           [ -n "$seen" ] && add_e "$rec is in $seen and $f, both wave $w: plans of one wave run in parallel"
           wave_files="$wave_files$w	$rec	$f
" ;;
      esac
    done < "$tmp"
    check_task
    [ "$tasks" -gt 0 ] || add_e "$f: no <task> blocks"
    [ "$tasks" -gt 3 ] && add_w "$f: $tasks tasks (GSD plans have 2-3)"
  done <<EOF2
$(phase_files "$phase" '-PLAN\.md$')
EOF2
  rm -f "$tmp"
  [ $np -gt 0 ] || add_e "no plans to check (every *-PLAN.md without a SUMMARY)"
  # contracts between profiles (CONTRACTS.md): a mixed phase lists the files its profiles share
  cpy="$(check_python)"
  if [ -n "$cpy" ]; then
    while IFS= read -r rec; do
      case "$rec" in
        E"	"*) add_e "${rec#E	}" ;;
        W"	"*) add_w "${rec#W	}" ;;
        C"	"*) rec="${rec#C	}"
          "${BASH:-bash}" -n -c "${rec#*	}" < /dev/null > /dev/null 2>&1 \
            || add_e "CONTRACTS.md, contract '${rec%%	*}': its Check is not valid bash (only the command; write a | inside a cell as \\|)" ;;
      esac
    done <<EOF6
$("$cpy" "$RUNTIME_DIR/tools/contracts.py" plan "$ROOT" "$ctf" "$(printf '%s' "${rp:--}" | tr ' ' ',')" 2>&1 | tr -d '\r')
EOF6
  elif [ -f "$ROOT/CONTRACTS.md" ]; then add_w "contracts: not checked (needs Python 3)"; fi
  rm -f "$ctf"
  # new packages: deps: in one wave-1 plan, each in the Dependencies table of RESEARCH.md
  if deps_phase_on "$phase"; then
    if deps_py; then
      while IFS= read -r rec; do
        case "$rec" in E"	"*) add_e "${rec#E	}" ;; W"	"*) add_w "${rec#W	}" ;; esac
      done <<EOF3
$(deptools plan-check "$ROOT" "$phase" "$(deps_registry_flag)" "$(deps_skip)")
EOF3
    else add_w "deps: not checked (needs Python 3)"; fi
  fi
  # <reuse>: every definition a task names exists (or a plan of the phase creates its file)
  if reuse_phase_on "$phase"; then
    if deps_py; then
      while IFS= read -r rec; do
        case "$rec" in E"	"*) add_e "${rec#E	}" ;; esac
      done <<EOF4
$(indextools reuse-check "$ROOT" "$phase")
EOF4
    else add_w "reuse: not checked (needs Python 3)"; fi
  fi
  # BASELINE.md first (once, code untouched): its <kind>_gsd says whether the project's own linter
  # reaches GSD's files; then a plan must exclude them
  bl="$(code_baseline "$phase")"
  if [ -f "$dir/BASELINE.md" ] && grep -Eq '^(lint|typecheck)_gsd: ' "$dir/BASELINE.md"; then
    [ -n "$CODE_PY" ] || CODE_PY="$(check_python)"
    if [ -n "$CODE_PY" ]; then
      while IFS= read -r rec; do
        case "$rec" in E"	"*) add_e "${rec#E	}" ;; esac
      done <<EOF5
$(codetools gsd-scope "$ROOT" "$phase")
EOF5
    fi
  fi
  status=passed; [ $ne -gt 0 ] && status=issues_found
  # attempt = failed checks in a row; plan_check.retries says how many planner fixes are allowed
  attempt=1
  if [ "$(front_value "$dir/PLAN-CHECK.md" status)" = issues_found ]; then
    attempt="$(front_value "$dir/PLAN-CHECK.md" attempt)"; printf '%s' "$attempt" | grep -Eq '^[0-9]+$' || attempt=1
    attempt=$((attempt + 1))
  fi
  retries="$(get_c plan_check.retries)"; [ -n "$retries" ] || retries=0
  { printf -- '---\nphase: %s\nchecked: %s\nstatus: %s\nattempt: %s\nerrors: %s\nwarnings: %s\n---\n\n' "$phase" "$(now_iso)" "$status" "$attempt" "$ne" "$nw"
    printf '# Plan check: phase %s\n\n%s plan(s), %s task(s). Errors must be fixed before /execute; warnings are for the\nplanner to judge.\n\n## Errors\n\n' "$phase" "$np" "$nt"
    if [ -n "$errs" ]; then printf '%s' "$errs"; else printf 'None.\n'; fi
    printf '\n## Warnings\n\n'
    if [ -n "$warns" ]; then printf '%s' "$warns"; else printf 'None.\n'; fi
  } > "$dir/PLAN-CHECK.md"
  echo "plan-check: $np plan(s), $nt task(s), $ne error(s), $nw warning(s) -> .gsd/phases/$phase/PLAN-CHECK.md"
  [ -n "$bl" ] && printf '%s\n' "$bl"
  [ -n "$errs" ] && printf '%s' "$errs" | sed 's/^- /  - ERROR /'
  [ -n "$warns" ] && printf '%s' "$warns" | sed 's/^- /  - warning: /'
  if [ $ne -gt 0 ]; then
    if [ "$attempt" -le "$retries" ]; then
      echo "next: fix the plans once: run the planner again for phase $phase with the task \"fix the plans; the problems are in .gsd/phases/$phase/PLAN-CHECK.md\", then run plan-check again"
    else
      echo "next: stop before /execute and show these errors to the user (no planner retries left)"
    fi
  fi
  [ $ne -eq 0 ]
}

# ---- code tools (code and data profiles): the project's own linter, type checker, tests and
# formatter (keys code.lint, code.typecheck, code.test, code.format). gsd-hyb never installs them.
# tools/codetools.py does the text work (detection, problem keys, comparison), so both scripts
# give the same bytes; the scripts run the commands and git.
CODE_KINDS="lint typecheck test format"
CODE_PY=""; CODE_DET=""
# code_keys: true when the config has a code.* key (a gsd-hyb 1.1 config has none: tools off)
code_keys() { local k; for k in $CODE_KINDS; do has_key "code.$k" && return 0; done; return 1; }
codetools() { "$CODE_PY" "$RUNTIME_DIR/tools/codetools.py" "$@" | tr -d '\r'; }
# env_link: in an Antigravity subagent worktree, link the project's ignored environment folders
# (.venv, venv, node_modules), which Antigravity does not copy, so the project's tools run (once)
ENV_LINKED=""
env_link() {
  [ -z "$ENV_LINKED" ] || return 0; ENV_LINKED=1
  [ -n "$CODE_PY" ] || CODE_PY="$(check_python)"
  [ -n "$CODE_PY" ] || return 0
  codetools envlink "$ROOT" "$(winpath "$HOME/.gemini/antigravity/worktrees")" >&2
}
# code_init: find Python and detect the project's tools once per run
code_init() {
  env_link
  [ -n "$CODE_PY" ] || CODE_PY="$(check_python)"
  if [ -n "$CODE_PY" ] && [ -z "$CODE_DET" ]; then CODE_DET="$(codetools detect "$ROOT" "$CODE_PY")"; fi
  return 0
}
# code_resolve <kind>: "<state><TAB><command><TAB><source>"; state = off | none | nopy | auto | set
code_resolve() {
  local v; v="$(get_c "code.$1")"
  case "$v" in ""|off) printf 'off\t\t'; return 0 ;; esac
  if [ "$v" != auto ]; then printf 'set\t%s\tconfig' "$v"; return 0; fi
  [ -n "$CODE_PY" ] || { printf 'nopy\t\t'; return 0; }
  printf '%s\n' "$CODE_DET" | awk -F '\t' -v k="$1" '$1 == k { f = 1; if ($2 == "") printf "none\t\t"; else printf "auto\t%s\t%s", $2, $3 }
    END { if (!f) printf "none\t\t" }'
}
# code_profile_phase <phase>: true when a plan of the phase has the code or data profile
code_profile_phase() {
  local f p d
  d="$(prof_default)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    p="$(front_value "$ROOT/.gsd/phases/$1/$f" profile)"; [ -n "$p" ] || p="$d"
    case "$p" in code|data) return 0 ;; esac
  done <<EOF
$(phase_files "$1" '-PLAN\.md$')
EOF
  return 1
}
# code_phase_on <phase>: true when code tools apply (code.* keys, and a code or data plan in the phase)
code_phase_on() { code_keys && code_profile_phase "$1"; }
# code_base <phase>: the base commit of BASELINE.md when git knows it, else empty
code_base() {
  local c; c="$(front_value "$ROOT/.gsd/phases/$1/BASELINE.md" commit)"
  [ -n "$c" ] && git -C "$ROOT" rev-parse -q --verify "$c^{commit}" >/dev/null 2>&1 && printf '%s' "$c"
  return 0
}
# code_changed <base or empty>: project files changed since the base (since HEAD when empty), plus
# untracked ones; .gsd/ and .agents/ excluded; byte order
code_changed() {
  { git -C "$ROOT" -c core.quotepath=off diff --name-only "${1:-HEAD}" 2>/dev/null
    git -C "$ROOT" -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null; } | tr -d '\r' \
    | grep -Ev '^\.(gsd|agents|agent|gemini|gsd-hyb)/' \
    | while IFS= read -r f; do [ -f "$ROOT/$f" ] && printf '%s\n' "$f"; done | LC_ALL=C sort -u
}
# phase_plan_files <phase>: existing files named in the <files> of the phase's plans; byte order
phase_plan_files() {
  local f rec
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    plan_tasks "$ROOT/.gsd/phases/$1/$f" | while IFS= read -r rec; do
      case "$rec" in F"	"*) rec="${rec#F	}"; case "$rec" in /*|[A-Za-z]:*|*'*'*) ;; *) [ -f "$ROOT/$rec" ] && printf '%s\n' "$rec" ;; esac ;; esac
    done
  done <<EOF | LC_ALL=C sort -u
$(phase_files "$1" '-PLAN\.md$')
EOF
}
# run_code <command> <out file> <timeout s>: run a code tool from the project root in bash; prints the exit code
run_code() { run_check "$2" "$3" "${BASH:-bash}" -c "exec 2>&1
$1"; }

# code_baseline <phase>: write .gsd/phases/<N>/BASELINE.md once, while the phase's code is untouched
# (plan-check runs before /execute); prints one line
code_baseline() {
  local phase="$1" f="$ROOT/.gsd/phases/$1/BASELINE.md" base kind res state cmd rc out keys n ng fm="" secs="" sum=""
  code_phase_on "$phase" || deps_phase_on "$phase" || reuse_phase_on "$phase" || return 0
  [ -f "$f" ] && return 0
  base="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"; [ -n "$base" ] || return 0
  code_init
  out="$(mktemp)"; keys="$(mktemp)"
  for kind in lint typecheck; do
    res="$(code_resolve "$kind")"; state="${res%%	*}"; res="${res#*	}"; cmd="${res%%	*}"
    case "$state" in off|none|nopy) fm="$fm$kind: $state
"; sum="$sum, $kind $state"; continue ;; esac
    [ -n "$CODE_PY" ] || { fm="$fm$kind: nopy
"; sum="$sum, $kind nopy"; continue; }
    rc="$(run_code "$cmd" "$out" 300)"
    codetools problems "$ROOT" "$out" > "$keys"; n="$(grep -c . "$keys")"
    fm="$fm$kind: $cmd
${kind}_exit: $rc
"
    ng="$(codetools gsd-count "$ROOT" "$out")"
    [ "${ng:-0}" -gt 0 ] && fm="$fm${kind}_gsd: $ng
"
    secs="$secs## $kind ($n problem(s), exit $rc)

~~~~
$(cat "$keys")
~~~~

"
    sum="$sum, $kind $n problem(s)"
  done
  { printf -- '---\nphase: %s\ngenerated_by: gsd-hyb plan-check\ncommit: %s\n%s---\n\n' "$phase" "$base" "$fm"
    printf '# Phase %s baseline\n\nThe code before the phase'"'"'s plans ran, written once by plan-check (a gap-closure re-plan keeps\nit). precheck counts a lint or type problem as new only when it is not listed here; the lists hold\nfile and message without positions.\n' "$phase"
    [ -n "$secs" ] && printf '\n%s' "$secs" | awk '{ L[++n] = $0 } END { while (n > 0 && L[n] == "") n--; for (i = 1; i <= n; i++) print L[i] }'
  } > "$f"
  rm -f "$out" "$keys"
  echo "baseline: commit $base; ${sum#, } -> .gsd/phases/$phase/BASELINE.md"
}

# precheck_contracts: the "Integration checks" section of PRECHECK.md, for a phase with 2 or more
# profiles or one that touches a contract of CONTRACTS.md (runs inside precheck_run and uses its
# body, counters, emit_run, files and profs). tools/contracts.py writes the section and judges the
# built-in checks; a command row comes back as "@run<TAB><title><TAB><command>" and runs here.
precheck_contracts() {
  local sec rest hdr line ctitle ccmd crc nprof=0 p cpy
  for p in $profs; do [ "$p" = auto ] || nprof=$((nprof + 1)); done
  [ -f "$ROOT/CONTRACTS.md" ] || [ "$nprof" -ge 2 ] || return 0
  cpy="$(check_python)"
  if [ -z "$cpy" ]; then
    ns=$((ns + 1)); printf '## Integration checks (CONTRACTS.md)\n\n### contracts: SKIP (needs Python 3)\n\n' >> "$body"; return 0
  fi
  sec="$(mktemp)"; rest="$(mktemp)"
  printf '%s\n' "$files" > "$rest"
  "$cpy" "$RUNTIME_DIR/tools/contracts.py" section "$ROOT" "$rest" "$nprof" 2>&1 | tr -d '\r' > "$sec"
  hdr="$(head -n 1 "$sec")"
  case "$hdr" in
    "#contracts off") rm -f "$sec" "$rest"; return 0 ;;
    "#contracts "[0-9]*)
      set -- ${hdr#\#contracts }
      np=$((np + $1)); nf=$((nf + $2)); nm=$((nm + $3)); ns=$((ns + $4))
      tail -n +2 "$sec" > "$rest" ;;
    *) ns=$((ns + 1))
      printf '## Integration checks (CONTRACTS.md)\n\n### contracts: SKIP (tools/contracts.py failed: %s)\n\n' "$hdr" >> "$body"
      rm -f "$sec" "$rest"; return 0 ;;
  esac
  while IFS= read -r line; do
    case "$line" in
      "@run	"*)
        line="${line#@run	}"; ctitle="${line%%	*}"; ccmd="${line#*	}"
        if ! "${BASH:-bash}" -n -c "$ccmd" < /dev/null > "$out" 2>&1; then crc=258
        else crc="$(run_check "$out" "$to" "${BASH:-bash}" -c "exec 2>&1
$ccmd")"; fi
        emit_run "$ctitle" "$ccmd" "$crc" "$out" ;;
      "@fail	"*) add_fail "${line#@fail	}" ;;
      *) printf '%s\n' "$line" >> "$body" ;;
    esac
  done < "$rest"
  rm -f "$sec" "$rest"
}

# precheck_code <phase>: the "Code tools" section of PRECHECK.md (runs inside precheck_run and uses
# its body, out, to, counters, add_fail and emit_run)
precheck_code() {
  local phase="$1" bfile base filesf cmpf kind res state cmd rc tot inb nnew old bexit nch sup n
  code_phase_on "$phase" || return 0
  code_init
  bfile="$ROOT/.gsd/phases/$phase/BASELINE.md"; base="$(code_base "$phase")"
  filesf="$(mktemp)"; cmpf="$(mktemp)"
  if [ -n "$base" ]; then code_changed "$base" > "$filesf"; else phase_plan_files "$phase" > "$filesf"; fi
  nch="$(grep -c . "$filesf")"
  printf '## Code tools\n\n' >> "$body"
  if [ -n "$base" ]; then
    printf 'Base: commit %s (BASELINE.md, written by plan-check before the phase ran); %s file(s) changed\nsince then. A lint or type problem fails only when it is new in one of those files.\n\n' "$base" "$nch" >> "$body"
  else
    printf "Base: none (no BASELINE.md from plan-check). The %s file(s) in the plans' <files> count as changed,\nand every lint or type problem in them fails.\n\n" "$nch" >> "$body"
  fi
  for kind in test lint typecheck; do
    res="$(code_resolve "$kind")"; state="${res%%	*}"; res="${res#*	}"; cmd="${res%%	*}"
    case "$state" in
      off) printf '### %s: OFF (code.%s=off)\n\n' "$kind" "$kind" >> "$body"; continue ;;
      none) ns=$((ns + 1)); printf '### %s: SKIP (code.%s=auto: nothing detected; set code.%s=<command>)\n\n' "$kind" "$kind" "$kind" >> "$body"; continue ;;
      nopy) ns=$((ns + 1)); printf '### %s: SKIP (code.%s=auto needs Python 3 to detect the tool)\n\n' "$kind" "$kind" >> "$body"; continue ;;
    esac
    if [ "$kind" != test ] && [ -z "$CODE_PY" ]; then ns=$((ns + 1)); printf '### %s: SKIP (comparing its output with the base needs Python 3)\n\n' "$kind" >> "$body"; continue; fi
    rc="$(run_code "$cmd" "$out" "$to")"
    case "$kind:$rc" in test:*|*:0|*:124|*:127) emit_run "$kind" "$cmd" "$rc" "$out"; continue ;; esac
    if [ -n "$base" ]; then codetools compare "$ROOT" "$out" "$filesf" "$bfile" "$kind" > "$cmpf"
    else codetools compare "$ROOT" "$out" "$filesf" - "$kind" > "$cmpf"; fi
    read -r _ tot inb nnew old ngsd < "$cmpf"
    if [ "${nnew:-0}" -gt 0 ]; then
      nf=$((nf + 1)); add_fail "FAIL $kind ($nnew new problem(s))"
      { printf '### %s: FAIL (%s new problem(s) in the changed files, exit %s)\n\n~~~~\n%s\n~~~~\n\n' "$kind" "$nnew" "$rc" "$cmd"
        sed -n '2,21p' "$cmpf" | sed 's/^/- /'
        [ "$nnew" -gt 20 ] && printf -- '- (+%s more)\n' "$((nnew - 20))"
        printf '\n'; } >> "$body"
    elif [ "${tot:-0}" -gt 0 ]; then
      printf '### %s: INFO (exit %s, but no new problem in the changed files: %s problem(s) in other files or\nalready at the base)\n\n~~~~\n%s\n~~~~\n\n' "$kind" "$rc" "$tot" "$cmd" >> "$body"
    elif [ "${ngsd:-0}" -gt 0 ]; then
      printf '### %s: INFO (exit %s, but its %s problem(s) are all in GSD and gsd-hyb files: exclude\n.agent/, .agents/, .gemini/ and .gsd/ from the %s)\n\n~~~~\n%s\n~~~~\n\n' "$kind" "$rc" "$ngsd" "$kind" "$cmd" >> "$body"
    else
      bexit="$(front_value "$bfile" "${kind}_exit")"
      if [ -n "$base" ] && [ -n "$bexit" ] && [ "$bexit" != 0 ]; then
        { printf '### %s: INFO (exit %s, as at the base (exit %s); no problem names a project file)\n\n~~~~\n%s\n~~~~\n\n' "$kind" "$rc" "$bexit" "$cmd"
          printf 'Output (last 5 lines):\n\n~~~~\n%s\n~~~~\n\n' "$(out_tail "$out" 5)"; } >> "$body"
      else emit_run "$kind" "$cmd" "$rc" "$out"; fi
    fi
  done
  # new rule suppressions since the base (noqa, eslint-disable, @ts-ignore, ...)
  if [ -n "$base" ] && [ -n "$CODE_PY" ]; then
    git -C "$ROOT" -c core.quotepath=off diff -U0 --no-color --no-ext-diff --output="$cmpf" "$base" >/dev/null 2>&1 || : > "$cmpf"
    git -C "$ROOT" -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null | tr -d '\r' > "$filesf"
    sup="$(codetools suppressions "$ROOT" "$cmpf" "$filesf")"
    if [ -z "$sup" ]; then printf '### suppressions: none new\n\n' >> "$body"
    else
      n="$(printf '%s\n' "$sup" | grep -c .)"
      { printf '### suppressions: INFO (%s new: each needs a reason in the summary of its plan)\n\n' "$n"
        printf '%s\n' "$sup" | head -n 20 | sed 's/^/- /'
        [ "$n" -gt 20 ] && printf -- '- (+%s more)\n' "$((n - 20))"
        printf '\n'; } >> "$body"
    fi
  fi
  rm -f "$filesf" "$cmpf"
}

# code_format <phase>: the end-of-wave formatter, on the phase's changed files that have no
# uncommitted changes; commits style(phase-N) when it changed something; prints one line
code_format() {
  local phase="$1" res state cmd base filesf ff out f n rc q="" changed h
  local -a arr
  code_phase_on "$phase" || return 0
  code_init
  res="$(code_resolve format)"; state="${res%%	*}"; res="${res#*	}"; cmd="${res%%	*}"
  case "$state" in
    off|none) return 0 ;;
    nopy) echo "format: skipped (code.format=auto needs Python 3)"; return 0 ;;
  esac
  [ -n "$CODE_PY" ] || { echo "format: skipped (needs Python 3)"; return 0; }
  base="$(code_base "$phase")"; filesf="$(mktemp)"; ff="$(mktemp)"; out="$(mktemp)"
  if [ -n "$base" ]; then code_changed "$base"; else phase_plan_files "$phase"; fi \
    | while IFS= read -r f; do [ -z "$(git -C "$ROOT" status --porcelain -- "$f" 2>/dev/null)" ] && printf '%s\n' "$f"; done > "$filesf"
  codetools format-files "$cmd" "$filesf" > "$ff"
  arr=(); while IFS= read -r f; do [ -n "$f" ] && arr+=("$f"); done < "$ff"
  n="${#arr[@]}"
  if [ "$n" -eq 0 ]; then echo "format: nothing to format"; rm -f "$filesf" "$ff" "$out"; return 0; fi
  for f in "${arr[@]}"; do q="$q '$(printf '%s' "$f" | sed "s/'/'\\\\''/g")'"; done
  rc="$(run_code "$cmd$q" "$out" 300)"
  if [ "$rc" != 0 ]; then
    git -C "$ROOT" checkout -q -- "${arr[@]}" 2>/dev/null
    echo "format: failed (exit $rc), files restored: $(out_tail "$out" 1)"
  else
    changed="$(git -C "$ROOT" status --porcelain -- "${arr[@]}" 2>/dev/null | grep -c .)"
    if [ "$changed" -eq 0 ]; then echo "format: no change ($n file(s))"
    elif git -C "$ROOT" add -- "${arr[@]}" >/dev/null 2>&1 && git -C "$ROOT" commit -q -m "style(phase-$phase): format changed files" -- "${arr[@]}" >/dev/null 2>&1; then
      h="$(git -C "$ROOT" rev-parse --short HEAD)"; echo "format: $changed file(s) reformatted, committed style(phase-$phase) ($h)"
    else echo "WARNING: format changed $changed file(s) but could not commit them (commit them yourself)"; fi
  fi
  rm -f "$filesf" "$ff" "$out"
}

# lint [--phase N] [file...]: the project's linter and type checker on the given files (default:
# the files changed since the phase's base, or since HEAD); with --phase, only problems new since
# the phase start. Run by the executor before each task commit.
cmd_lint() {
  local u="usage: lint [--phase <N>] [file...]" phase="" files="" bad=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --phase) { [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; } || fail "$u"; phase="$2"; shift 2 ;;
      --*) fail "$u" ;;
      *) files="$files$1
"; shift ;;
    esac
  done
  [ -z "$phase" ] || printf '%s' "$phase" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || fail "$u"
  [ -f "$CONF" ] || fail "no config"
  if code_keys; then lint_code "$phase" "$files" || bad=1
  else echo "lint: off (no code.* keys in the config: set code.lint=auto to use the project's linter)"; fi
  if [ -n "$phase" ] && deps_on; then deps_guard "$phase" || bad=1; fi
  [ "$bad" = 0 ]
}

# lint_code <phase or empty> <files, one per line>: the linter and type checker part of lint
lint_code() {
  local phase="$1" files="$2" base="" bfile="-" filesf out cmpf kind res state cmd rc tot inb nnew old any=0 bad=0 nfl lab sup n
  code_init
  if [ -n "$phase" ]; then base="$(code_base "$phase")"; [ -n "$base" ] && bfile="$ROOT/.gsd/phases/$phase/BASELINE.md"; fi
  filesf="$(mktemp)"; out="$(mktemp)"; cmpf="$(mktemp)"
  if [ -n "$files" ]; then printf '%s' "$files" | tr -d '\r' | sed 's|\\|/|g; s|^\./||' | grep . | LC_ALL=C sort -u > "$filesf"
  else code_changed "$base" > "$filesf"; fi
  nfl="$(grep -c . "$filesf")"
  lab="problem(s)"; [ -n "$base" ] && lab="new problem(s) since the phase start"
  for kind in lint typecheck; do
    res="$(code_resolve "$kind")"; state="${res%%	*}"; res="${res#*	}"; cmd="${res%%	*}"
    case "$state" in
      off|none) continue ;;
      nopy) echo "$kind: skipped (code.$kind=auto needs Python 3 to detect the tool)"; continue ;;
    esac
    [ -n "$CODE_PY" ] || { echo "$kind: skipped (needs Python 3)"; continue; }
    any=1
    rc="$(run_code "$cmd" "$out" 300)"
    case "$rc" in
      0) echo "$kind: ok ($cmd)"; continue ;;
      124) echo "$kind: TIMEOUT after 300s ($cmd)"; bad=1; continue ;;
      127) echo "$kind: NOT A COMMAND (exit 127): $cmd"; out_tail "$out" 3 | sed 's/^/  /'; bad=1; continue ;;
    esac
    codetools compare "$ROOT" "$out" "$filesf" "$bfile" "$kind" > "$cmpf"
    read -r _ tot inb nnew old ngsd < "$cmpf"
    if [ "${nnew:-0}" -gt 0 ]; then
      bad=1; echo "$kind: $nnew $lab in $nfl file(s) ($cmd)"
      sed -n '2,31p' "$cmpf" | sed 's/^/  /'
      [ "$nnew" -gt 30 ] && echo "  (+$((nnew - 30)) more)"
    elif [ "${tot:-0}" -gt 0 ]; then echo "$kind: ok in $nfl file(s) ($tot problem(s) in other files or from before the phase)"
    elif [ "${ngsd:-0}" -gt 0 ]; then echo "$kind: ok in $nfl file(s) ($ngsd problem(s) only in GSD and gsd-hyb files: exclude .agent/, .agents/, .gemini/ and .gsd/ from the $kind)"
    else bad=1; echo "$kind: FAIL (exit $rc), no problem names a project file; last lines:"; out_tail "$out" 5 | sed 's/^/  /'; fi
  done
  # new rule suppressions in the checked files: said now, while the executor can still give the
  # reason in its summary (the verifier opens a gap for one without it)
  if [ "$any" = 1 ] && [ -n "$base" ]; then
    git -C "$ROOT" -c core.quotepath=off diff -U0 --no-color --no-ext-diff --output="$out" "$base" >/dev/null 2>&1 || : > "$out"
    git -C "$ROOT" -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null | tr -d '\r' > "$cmpf"
    sup="$(codetools suppressions "$ROOT" "$out" "$cmpf" "$filesf")"
    if [ -n "$sup" ]; then
      n="$(printf '%s\n' "$sup" | grep -c .)"
      echo "suppressions: $n new in the checked files: write each one's reason in your plan's SUMMARY (a \"## Rule Suppressions\" list), or the verifier opens a gap"
      printf '%s\n' "$sup" | head -n 20 | sed 's/^/  /'
      if [ "$n" -gt 20 ]; then echo "  (+$((n - 20)) more)"; fi
    fi
  fi
  rm -f "$filesf" "$out" "$cmpf"
  [ "$any" = 1 ] || echo "lint: off (code.lint and code.typecheck are off or found nothing to run)"
  [ "$bad" = 0 ]
}

# tools: the code tools gsd-hyb will run, as configured and as detected
cmd_tools() {
  local kind res state cmd src
  [ -f "$CONF" ] || fail "no config"
  if ! code_keys; then
    echo "code tools: off (the config has no code.* keys, as in gsd-hyb 1.1 and older)"
    echo "turn them on: set code.lint=auto code.typecheck=auto code.test=auto code.format=auto"
    return 0
  fi
  code_init
  for kind in $CODE_KINDS; do
    res="$(code_resolve "$kind")"; state="${res%%	*}"; res="${res#*	}"; cmd="${res%%	*}"; src="${res#*	}"
    case "$state" in
      off) echo "code.$kind: off" ;;
      none) echo "code.$kind: auto -> nothing detected" ;;
      nopy) echo "code.$kind: auto -> unknown (detection needs Python 3)" ;;
      auto) echo "code.$kind: auto -> $cmd (from $src)" ;;
      set) echo "code.$kind: $cmd" ;;
    esac
  done
}

# ---- checkpoints: an executor that stops before its plan is done (checkpoint or blocked) writes
# .gsd/phases/N/<n>-CHECKPOINT.md (status: open). "checkpoint --answer" records the user's answer
# (status: answered); the next run of that plan continues from it (claude-run adds the
# continuation line itself; Gemini gets it in the invocation); the plan's SUMMARY makes it resolved.

# plan_id <plan path or id>: "2" for .gsd/phases/1/2-PLAN.md
plan_id() { local b="${1//\\//}"; b="${b##*/}"; printf '%s' "${b%-PLAN.md}"; }
# fm_set <file> <key> <value>: set a frontmatter key (added before the closing --- when missing;
# a frontmatter is added when the file has none). Line endings become LF.
fm_set() {
  local tmp; tmp="$(mktemp)"
  LC_ALL=C awk -v K="$2" -v V="$3" -v BOM="$BOM" '{ if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); sub(/\r$/, "") }
    NR == 1 { if ($0 == "---") { fm = 1; print; next } print "---"; print K ": " V; print "---"; print "" }
    fm && $0 == "---" { if (!done) print K ": " V; fm = 0; print; next }
    fm && index($0, K ":") == 1 { print K ": " V; done = 1; next }
    { print }
    END { if (NR == 0) { print "---"; print K ": " V; print "---"; print "" } }' "$1" > "$tmp" && cat "$tmp" > "$1"
  rm -f "$tmp"
}
# cp_status <file>: open | answered | resolved (open when the file does not say)
cp_status() { local s; s="$(front_value "$1" status)"; case "$s" in answered|resolved) printf '%s' "$s" ;; *) printf open ;; esac; }
# cp_refresh <phase>: a checkpoint whose plan has its SUMMARY is resolved
cp_refresh() {
  local f d="$ROOT/.gsd/phases/$1"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$d/${f%-CHECKPOINT.md}-SUMMARY.md" ] && [ "$(cp_status "$d/$f")" != resolved ] && fm_set "$d/$f" status resolved
  done <<EOF
$(phase_files "$1" '-CHECKPOINT\.md$')
EOF
  return 0
}
# cp_sync <phase>: copy checkpoint files written in a subagent worktree that the project lacks or
# has an older copy of
cp_sync() {
  local p b h f rel
  while IFS="$(printf '\t')" read -r p b h; do
    [ -n "$p" ] && [ -d "$p/.gsd/phases/$1" ] || continue
    for f in "$p/.gsd/phases/$1/"*-CHECKPOINT.md; do
      [ -f "$f" ] || continue
      rel=".gsd/phases/$1/${f##*/}"
      if [ ! -f "$ROOT/$rel" ] || [ "$f" -nt "$ROOT/$rel" ]; then cp -p "$f" "$ROOT/$rel"; echo "checkpoint: $rel copied from worktree $b"; fi
    done
  done <<EOF
$(worktrees)
EOF
  return 0
}
# cp_answer_line <file>: the first line of the answer, empty when there is none
cp_answer_line() { LC_ALL=C awk '{ sub(/\r$/, "") } f && /^## / { exit } f && NF { print; exit } $0 == "## Answer" { f = 1 }' "$1"; }
# cp_next <phase> <id>: how to resume a plan whose checkpoint is answered
cp_next() {
  cp_resume "$1" "$2"
  printf '; when it has its SUMMARY, run lint-artifacts --phase %s' "$1"
}
cp_resume() {
  if [ "$(front_value "$ROOT/.gsd/phases/$1/$2-PLAN.md" agent)" = artist ]; then
    printf 'resume plan %s alone, in the project (workspace mode inherit): invoke gsd-hyb-artist with its usual invocation plus the line `continuation: .gsd/phases/%s/%s-CHECKPOINT.md`' "$2" "$1" "$2"
  elif [ "$(get_c executor.engine)" = claude ]; then
    printf 'resume plan %s alone: run claude-run --role executor --phase %s --plan .gsd/phases/%s/%s-PLAN.md (the same command as before; it continues from the checkpoint)' "$2" "$1" "$1" "$2"
  else
    printf 'resume plan %s alone, in the project (workspace mode inherit): invoke gsd-executor with its usual invocation plus the line `continuation: .gsd/phases/%s/%s-CHECKPOINT.md`' "$2" "$1" "$2"
  fi
}
# cp_write <file> <phase> <id> <status> <reply>: the checkpoint file, from claude-run's reply
cp_write() {
  local ty c
  ty="$(printf '%s\n' "$5" | sed -n 's/^[[:space:]]*\*\*Type:\*\*[[:space:]]*\([A-Za-z_:-]*\).*/\1/p' | head -n 1)"; [ -n "$ty" ] || ty="$4"
  c="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"
  { printf -- '---\nphase: %s\nplan: %s\nstatus: open\ntype: %s\ncommit: %s\ncreated: %s\nwritten_by: gsd-hyb claude-run\n---\n\n' "$2" "$3" "$ty" "$c" "$(now_iso)"
    printf '%s\n' "$5" | tr -d '\r'; } > "$1"
}
# cp_note <phase>: one line at the end of a wave when plans are stopped at a checkpoint
cp_note() {
  local f no=0 na=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$(cp_status "$ROOT/.gsd/phases/$1/$f")" in open) no=$((no + 1)) ;; answered) na=$((na + 1)) ;; esac
  done <<EOF
$(phase_files "$1" '-CHECKPOINT\.md$')
EOF
  [ $((no + na)) -gt 0 ] && echo "checkpoints: $no open, $na answered: run checkpoint --phase $1 before the next wave"
  return 0
}

# checkpoint --phase N [--plan <n> --answer "<text>"]: list the phase's stopped plans, or record
# the user's answer to one of them
# wave_next <phase>: at the end of a wave, one line with the next wave that has plans without a
# SUMMARY (the chat follows printed lines better than the workflow text); after the last wave, the
# steps that lead to the verification. Nothing while a checkpoint is unresolved (cp_note says what to
# do) or when the phase is verified.
wave_next() {
  local f w min="" ids="" d="$ROOT/.gsd/phases/$1" s="" np=0 left=0
  [ -z "$(cp_note "$1")" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    np=$((np + 1)); [ -f "$d/${f%-PLAN.md}-SUMMARY.md" ] && continue
    left=$((left + 1)); w="$(front_value "$d/$f" wave)"
    printf '%s' "$w" | grep -Eq '^[0-9]{1,6}$' || continue
    w=$((10#$w))
    if [ -z "$min" ] || [ "$w" -lt "$min" ]; then min="$w"; ids="${f%-PLAN.md}"; s=""
    elif [ "$w" -eq "$min" ]; then ids="$ids, ${f%-PLAN.md}"; s=s; fi
  done <<EOF
$(phase_files "$1" '-PLAN\.md$')
EOF
  if [ -n "$min" ]; then echo "next: wave $min (plan$s $ids); when its summaries exist, run lint-artifacts --phase $1 again"
  elif [ $np -gt 0 ] && [ $left -eq 0 ]; then verify_next "$1"; fi
  return 0
}
# roles_todo <phase> [again]: the enabled optional roles (acceptance, reviewer) without their file in
# the phase, space-separated. "again": also those whose file is older than VERIFICATION.md (a gap
# closure came after it). A reviewer with no plan of its profiles has nothing to do.
roles_todo() {
  local r f p want hit out="" d="$ROOT/.gsd/phases/$1" v="$ROOT/.gsd/phases/$1/VERIFICATION.md"
  for r in $EXTRA_ROLES; do
    role_enabled "$r" || continue
    if [ "$r" = reviewer ] && [ "$(get_c reviewer)" != all ]; then
      want="$(get_c reviewer | tr ',' ' ')"; hit=""
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        p="$(front_value "$d/$f" profile)"; in_list "${p:-$(prof_default)}" "$want" && hit=1
      done <<EOF
$(phase_files "$1" '-PLAN\.md$')
EOF
      [ -n "$hit" ] || continue
    fi
    if [ "$r" = acceptance ]; then f="$d/ACCEPTANCE.md"; else f="$d/REVIEW.md"; fi
    if [ -f "$f" ] && { [ "${2:-}" != again ] || [ ! -f "$v" ] || [ "$f" -nt "$v" ]; }; then continue; fi
    out="${out:+$out }$r"
  done
  printf '%s' "$out"
}
# verify_next <phase>: the line after the last wave, until the phase is verified
verify_next() {
  local r s=""
  [ "$(front_value "$ROOT/.gsd/phases/$1/VERIFICATION.md" status)" = passed ] && return 0
  for r in $(roles_todo "$1" again); do s="${s}claude-run --role $r --phase $1, then "; done
  if [ "$(role_engine verifier)" = claude ]; then s="${s}claude-run --role verifier --phase $1"
  else s="${s}launch gsd-verifier for phase $1"; fi
  echo "next: every plan of phase $1 is done but the phase is not verified: in this same turn, without stopping, $s (step 7 of .agent/workflows/execute.md)"
}
# roles_note <phase>: names the enabled optional roles that did not run; nothing when none
roles_note() {
  local t; t="$(roles_todo "$1")"
  [ -z "$t" ] || printf 'roles: %s on in the config but not run for phase %s' "$(commas "$t")" "$1"
}
# roles_offer: at phase close, roles_note for the last phase with a VERIFICATION.md, and what to do
roles_offer() {
  local ph last="" t r s=""
  while IFS= read -r ph; do [ -n "$ph" ] && [ -f "$ROOT/.gsd/phases/$ph/VERIFICATION.md" ] && last="$ph"; done <<EOF
$(phases)
EOF
  [ -n "$last" ] || return 0
  t="$(roles_note "$last")"; [ -n "$t" ] || return 0
  for r in $(roles_todo "$last"); do s="${s}claude-run --role $r --phase $last, then "; done
  echo "$t: ask the user whether to run them now (${s}/verify $last)"
}

cmd_checkpoint() {
  local u='usage: checkpoint --phase <N> [--plan <n> --answer "<the user'"'"'s answer>"]' phase="" plan="" answer="" has_a=0 d f id st rel c br ty no=0 na=0 nr=0 lines="" tmp
  while [ $# -gt 0 ]; do
    case "$1" in
      --phase|--plan|--answer)
        { [ $# -gt 1 ] && [ "${2#--}" = "$2" ] && [ -n "$2" ]; } || fail "$u"
        case "$1" in --phase) phase="$2" ;; --plan) plan="$2" ;; *) answer="$2"; has_a=1 ;; esac
        shift 2 ;;
      *) fail "$u" ;;
    esac
  done
  printf '%s' "$phase" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || fail "$u"
  { [ -n "$plan" ] && [ $has_a -eq 1 ]; } || { [ -z "$plan" ] && [ $has_a -eq 0 ]; } || fail "$u"
  [ -f "$CONF" ] || fail "no config"
  d="$ROOT/.gsd/phases/$phase"; [ -d "$d" ] || fail "phase directory not found: .gsd/phases/$phase"
  cp_sync "$phase"; cp_refresh "$phase"
  if [ -n "$plan" ]; then
    id="$(plan_id "$plan")"; printf '%s' "$id" | grep -Eq '^[A-Za-z0-9._-]+$' || fail "$u"
    rel=".gsd/phases/$phase/$id-CHECKPOINT.md"; f="$ROOT/$rel"
    [ -f "$f" ] || fail "no checkpoint for plan $id: $rel does not exist"
    [ "$(cp_status "$f")" = resolved ] && fail "the checkpoint of plan $id is resolved (the plan has its SUMMARY): nothing to answer"
    c="$(front_value "$f" commit)"
    if [ -n "$c" ] && git -C "$ROOT" rev-parse -q --verify "$c^{commit}" >/dev/null 2>&1; then
      if ! git -C "$ROOT" merge-base --is-ancestor "$c" HEAD >/dev/null 2>&1; then
        br="$(git -C "$ROOT" branch --format='%(refname:short)' --contains "$c" 2>/dev/null | tr -d '\r' | head -n 1)"
        fail "the completed tasks of plan $id (commit $c) are not in HEAD${br:+: they are on branch $br}. Merge them first (git merge --no-edit ${br:-<branch>}), then run this again"
      fi
    elif [ -n "$c" ]; then echo "WARNING: commit $c of plan $id is not in this repository: the resumed executor checks git log itself"; fi
    fm_set "$f" status answered; fm_set "$f" answered "$(now_iso)"
    tmp="$(mktemp)"
    LC_ALL=C awk '$0 == "## Answer" { exit } { print }' "$f" | awk '{ L[++n] = $0 } END { while (n > 0 && L[n] == "") n--; for (i = 1; i <= n; i++) print L[i] }' > "$tmp"
    { cat "$tmp"; printf '\n## Answer\n\n%s\n' "$(printf '%s' "$answer" | tr -d '\r')"; } > "$f"; rm -f "$tmp"
    echo "checkpoint: answer recorded -> $rel"
    echo "next: $(cp_next "$phase" "$id")"
    return 0
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    id="${f%-CHECKPOINT.md}"; rel=".gsd/phases/$phase/$f"; ty="$(front_value "$d/$f" type)"
    case "$(cp_status "$d/$f")" in
      open) no=$((no + 1)); lines="$lines  open: $rel (${ty:-checkpoint}): show it to the user, then checkpoint --phase $phase --plan $id --answer \"<the user's answer>\"
" ;;
      answered) na=$((na + 1)); lines="$lines  answered: $rel: $(cp_next "$phase" "$id")
" ;;
      *) nr=$((nr + 1)) ;;
    esac
  done <<EOF
$(phase_files "$phase" '-CHECKPOINT\.md$')
EOF
  echo "checkpoints: phase $phase: $no open, $na answered, $nr resolved"
  printf '%s' "$lines"
  [ $((no + na)) -eq 0 ] || echo "next: answer every open one, then resume each answered plan one at a time, in the project; the next wave starts when every plan of this one has its SUMMARY"
}

# precheck_checkpoints <phase>: the "Checkpoints" section of PRECHECK.md (inside precheck_run)
precheck_checkpoints() {
  local f d="$ROOT/.gsd/phases/$1" st ty a
  cp_refresh "$1"
  [ -n "$(phase_files "$1" '-CHECKPOINT\.md$')" ] || return 0
  printf '## Checkpoints\n\nPlans that stopped for the user. An unresolved one has not finished; the answers of resolved ones\nare decisions the work must respect.\n\n' >> "$body"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    st="$(cp_status "$d/$f")"; ty="$(front_value "$d/$f" type)"; ty="${ty:-checkpoint}"
    if [ "$st" = resolved ]; then
      a="$(cp_answer_line "$d/$f")"
      printf '### %s: RESOLVED (%s)\n\nAnswer: %s\n\n' "$f" "$ty" "${a:-none recorded}" >> "$body"
    else
      nf=$((nf + 1)); add_fail "FAIL checkpoint $f ($st)"
      printf '### %s: FAIL (%s, %s: the plan has not finished)\n\n' "$f" "$st" "$ty" >> "$body"
    fi
  done <<EOF
$(phase_files "$1" '-CHECKPOINT\.md$')
EOF
}

# ---- dependencies (code and data profiles): new packages are chosen in research (the
# Dependencies table of RESEARCH.md) and declared by one wave-1 plan (deps: in its frontmatter).
# deps.check=on checks that contract; tools/deptools.py reads the manifests (git is read-only).
deps_on() { [ "$(get_c deps.check)" = on ]; }
# deps_phase_on <phase>: deps.check=on, and a code or data plan in the phase
deps_phase_on() { deps_on && code_profile_phase "$1"; }
deps_py() { [ -n "$CODE_PY" ] || CODE_PY="$(check_python)"; [ -n "$CODE_PY" ]; }
deptools() { "$CODE_PY" "$RUNTIME_DIR/tools/deptools.py" "$@" | tr -d '\r'; }
# deps_auto: off | dev (deps.auto; dev = a Dev package of RESEARCH.md needs no checkpoint)
deps_auto() { local a; a="$(get_c deps.auto)"; printf '%s' "${a:-off}"; }

# deps.registry (on unless off): deps-check sends each new package's ecosystem, name and version to
# its public registry and to OSV.dev; deps.registry.skip names packages never sent
deps_registry_flag() { if [ "$(get_c deps.registry)" = off ]; then printf off; else printf on; fi; }
deps_registry_on() { deps_on && [ "$(deps_registry_flag)" = on ]; }
deps_skip() { local s; s="$(get_c deps.registry.skip)"; printf '%s' "${s:--}"; }
# research_sum <phase>: git's hash of the phase's RESEARCH.md, or "none"
research_sum() {
  local f="$ROOT/.gsd/phases/$1/RESEARCH.md"
  if [ -f "$f" ]; then git -C "$ROOT" hash-object "$f" 2>/dev/null | tr -d '\r'; else echo none; fi
}
# deps_check_run <phase>: writes .gsd/phases/<N>/DEPS-CHECK.md and prints the report; returns 1 on errors
deps_check_run() {
  local res
  deps_py || { echo "deps-check: not run (needs Python 3)"; return 0; }
  res="$(deptools deps-check "$ROOT" "$1" "$(deps_skip)")"
  printf '%s\n' "$res" | sed '/^#deps-check /d'
  [ "$(printf '%s\n' "$res" | head -n 1)" = "#deps-check 0" ]
}
# deps-check --phase N | --package <eco>:<name>@<version>[,...]: packages on their registries (no tokens)
cmd_deps_check() {
  local pkg phase res u="usage: deps-check --phase <N>   |   deps-check --package <ecosystem>:<name>@<version>[,...]"
  [ -f "$CONF" ] || fail "no config"
  pkg="$(opt package "$@")"
  if [ -n "$pkg" ]; then
    [ "$pkg" != 1 ] || fail "$u"
    [ "$(deps_registry_flag)" = on ] || { echo "deps-check: skipped (deps.registry=off: no registry is contacted)"; return 0; }
    deps_py || fail "deps-check needs Python 3"
    res="$(deptools deps-package "$ROOT" "$pkg" "$(deps_skip)")"
    printf '%s\n' "$res" | sed '/^#deps-check /d'
    [ "$(printf '%s\n' "$res" | head -n 1)" = "#deps-check 0" ] || exit 1
    return 0
  fi
  phase="$(phase_arg "$u" "$@")" || exit 1
  [ -d "$ROOT/.gsd/phases/$phase" ] || fail "phase directory not found: .gsd/phases/$phase"
  deps_on || { echo "deps-check: skipped (deps.check=off)"; return 0; }
  [ "$(deps_registry_flag)" = on ] || { echo "deps-check: skipped (deps.registry=off: no registry is contacted)"; return 0; }
  deps_py || fail "deps-check needs Python 3"
  deps_check_run "$phase" || exit 1
}

# ---- reuse (code and data profiles, code.reuse=on): .gsd/CODE_INDEX.md for the planner, <reuse>
# in the plans, copied code in precheck. tools/indextools.py does the work (git is read-only).
INDEX_LINES=400
reuse_on() { [ "$(get_c code.reuse)" = on ]; }
# reuse_phase_on <phase>: code.reuse=on and a code or data plan in the phase; before the plans
# exist, the roadmap's Profile line for the phase (or the default profile)
reuse_phase_on() {
  local rp
  reuse_on || return 1
  if [ -n "$(phase_files "$1" '-PLAN\.md$')" ]; then code_profile_phase "$1"; return; fi
  rp="$(roadmap_profiles "$1")"; [ -n "$rp" ] || rp="$(prof_default)"
  case " $rp " in *" code "*|*" data "*) return 0 ;; esac
  return 1
}
indextools() { "$CODE_PY" "$RUNTIME_DIR/tools/indextools.py" "$@" | tr -d '\r'; }
# index_run <phase|->: writes .gsd/CODE_INDEX.md (the phase's directories first); prints one line
index_run() {
  deps_py || { echo "index: skipped (needs Python 3)"; return 0; }
  indextools index "$ROOT" "$1" "$INDEX_LINES"
}
# index [--phase N]: public definitions for reuse -> .gsd/CODE_INDEX.md (no tokens)
cmd_index() {
  local phase=-
  if [ -n "$(opt phase "$@")" ]; then phase="$(phase_arg "usage: index [--phase <N>]" "$@")" || exit 1; fi
  deps_py || fail "index needs Python 3"
  index_run "$phase"
}
# precheck_reuse <phase>: the "Reuse" section of PRECHECK.md (runs inside precheck_run)
precheck_reuse() {
  local sec st base
  reuse_phase_on "$1" || return 0
  if ! deps_py; then ns=$((ns + 1)); printf '## Reuse\n\n### copied: SKIP (needs Python 3)\n\n' >> "$body"; return 0; fi
  sec="$(mktemp)"
  base="$(code_base "$1")"; [ -n "$base" ] || base=-
  indextools reuse "$ROOT" "$1" "$base" > "$sec"
  st="$(head -n 1 "$sec")"
  tail -n +2 "$sec" >> "$body"
  case "$st" in
    "#reuse fail "*) nf=$((nf + 1)); add_fail "FAIL reuse (${st#\#reuse fail } copy(ies) of code that existed before the phase)" ;;
    "#reuse pass") np=$((np + 1)) ;;
    *) ns=$((ns + 1)) ;;
  esac
  rm -f "$sec"
}

# deps_guard <phase>: packages added to the manifests since the phase's base (since HEAD without
# BASELINE.md) that no plan declares; prints the report lines and returns 1 when there are any
deps_guard() {
  local base res
  deps_phase_on "$1" || return 0
  deps_py || { echo "deps: not checked (needs Python 3)"; return 0; }
  base="$(code_base "$1")"; [ -n "$base" ] || base=-
  res="$(deptools guard "$ROOT" "$1" "$base" "$(deps_auto)")"
  printf '%s\n' "$res" | tail -n +2
  [ "$(printf '%s\n' "$res" | head -n 1)" = "#guard 0" ]
}

# precheck_deps <phase>: the "Dependencies" section of PRECHECK.md (runs inside precheck_run and
# uses its body, counters and add_fail)
precheck_deps() {
  local sec st base
  deps_phase_on "$1" || return 0
  if ! deps_py; then ns=$((ns + 1)); printf '## Dependencies\n\n### undeclared: SKIP (needs Python 3)\n\n' >> "$body"; return 0; fi
  sec="$(mktemp)"
  base="$(code_base "$1")"; [ -n "$base" ] || base=-
  deptools section "$ROOT" "$1" "$base" "$(deps_auto)" > "$sec"
  st="$(head -n 1 "$sec")"
  tail -n +2 "$sec" >> "$body"
  case "$st" in
    "#deps fail "*) nf=$((nf + 1)); add_fail "FAIL deps (${st#\#deps fail } undeclared package(s))" ;;
    "#deps pass") np=$((np + 1)) ;;
    *) ns=$((ns + 1)) ;;
  esac
  rm -f "$sec"
}

# ---- refactor: /refactor N cleans up a verified phase without changing what it does. "refactor
# --phase N" gathers the findings (no model) into REFACTOR-INPUT.md; the refactorer makes one
# commit per change; "refactor --phase N --gate" runs precheck again and undoes, newest first, every
# commit that adds a failure or changes a file outside the phase. At most two attempts: the
# refactorer, then one on Claude (refactor.escalation). State in .gsd-hyb/refactor-<N>.state.

refactor_on() { local v; v="$(get_c refactor)"; [ -n "$v" ] && [ "$v" != off ]; }
# GSD's own files: they may stay uncommitted, and the refactor never touches or restores them
REF_GSD_RX='^(\.(gsd|agents|agent|gemini|gsd-hyb)/|(PROJECT_RULES\.md|GSD-STYLE\.md|\.gitignore|model_capabilities\.yaml|VERSION)$)'
refactortools() { "$CODE_PY" "$RUNTIME_DIR/tools/refactortools.py" "$@" | tr -d '\r'; }
ref_state() { printf '%s' "$STATE_DIR/refactor-$1.state"; }
ref_esc() { local v; v="$(get_c refactor.escalation)"; printf '%s' "${v:-off}"; }
ref_esc_label() { printf '%s (%s)' "$(claude_name "$(get_c refactor.escalation.model)")" "$(cap "$(get_c refactor.escalation.effort)")"; }
# ref_label <attempt>: the model that makes that attempt
ref_label() { if [ "$1" = 2 ]; then ref_esc_label; else label_of refactorer; fi; }

# ref_prep <phase> <attempt> <force 0|1>: checks, a fresh precheck and REFACTOR-INPUT.md; prints
# report lines and sets REF_ST (ready | skipped | refused) and REF_ERR
ref_prep() {
  local phase="$1" att="$2" force="$3" sf dirty res state cmd out t filesf base n opt c pre
  REF_ST=refused; REF_ERR=""
  sf="$(ref_state "$phase")"
  if [ "$att" = 2 ]; then
    if [ "$(ref_esc)" = off ]; then REF_ERR="refactor.escalation=off: no second attempt"; return 0; fi
    if [ "$(get_c status "$sf")" != done ] || [ "$(get_c attempt "$sf")" != 1 ] || ! in_list "$(get_c result "$sf")" "red partial blocked"; then
      REF_ERR="phase $phase has no first attempt that broke a check or was blocked: nothing to escalate"; return 0; fi
  elif [ "$force" != 1 ] && [ "$(front_value "$ROOT/.gsd/phases/$phase/VERIFICATION.md" status)" != passed ]; then
    REF_ERR="phase $phase is not verified (VERIFICATION.md has no status: passed): verify it first, or run /refactor $phase --force"; return 0
  fi
  code_profile_phase "$phase" || { REF_ERR="refactor applies only to phases with code or data plans"; return 0; }
  deps_py || { REF_ERR="refactor needs Python 3"; return 0; }
  [ "$(git -C "$ROOT" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || { REF_ERR="refactor needs a git repository"; return 0; }
  code_init
  res="$(code_resolve test)"; state="${res%%	*}"; res="${res#*	}"; cmd="${res%%	*}"
  case "$state" in auto|set) ;; *) REF_ERR="no test suite to run (code.test: $state): no tests, no refactor; set code.test=<command>"; return 0 ;; esac
  dirty="$(git -C "$ROOT" -c core.quotepath=off status --porcelain 2>/dev/null | tr -d '\r' | cut -c4- \
    | LC_ALL=C grep -Ev -e "$REF_GSD_RX" -e "$CACHE_RX" | head -n 1)"   # tools rebuild their caches: no one's work
  [ -z "$dirty" ] || { REF_ERR="uncommitted changes in the project (first: $dirty): commit or stash them first"; return 0; }
  mkdir -p "$STATE_DIR"; out="$(mktemp)"
  precheck_run "$phase" 300 > "$out"
  head -n 1 "$out"
  t="$(refactortools tests "$ROOT" "$phase")"
  if [ "$t" != pass ]; then
    REF_ERR="the test suite is not green (PRECHECK.md, test: ${t#fail }): fix it first"; rm -f "$out"; return 0; fi
  tail -n +2 "$out" > "$STATE_DIR/refactor-$phase.fails"; rm -f "$out"
  # the files the phase's commits changed, and the files its plans name
  base="$(code_base "$phase")"; filesf="$(mktemp)"
  { [ -z "$base" ] || git -C "$ROOT" -c core.quotepath=off diff --name-only "$base" HEAD 2>/dev/null | tr -d '\r'
    phase_plan_files "$phase"; } > "$filesf"
  res="$(refactortools input "$ROOT" "$phase" "$att" "$filesf" "$cmd")"; rm -f "$filesf"
  n="$(printf '%s\n' "$res" | head -n 1 | cut -d' ' -f2)"; opt="$(printf '%s\n' "$res" | head -n 1 | cut -d' ' -f3)"
  if [ "${n:-0}" = 0 ]; then
    c="$(save_gsd_artifacts "docs(phase-$phase): precheck" 0 ".gsd/phases/$phase")"; [ -n "$c" ] && echo "$c"
    echo "refactor: no findings in phase $phase$([ "${opt:-0}" != 0 ] && printf ' (%s optional only)' "$opt"): nothing to do, no tokens used"
    rm -f "$sf"; REF_ST=skipped; return 0
  fi
  printf '%s\n' "$res" | tail -n +2
  c="$(save_gsd_artifacts "docs(phase-$phase): refactor input" 0 ".gsd/phases/$phase")"; [ -n "$c" ] && echo "$c"
  pre="$(git -C "$ROOT" rev-parse HEAD)"
  printf 'phase=%s\nattempt=%s\npre=%s\nstatus=prepared\n' "$phase" "$att" "$pre" > "$sf"
  echo "refactor: $n finding(s) -> .gsd/phases/$phase/REFACTOR-INPUT.md (attempt $att on $(ref_label "$att"))"
  REF_ST=ready
}

# ref_gate <phase> <refactorer status>: checks the refactor commits since the prepared base,
# undoes the ones that fail, writes REFACTOR.md; prints report lines and sets REF_NEXT, REF_KEPT,
# REF_REV (REF_NEXT=error when nothing was prepared)
ref_gate() {
  local phase="$1" ast="$2" sf att pre log line rest k sha reason now out cmp f i h c rep
  sf="$(ref_state "$phase")"; REF_NEXT=error; REF_KEPT=0; REF_REV=0
  if [ "$(get_c status "$sf")" != prepared ]; then echo "refactor: nothing to check in phase $phase (run refactor --phase $phase first)"; return 0; fi
  deps_py || { echo "refactor: the gate needs Python 3"; return 0; }
  att="$(get_c attempt "$sf")"; pre="$(get_c pre "$sf")"
  log="$(mktemp)"; now="$(mktemp)"; out="$(mktemp)"
  printf 'pre\t%s\n' "$(git -C "$ROOT" rev-parse --short "$pre" 2>/dev/null)" > "$log"
  # what the refactorer left uncommitted is dropped (the project was clean when it started; GSD's
  # own files are left as they are)
  git -C "$ROOT" reset -q >/dev/null 2>&1
  git -C "$ROOT" checkout -q HEAD -- . ':(exclude).gsd' ':(exclude).agents' ':(exclude).agent' ':(exclude).gemini' \
    ':(exclude)PROJECT_RULES.md' ':(exclude)GSD-STYLE.md' ':(exclude).gitignore' ':(exclude)model_capabilities.yaml' ':(exclude)VERSION' >/dev/null 2>&1
  git -C "$ROOT" -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null | tr -d '\r' \
    | LC_ALL=C grep -Ev -e "$REF_GSD_RX" -e "$CACHE_RX" | LC_ALL=C sort > "$out"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    rm -f "$ROOT/$f"; printf 'removed\t%s\n' "$f" >> "$log"
  done < "$out"
  if ! git -C "$ROOT" merge-base --is-ancestor "$pre" HEAD 2>/dev/null; then
    printf 'refused\tthe base commit is no longer in the history of HEAD: check the commits by hand\n' >> "$log"
  else
    line="$(refactortools scope "$ROOT" "$phase" "$pre")"
    case "$line" in
      "#scope nonlinear") printf 'refused\tthe commits since the base include a merge: check them by hand\n' >> "$log" ;;
      "#scope foreign "*) rest="${line#\#scope foreign }"
        printf 'refused\tcommit %s is not a refactor commit (%s): check the commits since the base by hand\n' "${rest%% *}" "${rest#* }" >> "$log" ;;
      "#scope bad "*) rest="${line#\#scope bad }"; k="${rest%% *}"; rest="${rest#* }"; sha="${rest%% *}"; reason="${rest#* }"
        # undo the commit that leaves the phase's files and every commit after it
        git -C "$ROOT" log --format='%h%x09%s' "$pre..HEAD" | tr -d '\r' > "$out"
        i="$(grep -c . "$out")"
        while IFS='	' read -r h c; do
          [ -n "$h" ] || continue
          if [ "$h" = "$sha" ]; then printf 'revert\t%s\t%s\tscope: %s\n' "$h" "$c" "$reason" >> "$log"
          elif [ "$i" -gt "$((k + 1))" ]; then printf 'revert\t%s\t%s\tafter a commit out of scope\n' "$h" "$c" >> "$log"; fi
          i=$((i - 1))
        done < "$out"
        h="$pre"; [ "$k" = 0 ] || h="$(git -C "$ROOT" rev-list --reverse "$pre..HEAD" | sed -n "${k}p")"
        ref_undo "$phase" "$h" "$log" ;;
    esac
    if ! grep -q '^refused	' "$log"; then
      # newest first: a commit that adds a failure (or makes one worse) is undone
      while [ "$(git -C "$ROOT" rev-parse HEAD)" != "$(git -C "$ROOT" rev-parse "$pre")" ]; do
        h="$(git -C "$ROOT" rev-parse --short HEAD)"
        precheck_run "$phase" 300 | tail -n +2 > "$now"
        cmp="$(refactortools failcmp "$STATE_DIR/refactor-$phase.fails" "$now")"
        if [ -z "$cmp" ]; then echo "gate: $h passes the checks"; break; fi
        reason="$(printf '%s\n' "$cmp" | head -n 3 | paste -sd ';' - | sed 's/;/; /g')"
        echo "gate: $h fails ($reason): undone"
        printf 'revert\t%s\t%s\t%s\n' "$h" "$(git -C "$ROOT" log -1 --format=%s HEAD | tr -d '\r')" "$reason" >> "$log"
        ref_undo "$phase" HEAD~1 "$log" || break
      done
      git -C "$ROOT" log --reverse --format='keep%x09%h%x09%s' "$pre..HEAD" | tr -d '\r' >> "$log"
    fi
  fi
  rep="$(refactortools report "$ROOT" "$phase" "$att" "$(ref_label "$att")" "$ast" "$(ref_esc)" "$(ref_esc_label)" "$log")"
  rep="$(printf '%s\n' "$rep" | head -n 1)"
  set -- $rep
  printf 'phase=%s\nattempt=%s\npre=%s\nstatus=done\nresult=%s\n' "$phase" "$att" "$pre" "$2" > "$sf"
  REF_KEPT="$3"; REF_REV="$4"; REF_NEXT="$5"
  c="$(save_gsd_artifacts "docs(phase-$phase): refactor report" 0 ".gsd/phases/$phase")"; [ -n "$c" ] && echo "$c"
  echo "refactor: $2, $3 commit(s) kept, $4 undone -> .gsd/phases/$phase/REFACTOR.md"
  rm -f "$log" "$now" "$out"
}

# ref_undo <phase> <commit> <log>: move the branch back to the commit, keeping uncommitted changes
# elsewhere (git reset --keep); a failure is logged as refused
ref_undo() {
  git -C "$ROOT" checkout -q HEAD -- ".gsd/phases/$1/PRECHECK.md" >/dev/null 2>&1
  git -C "$ROOT" reset -q --keep "$2" >/dev/null 2>&1 && return 0
  printf 'refused\tcould not undo the commits after %s: uncommitted changes in the same files\n' "$(git -C "$ROOT" rev-parse --short "$2")" >> "$3"
  return 1
}

# ref_contract <phase>: the result block the /refactor workflow routes on
ref_contract() {
  echo "----"
  if [ "$REF_NEXT" = error ]; then echo "status: error"; echo "error: no prepared refactor for phase $1"; return 0; fi
  echo "status: $(get_c result "$(ref_state "$1")")"
  echo "kept: $REF_KEPT"; echo "undone: $REF_REV"
  echo "next: $REF_NEXT"
  case "$REF_NEXT" in ask|escalate) echo "escalation: claude-run --role refactorer --phase $1 --mode escalation ($(ref_esc_label))" ;; esac
}

# ref_offer [auto]: one line when the last verified phase passed, has findings and no REFACTOR.md.
# refactor=manual: ask the user (cleanup only); refactor=auto: run it now (sync and cleanup), so the
# chat cannot skip it by missing the workflow's block. With "auto", only refactor=auto prints.
ref_offer() {
  local ph last="" n r
  r="$(get_c refactor)"
  case "$r:${1:-}" in manual:|auto:|auto:auto) ;; *) return 0 ;; esac
  while IFS= read -r ph; do [ -n "$ph" ] && [ -f "$ROOT/.gsd/phases/$ph/VERIFICATION.md" ] && last="$ph"; done <<EOF
$(phases)
EOF
  [ -n "$last" ] && [ "$(front_value "$ROOT/.gsd/phases/$last/VERIFICATION.md" status)" = passed ] || return 0
  [ -f "$ROOT/.gsd/phases/$last/REFACTOR.md" ] && return 0
  code_profile_phase "$last" && deps_py || return 0
  n="$(refactortools count "$ROOT" "$last")"
  [ "${n:-0}" -gt 0 ] || return 0
  if [ "$r" = auto ]; then
    echo "refactor: $n finding(s) in phase $last (PRECHECK.md, REVIEW.md) and refactor=auto: before anything else, run the command refactor --phase $last now and do what its next: line says; never launch the refactorer without it"
  else echo "refactor: $n finding(s) in phase $last (PRECHECK.md, REVIEW.md): ask the user whether to run /refactor $last now; on yes, start with the command refactor --phase $last"; fi
}

# refactor --phase N [--force] | refactor --phase N --gate [--status <word>]
cmd_refactor() {
  local u="usage: refactor --phase <N> [--force]   |   refactor --phase <N> --gate [--status <refactorer status>]"
  local phase="" force=0 gate=0 ast=done c
  while [ $# -gt 0 ]; do
    case "$1" in
      --phase) { [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; } || fail "$u"; phase="$2"; shift 2 ;;
      --status) { [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; } || fail "$u"; ast="$2"; shift 2 ;;
      --force) force=1; shift ;;
      --gate) gate=1; shift ;;
      *) fail "$u" ;;
    esac
  done
  printf '%s' "$phase" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || fail "$u"
  printf '%s' "$ast" | grep -Eq '^[A-Za-z_-]+$' || fail "$u"
  [ -f "$CONF" ] || fail "no config"
  [ -d "$ROOT/.gsd/phases/$phase" ] || fail "phase directory not found: .gsd/phases/$phase"
  refactor_on || { echo "status: error"; echo "error: refactor is off in .agents/gsd-hyb/config (set refactor=manual)"; exit 1; }
  ast="$(printf '%s' "$ast" | tr 'A-Z' 'a-z')"
  if [ "$gate" = 1 ]; then
    c="$(mktemp)"; ref_gate "$phase" "$ast" > "$c"; cat "$c"; rm -f "$c"
    ref_contract "$phase"
    [ "$REF_NEXT" != error ] || exit 1
    return 0
  fi
  c="$(mktemp)"; ref_prep "$phase" 1 "$force" > "$c"; cat "$c"; rm -f "$c"
  echo "----"
  case "$REF_ST" in
    skipped) echo "status: skipped" ;;
    refused) echo "status: refused"; echo "error: $REF_ERR"; exit 1 ;;
    ready) echo "status: ready"; echo "input: .gsd/phases/$phase/REFACTOR-INPUT.md"
      if [ "$(role_engine refactorer)" = claude ]; then echo "next: claude-run --role refactorer --phase $phase"
      else echo "next: invoke gsd-hyb-refactorer (workspace inherit) with phase: $phase and input: .gsd/phases/$phase/REFACTOR-INPUT.md, then run refactor --phase $phase --gate --status <its status>"; fi ;;
  esac
}

# asset --from <image> --to <path> [--size WxH] [--fit cover|contain] [--format F]: copy a generated
# image into the project at its ASSETS.md size and format (tools/asset.py, Python with Pillow)
cmd_asset() {
  local u="usage: asset --from <image> --to <path> [--size WxH] [--fit cover|contain] [--format png|jpg|webp]" from to py size fit fmt
  from="$(opt from "$@")"; to="$(opt to "$@")"
  size="$(opt size "$@")"; fit="$(opt fit "$@")"; fmt="$(opt format "$@")"
  { [ -n "$from" ] && [ "$from" != 1 ] && [ -n "$to" ] && [ "$to" != 1 ]; } || fail "$u"
  py="$(check_python)"; [ -n "$py" ] || fail "asset needs Python with Pillow: pip install pillow"
  # "-" stands for an empty value (PowerShell drops empty arguments to programs)
  "$py" "$RUNTIME_DIR/tools/asset.py" convert "$from" "$to" "${size:--}" "${fit:-cover}" "${fmt:--}" | tr -d '\r'
  return "${PIPESTATUS[0]}"
}

cmd_plan_check() {
  local phase
  phase="$(phase_arg "usage: plan-check --phase <N>" "$@")" || exit 1
  [ -f "$CONF" ] || fail "no config"
  [ -d "$ROOT/.gsd/phases/$phase" ] || fail "phase directory not found: .gsd/phases/$phase"
  plan_check_run "$phase" || exit 1
}

# ---- report

# cents <usd>: "0.68" -> 68
cents_awk='function cents(s,   a, b, i) { if (s !~ /^[0-9]+(\.[0-9]+)?$/) return 0; i = index(s, ".")
  if (!i) return s * 100; a = substr(s, 1, i - 1); b = substr(substr(s, i + 1) "00", 1, 2); return a * 100 + b }
  function usd(c) { return sprintf("%d.%02d", int(c / 100), c % 100) }
  function pc(x,   t) { t = int(x * 1000 + 0.5); return sprintf("%d.%d", int(t / 10), t % 10) }'

# phase_rows: "phase<TAB>profiles<TAB>plans<TAB>gaps<TAB>verification" for every phase folder
phase_rows() {
  local ph f p d profs n g v
  d="$(prof_default)"
  while IFS= read -r ph; do
    [ -n "$ph" ] || continue
    profs=""; n=0; g=0
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      n=$((n + 1))
      p="$(front_value "$ROOT/.gsd/phases/$ph/$f" profile)"; [ -n "$p" ] || p="$d"
      in_list "$p" "$profs" || profs="${profs:+$profs }$p"
      [ "$(front_value "$ROOT/.gsd/phases/$ph/$f" gap_closure)" = true ] && g=$((g + 1))
    done <<EOF
$(phase_files "$ph" '-PLAN\.md$')
EOF
    v="-"; [ -f "$ROOT/.gsd/phases/$ph/VERIFICATION.md" ] && { v="$(front_value "$ROOT/.gsd/phases/$ph/VERIFICATION.md" status)"; v="${v:-unknown}"; }
    printf '%s\t%s\t%s\t%s\t%s\n' "$ph" "$(printf '%s' "${profs:--}" | tr ' ' ',')" "$n" "$g" "$v"
  done <<EOF
$(phases)
EOF
}

# report_table <only phase or empty> <advice 0|1>
report_table() {
  local only="$1" adv="$2" thr
  thr="$(get_c report.phase_cost_usd)"
  { phase_rows | awk '{ print "P\t" $0 }'
    [ -f "$STATE_DIR/claude-runs.log" ] && tr -d '\r' < "$STATE_DIR/claude-runs.log" | awk '{ print "C\t" $0 }'
    [ -f "$STATE_DIR/usage.log" ] && tr -d '\r' < "$STATE_DIR/usage.log" | awk '{ print "U\t" $0 }'
  } | LC_ALL=C awk -F'\t' -v ONLY="$only" -v ADV="$adv" -v THR="$thr" \
      -v PE="$(get_c planner.engine)" -v PM="$(get_c planner.model)" -v EE="$(get_c executor.engine)" \
      -v EM="$(get_c executor.model)" -v DE="$(get_c debugger.engine)" -v DM="$(get_c debugger.model)" "$cents_awk"'
    $1 == "P" { n++; P[n] = $2; PR[n] = $3; PL[n] = $4; GP[n] = $5; VS[n] = $6; IX[$2] = n; next }
    $1 == "C" { ph = $10; c = cents($8)
      if (ph != "" && (ph in IX)) { CR[ph]++; CC[ph] += c; if ($3 == "escalation") ES[ph]++ } else { OR++; OC += c }
      next }
    $1 == "U" { m++; UP[m] = $3; for (K = 0; K < 4; K++) { uq = $(5 + K); HV[K, m] = (uq != "" && uq != "-"); UV[K, m] = uq + 0 }; next }
    # quota(ph, K): quota used in phase ph between the snapshots that have value K (0 Gemini 5h,
    # 1 Gemini weekly, 2 Claude 5h, 3 Claude weekly), counted from the snapshot before the phase
    function quota(ph, K,   f, l, k, s, d, sum, apx, last) {
      f = 0; l = 0; for (k = 1; k <= m; k++) if (UP[k] == ph && HV[K, k]) { if (!f) f = k; l = k }
      if (!f) return "-"
      s = f; for (k = f - 1; k >= 1; k--) if (HV[K, k]) { s = k; break }
      if (s == l) return "-"
      sum = 0; apx = ""; last = s
      for (k = s + 1; k <= l; k++) if (HV[K, k]) { d = UV[K, last] - UV[K, k]; if (d < 0) apx = "~"; else sum += d; last = k }
      GS[K] += sum; GH[K] = 1; return apx pc(sum)
    }
    function row(a, b, c, d, e, f, g, h, i, j, k, x, y) { printf "%-6s %-16s %5s %4s %-12s %-8s %4s %7s %3s %6s %6s %6s %6s\n", a, b, c, d, e, f, g, h, i, j, k, x, y }
    END {
      print "gsd-hyb report"
      print ""
      row("phase", "profile", "plans", "gaps", "verification", "1st-pass", "runs", "usd", "esc", "g5h", "gweek", "c5h", "cweek")
      th = (THR ~ /^[0-9]+(\.[0-9]+)?$/) ? cents(THR) : -1
      for (i = 1; i <= n; i++) {
        ph = P[i]; fp = "-"
        if (VS[i] == "passed") fp = (GP[i] > 0) ? "no" : "yes"; else if (VS[i] != "-") fp = "no"
        FP[i] = fp
        g5 = quota(ph, 0); gw = quota(ph, 1); c5 = quota(ph, 2); cw = quota(ph, 3)
        if (ONLY != "" && ph != ONLY) continue
        row(ph, PR[i], PL[i], GP[i], VS[i], fp, CR[ph] + 0, usd(CC[ph] + 0), ES[ph] + 0, g5, gw, c5, cw)
        tp += PL[i]; tg += GP[i]; tr += CR[ph]; tc += CC[ph]; te += ES[ph]
        if (VS[i] != "-") { tv++; if (fp == "yes") ty++ }
      }
      if (ONLY == "") {
        if (OR > 0) row("other", "-", "-", "-", "-", "-", OR, usd(OC), "-", "-", "-", "-", "-")
        row("total", "", tp, tg, "", ty + 0 "/" tv + 0, tr + OR, usd(tc + OC), te, GH[0] ? pc(GS[0]) : "-", GH[1] ? pc(GS[1]) : "-", GH[2] ? pc(GS[2]) : "-", GH[3] ? pc(GS[3]) : "-")
      }
      print ""
      print "runs, usd, esc: Claude runs, their cost at list price and escalations (other = runs without"
      print "a phase). g5h, gweek and c5h, cweek: Gemini and Claude quota used, in % of the bucket, between"
      print "the snapshots gsd-hyb takes (~ = the bucket refilled meanwhile, so the value is low; the Claude"
      print "values cover the whole account, other sessions too). 1st-pass: verified with no gap plans."
      if (!ADV) exit
      # advice: suggestions only; the user decides
      na = 0
      for (i = 1; i <= n; i++) if (th >= 0 && CC[P[i]] > th) A[++na] = "phase " P[i] ": Claude cost " usd(CC[P[i]]) " USD is above report.phase_cost_usd=" THR "."
      nv = 0; for (i = 1; i <= n; i++) if (VS[i] != "-") V[++nv] = i
      if (nv >= 3) {
        yes = 0; gaps = 0; esc = 0
        for (k = nv - 2; k <= nv; k++) { i = V[k]; if (FP[i] == "yes") yes++; if (GP[i] > 0) gaps++; esc += ES[P[i]] }
        if (yes == 3 && PE == "claude" && PM ~ /opus/) { s = PM; gsub(/opus/, "sonnet", s)
          A[++na] = "planner: the last 3 phases passed verification first time with an Opus planner. To spend less, try `set planner.model=" s "` for the next phase." }
        if (gaps >= 2 && EE == "gemini" && EM == "flash")
          A[++na] = "executor: " gaps " of the last 3 phases needed gap-closure plans with the flash executor. Try `set executor.model=pro`."
        if (esc >= 2) {
          if (DE == "gemini" && DM == "flash") A[++na] = "debugger: escalation ran " esc " times in the last 3 phases. Try `set debugger.model=pro`."
          else A[++na] = "debugger: escalation ran " esc " times in the last 3 phases: the debugger often needs help."
        }
      }
      lw = -1; for (k = m; k >= 1; k--) if (HV[1, k]) { lw = UV[1, k]; break }
      if (lw >= 0 && lw < 0.2)
        A[++na] = "Gemini weekly quota: " pc(lw) "% left. To save it, route the executor to Claude until it refills (`set executor.engine=claude executor.model=claude-sonnet-5-5 executor.effort=medium`)."
      print ""
      if (na == 0) { print "advice: none (most rules need 3 verified phases)."; exit }
      print "advice (suggestions only; apply one with /gsd-hyb or the set command, then apply):"
      for (k = 1; k <= na; k++) print "  - " A[k]
    }'
}

cmd_report() {
  local only=""
  [ -n "$(opt phase "$@")" ] && only="$(phase_arg "usage: report [--phase <N>]" "$@")"
  [ -f "$CONF" ] || fail "no config"
  [ -n "$(phases)" ] || { echo "report: no phases yet (.gsd/phases/ is empty)."; return 0; }
  [ -z "$only" ] || [ -d "$ROOT/.gsd/phases/$only" ] || fail "phase directory not found: .gsd/phases/$only"
  report_table "$only" 1
}

# phase_cost_warning <phase>: a warning line when the phase's Claude cost is above report.phase_cost_usd
phase_cost_warning() {
  local thr; thr="$(get_c report.phase_cost_usd)"
  [ -n "$thr" ] && [ -f "$STATE_DIR/claude-runs.log" ] || return 0
  tr -d '\r' < "$STATE_DIR/claude-runs.log" | LC_ALL=C awk -F'\t' -v ph="$1" -v THR="$thr" "$cents_awk"'
    $9 == ph { c += cents($7) }
    END { if (c > cents(THR)) print "WARNING: phase " ph " has used " usd(c) " USD of Claude (list price), above report.phase_cost_usd=" THR }'
}

# ---- handoff

# roadmap_phases: "<number><TAB><title><TAB><profile>" for every "### Phase N: title" of ROADMAP.md
roadmap_phases() {
  [ -f "$ROOT/.gsd/ROADMAP.md" ] || return 0
  LC_ALL=C awk -v BOM="$BOM" '
    { if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); sub(/\r$/, "") }
    /^##+[ \t]+Phase[ \t]+[0-9]/ {
      if (num != "") print num "\t" tt "\t" pf
      s = $0; sub(/^##+[ \t]+Phase[ \t]+/, "", s); num = s; sub(/[^0-9.].*$/, "", num); sub(/\.$/, "", num)
      tt = substr(s, length(num) + 1); sub(/^[ \t]*[:.-]*[ \t]*/, "", tt); sub(/[ \t]+$/, "", tt); pf = ""; next }
    num != "" && /^##?[ \t]/ { print num "\t" tt "\t" pf; num = ""; next }
    num != "" && /^\*\*Profile:\*\*/ { pf = $0; sub(/^\*\*Profile:\*\*[ \t]*/, "", pf); sub(/[ \t]+$/, "", pf) }
    END { if (num != "") print num "\t" tt "\t" pf }' "$ROOT/.gsd/ROADMAP.md"
}

# handoff_write: writes .gsd/HANDOFF.md for the last verified phase; prints one line
handoff_write() {
  local last="" ph rm t title="" nx="" ntitle="" nprof="" start v g open="" f s lint tmp
  while IFS= read -r ph; do [ -n "$ph" ] && [ -f "$ROOT/.gsd/phases/$ph/VERIFICATION.md" ] && last="$ph"; done <<EOF
$(phases)
EOF
  [ -n "$last" ] || { echo "handoff: no verified phase yet, nothing written."; return 0; }
  rm="$(roadmap_phases)"
  title="$(printf '%s\n' "$rm" | awk -F'\t' -v p="$last" '$1 == p { print $2; exit }')"
  t="$(printf '%s\n' "$rm" | awk -F'\t' -v p="$last" 'f && $1 != "" { print; exit } $1 == p { f = 1 }')"
  if [ -n "$t" ]; then nx="${t%%	*}"; t="${t#*	}"; ntitle="${t%%	*}"; nprof="${t#*	}"; fi
  v="$(front_value "$ROOT/.gsd/phases/$last/VERIFICATION.md" status)"; v="${v:-unknown}"
  g=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ "$(front_value "$ROOT/.gsd/phases/$last/$f" gap_closure)" = true ] && g=$((g + 1))
    s="${f%-PLAN.md}-SUMMARY.md"; [ -f "$ROOT/.gsd/phases/$last/$s" ] || open="${open}
  - \`.gsd/phases/$last/$f\` has no summary."
  done <<EOF
$(phase_files "$last" '-PLAN\.md$')
EOF
  [ "$v" = passed ] || open="${open}
  - verification status is \`$v\`: gap closure is not finished."
  lint="$(lint_phase "$last" | sed -n 's/^  - /  - lint: /p')"; [ -n "$lint" ] && open="${open}
$lint"
  usage_snapshot "$last" close > /dev/null
  tmp="$(mktemp)"
  { printf '# Handoff\n\n'
    printf 'Written by gsd-hyb on %s when phase %s closed. In a new chat, read it right after\n' "$(now_iso | cut -c1-10)" "$last"
    printf '`.gsd/STATE.md` (`/resume`): it is enough to continue without re-reading earlier phases.\n'
    printf 'Regenerated at every phase close; not committed.\n\n'
    printf -- '- **Last phase:** %s%s. Verification: %s' "$last" "${title:+ — $title}" "$v"
    if [ "$v" = passed ]; then if [ "$g" -eq 0 ]; then printf ', first pass.\n'; else printf ', after %s gap-closure plan(s).\n' "$g"; fi; else printf '.\n'; fi
    if [ -n "$nx" ]; then
      start="/plan $nx"; [ -n "$(phase_files "$nx" '-PLAN\.md$')" ] && start="/execute $nx"
      printf -- '- **Next phase:** %s%s. Profile: %s. Start with `%s`.\n' "$nx" "${ntitle:+ — $ntitle}" "${nprof:-not set in ROADMAP.md (default: $(prof_default))}" "$start"
      printf -- '- **Read first:** `.gsd/SPEC.md`, the phase %s section of `.gsd/ROADMAP.md`, `.gsd/phases/%s/VERIFICATION.md`.\n' "$nx" "$last"
    else
      printf -- '- **Next phase:** none in ROADMAP.md: the milestone is done (`/complete-milestone`, then `/new-milestone`).\n'
      printf -- '- **Read first:** `.gsd/SPEC.md`, `.gsd/ROADMAP.md`, `.gsd/phases/%s/VERIFICATION.md`.\n' "$last"
    fi
    printf -- '- **Profiles:** allowed %s; default %s.\n' "$(commas "$(prof_allowed)")" "$(prof_default)"
    if [ -n "$open" ]; then printf -- '- **Open items:**%s\n' "$open"; else printf -- '- **Open items:** none.\n'; fi
    printf '\n## Phase %s metrics\n\n~~~~\n' "$last"
    report_table "$last" 0 | sed -n '3,4p'
    printf '~~~~\n\nFull table and advice: `gsd-hyb report`.\n'
  } > "$tmp"
  cp "$tmp" "$ROOT/.gsd/HANDOFF.md"; rm -f "$tmp"
  echo "handoff: .gsd/HANDOFF.md written (phase $last closed; next: ${nx:-none})."
}

cmd_handoff() {
  [ -f "$CONF" ] || fail "no config"
  handoff_write
}

# ------------------------------------------------------------------ anchors

# GSD files touched by block and model patches, once each, in manifest order
manifest_files() {
  awk -F'|' '{ sub(/\r$/, "") } ($1 == "block" || $1 == "model") && !($2 in s) { s[$2] = 1; print $2 }' "$RUNTIME_DIR/patches.txt"
}

check_anchors_dir() {  # check_anchors_dir <dir> -> one problem per line, then "#checks N"
  local d="$1" kind f1 f2 f3 f4 f5 f6 f7 a msg n=0 bom
  bom="$(printf '\357\273\277')"
  while IFS='|' read -r kind f1 f2 f3 f4 f5 f6 f7; do
    kind="${kind%$'\r'}"; f1="${f1%$'\r'}"; f7="${f7%$'\r'}"
    case "$kind" in block) a="$f2";; model) a="@frontmatter"; f7="";; *) continue;; esac
    if [ ! -f "$d/$f1" ]; then
      case "$f7" in optional|create) continue;; esac
      n=$((n + 1)); echo "$f1: missing file"; continue
    fi
    n=$((n + 1))
    [ "$a" = "@end" ] && continue
    msg="$(LC_ALL=C awk -v A="$a" -v BOM="$bom" '
      function rtrim(s) { sub(/[ \t\r]+$/, "", s); return s }
      { if (NR == 1 && index($0, BOM) == 1) $0 = substr($0, 4); L[++n] = $0 }
      END {
        if (A == "@frontmatter") {
          if (n == 0 || rtrim(L[1]) != "---") { print "no YAML frontmatter"; exit }
          for (i = 2; i <= n; i++) if (rtrim(L[i]) == "---") exit
          print "frontmatter is not closed"; exit
        }
        c = 0; for (i = 1; i <= n; i++) if (rtrim(L[i]) == A) c++
        if (c != 1) print "anchor \x27" A "\x27 found " c " times (expected 1)"
      }' "$d/$f1")"
    [ -z "$msg" ] || echo "$f1: $msg"
  done < "$RUNTIME_DIR/patches.txt"
  echo "#checks $n"
}

anchor_report() {  # anchor_report <label> <dir> -> report; returns 1 when there are problems
  local out checks probs
  out="$(check_anchors_dir "$2")"
  checks="$(printf '%s\n' "$out" | sed -n 's/^#checks //p')"
  probs="$(printf '%s\n' "$out" | grep -v '^#checks ' | grep -c .)"
  if [ "$probs" -eq 0 ]; then echo "$1: ok ($checks checks)"; return 0; fi
  echo "$1: $probs problem(s) in $checks checks"
  printf '%s\n' "$out" | grep -v '^#checks ' | grep . | sed 's/^/  - /'
  return 1
}

cmd_check_anchors() {
  local d="$ROOT" usage="usage: check-anchors [--dir <path>]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --dir) { [ $# -gt 1 ] && [ "${2#--}" = "$2" ]; } || fail "$usage"; d="$2"; shift 2 ;;
      *) fail "$usage" ;;
    esac
  done
  [ -d "$d" ] || fail "directory not found: $d"
  anchor_report anchors "$d" || exit 1
}

# ------------------------------------------------------------------ detect / install

cmd_detect() {
  local m="" p tool st
  echo "project.root: $ROOT"
  echo "os.language: $(os_language) (write to the user in this language until they write a real word in another one)"
  for p in .gsd PROJECT_RULES.md .agents/agents .agent/workflows; do [ -e "$ROOT/$p" ] || m="$m $p"; done
  if [ -z "$m" ]; then echo "gsd.installed: yes"; else echo "gsd.installed: no (missing:$m)"; fi
  if [ -f "$HYB_DIR/gsd-version" ]; then echo "gsd.version: $(tr -d '\r\n' < "$HYB_DIR/gsd-version")"
  elif [ -f "$ROOT/VERSION" ] && [ -d "$ROOT/.agent/workflows" ]; then echo "gsd.version: $(head -n 1 "$ROOT/VERSION" | tr -d '\r\n ') (from VERSION)"
  else echo "gsd.version: unknown"; fi
  if [ -n "$(opt remote "$@")" ]; then
    local uv tmpd fl
    uv="$(curl -fsSL "$UPSTREAM_RAW/VERSION" 2>/dev/null | tr -d '\r\n')"; [ -n "$uv" ] || uv=unreachable
    echo "gsd.upstream_version: $uv"
    if [ "$uv" = unreachable ]; then echo "gsd.upstream_anchors: unreachable"
    else
      # download only the GSD files patches.txt touches, then check the anchors gsd-hyb needs
      tmpd="$(mktemp -d)"
      while IFS= read -r fl; do
        mkdir -p "$(dirname "$tmpd/$fl")"
        curl -fsSL "$UPSTREAM_RAW/$fl" -o "$tmpd/$fl" 2>/dev/null || rm -f "$tmpd/$fl"
      done <<EOF
$(manifest_files)
EOF
      anchor_report gsd.upstream_anchors "$tmpd"
      rm -rf "$tmpd"
    fi
  fi
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 && echo "git.repo: yes" || echo "git.repo: no"
  tool="$(json_tool)"
  if command -v claude >/dev/null 2>&1; then
    echo "claude.cli: $(claude --version 2>/dev/null)"
    st="$(mktemp)"; claude auth status > "$st" 2>/dev/null
    case "$tool" in
      python3|python) "$tool" -c 'import json,sys; d=json.load(open(sys.argv[1])); print("claude.logged_in: %s" % d.get("loggedIn")); print("claude.auth_method: %s" % d.get("authMethod")); print("claude.plan: %s" % (d.get("subscriptionType") or "none"))' "$st" 2>/dev/null || echo "claude.logged_in: unknown" ;;
      node) node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); console.log("claude.logged_in: "+d.loggedIn); console.log("claude.auth_method: "+d.authMethod); console.log("claude.plan: "+(d.subscriptionType||"none"))' "$st" 2>/dev/null || echo "claude.logged_in: unknown" ;;
      *) echo "claude.logged_in: unknown (no JSON tool)" ;;
    esac
    rm -f "$st"
  else echo "claude.cli: missing"; fi
  for p in ANTHROPIC_API_KEY GSD_HYB_ANTHROPIC_API_KEY GEMINI_API_KEY GSD_HYB_GEMINI_API_KEY; do
    if [ -n "$(printenv "$p" 2>/dev/null)" ]; then echo "env.$p: set"; else echo "env.$p: unset"; fi
  done
  if command -v agy >/dev/null 2>&1; then
    echo "agy.cli: present"
    st="$(mktemp)"; agy usage --output-format json > "$st" 2>/dev/null
    case "$tool" in
      python3|python) "$tool" -c '
import json,sys
d=json.load(open(sys.argv[1]))
for g in d["command"]["data"]["groups"]:
    for b in g["buckets"]:
        if b.get("remaining_fraction") is not None: print("quota.%s: %.1f%% remaining" % (b["id"], b["remaining_fraction"]*100))' "$st" 2>/dev/null || echo "quota: unavailable" ;;
      *) echo "quota: unavailable" ;;
    esac
    rm -f "$st"
  else echo "agy.cli: missing (quota check unavailable)"; fi
  if [ -f "$CONF" ]; then
    echo "hyb.config: present (preset $(get_c preset))"
    echo "hyb.profile: $(prof_default) (allowed: $(commas "$(prof_allowed)"))"
    build_plan
    if [ -s "$STAGE/errors" ]; then echo "hyb.applied: no (patch errors)"
    else p="$(changed_paths | grep -c .)"; if [ "$p" -eq 0 ]; then echo "hyb.applied: yes"; else echo "hyb.applied: no ($p file(s) differ from the config)"; fi; fi
    rm -rf "$STAGE"
  else echo "hyb.config: absent"; fi
}

# rm_tree <dir>: remove it, trying again for a few seconds: on Windows another program (the IDE, an
# antivirus) can hold a file of a fresh clone open. Returns 1 when something is left.
rm_tree() {
  local i
  for i in 1 2 3 4 5; do
    rm -rf "$1" 2>/dev/null; [ -e "$1" ] || return 0
    [ "$i" = 5 ] || sleep 1
  done
  return 1
}

cmd_install() {
  local mode tmp item f rel existing="" n=0 saved=0 ver ts ibk
  mode="$(opt mode "$@")"; mode="${mode:-fresh}"
  in_list "$mode" "fresh missing overwrite" || fail "--mode must be fresh, missing or overwrite"
  for item in .agent .agents .gemini .gsd adapters docs scripts PROJECT_RULES.md GSD-STYLE.md model_capabilities.yaml; do
    [ -e "$ROOT/$item" ] && existing="$existing $item"
  done
  [ "$mode" = fresh ] && [ -n "$existing" ] && fail "already present: $(commas "${existing# }"). Use --mode missing or --mode overwrite."
  ts="$(date +%Y%m%d-%H%M%S)"
  # the folder ignores itself: "git add -A" before the first apply must not pick up the clone or the backups
  mkdir -p "$STATE_DIR"; printf '*\n' > "$STATE_DIR/.gitignore"
  tmp="$STATE_DIR/upstream-tmp"; rm_tree "$tmp" || tmp="$tmp-$ts"
  git clone --depth 1 --quiet "$UPSTREAM" "$tmp" || fail "git clone failed"
  ibk="$STATE_DIR/install-backup-$ts"
  # gsd-hyb backups describe the old GSD files: retire them so restore cannot bring old files back
  if [ "$mode" = overwrite ] && [ -d "$STATE_DIR/backups" ]; then mv "$STATE_DIR/backups" "$STATE_DIR/backups-before-install-$ts"; fi
  for item in .agent .agents .gemini .gsd adapters docs scripts PROJECT_RULES.md GSD-STYLE.md model_capabilities.yaml; do
    [ -e "$tmp/$item" ] || continue
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      if [ -e "$ROOT/$rel" ]; then
        # project state in .gsd/ is never overwritten
        { [ "$mode" = missing ] || [ "$item" = .gsd ]; } && continue
        mkdir -p "$(dirname "$ibk/$rel")"; cp "$ROOT/$rel" "$ibk/$rel"; saved=$((saved + 1))
      fi
      mkdir -p "$(dirname "$ROOT/$rel")"; cp "$tmp/$rel" "$ROOT/$rel"; n=$((n + 1))
    done <<EOF
$(cd "$tmp" && find "$item" -type f)
EOF
  done
  ver="$(tr -d '\r\n' < "$tmp/VERSION")"; mkdir -p "$HYB_DIR"; printf '%s\n' "$ver" > "$HYB_DIR/gsd-version"
  rm_tree "$tmp" || echo "WARNING: could not remove .gsd-hyb/${tmp##*/} (another program holds a file in it): git ignores it, delete it later"
  echo "GSD $ver installed ($mode): $n file(s) copied."
  [ "$saved" -gt 0 ] && echo "previous versions of $saved overwritten file(s) saved in .gsd-hyb/install-backup-$ts/"
  [ "$mode" != fresh ] && echo "existing .gsd/ files were kept. Run apply to re-patch the new GSD files."
  return 0
}

case "$CMD" in
  detect) cmd_detect "$@" ;;
  check-anchors) cmd_check_anchors "$@" ;;
  lint-artifacts) cmd_lint_artifacts "$@" ;;
  precheck) cmd_precheck "$@" ;;
  plan-check) cmd_plan_check "$@" ;;
  deps-check) cmd_deps_check "$@" ;;
  lint) cmd_lint "$@" || exit 1 ;;
  tools) cmd_tools ;;
  index) cmd_index "$@" ;;
  checkpoint) cmd_checkpoint "$@" ;;
  refactor) cmd_refactor "$@" ;;
  asset) cmd_asset "$@" || exit $? ;;
  report) cmd_report "$@" ;;
  handoff) cmd_handoff "$@" ;;
  mark) cmd_mark "$@" ;;
  install) cmd_install "$@" ;;
  init-config) cmd_init_config "$@" ;;
  set) cmd_set "$@" ;;
  apply) cmd_apply "$@" ;;
  verify) cmd_verify ;;
  status) cmd_status ;;
  restore) cmd_restore "$@" ;;
  sync) cmd_sync ;;
  cleanup) cmd_cleanup "$@" ;;
  claude-run) cmd_claude_run "$@" ;;
  *) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
