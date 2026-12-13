#!/usr/bin/env bash
# gsd-hyb - hybrid model orchestration for GSD (Get Shit Done for Antigravity). Bash edition.
#
# Run from the project root:
#   gsd-hyb.sh detect [--remote]                  environment, plans, keys (presence only), GSD state
#   gsd-hyb.sh check-anchors [--dir <path>]       check that every patches.txt anchor exists in a GSD tree
#   gsd-hyb.sh lint-artifacts --phase <N>         check the profile of a phase's plans and reports
#   gsd-hyb.sh install [--mode fresh|missing|overwrite]   clone GSD from GitHub into the project
#   gsd-hyb.sh init-config --preset A|B|C [--force]       write .agents/gsd-hyb/config
#   gsd-hyb.sh set key=value [key=value ...]              change config values (validated)
#   gsd-hyb.sh apply                             backup, patch GSD files from the config, verify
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
UPSTREAM="https://github.com/toonight/get-shit-done-for-antigravity.git"
UPSTREAM_RAW="https://raw.githubusercontent.com/toonight/get-shit-done-for-antigravity/main"
ROLES="researcher planner executor verifier debugger escalation"
CODE_ROLES=" executor debugger escalation "
PS_CMD="powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1"
SH_CMD="bash .agents/gsd-hyb/gsd-hyb.sh"
CMD="${1:-help}"; [ $# -gt 0 ] && shift

fail() { echo "ERROR: $*" >&2; exit 1; }
agent_of() { case "$1" in researcher) echo gsd-researcher;; planner) echo gsd-planner;; executor) echo gsd-executor;;
  verifier) echo gsd-verifier;; debugger) echo gsd-debugger;; escalation) echo gsd-hyb-escalation;; esac; }
title_of() { case "$1" in researcher) echo Research;; planner) echo Planning;; executor) echo Execution;;
  verifier) echo Verification;; debugger) echo Debugging;; escalation) echo Escalation;; esac; }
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
    verifier)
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
  m="$(get_c "$r.model")"; e="$(get_c "$r.engine")"
  if [ "$e" = claude ]; then printf '%s (%s)' "$(claude_name "$m")" "$(cap "$(get_c "$r.effort")")"; return; fi
  a="$(get_c "gemini.alias.$m")"; [ -n "$a" ] || a="Gemini"
  printf '%s [%s]' "$a" "$m"
}

table() {
  local r
  printf '%s\n%s' "| Role | Runs as | Model | Launch |" "|------|---------|-------|--------|"
  for r in $ROLES; do
    if [ "$(get_c "$r.engine")" = claude ]; then
      printf '\n| %s | Claude via `claude -p` | %s | `claude-run --role %s` |' "$(title_of "$r")" "$(label_of "$r")" "$r"
    else
      printf '\n| %s | native subagent `%s` | %s | `invoke_subagent` |' "$(title_of "$r")" "$(agent_of "$r")" "$(label_of "$r")"
    fi
  done
}

# expand <template file> [KEY=VALUE ...]: config keys, TABLE, PS, SH and the given pairs
expand() {
  local t k v pair
  t="$(slurp "$1"; printf x)"; t="${t%x}"; shift
  for pair in "$@"; do k="${pair%%=*}"; v="${pair#*=}"; t="${t//"{{$k}}"/$v}"; done
  case "$t" in *"{{TABLE}}"*) [ -n "${TABLE_CACHE:-}" ] || TABLE_CACHE="$(table)"; t="${t//"{{TABLE}}"/$TABLE_CACHE}";; esac
  t="${t//"{{PS}}"/$PS_CMD}"; t="${t//"{{SH}}"/$SH_CMD}"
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
  local kind f1 f2 f3 f4 f5 f6 f7 cur dst tpl role eng body vars alias cond k v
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
        eng=""; [ -n "$f5" ] && eng="$(get_c "$f5.engine")"
        tpl="${f4//\{engine\}/$eng}"
        if [ -n "$f5" ]; then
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
        cond="$f3"; k="${cond%%=*}"; v="${cond#*=}"
        if [ "$cond" = always ] || [ "$(get_c "$k")" = "$v" ]; then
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
  for item in gsd-hyb.ps1 gsd-hyb.sh patches.txt blocks prompts presets; do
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

cmd_init_config() {
  local preset; preset="$(opt preset "$@")"; preset="$(printf '%s' "${preset:-C}" | tr a-z A-Z)"
  [ -f "$RUNTIME_DIR/presets/$preset.conf" ] || fail "unknown preset $preset (A, B or C)"
  [ -f "$CONF" ] && [ -z "$(opt force "$@")" ] && fail ".agents/gsd-hyb/config exists. Use --force to replace it."
  mkdir -p "$HYB_DIR"; cp "$RUNTIME_DIR/presets/$preset.conf" "$CONF"
  echo "config written from preset $preset -> .agents/gsd-hyb/config"
}

cmd_set() {
  [ -f "$CONF" ] || fail "no config yet: run init-config first"
  local tmp pair k v errs; tmp="$(mktemp)"; cp "$CONF" "$tmp"
  for pair in "$@"; do
    case "$pair" in *=*) ;; *) rm -f "$tmp"; fail "expected key=value, got '$pair'";; esac
    k="${pair%%=*}"; v="${pair#*=}"
    if grep -q "^$k=" "$tmp"; then
      awk -v k="$k" -v v="$v" 'BEGIN { p = k "=" } index($0, p) == 1 { $0 = k "=" v } { print }' "$tmp" > "$tmp.n" && mv "$tmp.n" "$tmp"
    else printf '%s=%s\n' "$k" "$v" >> "$tmp"; fi
  done
  errs="$(check_conf "$tmp")"
  if [ -n "$errs" ]; then rm -f "$tmp"; fail "invalid config, nothing changed:
$(printf '%s\n' "$errs" | sed 's/^/  /')"; fi
  mv "$tmp" "$CONF"; echo "config updated."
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
    echo "gsd-hyb: already applied, nothing to change (preset $(get_c preset))."; echo; table; echo; rm -rf "$STAGE"; return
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
  echo; table; echo; rm -rf "$STAGE"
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
  if [ "$billing" = api ]; then ANTHROPIC_API_KEY="${GSD_HYB_ANTHROPIC_API_KEY:-}" claude "$@" < "$pf" > "$out" 2> "$err"
  else env -u ANTHROPIC_API_KEY claude "$@" < "$pf" > "$out" 2> "$err"; fi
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
    researcher) usage="claude-run --role researcher --phase <N>   |   claude-run --role researcher --mode map"
      in_list "$mode" "research map" || add_err "--mode must be research or map"
      [ "$mode" = research ] && [ -z "$phase" ] && add_err "--phase is required" ;;
    planner) usage="claude-run --role planner --phase <N> [--mode gaps]"
      in_list "$mode" "standard gaps" || add_err "--mode must be standard or gaps"
      [ -z "$phase" ] && add_err "--phase is required" ;;
    executor) usage="claude-run --role executor --phase <N> --plan .gsd/phases/<N>/<n>-PLAN.md"
      [ -z "$phase" ] && add_err "--phase is required"
      if [ -z "$plan" ]; then add_err "--plan is required"; elif [ ! -f "$ROOT/$plan" ]; then add_err "plan file not found: $plan"; fi ;;
    verifier) usage="claude-run --role verifier --phase <N>"
      [ -z "$phase" ] && add_err "--phase is required" ;;
    debugger) usage="claude-run --role debugger [--debug-state .gsd/DEBUG.md]" ;;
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
  in_list "$role" "$ROLES" || { echo "status: error"; echo "error: --role must be one of $ROLES"; exit 1; }
  [ "$(get_c "$role.engine")" = claude ] || { echo "status: error"; echo "error: role $role is not routed to claude in .agents/gsd-hyb/config"; exit 1; }
  command -v claude >/dev/null 2>&1 || { echo "status: error"; echo "error: the claude CLI is not installed or not on PATH"; exit 1; }
  [ -n "$(json_tool)" ] || { echo "status: error"; echo "error: claude-run needs python3, python or node to read Claude's JSON output"; exit 1; }
  model="$(get_c "$role.model")"; effort="$(get_c "$role.effort")"
  perm="$(get_c claude.permission.readonly)"; in_list "$role" "$CODE_ROLES" && perm="$(get_c claude.permission.code)"
  billing_mode="$(get_c claude.billing)"; budget="$(get_c claude.max_budget_usd)"
  phase="$(opt phase "$@")"; plan="$(opt plan "$@")"; dbg="$(opt debug-state "$@")"; mode="$(opt mode "$@")"
  if [ -z "$mode" ]; then [ "$role" = researcher ] && mode=research; [ "$role" = planner ] && mode=standard; fi
  check_run_args "$role" "$mode" "$phase" "$plan" "$@"
  local profs
  profs="$(run_profiles "$role" "$phase" "$plan")" || { echo "status: error"; echo "error: $profs"; exit 1; }
  [ -n "$dbg" ] || dbg=".gsd/DEBUG.md"
  # build the prompt in a file: command substitution would drop the newlines between the parts
  pf="$(mktemp)"; out="$(mktemp)"; err="$(mktemp)"
  { slurp "$RUNTIME_DIR/prompts/_common.md"; slurp "$RUNTIME_DIR/prompts/$role.md"; } > "$out"
  # shellcheck disable=SC2086
  profile_prompt "$role" $profs >> "$out"
  prompt="$(cat "$out"; printf x)"; prompt="${prompt%x}"
  prompt="${prompt//"{{PHASE}}"/$phase}"; prompt="${prompt//"{{PLAN}}"/$plan}"
  prompt="${prompt//"{{MODE}}"/$mode}"; prompt="${prompt//"{{DEBUG_STATE}}"/$dbg}"
  printf '%s' "$prompt" > "$pf"; : > "$out"
  if [ -n "${GSD_HYB_DRY_RUN:-}" ]; then
    echo "gsd-hyb > dry run role=$role model=$model effort=$effort permission=$perm profile=$(printf '%s' "$profs" | tr ' ' ',')"
    echo "----"; cat "$pf"; rm -f "$pf" "$out" "$err"; exit 0
  fi
  set -- -p --model "$model" --effort "$effort" --output-format json --permission-mode "$perm" --no-session-persistence
  billing=subscription; [ "$billing_mode" = api ] && billing=api
  if [ "$billing" = api ] && [ -z "${GSD_HYB_ANTHROPIC_API_KEY:-}" ]; then
    echo "status: error"; echo "error: claude.billing=api but GSD_HYB_ANTHROPIC_API_KEY is not set (rerun /gsd-hyb for setup help)"; exit 1; fi
  limit_rx='(usage|session|weekly|5-hour)[^.]{0,20}limit|limit[^.]{0,20}(reached|exceeded)|hit your limit|quota|(^|[^0-9])429([^0-9]|$)'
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
  cost="$(printf '%s' "$parsed" | sed -n 's/^cost=//p')"; models="$(printf '%s' "$parsed" | sed -n 's/^models=//p')"
  mkdir -p "$STATE_DIR"
  printf '%s\t%s\t%s\t%s\t%s\t%ss\t%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$role" "$model" "$effort" "$billing" "$secs" "$cost" \
    "$([ $is_err -eq 1 ] && echo error || echo ok)" >> "$STATE_DIR/claude-runs.log"
  rm -f "$pf" "$out" "$err"
  printf 'gsd-hyb > billing=%s duration=%ss cost_usd=%s%s\n' "$billing" "$secs" "$cost" "$([ "$billing" = subscription ] && echo ' (list price, covered by the subscription)')"
  if [ -n "$models" ]; then
    echo "gsd-hyb > models used: $models"
    case ", $models, " in *", $model, "*) ;; *) echo "gsd-hyb > WARNING: configured model $model does not appear in the models used";; esac
  fi
  if [ $is_err -eq 1 ]; then echo "----"; echo "status: error"; echo "error: $(printf '%s' "$errtext" | tr -s '\r\n\t ' ' ')"; exit 1; fi
  st="$(printf '%s\n' "$result" | sed -n 's/^[[:space:]]*`*[[:space:]]*status:[[:space:]]*\([A-Za-z_-]*\).*/\1/p' | tail -n 1 | tr 'A-Z' 'a-z')"
  if [ -z "$st" ]; then
    echo "----"; printf '%s\n' "$result"
    echo "status: error"
    echo "error: Claude finished but its reply has no Return Contract (status: line); check the files it was asked to write"
    exit 1
  fi
  # GSD's own commit steps (e.g. /plan step 9) are done here, so they cannot be skipped
  if [ -n "$phase" ] && ! in_list "$st" "error blocked needs_input checkpoint"; then
    # messages and paths as in GSD's own workflows (research-phase step 5, plan step 9, verify)
    case "$role" in
      researcher) msg="docs(phase-$phase): research complete" ;;
      planner) msg="docs(phase-$phase): create execution plans" ;;
      verifier) msg="docs(phase-$phase): verification report" ;;
      executor) msg="docs(phase-$phase): plan summary" ;;
      *) msg="docs(phase-$phase): $role report" ;;
    esac
    if [ "$role" = planner ]; then c="$(save_gsd_artifacts "$msg" 0 ".gsd/phases/$phase" .gsd/STATE.md)"
    else c="$(save_gsd_artifacts "$msg" 0 ".gsd/phases/$phase")"; fi
    [ -n "$c" ] && echo "gsd-hyb > $c"
    lint_phase "$phase" | sed 's/^/gsd-hyb > /'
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
  lint_phase "$phase" || exit 1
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

cmd_install() {
  local mode tmp item f rel existing="" n=0 saved=0 ver ts ibk
  mode="$(opt mode "$@")"; mode="${mode:-fresh}"
  in_list "$mode" "fresh missing overwrite" || fail "--mode must be fresh, missing or overwrite"
  for item in .agent .agents .gemini .gsd adapters docs scripts PROJECT_RULES.md GSD-STYLE.md model_capabilities.yaml; do
    [ -e "$ROOT/$item" ] && existing="$existing $item"
  done
  [ "$mode" = fresh ] && [ -n "$existing" ] && fail "already present:$existing. Use --mode missing or --mode overwrite."
  tmp="$STATE_DIR/upstream-tmp"; rm -rf "$tmp"; mkdir -p "$STATE_DIR"
  git clone --depth 1 --quiet "$UPSTREAM" "$tmp" || fail "git clone failed"
  ts="$(date +%Y%m%d-%H%M%S)"; ibk="$STATE_DIR/install-backup-$ts"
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
  rm -rf "$tmp"
  echo "GSD $ver installed ($mode): $n file(s) copied."
  [ "$saved" -gt 0 ] && echo "previous versions of $saved overwritten file(s) saved in .gsd-hyb/install-backup-$ts/"
  [ "$mode" != fresh ] && echo "existing .gsd/ files were kept. Run apply to re-patch the new GSD files."
  return 0
}

case "$CMD" in
  detect) cmd_detect "$@" ;;
  check-anchors) cmd_check_anchors "$@" ;;
  lint-artifacts) cmd_lint_artifacts "$@" ;;
  install) cmd_install "$@" ;;
  init-config) cmd_init_config "$@" ;;
  set) cmd_set "$@" ;;
  apply) cmd_apply ;;
  verify) cmd_verify ;;
  status) cmd_status ;;
  restore) cmd_restore "$@" ;;
  sync) cmd_sync ;;
  cleanup) cmd_cleanup "$@" ;;
  claude-run) cmd_claude_run "$@" ;;
  *) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
