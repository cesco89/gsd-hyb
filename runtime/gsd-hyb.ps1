<#
gsd-hyb - hybrid model orchestration for GSD (Get Shit Done for Antigravity).

Run from the project root:
  gsd-hyb.ps1 detect [--remote]              environment, plans, keys (presence only), GSD state
  gsd-hyb.ps1 check-anchors [--dir <path>]   check that every patches.txt anchor exists in a GSD tree
  gsd-hyb.ps1 lint-artifacts --phase <N>     check the profile of a phase's plans and reports
  gsd-hyb.ps1 precheck --phase <N> [--timeout S]  run the plans' verify commands and profile checks
  gsd-hyb.ps1 plan-check --phase <N>             check a phase's plans before /execute (no tokens)
  gsd-hyb.ps1 deps-check --phase <N> | --package <eco>:<name>@<version>[,...]   packages on their registries
  gsd-hyb.ps1 lint [--phase <N>] [file...]       linter, type checker and dependency guard on these files
  gsd-hyb.ps1 tools                              the project's code tools: configured and detected
  gsd-hyb.ps1 index [--phase <N>]                public definitions for reuse -> .gsd/CODE_INDEX.md
  gsd-hyb.ps1 checkpoint --phase <N> [--plan <n> --answer "<text>"]   list or answer stopped plans
  gsd-hyb.ps1 refactor --phase <N> [--force] | --phase <N> --gate [--status S]   /refactor: findings, checks
  gsd-hyb.ps1 asset --from <img> --to <path> [--size WxH] [--fit cover|contain]   place a generated image
  gsd-hyb.ps1 report [--phase <N>]           cost, quota, verification per phase, and advice
  gsd-hyb.ps1 handoff                        write .gsd/HANDOFF.md for the next chat
  gsd-hyb.ps1 mark --phase <N> [--event <name>]  record a Gemini quota snapshot
  gsd-hyb.ps1 install [--mode fresh|missing|overwrite]   clone GSD from GitHub into the project
  gsd-hyb.ps1 init-config --preset A|B|C [--force]       write .agents/gsd-hyb/config
  gsd-hyb.ps1 set key=value [key=value ...]               change config values (validated)
  gsd-hyb.ps1 apply [--commit]               backup, patch GSD files from the config, verify; commit the setup
  gsd-hyb.ps1 verify                         check that every patch is in place
  gsd-hyb.ps1 status                         role routing table
  gsd-hyb.ps1 restore [--id <backup-id>]     undo the last (or given) apply
  gsd-hyb.ps1 sync                           copy .gsd/ artifacts left only in subagent worktrees
  gsd-hyb.ps1 cleanup [--dry-run]            remove merged Antigravity subagent worktrees
  gsd-hyb.ps1 claude-run --role <role> [--phase N] [--plan P] [--mode M] [--debug-state F]

Compatible with Windows PowerShell 5.1 and PowerShell 7. Files are written as UTF-8 without BOM.
#>
param(
    [Parameter(Position = 0)][string]$Command = "help",
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

$RuntimeDir = $PSScriptRoot
$Root = (Get-Location).Path
$HybDir = Join-Path $Root ".agents/gsd-hyb"
$ConfPath = Join-Path $HybDir "config"
$StateDir = Join-Path $Root ".gsd-hyb"
$Upstream = "https://github.com/toonight/get-shit-done-for-antigravity.git"
if ($env:GSD_HYB_UPSTREAM) { $Upstream = $env:GSD_HYB_UPSTREAM }   # for tests
$UpstreamRaw = "https://raw.githubusercontent.com/toonight/get-shit-done-for-antigravity/main"
$Roles = @("researcher", "planner", "executor", "verifier", "debugger", "escalation")
# optional role on either engine, off unless its key enables it (refactor=manual|auto)
$OptRoles = @("refactorer")
# optional Claude-only roles, off unless their key enables them (acceptance=on, reviewer=<profiles>|all)
$ExtraRoles = @("acceptance", "reviewer")
$Agents = @{ researcher = "gsd-researcher"; planner = "gsd-planner"; executor = "gsd-executor";
             verifier = "gsd-verifier"; debugger = "gsd-debugger"; escalation = "gsd-hyb-escalation";
             refactorer = "gsd-hyb-refactorer"; acceptance = "claude -p"; reviewer = "claude -p" }
$Titles = @{ researcher = "Research"; planner = "Planning"; executor = "Execution";
             verifier = "Verification"; debugger = "Debugging"; escalation = "Escalation";
             refactorer = "Refactor"; acceptance = "Acceptance"; reviewer = "Review" }
$CodeRoles = @("executor", "debugger", "escalation", "refactorer")
$Utf8 = New-Object System.Text.UTF8Encoding $false
$PS = "powershell -NoProfile -ExecutionPolicy Bypass -File .agents/gsd-hyb/gsd-hyb.ps1"
$SH = "bash .agents/gsd-hyb/gsd-hyb.sh"

# ------------------------------------------------------------------ helpers

$Inv = [Globalization.CultureInfo]::InvariantCulture
function Format-Inv([string]$fmt) { return [string]::Format($Inv, $fmt, [object[]]$args) }

function Fail([string]$msg) { Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }

function Get-Opts([string[]]$argv) {
    $o = @{}; $pos = @()
    $i = 0
    while ($argv -and $i -lt $argv.Count) {
        $a = $argv[$i]
        if ($a -like "--*") {
            $k = $a.Substring(2)
            if ($i + 1 -lt $argv.Count -and -not ($argv[$i + 1] -like "--*")) { $o[$k] = $argv[$i + 1]; $i += 2 }
            else { $o[$k] = $true; $i += 1 }
        } else { $pos += $a; $i += 1 }
    }
    $o["_"] = $pos
    return $o
}

function Read-Text([string]$path) {
    $t = [IO.File]::ReadAllText($path)
    if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
    return $t
}

function Write-Text([string]$path, [string]$text) {
    $dir = Split-Path -Parent $path
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($path, $text, $Utf8)
}

function Read-Conf([string]$path) {
    $c = [ordered]@{}
    if (-not (Test-Path $path)) { return $c }
    foreach ($line in (Read-Text $path) -split "`r?`n") {
        $l = $line.Trim()
        if ($l -eq "" -or $l.StartsWith("#")) { continue }
        $eq = $l.IndexOf("=")
        if ($eq -lt 1) { continue }
        $c[$l.Substring(0, $eq).Trim()] = $l.Substring($eq + 1).Trim()
    }
    return $c
}

function Get-C($conf, [string]$key) { if ($conf.Contains($key)) { return [string]$conf[$key] } return "" }

# ------------------------------------------------------------------ profiles

$ProfileRx = '^[a-z][a-z0-9-]*$'

# default profile; a config without the key (gsd-hyb 1.0) means code
function Get-ProfDefault($conf) { $p = Get-C $conf "project.profile"; if ($p -eq "") { $p = "code" }; return $p }

# allowed profiles; empty list = the default (unless it is auto)
function Get-ProfAllowed($conf) {
    $l = @((Get-C $conf "project.profiles") -split '[,\s]+' | Where-Object { $_ -ne "" })
    if ($l.Count -eq 0) { $d = Get-ProfDefault $conf; if ($d -cne "auto") { $l = @($d) } }
    return ,$l
}

function Join-Commas($list) { return (@($list) -join ", ") }

# path of a profile file (project copy first), empty when missing
function Get-ProfFile([string]$name) {
    foreach ($dir in @((Join-Path $HybDir "profiles"), (Join-Path $RuntimeDir "profiles"))) {
        $p = Join-Path $dir "$name.md"
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return ""
}

function Get-BuiltinProfiles {
    $d = Join-Path $RuntimeDir "profiles"
    if (-not (Test-Path $d)) { return "" }
    [string[]]$n = @(Get-ChildItem -File $d -Filter "*.md" | ForEach-Object { $_.BaseName })
    [Array]::Sort($n, [StringComparer]::Ordinal)
    return ($n -join ", ")
}

function Get-Lines([string]$path) {
    return @(((Read-Text $path) -replace "`r`n", "`n") -split "`n")
}

# value of a key in a file's YAML frontmatter (quotes removed), empty when absent
function Get-FrontValue([string]$path, [string]$key) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return "" }
    $lines = Get-Lines $path
    if ($lines[0] -cne "---") { return "" }
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -ceq "---") { return "" }
        if ($lines[$i].StartsWith("${key}:", [StringComparison]::Ordinal)) {
            return ($lines[$i].Substring($key.Length + 1) -replace "[`"']", "").Trim(" ", "`t")
        }
    }
    return ""
}

# the text under "## <role>" of a profile file, blank lines trimmed
function Get-ProfileSection([string]$prof, [string]$role) {
    $lines = Get-Lines (Get-ProfFile $prof)
    $out = @(); $in = $false
    foreach ($l in $lines) {
        if ($in -and $l.StartsWith("## ")) { break }
        if ($in) { $out += $l }
        if ($l -ceq "## $role") { $in = $true }
    }
    $s = 0; while ($s -lt $out.Count -and $out[$s] -match '^[ \t]*$') { $s++ }
    $e = $out.Count - 1; while ($e -ge $s -and $out[$e] -match '^[ \t]*$') { $e-- }
    if ($e -lt $s) { return "" }
    return ($out[$s..$e] -join "`n")
}

# names of the phase's files matching a regex, byte order
function Get-PhaseFiles([string]$phase, [string]$rx) {
    $d = Join-Path $Root ".gsd/phases/$phase"
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { return ,@() }
    [string[]]$n = @(Get-ChildItem -LiteralPath $d | ForEach-Object { $_.Name } | Where-Object { $_ -cmatch $rx })
    [Array]::Sort($n, [StringComparer]::Ordinal)
    return ,$n
}

# profiles for a claude-run: @{ list = names; error = reason or "" }
function Resolve-RunProfiles($conf, [string]$role, [string]$phase, [string]$plan) {
    $d = Get-ProfDefault $conf; $allowed = Get-ProfAllowed $conf
    $list = @()
    switch ($role) {
        "planner" { $list = $allowed; if ($d -ceq "auto") { $list = @("auto") } }
        "executor" { $p = Get-FrontValue (Join-Path $Root $plan) "profile"; if ($p -eq "") { $p = $d }; $list = @($p) }
        { @("verifier", "acceptance", "reviewer", "refactorer") -ccontains $_ } {
            foreach ($f in (Get-PhaseFiles $phase '-PLAN\.md$')) {
                $p = Get-FrontValue (Join-Path $Root ".gsd/phases/$phase/$f") "profile"; if ($p -eq "") { $p = $d }
                if ($list -cnotcontains $p) { $list += $p }
            }
            if ($list.Count -eq 0) { $list = @($d) }
        }
        default { $list = @($d) }
    }
    foreach ($p in $list) {
        if ($p -ceq "auto") { return @{ list = @(); error = "project profile not set (project.profile=auto): run /gsd-hyb profile first" } }
        if ($allowed -cnotcontains $p) { return @{ list = @(); error = "profile '$p' is not in project.profiles ($(Join-Commas $allowed))" } }
        if ((Get-ProfFile $p) -eq "") { return @{ list = @(); error = "profile file not found: .agents/gsd-hyb/profiles/$p.md" } }
    }
    return @{ list = @($list); error = "" }
}

# text appended to a claude-run prompt
function Get-ProfilePrompt($conf, [string]$role, $list) {
    $t = "`n`n## Profiles (gsd-hyb)`n`nThe GSD-HYB profile block of the agent file is already resolved: the sections below are the`n" +
         "profile rules for this task. On what counts as evidence or as done, they win over generic rules.`n" +
         "Write ``profile: <name>`` in the frontmatter of every ``.gsd/`` file you create.`n"
    if ($role -eq "planner") {
        $t += "`nAllowed profiles: $(Join-Commas (Get-ProfAllowed $conf)). Default for a plan without ``profile:``: $(Get-ProfDefault $conf). Give every plan exactly one`n" +
              "``profile:`` in its frontmatter; split work that needs two profiles into two plans.`n"
        if ((Get-ProfAllowed $conf) -ccontains "design") {
            if ((Get-C $conf "artist") -ceq "on") { $t += "Image agent: on. A plan that produces raster images gets ``agent: artist`` in its frontmatter.`n" }
            else { $t += "Image agent: off. Raster images are ``checkpoint:human-verify`` tasks for the user; never use ``agent: artist``.`n" }
        }
    }
    foreach ($p in $list) { $t += "`n### Profile ``$p``, section ``$role```n`n$(Get-ProfileSection $p $role)`n" }
    return $t
}

# check the profile frontmatter of a phase's plans and reports. Returns @{ lines; problems }
function Get-LintReport($conf, [string]$phase) {
    $d = Get-ProfDefault $conf; $allowed = Get-ProfAllowed $conf
    $legacy = -not $conf.Contains("project.profile")   # gsd-hyb 1.0 config: reports may predate profiles
    $probs = @(); $n = 0
    foreach ($f in (Get-PhaseFiles $phase '(-PLAN|-SUMMARY|^VERIFICATION)\.md$')) {
        $n++; $rel = ".gsd/phases/$phase/$f"
        $p = Get-FrontValue (Join-Path $Root $rel) "profile"
        if ($p -eq "") {
            if ($f -clike "*-PLAN.md") { if ($d -ceq "auto") { $probs += "${rel}: no profile: and project.profile is auto" } }
            elseif (-not $legacy) { $probs += "${rel}: does not declare the profile it applied (profile: in the frontmatter)" }
        }
        elseif ($allowed -cnotcontains $p) { $probs += "${rel}: profile '$p' is not in project.profiles ($(Join-Commas $allowed))" }
        elseif ((Get-ProfFile $p) -eq "") { $probs += "${rel}: profile file not found: .agents/gsd-hyb/profiles/$p.md" }
    }
    if ($probs.Count -eq 0) { return @{ lines = @("lint: ok ($n files)"); problems = 0 } }
    return @{ lines = @("lint: $($probs.Count) problem(s) in $n files") + @($probs | ForEach-Object { "  - $_" }); problems = $probs.Count }
}

function Invoke-LintArtifacts {
    $usage = "usage: lint-artifacts --phase <N>"
    $o = Get-Opts $Rest
    $extra = @($o.Keys | Where-Object { $_ -ne "_" -and $_ -ne "phase" })
    if ($o["_"].Count -gt 0 -or $extra.Count -gt 0 -or -not $o.ContainsKey("phase") -or $o["phase"] -is [bool]) { Fail $usage }
    $phase = [string]$o["phase"]
    if ($phase -notmatch '^[0-9]+(\.[0-9]+)?$') { Fail $usage }
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    if (-not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$phase") -PathType Container)) { Fail "phase directory not found: .gsd/phases/$phase" }
    Add-UsageSnapshot $phase "wave" | Out-Null
    $conf = Read-Conf $ConfPath
    foreach ($l in @(Invoke-CodeFormat $conf $phase)) { Write-Host $l }
    $g = Invoke-DepsGuard $conf $phase
    foreach ($l in $g.lines) { Write-Host $l }
    if (Test-ReusePhase $conf $phase) { foreach ($l in @(Invoke-IndexRun $phase)) { Write-Host $l } }
    foreach ($l in @(Sync-Checkpoints $phase)) { Write-Host $l }
    Update-Checkpoints $phase
    foreach ($l in @(Get-CpNote $phase)) { Write-Host $l }
    $r = Get-LintReport $conf $phase
    foreach ($l in $r.lines) { Write-Host $l }
    foreach ($l in @(Get-WaveNext $phase)) { Write-Host $l }
    if ($r.problems -gt 0 -or -not $g.ok) { exit 1 }
}

function Test-Conf($conf) {
    $err = @()
    foreach ($r in $Roles) {
        $e = Get-C $conf "$r.engine"; $m = Get-C $conf "$r.model"
        if ($e -eq "gemini") {
            if (@("flash", "pro", "inherit") -notcontains $m) { $err += "$r.model must be flash, pro or inherit for a gemini role (got '$m')" }
        } elseif ($e -eq "claude") {
            if ($m -notmatch '^claude-[a-z0-9.-]+$') { $err += "$r.model must be a claude model id like claude-opus-5-5 (got '$m')" }
            $f = Get-C $conf "$r.effort"
            if (@("low", "medium", "high", "xhigh", "max") -notcontains $f) { $err += "$r.effort must be low|medium|high|xhigh|max (got '$f')" }
        } else { $err += "$r.engine must be gemini or claude (got '$e')" }
    }
    if (@("subscription", "api", "subscription-then-api") -notcontains (Get-C $conf "claude.billing")) { $err += "claude.billing must be subscription|api|subscription-then-api" }
    if (@("subscription", "api", "subscription-then-credits") -notcontains (Get-C $conf "gemini.billing")) { $err += "gemini.billing must be subscription|api|subscription-then-credits" }
    $b = Get-C $conf "claude.max_budget_usd"
    if ($b -ne "" -and $b -notmatch '^[0-9]+(\.[0-9]+)?$') { $err += "claude.max_budget_usd must be empty or a number" }
    $b = Get-C $conf "report.phase_cost_usd"
    if ($b -ne "" -and $b -notmatch '^[0-9]+(\.[0-9]+)?$') { $err += "report.phase_cost_usd must be empty or a number" }
    $x = Get-C $conf "quality.level"
    if ($x -ne "" -and ($Levels + @("custom")) -cnotcontains $x) { $err += "quality.level must be economy|balanced|quality|custom (got '$x')" }
    $x = Get-C $conf "plan_check"; if ($x -ne "" -and @("on", "off") -cnotcontains $x) { $err += "plan_check must be on|off (got '$x')" }
    $x = Get-C $conf "acceptance"; if ($x -ne "" -and @("on", "off") -cnotcontains $x) { $err += "acceptance must be on|off (got '$x')" }
    $x = Get-C $conf "artist"; if ($x -ne "" -and @("on", "off") -cnotcontains $x) { $err += "artist must be on|off (got '$x')" }
    if ($x -ceq "on") { $m = Get-C $conf "artist.model"; if (@("flash", "pro", "inherit") -cnotcontains $m) { $err += "artist.model must be flash, pro or inherit (got '$m')" } }
    $x = Get-C $conf "artist.engine"; if ($x -ne "" -and $x -cne "gemini") { $err += "artist runs only on Gemini: generate_image exists only in native subagents" }
    $x = Get-C $conf "reviewer"
    if ($x -ne "" -and $x -cne "off" -and $x -cne "all") {
        foreach ($m in ($x -split ',')) { if ($m -cnotmatch $ProfileRx) { $err += "reviewer must be off, all or a list of profiles (got '$x')" } }
    }
    foreach ($r in $ExtraRoles) {
        $x = Get-C $conf $r; if ($x -eq "" -or $x -ceq "off") { continue }
        $m = Get-C $conf "$r.model"
        if ($m -notmatch '^claude-[a-z0-9.-]+$') { $err += "$r.model must be a claude model id like claude-sonnet-5-5 (got '$m')" }
        $x = Get-C $conf "$r.effort"
        if (@("low", "medium", "high", "xhigh", "max") -notcontains $x) { $err += "$r.effort must be low|medium|high|xhigh|max (got '$x')" }
    }
    $x = Get-C $conf "plan_check.retries"; if ($x -ne "" -and @("0", "1") -cnotcontains $x) { $err += "plan_check.retries must be 0 or 1 (got '$x')" }
    $x = Get-C $conf "refactor"; if ($x -ne "" -and @("off", "manual", "auto") -cnotcontains $x) { $err += "refactor must be off|manual|auto (got '$x')" }
    if ($x -ne "" -and $x -cne "off") {
        $e = Get-C $conf "refactorer.engine"; $m = Get-C $conf "refactorer.model"
        if ($e -ceq "gemini") {
            if (@("flash", "pro", "inherit") -cnotcontains $m) { $err += "refactorer.model must be flash, pro or inherit for a gemini role (got '$m')" }
        } elseif ($e -ceq "claude") {
            if ($m -cnotmatch '^claude-[a-z0-9.-]+$') { $err += "refactorer.model must be a claude model id like claude-sonnet-5-5 (got '$m')" }
            $x = Get-C $conf "refactorer.effort"; if (@("low", "medium", "high", "xhigh", "max") -cnotcontains $x) { $err += "refactorer.effort must be low|medium|high|xhigh|max (got '$x')" }
        } else { $err += "refactorer.engine must be gemini or claude (got '$e')" }
        $x = Get-C $conf "refactor.escalation"; if ($x -ne "" -and @("off", "ask", "auto") -cnotcontains $x) { $err += "refactor.escalation must be off|ask|auto (got '$x')" }
        if ($x -ne "" -and $x -cne "off") {
            $m = Get-C $conf "refactor.escalation.model"
            if ($m -cnotmatch '^claude-[a-z0-9.-]+$') { $err += "refactor.escalation.model must be a claude model id like claude-sonnet-5-5 (got '$m')" }
            $x = Get-C $conf "refactor.escalation.effort"; if (@("low", "medium", "high", "xhigh", "max") -cnotcontains $x) { $err += "refactor.escalation.effort must be low|medium|high|xhigh|max (got '$x')" }
        }
    }
    $x = Get-C $conf "deps.check"; if ($x -ne "" -and @("on", "off") -cnotcontains $x) { $err += "deps.check must be on|off (got '$x')" }
    $x = Get-C $conf "deps.auto"; if ($x -ne "" -and @("off", "dev") -cnotcontains $x) { $err += "deps.auto must be off|dev (got '$x')" }
    $x = Get-C $conf "deps.registry"; if ($x -ne "" -and @("on", "off") -cnotcontains $x) { $err += "deps.registry must be on|off (got '$x')" }
    $x = Get-C $conf "code.reuse"; if ($x -ne "" -and @("on", "off") -cnotcontains $x) { $err += "code.reuse must be on|off (got '$x')" }
    foreach ($m in @("lint", "typecheck", "test", "format")) {
        $x = Get-C $conf "code.$m"; if (@("on", "yes", "true") -ccontains $x) { $err += "code.$m must be auto, off or a command (got '$x')" }
    }
    foreach ($k in @("claude.permission.readonly", "claude.permission.code")) {
        if (@("acceptEdits", "auto", "bypassPermissions") -notcontains (Get-C $conf $k)) { $err += "$k must be acceptEdits|auto|bypassPermissions" }
    }
    $d = Get-ProfDefault $conf; $allowed = Get-ProfAllowed $conf
    if ($d -cne "auto" -and $d -cnotmatch $ProfileRx) { $err += "project.profile must be auto or a profile name (got '$d')" }
    foreach ($p in $allowed) {
        if ($p -cnotmatch $ProfileRx) { $err += "project.profiles: '$p' is not a valid profile name" }
        elseif ((Get-ProfFile $p) -eq "") { $err += "project.profiles: no profile '$p' (built-in: $(Get-BuiltinProfiles); a custom one goes in .agents/gsd-hyb/profiles/$p.md)" }
    }
    if ($d -cne "auto" -and $allowed -cnotcontains $d) { $err += "project.profile '$d' must be one of project.profiles ($(Join-Commas $allowed))" }
    return ,$err
}

function Get-ClaudeName([string]$model) {
    $parts = $model -replace '^claude-', '' -split '-'
    $name = (Get-Culture).TextInfo.ToTitleCase($parts[0])
    if ($parts.Count -gt 1) { $name += " " + (($parts[1..($parts.Count - 1)]) -join ".") }
    return "Claude $name"
}

# claude or gemini; the optional roles always run on Claude
function Get-RoleEngine($conf, [string]$role) { if ($ExtraRoles -ccontains $role) { return "claude" } return (Get-C $conf "$role.engine") }
# true for the six core roles, and for an optional role its key turns on
function Test-RoleEnabled($conf, [string]$role) {
    if ($role -ceq "acceptance") { return ((Get-C $conf "acceptance") -ceq "on") }
    if ($role -ceq "reviewer") { $v = Get-C $conf "reviewer"; return ($v -ne "" -and $v -cne "off") }
    if ($role -ceq "refactorer") { $v = Get-C $conf "refactor"; return ($v -ne "" -and $v -cne "off") }
    return $true
}
function Get-Label($conf, [string]$role) {
    $m = Get-C $conf "$role.model"
    if ((Get-RoleEngine $conf $role) -eq "claude") {
        $eff = Get-C $conf "$role.effort"
        return "$(Get-ClaudeName $m) ($((Get-Culture).TextInfo.ToTitleCase($eff)))"
    }
    $alias = Get-C $conf "gemini.alias.$m"
    if ($alias -eq "") { $alias = "Gemini" }
    return "$alias [$m]"
}

function Get-Table($conf) {
    $rows = @("| Role | Runs as | Model | Launch |", "|------|---------|-------|--------|")
    foreach ($r in ($Roles + $OptRoles + $ExtraRoles)) {
        if (-not (Test-RoleEnabled $conf $r)) { continue }
        $lab = Get-Label $conf $r
        if ((Get-RoleEngine $conf $r) -eq "claude") {
            $rows += "| $($Titles[$r]) | Claude via ``claude -p`` | $lab | ``claude-run --role $r`` |"
        } else {
            $rows += "| $($Titles[$r]) | native subagent ``$($Agents[$r])`` | $lab | ``invoke_subagent`` |"
        }
    }
    if ((Get-C $conf "artist") -ceq "on") {
        $am = Get-C $conf "artist.model"; $a = Get-C $conf "gemini.alias.$am"; if ($a -eq "") { $a = "Gemini" }
        $rows += "| Images | native subagent ``gsd-hyb-artist`` | $a [$am] | ``invoke_subagent`` |"
    }
    return ($rows -join "`n")
}

function Get-Vars($conf) {
    $v = @{}
    foreach ($k in $conf.Keys) { $v[$k] = [string]$conf[$k] }
    $v["TABLE"] = Get-Table $conf
    $v["PS"] = $PS; $v["SH"] = $SH
    return $v
}

# the OS display language as a tag like it-IT (GSD_HYB_LOCALE overrides it)
function Get-OsLanguage {
    $l = $env:GSD_HYB_LOCALE
    if (-not $l) { try { $l = (Get-UICulture).Name } catch { $l = "" } }
    if (-not $l) { $l = "en-US" }
    return $l
}

function Expand-Template([string]$text, $vars) {
    foreach ($k in $vars.Keys) { $text = $text.Replace("{{" + $k + "}}", [string]$vars[$k]) }
    if ($text.Contains("{{LANG}}")) { $text = $text.Replace("{{LANG}}", (Get-OsLanguage)) }
    if ($text -match '\{\{[A-Za-z0-9_.]+\}\}') { throw "unresolved placeholder $($Matches[0])" }
    return $text
}

function Get-Markers([string]$file, [string]$id) {
    if ($file -match '\.md$') { return @("<!-- gsd-hyb:begin $id -->", "<!-- gsd-hyb:end $id -->") }
    return @("# gsd-hyb:begin $id", "# gsd-hyb:end $id")
}

function Find-Line([System.Collections.Generic.List[string]]$lines, [string]$value, [int]$start) {
    for ($i = $start; $i -lt $lines.Count; $i++) { if ($lines[$i].TrimEnd() -eq $value) { return $i } }
    return -1
}

function Count-Line([System.Collections.Generic.List[string]]$lines, [string]$value) {
    $n = 0; foreach ($l in $lines) { if ($l.TrimEnd() -eq $value) { $n++ } }; return $n
}

# Insert, replace or remove one marker block. Returns the new text; throws on a missing anchor.
function Set-Block([string]$text, [string]$file, [string]$anchor, [string]$id, [string]$body) {
    $crlf = $text.Contains("`r`n")
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($text -replace "`r`n", "`n") -split "`n") { $lines.Add($l) }
    $mk = Get-Markers $file $id
    $b = Find-Line $lines $mk[0] 0
    $bodyLines = @()
    if ($body.Trim() -ne "") { $bodyLines = ($body.TrimEnd() -replace "`r`n", "`n") -split "`n" }
    $block = @($mk[0]) + $bodyLines + @($mk[1])
    if ($b -ge 0) {
        $e = Find-Line $lines $mk[1] $b
        if ($e -lt 0) { throw "$file has '$($mk[0])' without its end marker" }
        $lines.RemoveRange($b, $e - $b + 1)
        if ($bodyLines.Count -gt 0) { $lines.InsertRange($b, [string[]]$block) }
        elseif ($b -gt 0 -and $lines[$b - 1].Trim() -eq "") { $lines.RemoveAt($b - 1) }
    } elseif ($bodyLines.Count -gt 0) {
        if ($anchor -eq "@end") {
            while ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -eq "") { $lines.RemoveAt($lines.Count - 1) }
            if ($lines.Count -gt 0) { $lines.Add("") }
            $lines.AddRange([string[]]$block); $lines.Add("")
        } elseif ($anchor -eq "@frontmatter") {
            if ($lines.Count -eq 0 -or $lines[0].TrimEnd() -ne "---") { throw "$file has no YAML frontmatter" }
            $j = Find-Line $lines "---" 1
            if ($j -lt 0) { throw "$file frontmatter is not closed" }
            $lines.InsertRange($j + 1, [string[]](@("") + $block))
        } else {
            $n = Count-Line $lines $anchor
            if ($n -ne 1) { throw "anchor '$anchor' found $n times in $file (expected 1: GSD may have changed)" }
            $i = Find-Line $lines $anchor 0
            $lines.InsertRange($i + 1, [string[]](@("") + $block))
        }
    }
    $out = ($lines -join "`n")
    if ($crlf) { $out = $out -replace "`n", "`r`n" }
    return $out
}

function Set-Model([string]$text, [string]$file, [string]$alias) {
    $crlf = $text.Contains("`r`n")
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($text -replace "`r`n", "`n") -split "`n") { $lines.Add($l) }
    if ($lines[0].TrimEnd() -ne "---") { throw "$file has no YAML frontmatter" }
    $close = Find-Line $lines "---" 1
    if ($close -lt 0) { throw "$file frontmatter is not closed" }
    $found = $false
    for ($i = 1; $i -lt $close; $i++) {
        if ($lines[$i] -match '^model:') { $lines[$i] = "model: $alias"; $found = $true; break }
    }
    if (-not $found) { $lines.Insert($close, "model: $alias") }   # no model line = inherit; make it explicit
    $out = $lines -join "`n"
    if ($crlf) { $out = $out -replace "`n", "`r`n" }
    return $out
}

function Get-Manifest {
    $rows = @()
    foreach ($line in (Read-Text (Join-Path $RuntimeDir "patches.txt")) -split "`r?`n") {
        if ($line.Trim() -eq "" -or $line.TrimStart().StartsWith("#")) { continue }
        $f = $line.Split("|")
        $rows += ,$f
    }
    return $rows
}

function Get-Engine($conf, [string]$role) { if ($role -eq "") { return "" } return (Get-RoleEngine $conf $role) }

# Compute every change in memory. Returns @{ files = ordered path->newText; created = list; errors = list }
function Get-Plan($conf) {
    $vars = Get-Vars $conf
    $new = [ordered]@{}; $created = @(); $errors = @()
    foreach ($f in Get-Manifest) {
        $kind = $f[0]
        try {
            if ($kind -eq "block") {
                $file = $f[1]; $anchor = $f[2]; $id = $f[3]; $tpl = $f[4]; $role = $f[5]; $cargs = $f[6]
                $flags = ""; if ($f.Count -gt 7) { $flags = $f[7] }
                $path = Join-Path $Root $file
                if ($new.Contains($path)) { $text = $new[$path] }
                elseif (Test-Path $path) { $text = Read-Text $path }
                elseif ($flags -eq "optional") { continue }
                elseif ($flags -eq "create") { $text = ""; $created += $path }
                else { throw "missing file $file" }
                $tpl = $tpl.Replace("{engine}", (Get-Engine $conf $role))
                if ($flags.StartsWith("if:")) {
                    $cond = $flags.Substring(3); $ne = $cond.IndexOf("!=")
                    if ($ne -gt 0) {
                        $cv = Get-C $conf $cond.Substring(0, $ne)
                        $on = ($cv -ne "" -and $cv -cne $cond.Substring($ne + 2))
                    } else { $ce = $cond.IndexOf("="); $on = ((Get-C $conf $cond.Substring(0, $ce)) -ceq $cond.Substring($ce + 1)) }
                    if (-not $on) { $new[$path] = Set-Block $text $file $anchor $id ""; continue }
                }
                $rv = $vars.Clone()
                if ($role -ne "") {
                    $rv["ROLE"] = $role; $rv["AGENT"] = $Agents[$role]; $rv["TITLE"] = $Titles[$role]
                    $rv["LABEL"] = Get-Label $conf $role; $rv["ARGS"] = $cargs
                }
                $body = Expand-Template (Read-Text (Join-Path $RuntimeDir "blocks/$tpl")) $rv
                $new[$path] = Set-Block $text $file $anchor $id $body
            } elseif ($kind -eq "model") {
                $file = $f[1]; $role = $f[2]
                $path = Join-Path $Root $file
                if ($new.Contains($path)) { $text = $new[$path] }
                elseif (Test-Path -LiteralPath $path -PathType Leaf) { $text = Read-Text $path }
                else { throw "missing file" }
                $alias = Get-C $conf "$role.model"
                if ((Get-C $conf "$role.engine") -ne "gemini") { $alias = "flash" }  # guarded; cheapest if misrouted
                $new[$path] = Set-Model $text $file $alias
            } elseif ($kind -eq "file") {
                $target = $f[1]; $tpl = $f[2]; $cond = $f[3]
                $path = Join-Path $Root $target
                # one or more key=value / key!=value conditions joined by "," (all must hold), or always
                $ok = $true
                if ($cond -ne "always") {
                    foreach ($c in $cond.Split(",")) {
                        $ne = $c.IndexOf("!=")
                        if ($ne -gt 0) { $cv = Get-C $conf $c.Substring(0, $ne); if (-not ($cv -ne "" -and $cv -cne $c.Substring($ne + 2))) { $ok = $false } }
                        else { $eq = $c.IndexOf("="); if ((Get-C $conf $c.Substring(0, $eq)) -ne $c.Substring($eq + 1)) { $ok = $false } }
                    }
                }
                if ($ok) {
                    if (-not (Test-Path $path)) { $created += $path }
                    $new[$path] = Expand-Template (Read-Text (Join-Path $RuntimeDir "blocks/$tpl")) $vars
                } elseif (Test-Path $path) {
                    $new[$path] = $null   # delete
                }
            }
        } catch {
            # same labels as the bash edition: block|file|anchor, model|file, file|target
            $label = "$($f[0])|$($f[1])"; if ($kind -eq "block") { $label += "|$($f[2])" }
            $errors += "${label}: $($_.Exception.Message)"
        }
    }
    return @{ files = $new; created = $created; errors = $errors }
}

function Get-Timestamp { return (Get-Date).ToString("yyyyMMdd-HHmmss") }

function Get-RelPath([string]$path) {
    $full = [IO.Path]::GetFullPath($path); $base = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    if ($full.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { return $full.Substring($base.Length + 1) -replace '\\', '/' }
    return $full
}

function Assert-Gsd {
    $missing = @(".gsd", "PROJECT_RULES.md", ".agents/agents", ".agent/workflows") | Where-Object { -not (Test-Path (Join-Path $Root $_)) }
    if ($missing) { Fail "GSD is not installed here (missing: $($missing -join ', ')). Run: install" }
}

# ------------------------------------------------------------------ anchors

# GSD files touched by block and model patches, once each, in manifest order
function Get-ManifestFiles {
    $seen = @{}; $files = @()
    foreach ($f in Get-Manifest) {
        if (($f[0] -eq "block" -or $f[0] -eq "model") -and -not $seen.ContainsKey($f[1])) { $seen[$f[1]] = $true; $files += $f[1] }
    }
    return $files
}

# Check every anchor of patches.txt in a GSD tree. Returns @{ checks = N; problems = list }
function Test-Anchors([string]$dir) {
    $checks = 0; $problems = @()
    foreach ($f in Get-Manifest) {
        $kind = $f[0]
        if ($kind -ne "block" -and $kind -ne "model") { continue }
        $file = $f[1]; $path = Join-Path $dir $file
        $anchor = "@frontmatter"; $flags = ""
        if ($kind -eq "block") { $anchor = $f[2]; if ($f.Count -gt 7) { $flags = $f[7] } }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            if ($flags -eq "optional" -or $flags -eq "create") { continue }
            $checks++; $problems += "${file}: missing file"; continue
        }
        $checks++
        if ($anchor -eq "@end") { continue }
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($l in ((Read-Text $path) -replace "`r`n", "`n") -split "`n") { $lines.Add($l) }
        if ($anchor -eq "@frontmatter") {
            if ($lines[0].TrimEnd() -ne "---") { $problems += "${file}: no YAML frontmatter" }
            elseif ((Find-Line $lines "---" 1) -lt 0) { $problems += "${file}: frontmatter is not closed" }
        } else {
            $n = Count-Line $lines $anchor
            if ($n -ne 1) { $problems += "${file}: anchor '$anchor' found $n times (expected 1)" }
        }
    }
    return @{ checks = $checks; problems = $problems }
}

function Write-AnchorReport([string]$label, $r) {
    if ($r.problems.Count -eq 0) { Write-Host "${label}: ok ($($r.checks) checks)"; return }
    Write-Host "${label}: $($r.problems.Count) problem(s) in $($r.checks) checks"
    foreach ($p in $r.problems) { Write-Host "  - $p" }
}

function Invoke-CheckAnchors {
    $usage = "usage: check-anchors [--dir <path>]"
    $o = Get-Opts $Rest
    $extra = @($o.Keys | Where-Object { $_ -ne "_" -and $_ -ne "dir" })
    if ($o["_"].Count -gt 0 -or $extra.Count -gt 0 -or ($o.ContainsKey("dir") -and $o["dir"] -is [bool])) { Fail $usage }
    $dir = $Root; if ($o.ContainsKey("dir")) { $dir = [string]$o["dir"] }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Fail "directory not found: $dir" }
    $r = Test-Anchors (Resolve-Path -LiteralPath $dir).Path
    Write-AnchorReport "anchors" $r
    if ($r.problems.Count -gt 0) { exit 1 }
}

# ------------------------------------------------------------------ commands

function Invoke-Detect {
    $o = Get-Opts $Rest
    Write-Host "project.root: $Root"
    Write-Host "os.language: $(Get-OsLanguage) (write to the user in this language until they write a real word in another one)"
    $gsdMissing = @(".gsd", "PROJECT_RULES.md", ".agents/agents", ".agent/workflows") | Where-Object { -not (Test-Path (Join-Path $Root $_)) }
    if ($gsdMissing) { Write-Host "gsd.installed: no (missing: $($gsdMissing -join ', '))" } else { Write-Host "gsd.installed: yes" }
    $vf = Join-Path $HybDir "gsd-version"
    $rv = Join-Path $Root "VERSION"
    if (Test-Path $vf) { Write-Host "gsd.version: $((Read-Text $vf).Trim())" }
    elseif ((Test-Path $rv) -and (Test-Path (Join-Path $Root ".agent/workflows"))) { Write-Host "gsd.version: $(((Read-Text $rv) -split "`n")[0].Trim()) (from VERSION)" }
    else { Write-Host "gsd.version: unknown" }
    if ($o.ContainsKey("remote")) {
        $uv = ""
        try { $uv = ([string](Invoke-WebRequest -UseBasicParsing "$UpstreamRaw/VERSION").Content).Trim() } catch { }
        if ($uv -eq "") { $uv = "unreachable" }
        Write-Host "gsd.upstream_version: $uv"
        if ($uv -eq "unreachable") { Write-Host "gsd.upstream_anchors: unreachable" }
        else {
            # download only the GSD files patches.txt touches, then check the anchors gsd-hyb needs
            $tmp = Join-Path ([IO.Path]::GetTempPath()) ("gsd-hyb-anchors-" + [guid]::NewGuid().ToString("N"))
            try {
                foreach ($file in Get-ManifestFiles) {
                    $dst = Join-Path $tmp $file
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                    try { Invoke-WebRequest -UseBasicParsing "$UpstreamRaw/$file" -OutFile $dst }
                    catch { if (Test-Path -LiteralPath $dst) { Remove-Item -Force -LiteralPath $dst } }
                }
                Write-AnchorReport "gsd.upstream_anchors" (Test-Anchors $tmp)
            } finally { Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue }
        }
    }
    $isGit = $false; try { git -C $Root rev-parse --is-inside-work-tree 2>$null | Out-Null; $isGit = ($LASTEXITCODE -eq 0) } catch { }
    Write-Host "git.repo: $(if ($isGit) { 'yes' } else { 'no' })"
    $claude = Get-Command claude -ErrorAction SilentlyContinue
    if ($claude) {
        Write-Host "claude.cli: $((& claude --version) 2>$null)"
        try {
            $st = (& claude auth status 2>$null | Out-String) | ConvertFrom-Json
            Write-Host "claude.logged_in: $($st.loggedIn)"
            Write-Host "claude.auth_method: $($st.authMethod)"
            $plan = $null; if ($st.PSObject.Properties.Name -contains "subscriptionType") { $plan = $st.subscriptionType }
            Write-Host "claude.plan: $(if ($plan) { $plan } else { 'none' })"
        } catch { Write-Host "claude.logged_in: unknown" }
    } else { Write-Host "claude.cli: missing" }
    foreach ($k in @("ANTHROPIC_API_KEY", "GSD_HYB_ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GSD_HYB_GEMINI_API_KEY")) {
        $set = [bool][Environment]::GetEnvironmentVariable($k)
        Write-Host "env.${k}: $(if ($set) { 'set' } else { 'unset' })"
    }
    $agy = Get-Command agy -ErrorAction SilentlyContinue
    if ($agy) {
        Write-Host "agy.cli: present"
        try {
            $u = (& agy usage --output-format json 2>$null | Out-String) | ConvertFrom-Json
            foreach ($g in $u.command.data.groups) { foreach ($b in $g.buckets) {
                if ($null -ne $b.remaining_fraction) { Write-Host (Format-Inv "quota.{0}: {1:0.0}% remaining" $b.id ($b.remaining_fraction * 100)) } } }
        } catch { Write-Host "quota: unavailable" }
    } else { Write-Host "agy.cli: missing (quota check unavailable)" }
    if (Test-Path $ConfPath) {
        $conf = Read-Conf $ConfPath
        Write-Host "hyb.config: present (preset $(Get-C $conf 'preset'))"
        Write-Host "hyb.profile: $(Get-ProfDefault $conf) (allowed: $(Join-Commas (Get-ProfAllowed $conf)))"
        $plan = Get-Plan $conf
        $pending = 0
        foreach ($p in $plan.files.Keys) {
            $cur = $null; if (Test-Path $p) { $cur = Read-Text $p }
            if ($cur -ne $plan.files[$p]) { $pending++ }
        }
        Write-Host "hyb.applied: $(if ($pending -eq 0 -and $plan.errors.Count -eq 0) { 'yes' } else { "no ($pending file(s) differ from the config)" })"
    } else { Write-Host "hyb.config: absent" }
}

# remove a folder, trying again for a few seconds: on Windows another program (the IDE, an antivirus)
# can hold a file of a fresh clone open. Returns $false when something is left.
function Remove-Tree([string]$path) {
    for ($i = 1; $i -le 5; $i++) {
        if (Test-Path -LiteralPath $path) { try { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop } catch { } }
        if (-not (Test-Path -LiteralPath $path)) { return $true }
        if ($i -lt 5) { Start-Sleep -Seconds 1 }
    }
    return $false
}

function Invoke-Install {
    $o = Get-Opts $Rest
    $mode = "fresh"; if ($o.ContainsKey("mode")) { $mode = $o["mode"] }
    if (@("fresh", "missing", "overwrite") -notcontains $mode) { Fail "--mode must be fresh, missing or overwrite" }
    $dirs = @(".agent", ".agents", ".gemini", ".gsd", "adapters", "docs", "scripts")
    $files = @("PROJECT_RULES.md", "GSD-STYLE.md", "model_capabilities.yaml")
    $existing = @($dirs + $files | Where-Object { Test-Path (Join-Path $Root $_) })
    if ($mode -eq "fresh" -and $existing.Count -gt 0) { Fail "already present: $($existing -join ', '). Use --mode missing or --mode overwrite." }
    $ts = Get-Date -Format "yyyyMMdd-HHmmss"
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    # the folder ignores itself: "git add -A" before the first apply must not pick up the clone or the backups
    Write-Text (Join-Path $StateDir ".gitignore") "*`n"
    $tmp = Join-Path $StateDir "upstream-tmp"
    if (-not (Remove-Tree $tmp)) { $tmp = "$tmp-$ts" }
    git clone --depth 1 --quiet $Upstream $tmp
    if ($LASTEXITCODE -ne 0) { Fail "git clone failed" }
    $copied = 0; $saved = 0
    $ibk = Join-Path $StateDir "install-backup-$ts"
    if ($mode -eq "overwrite") {
        # gsd-hyb backups describe the old GSD files: retire them so restore cannot bring old files back
        $bk = Join-Path $StateDir "backups"
        if (Test-Path $bk) { Move-Item $bk (Join-Path $StateDir "backups-before-install-$ts") }
    }
    foreach ($item in $dirs + $files) {
        $src = Join-Path $tmp $item
        if (-not (Test-Path $src)) { continue }
        if (Test-Path $src -PathType Container) {
            foreach ($f in Get-ChildItem -Recurse -File -Force $src) {
                $rel = $f.FullName.Substring($tmp.Length + 1)
                $dst = Join-Path $Root $rel
                if (Test-Path $dst) {
                    # project state in .gsd/ is never overwritten
                    if ($mode -eq "missing" -or $item -eq ".gsd") { continue }
                    $bdst = Join-Path $ibk $rel
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $bdst) | Out-Null
                    Copy-Item -Force $dst $bdst; $saved++
                }
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                Copy-Item -Force $f.FullName $dst; $copied++
            }
        } else {
            $dst = Join-Path $Root $item
            if (Test-Path $dst) {
                if ($mode -eq "missing") { continue }
                New-Item -ItemType Directory -Force -Path $ibk | Out-Null
                Copy-Item -Force $dst (Join-Path $ibk $item); $saved++
            }
            Copy-Item -Force $src $dst; $copied++
        }
    }
    $ver = (Read-Text (Join-Path $tmp "VERSION")).Trim()
    Write-Text (Join-Path $HybDir "gsd-version") "$ver`n"
    if (-not (Remove-Tree $tmp)) { Write-Host "WARNING: could not remove .gsd-hyb/$(Split-Path -Leaf $tmp) (another program holds a file in it): git ignores it, delete it later" }
    Write-Host "GSD $ver installed ($mode): $copied file(s) copied."
    if ($saved -gt 0) { Write-Host "previous versions of $saved overwritten file(s) saved in .gsd-hyb/install-backup-$ts/" }
    if ($mode -ne "fresh") { Write-Host "existing .gsd/ files were kept. Run apply to re-patch the new GSD files." }
}

$Levels = @("economy", "balanced", "quality")
# config text helpers: replace a key's line or append it; parse the text into an ordered map
function Set-ConfText([string]$text, [string]$k, [string]$v) {
    $pattern = "(?m)^" + [regex]::Escape($k) + "=.*$"
    if ($text -match $pattern) { return [regex]::Replace($text, $pattern, ("$k=$v" -replace '\$', '$$$$')) }
    return $text.TrimEnd() + "`n$k=$v`n"
}
function ConvertFrom-ConfText([string]$text) {
    $c = [ordered]@{}
    foreach ($line in $text -split "`r?`n") {
        $l = $line.Trim(); if ($l -eq "" -or $l.StartsWith("#")) { continue }
        $eq = $l.IndexOf("="); if ($eq -gt 0) { $c[$l.Substring(0, $eq).Trim()] = $l.Substring($eq + 1).Trim() }
    }
    return $c
}
# lines of runtime/levels/<level>.conf as @{ e = engine or *; k; v }
function Get-LevelLines([string]$lv) {
    $out = @()
    foreach ($line in (Read-Text (Join-Path $RuntimeDir "levels/$lv.conf")) -split "`r?`n") {
        if ($line -match '^[ \t]*#' -or $line.IndexOf("=") -lt 0) { continue }
        $e = "*"; $l = $line
        $mm = [regex]::Match($l, '^(claude|gemini):'); if ($mm.Success) { $e = $mm.Groups[1].Value; $l = $l.Substring($mm.Length) }
        $eq = $l.IndexOf("="); $out += ,@{ e = $e; k = $l.Substring(0, $eq); v = $l.Substring($eq + 1) }
    }
    return ,$out
}
# write a level's values into config text, except the kept keys
function Set-LevelText([string]$text, [string]$lv, [string[]]$keep) {
    # a config from before refactor gets the refactorer on gemini, so the level gives it a model
    if ((Get-C (ConvertFrom-ConfText $text) "refactorer.engine") -eq "" -and @((Get-LevelLines $lv) | Where-Object { $_.k -ceq "refactor" }).Count -gt 0) {
        $text = Set-ConfText $text "refactorer.engine" "gemini"
    }
    foreach ($x in (Get-LevelLines $lv)) {
        if ($keep -ccontains $x.k) { continue }
        if ($x.e -ne "*") {
            $role = $x.k.Split(".")[0]
            if ((Get-C (ConvertFrom-ConfText $text) "$role.engine") -cne $x.e) { continue }
        }
        $text = Set-ConfText $text $x.k $x.v
    }
    return (Set-ConfText $text "quality.level" $lv)
}

function Invoke-InitConfig {
    $o = Get-Opts $Rest
    $preset = "C"; if ($o.ContainsKey("preset")) { $preset = $o["preset"].ToUpper() }
    $level = Get-OptValue $o "level"; if ($level -eq "") { $level = "balanced" }
    $src = Join-Path $RuntimeDir "presets/$preset.conf"
    if (-not (Test-Path $src)) { Fail "unknown preset $preset (A, B or C)" }
    if (($Levels + @("custom")) -cnotcontains $level) { Fail "unknown level $level (economy, balanced, quality or custom)" }
    if ((Test-Path $ConfPath) -and -not $o.ContainsKey("force")) { Fail ".agents/gsd-hyb/config exists. Use --force to replace it." }
    $text = Read-Text $src
    if ($level -cne "custom") { $text = Set-LevelText $text $level @() }
    Write-Text $ConfPath $text
    Write-Host "config written from preset $preset, quality level $level -> .agents/gsd-hyb/config"
}

function Invoke-Set {
    if (-not (Test-Path $ConfPath)) { Fail "no config yet: run init-config first" }
    $text = Read-Text $ConfPath
    $keys = @(); $lv = ""; $note = ""
    foreach ($pair in $Rest) {
        $eq = $pair.IndexOf("=")
        if ($eq -lt 1) { Fail "expected key=value, got '$pair'" }
        $k = $pair.Substring(0, $eq).Trim(); $v = $pair.Substring($eq + 1).Trim()
        $text = Set-ConfText $text $k $v
        if ($k -ceq "quality.level") { $lv = $v } else { $keys += $k }
    }
    # quality level: a new level writes its values (except keys given in this call); a hand-set
    # value of the current level makes it custom; a new engine takes the level's model for it
    $cur = Get-C (ConvertFrom-ConfText $text) "quality.level"
    if ($lv -ne "") {
        if (($Levels + @("custom")) -cnotcontains $lv) { Fail "quality.level must be economy, balanced, quality or custom (got '$lv')" }
        if ($lv -cne "custom") { $text = Set-LevelText $text $lv $keys }
    } elseif ($Levels -ccontains $cur) {
        $lk = @((Get-LevelLines $cur) | ForEach-Object { $_.k })
        foreach ($k in $keys) {
            if ($k.EndsWith(".engine")) { continue }
            if ($lk -ccontains $k) { $text = Set-ConfText $text "quality.level" "custom"; $note = "quality.level is now custom ($k set by hand)"; break }
        }
        if ($note -eq "" -and @($keys | Where-Object { $_.Contains(".engine") }).Count -gt 0) { $text = Set-LevelText $text $cur $keys }
    }
    $err = Test-Conf (ConvertFrom-ConfText $text)
    if ($err.Count -gt 0) { Fail ("invalid config, nothing changed:`n  " + ($err -join "`n  ")) }
    Write-Text $ConfPath $text
    Write-Host "config updated."
    if ($note -ne "") { Write-Host $note }
}

function Copy-Runtime {
    $dst = [IO.Path]::GetFullPath($HybDir).TrimEnd('\', '/')
    $src = [IO.Path]::GetFullPath($RuntimeDir).TrimEnd('\', '/')
    if ($dst -ieq $src) { return }
    foreach ($item in @("gsd-hyb.ps1", "gsd-hyb.sh", "patches.txt", "blocks", "prompts", "presets", "levels", "tools")) {
        $s = Join-Path $src $item
        if (-not (Test-Path $s)) { continue }
        if (Test-Path $s -PathType Container) {
            $d = Join-Path $dst $item
            if (Test-Path $d) { Remove-Item -Recurse -Force $d }
            Copy-Item -Recurse -Force $s $d
        } else { New-Item -ItemType Directory -Force -Path $dst | Out-Null; Copy-Item -Force $s (Join-Path $dst $item) }
    }
    # profiles: refresh the built-in files, keep the user's own profiles in the same folder
    $sp = Join-Path $src "profiles"
    if (Test-Path $sp -PathType Container) {
        $dp = Join-Path $dst "profiles"
        New-Item -ItemType Directory -Force -Path $dp | Out-Null
        foreach ($f in Get-ChildItem -File $sp -Filter "*.md") { Copy-Item -Force $f.FullName (Join-Path $dp $f.Name) }
    }
}

# Paths of a plan in report order (same as the bash edition): written files sorted by relative
# path (ordinal), then files to delete in manifest order.
function Get-PlanOrder($plan) {
    $written = @(); $deleted = @()
    foreach ($p in $plan.files.Keys) { if ($null -eq $plan.files[$p]) { $deleted += $p } else { $written += $p } }
    $byRel = @{}; foreach ($p in $written) { $byRel[(Get-RelPath $p)] = $p }
    [string[]]$rels = @($byRel.Keys)
    [Array]::Sort($rels, [StringComparer]::Ordinal)
    $ordered = @(); foreach ($r in $rels) { $ordered += $byRel[$r] }
    return ,@($ordered + $deleted)
}

function Test-Applied($conf) {
    $plan = Get-Plan $conf
    $problems = @($plan.errors)
    foreach ($p in (Get-PlanOrder $plan)) {
        $want = $plan.files[$p]
        if ($null -eq $want) { if (Test-Path $p) { $problems += "should not exist: $(Get-RelPath $p)" }; continue }
        if (-not (Test-Path $p)) { $problems += "missing: $(Get-RelPath $p)"; continue }
        if ((Read-Text $p) -ne $want) { $problems += "not up to date: $(Get-RelPath $p)" }
    }
    return ,$problems
}

function Invoke-Validators {
    $out = @()
    foreach ($v in @("scripts/validate-agents.ps1", "scripts/validate-workflows.ps1")) {
        $p = Join-Path $Root $v
        if (-not (Test-Path $p)) { continue }
        $res = & powershell -NoProfile -ExecutionPolicy Bypass -File $p 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { $out += "$v failed:`n$res" }
    }
    return ,$out
}

# the files the setup writes (GSD and gsd-hyb, no project state). With --commit, commit only those;
# without it, one line while some are uncommitted.
$SetupPaths = @(".agent", ".agents", ".gemini", "PROJECT_RULES.md", "GSD-STYLE.md", "model_capabilities.yaml", ".gitignore")
function Invoke-SetupCommit {
    if (@(Get-GitLines $Root @("rev-parse", "--is-inside-work-tree")) -notcontains "true") { return }
    if ((Get-Opts $Rest).ContainsKey("commit")) {
        $c = Save-GsdArtifacts $SetupPaths "chore: gsd-hyb setup"; if ($c -eq "") { $c = "nothing to commit" }
        Write-Host "setup: $c"; return
    }
    $n = @(Get-GitLines $Root (@("status", "--porcelain", "--") + $SetupPaths)).Count
    if ($n -gt 0) { Write-Host "setup: not committed yet ($n path(s)): run apply --commit, which commits only the setup files" }
}

function Invoke-Apply {
    Assert-Gsd
    if (-not (Test-Path $ConfPath)) { Fail "no config: run init-config --preset C first" }
    $conf = Read-Conf $ConfPath
    $err = Test-Conf $conf
    if ($err.Count -gt 0) { Fail ("invalid config:`n  " + ($err -join "`n  ")) }
    $plan = Get-Plan $conf
    if ($plan.errors.Count -gt 0) { Fail ("nothing was changed, these patches cannot be applied:`n  " + ($plan.errors -join "`n  ")) }
    Copy-Runtime   # only once the patches are known to apply: a refused apply writes nothing

    $changed = @()
    foreach ($p in (Get-PlanOrder $plan)) {
        $want = $plan.files[$p]
        $exists = Test-Path $p
        if ($exists -and $null -ne $want -and (Read-Text $p) -eq $want) { continue }
        if (-not $exists -and $null -eq $want) { continue }
        $changed += $p
    }
    if ($changed.Count -eq 0) {
        Write-Host "gsd-hyb: already applied, nothing to change (preset $(Get-C $conf 'preset'))."
        Write-Host ""; Write-Host (Get-Table $conf); Invoke-SetupCommit; return
    }

    $id = Get-Timestamp
    $bdir = Join-Path $StateDir "backups/$id"
    New-Item -ItemType Directory -Force -Path $bdir | Out-Null
    $createdRel = @()
    foreach ($p in $changed) {
        $rel = Get-RelPath $p
        if (Test-Path $p) { $bp = Join-Path $bdir $rel; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $bp) | Out-Null; Copy-Item -Force $p $bp }
        else { $createdRel += $rel }
    }
    $createdText = ""; if ($createdRel.Count -gt 0) { $createdText = ($createdRel -join "`n") + "`n" }
    Write-Text (Join-Path $bdir "created.txt") $createdText

    foreach ($p in $changed) {
        if ($null -eq $plan.files[$p]) { Remove-Item -Force $p } else { Write-Text $p $plan.files[$p] }
    }

    $problems = Test-Applied $conf
    $problems += Invoke-Validators
    if ($problems.Count -gt 0) {
        Restore-Backup $id
        Fail ("verification failed, the backup was restored:`n  " + ($problems -join "`n  "))
    }
    Write-Host "gsd-hyb applied (preset $(Get-C $conf 'preset')): $($changed.Count) file(s) changed, backup $id."
    foreach ($p in $changed) { Write-Host "  - $(Get-RelPath $p)" }
    Write-Host ""
    Write-Host (Get-Table $conf)
    Invoke-SetupCommit
}

function Restore-Backup([string]$id) {
    $bdir = Join-Path $StateDir "backups/$id"
    if (-not (Test-Path $bdir)) { Fail "backup $id not found" }
    foreach ($f in Get-ChildItem -Recurse -File $bdir) {
        if ($f.Name -eq "created.txt" -and $f.DirectoryName -eq (Get-Item $bdir).FullName) { continue }
        $rel = $f.FullName.Substring((Get-Item $bdir).FullName.Length + 1)
        $dst = Join-Path $Root $rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
        Copy-Item -Force $f.FullName $dst
    }
    $cl = Join-Path $bdir "created.txt"
    if (Test-Path $cl) { foreach ($rel in (Read-Text $cl) -split "`r?`n") { if ($rel.Trim() -ne "") { $p = Join-Path $Root $rel; if (Test-Path $p) { Remove-Item -Force $p } } } }
    Rename-Item $bdir "$id.restored"
}

# restore            undo the most recent apply that is still active
# restore --all      undo every apply, newest first: GSD files return to their pre-gsd-hyb state
# restore --id <id>  undo one specific apply
function Invoke-Restore {
    $o = Get-Opts $Rest
    $base = Join-Path $StateDir "backups"
    $active = @()
    if (Test-Path $base) { $active = @(Get-ChildItem -Directory $base | Where-Object { $_.Name -notlike "*.restored" } | Sort-Object Name -Descending | ForEach-Object { $_.Name }) }
    if ($active.Count -eq 0) { Fail "no active backups to restore" }
    $ids = @($active[0])
    if ($o.ContainsKey("all")) { $ids = $active }
    elseif ($o.ContainsKey("id")) { $ids = @($o["id"]) }
    foreach ($id in $ids) { Restore-Backup $id; Write-Host "restored backup $id." }
    if ($o.ContainsKey("all")) { Write-Host "GSD files are back to their state before the first gsd-hyb apply (config kept in .agents/gsd-hyb/)." }
}

function Invoke-Verify {
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    $problems = Test-Applied (Read-Conf $ConfPath)
    if ($problems.Count -gt 0) { Write-Host ("NOT APPLIED:`n  " + ($problems -join "`n  ")); exit 1 }
    Write-Host "gsd-hyb: all patches in place."
}

function Invoke-Status {
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    $conf = Read-Conf $ConfPath
    Write-Host "preset: $(Get-C $conf 'preset')   claude.billing: $(Get-C $conf 'claude.billing')   gemini.billing: $(Get-C $conf 'gemini.billing')"
    Write-Host "recommended chat model: $(Get-C $conf 'chat.recommended')"
    Write-Host "quality level: $(Get-C $conf 'quality.level')   plan_check: $(Get-C $conf 'plan_check') (retries: $(Get-C $conf 'plan_check.retries'))"
    Write-Host "profiles: $(Join-Commas (Get-ProfAllowed $conf))   default: $(Get-ProfDefault $conf)"
    Write-Host (Get-Table $conf)
}

# ------------------------------------------------------------------ worktrees

function Get-Worktrees {
    # git writes to stderr outside a repository: with "Stop" that would end the script
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try { $out = git -C $Root worktree list --porcelain 2>$null } finally { $ErrorActionPreference = $prev }
    if ($LASTEXITCODE -ne 0) { return @() }
    $list = @(); $cur = $null
    foreach ($line in @($out) + @("")) {
        if ($line -eq "") { if ($cur) { $list += $cur }; $cur = $null; continue }
        if ($line.StartsWith("worktree ")) { $cur = @{ path = $line.Substring(9); branch = ""; head = "" } }
        elseif ($line.StartsWith("branch ")) { $cur.branch = $line.Substring(7) -replace '^refs/heads/', '' }
        elseif ($line.StartsWith("HEAD ")) { $cur.head = $line.Substring(5) }
    }
    $agRoot = [IO.Path]::GetFullPath((Join-Path $HOME ".gemini/antigravity/worktrees")).TrimEnd('\', '/')
    $main = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    return @($list | Where-Object {
        $p = [IO.Path]::GetFullPath($_.path).TrimEnd('\', '/')
        ($p -ne $main) -and $p.StartsWith($agRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
    })
}

function Test-SameFile([string]$a, [string]$b) {
    if (-not (Test-Path $a) -or -not (Test-Path $b)) { return $false }
    if ((Get-Item $a).Length -ne (Get-Item $b).Length) { return $false }
    return ((Get-FileHash $a).Hash -eq (Get-FileHash $b).Hash)
}

# Caches that tools rebuild on their own (Python bytecode, test and linter caches, node_modules,
# OS files). They differ between worktree and project by nature and are never worth keeping.
$CacheRx = '(^|/)(__pycache__|\.pytest_cache|\.mypy_cache|\.ruff_cache|\.tox|node_modules)/|\.py[co]$|(^|/)(\.DS_Store|Thumbs\.db)$'

# Files the subagent changed in its worktree, relative to the worktree's own HEAD:
# tracked files modified or deleted, plus untracked files (not ignored), without caches. Paths use '/'.
function Get-WtChanged($wt) {
    $list = @()
    $list += Get-GitLines $wt.path @("diff", "--name-only", "HEAD")
    $list += Get-GitLines $wt.path @("ls-files", "--others", "--exclude-standard")
    return @($list | Where-Object { $_ -cnotmatch $CacheRx } | Sort-Object -Unique)
}

# .gsd/ files git ignores (GSD's .gitignore ignores STATE.md, ROADMAP.md, ...). Antigravity copies
# them into each worktree, so only their timestamps tell a subagent's rewrite from a stale copy.
function Get-WtIgnoredGsd($wt) {
    return @(Get-GitLines $wt.path @("ls-files", "--others", "--ignored", "--exclude-standard", "--", ".gsd") | Sort-Object -Unique)
}

# A worktree file is a stale copy when Antigravity copied it in at worktree creation (written within
# 20 s of the worktree's .git file) and the project's copy has changed since (is newer).
# Subagent edits come later, so they are never treated as stale.
function Test-StaleCopy($wt, [string]$wtFile, [string]$projFile) {
    if (-not (Test-Path $wtFile -PathType Leaf) -or -not (Test-Path $projFile -PathType Leaf)) { return $false }
    $marker = Join-Path $wt.path ".git"
    if (-not (Test-Path $marker)) { return $false }
    $created = (Get-Item -Force $marker).LastWriteTimeUtc
    $t = (Get-Item $wtFile).LastWriteTimeUtc
    return ($t -le $created.AddSeconds(20)) -and ((Get-Item $projFile).LastWriteTimeUtc -gt $t)
}

# True when the worktree file is identical to the version committed in the project's HEAD
# (so it is already safe in history, e.g. an older VERIFICATION.md that a later run replaced).
function Test-InHead([string]$rel, [string]$wtFile) {
    if (-not (Test-Path $wtFile -PathType Leaf)) { return $false }
    $head = @(Get-GitLines $Root @("rev-parse", "--verify", "--quiet", "HEAD:$rel"))
    if ($head.Count -eq 0) { return $false }
    $mine = @(Get-GitLines $Root @("hash-object", "--path=$rel", $wtFile))
    return ($mine.Count -gt 0) -and ($mine[0] -eq $head[0])
}

# True when dropping the worktree's .gsd/ file loses nothing: sync already saved this exact version
# in .gsd-hyb/sync-backup/, or gsd-hyb's scripts wrote it (generated_by: gsd-hyb ...) and the
# project's copy is newer (a later run rewrote it, e.g. the precheck of /refactor after the verifier's)
function Test-Superseded([string]$rel, [string]$wtFile, [string]$projFile) {
    if (-not $rel.StartsWith(".gsd/", [StringComparison]::Ordinal)) { return $false }
    if (-not (Test-Path -LiteralPath $wtFile -PathType Leaf)) { return $false }
    $bk = Join-Path $StateDir "sync-backup"
    if (Test-Path -LiteralPath $bk -PathType Container) {
        foreach ($d in @(Get-ChildItem -LiteralPath $bk -Directory)) {
            $k = Join-Path $d.FullName $rel
            if ((Test-Path -LiteralPath $k -PathType Leaf) -and (Test-SameFile $k $wtFile)) { return $true }
        }
    }
    if (-not (Test-Path -LiteralPath $projFile -PathType Leaf)) { return $false }
    if ((Get-Item -LiteralPath $projFile).LastWriteTimeUtc -le (Get-Item -LiteralPath $wtFile).LastWriteTimeUtc) { return $false }
    return (Get-FrontValue $wtFile "generated_by").StartsWith("gsd-hyb ", [StringComparison]::Ordinal)
}

# Commit GSD artifacts under the given paths only (git commit --only): other staged changes stay
# staged and untouched. Returns a one-line description, or "" when there was nothing to commit.
function Save-GsdArtifacts([string[]]$paths, [string]$msg, [switch]$DryRun) {
    if (@(Get-GitLines $Root @("rev-parse", "--is-inside-work-tree")) -notcontains "true") { return "" }
    # keep existing paths that git does not ignore (GSD's .gitignore ignores e.g. .gsd/STATE.md)
    $paths = @($paths | Where-Object { (Test-Path (Join-Path $Root $_)) -and @(Get-GitLines $Root @("check-ignore", "--", $_)).Count -eq 0 })
    if ($paths.Count -eq 0) { return "" }
    $changed = @(Get-GitLines $Root (@("status", "--porcelain", "--") + $paths))
    if ($changed.Count -eq 0) { return "" }
    if ($DryRun) { return "would commit $($changed.Count) GSD file(s): $msg" }
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try {
        & git -C $Root add -A -- @paths 2>$null | Out-Null
        & git -C $Root commit -q -m $msg -- @paths 2>$null | Out-Null; $rc = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prev }
    if ($rc -ne 0) { return "WARNING: could not commit GSD files under $($paths -join ', ') (commit them yourself)" }
    $h = @(Get-GitLines $Root @("rev-parse", "--short", "HEAD"))
    return "committed $($changed.Count) GSD file(s): $msg ($($h[0]))"
}

# Run git and return its stdout lines only; warnings on stderr (e.g. CRLF notices) are dropped
# instead of becoming terminating errors under Windows PowerShell 5.1.
function Get-GitLines([string]$dir, [string[]]$gitArgs) {
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try { $out = @(& git -c core.quotepath=off -c core.safecrlf=false -C $dir @gitArgs 2>$null) }
    finally { $ErrorActionPreference = $prev }
    return @($out | Where-Object { $_ -is [string] -and $_ -ne "" })
}

# Bring .gsd/ artifacts written by a subagent into the project. A file missing in the project is
# copied; a file the subagent rewrote is copied only when its copy is newer than the project's
# (the old one is saved in .gsd-hyb/sync-backup/<time>/ first). Anything else is a conflict.
function Sync-Worktree($wt, [string]$stamp) {
    $copied = @(); $updated = @(); $conflicts = @()
    $ignored = @{}; foreach ($r in Get-WtIgnoredGsd $wt) { $ignored[$r] = $true }
    $all = @(@(Get-WtChanged $wt | Where-Object { $_.StartsWith(".gsd/") }) + @($ignored.Keys) | Sort-Object -Unique)
    foreach ($rel in $all) {
        $src = Join-Path $wt.path $rel
        $dst = Join-Path $Root $rel
        if (-not (Test-Path $src -PathType Leaf)) { continue }
        if (-not (Test-Path $dst)) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
            Copy-Item $src $dst; $copied += $rel
        } elseif (-not (Test-SameFile $src $dst)) {
            if ((Get-Item $src).LastWriteTimeUtc -gt (Get-Item $dst).LastWriteTimeUtc) {
                $bak = Join-Path $StateDir "sync-backup/$stamp/$rel"
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $bak) | Out-Null
                Copy-Item -Force $dst $bak
                Copy-Item -Force $src $dst; $updated += $rel
            } elseif (-not $ignored.ContainsKey($rel) -and -not (Test-StaleCopy $wt $src $dst) -and -not (Test-InHead $rel $src)) { $conflicts += $rel }
            # an ignored file older than the project's copy is a stale copy: nothing to bring back
        }
    }
    return @{ copied = $copied; updated = $updated; conflicts = $conflicts }
}

function Invoke-Sync {
    $n = 0; $stamp = Get-Timestamp
    foreach ($wt in Get-Worktrees) {
        if (-not (Test-Path $wt.path)) { continue }
        $r = Sync-Worktree $wt $stamp
        foreach ($c in $r.copied) { Write-Host "copied $c  (from $($wt.branch))"; $n++ }
        foreach ($c in $r.updated) { Write-Host "updated $c  (newer copy from $($wt.branch); previous saved in .gsd-hyb/sync-backup/$stamp/)"; $n++ }
        foreach ($c in $r.conflicts) { Write-Host "conflict $c  (differs in $($wt.branch) and the project's copy is newer: left as is)" }
    }
    Write-Host "sync: $n file(s) copied or updated."
    if (Test-Path $ConfPath) { $x = Get-RefOffer (Read-Conf $ConfPath) -AutoOnly; if ($x) { Write-Host $x } }
}

function Invoke-Cleanup {
    $o = Get-Opts $Rest
    $dry = $o.ContainsKey("dry-run")
    $removed = 0; $freed = 0; $kept = @(); $stamp = Get-Timestamp
    $mainHead = (git -C $Root rev-parse HEAD).Trim()
    foreach ($wt in Get-Worktrees) {
        $name = if ($wt.branch) { $wt.branch } else { "(detached $($wt.head.Substring(0,7)))" }
        if (-not (Test-Path $wt.path)) { continue }
        $sync = @{ copied = @(); updated = @(); conflicts = @() }
        if (-not $dry) { $sync = Sync-Worktree $wt $stamp }
        $reasons = @()
        $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try { git -C $Root merge-base --is-ancestor $wt.head $mainHead 2>$null } finally { $ErrorActionPreference = $prev }
        if ($LASTEXITCODE -ne 0) { $reasons += "has commits not merged into the current branch" }
        # Removing loses nothing when every file the subagent changed exists identically in the project
        # (Antigravity copies the project's uncommitted changes into each worktree).
        $diff = @()
        foreach ($rel in Get-WtChanged $wt) {
            $a = Join-Path $wt.path $rel; $b = Join-Path $Root $rel
            $aE = Test-Path $a -PathType Leaf; $bE = Test-Path $b -PathType Leaf
            if (-not $aE -and -not $bE) { continue }
            if ($aE -and $bE -and (Test-SameFile $a $b)) { continue }
            if (Test-StaleCopy $wt $a $b) { continue }
            if (Test-InHead $rel $a) { continue }
            if (Test-Superseded $rel $a $b) { continue }
            # dry run: a .gsd/ file that sync would copy (missing or older in the project) is not a loss
            if ($dry -and $aE -and $rel.StartsWith(".gsd/") -and ((-not $bE) -or ((Get-Item $a).LastWriteTimeUtc -gt (Get-Item $b).LastWriteTimeUtc))) { continue }
            $diff += $rel
        }
        if ($diff.Count -gt 0) {
            $more = ""; if ($diff.Count -gt 1) { $more = " (+$($diff.Count - 1) more)" }
            $reasons += "has changes not present in the project: $($diff[0])$more"
        }
        foreach ($c in $sync.copied) { if ($reasons.Count -gt 0) { Write-Host "  recovered $c from $name" } }
        foreach ($c in $sync.updated) { if ($reasons.Count -gt 0) { Write-Host "  updated $c from $name (previous in .gsd-hyb/sync-backup/$stamp/)" } }
        if ($reasons.Count -gt 0) { $kept += "$name -> $($reasons -join '; ')"; continue }
        # the environment links precheck made: removed first, never followed
        if (-not $dry) {
            if ($null -eq $script:CodePy -or $script:CodePy -eq "") { $script:CodePy = Get-CheckPython }
            if ($script:CodePy -ne "") { Invoke-CodeTool @("envunlink", $wt.path) | Out-Null }
        }
        $size = (Get-ChildItem -Recurse -File -Force $wt.path -ErrorAction SilentlyContinue | Measure-Object -Sum Length).Sum
        if ($dry) { Write-Host (Format-Inv "would remove {0} ({1:0.0} MB)" $name ($size / 1MB)); $removed++; $freed += $size; continue }
        $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try {
            & git -C $Root worktree remove --force $wt.path 2>$null | Out-Null; $rc = $LASTEXITCODE
            if ($rc -eq 0 -and $wt.branch) { & git -C $Root branch -d $wt.branch 2>$null | Out-Null }
        } finally { $ErrorActionPreference = $prev }
        if ($rc -ne 0) { $kept += "$name -> git worktree remove failed"; continue }
        $parent = Split-Path -Parent $wt.path
        # remove the per-conversation folder only when it is now empty and inside the worktrees root
        $agRoot = [IO.Path]::GetFullPath((Join-Path $HOME ".gemini/antigravity/worktrees")).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $parentFull = [IO.Path]::GetFullPath($parent)
        if ($parentFull.StartsWith($agRoot, [StringComparison]::OrdinalIgnoreCase) -and $parentFull.Length -gt $agRoot.Length -and
            (Test-Path $parent) -and -not (Get-ChildItem -Force $parent)) { Remove-Item -Force $parent }
        $removed++; $freed += $size
        foreach ($c in $sync.copied) { Write-Host "  recovered $c from $name" }
        foreach ($c in $sync.updated) { Write-Host "  updated $c from $name (previous in .gsd-hyb/sync-backup/$stamp/)" }
    }
    if (-not $dry) {
        $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try { git -C $Root worktree prune 2>$null | Out-Null } finally { $ErrorActionPreference = $prev }
    }
    # a refactor whose commits were never checked (the chat skipped the gate): check them now
    if (-not $dry -and (Test-Path $ConfPath) -and (Test-Path -LiteralPath $StateDir -PathType Container)) {
        $cc = Read-Conf $ConfPath
        $ids = @(Get-ChildItem -LiteralPath $StateDir -File | ForEach-Object { $_.Name } | Where-Object { $_ -match '^refactor-.+\.state$' } | ForEach-Object { $_.Substring(9, $_.Length - 15) })
        foreach ($p in (Get-SortedUnique $ids)) {
            if ((Get-C (Read-Conf (Get-RefState $p)) "status") -cne "prepared") { continue }
            Write-Host "gsd-hyb > the refactor of phase $p was never checked: running its gate"
            foreach ($l in (Invoke-RefGate $cc $p "unknown").lines) { Write-Host "gsd-hyb > $l" }
        }
    }
    # Phase close: commit GSD phase artifacts the workflow left uncommitted (plans, summaries, reports)
    # one commit per phase: GSD-STYLE scopes phase work with the phase number
    $phasesDir = Join-Path $Root ".gsd/phases"
    if (Test-Path $phasesDir) {
        foreach ($d in @(Get-ChildItem -Directory $phasesDir | Sort-Object Name)) {
            $c = Save-GsdArtifacts @(".gsd/phases/$($d.Name)") "docs(phase-$($d.Name)): plans, summaries and reports" -DryRun:$dry
            if ($c) { Write-Host "gsd-hyb > $c" }
        }
    }
    $verb = if ($dry) { "would remove" } else { "removed" }
    Write-Host (Format-Inv "gsd-hyb cleanup: {0} {1} subagent worktree(s), {2:0.0} MB freed; {3} kept." $verb $removed ($freed / 1MB) $kept.Count)
    foreach ($k in $kept) { Write-Host "  kept $k" }
    if (-not $dry -and (Test-Path $ConfPath) -and (Test-Path -LiteralPath (Join-Path $Root ".gsd/ROADMAP.md"))) { Write-Host (Write-Handoff (Read-Conf $ConfPath)) }
    if (-not $dry -and (Test-Path $ConfPath)) {
        $cc = Read-Conf $ConfPath
        foreach ($x in @((Get-RolesOffer $cc), (Get-RefOffer $cc))) { if ($x) { Write-Host $x } }
    }
}

# ------------------------------------------------------------------ claude-run

function Invoke-ClaudeOnce([string]$exe, [string[]]$cliArgs, [string]$promptFile, [string]$billing, [string]$cwd) {
    if ($cwd -eq "") { $cwd = $Root }
    $outF = [IO.Path]::GetTempFileName(); $errF = [IO.Path]::GetTempFileName()
    $saved = $env:ANTHROPIC_API_KEY
    try {
        if ($billing -eq "api") { $env:ANTHROPIC_API_KEY = $env:GSD_HYB_ANTHROPIC_API_KEY }
        else { Remove-Item Env:ANTHROPIC_API_KEY -ErrorAction SilentlyContinue }
        $p = Start-Process -FilePath $exe -ArgumentList $cliArgs -NoNewWindow -Wait -PassThru -WorkingDirectory $cwd `
            -RedirectStandardInput $promptFile -RedirectStandardOutput $outF -RedirectStandardError $errF
        return @{ code = $p.ExitCode; out = (Read-Text $outF); err = (Read-Text $errF) }
    } finally {
        if ($null -ne $saved) { $env:ANTHROPIC_API_KEY = $saved } else { Remove-Item Env:ANTHROPIC_API_KEY -ErrorAction SilentlyContinue }
        Remove-Item -Force $outF, $errF -ErrorAction SilentlyContinue
    }
}

function Invoke-ClaudeRun {
    $o = Get-Opts $Rest
    $role = $o["role"]
    if (($Roles + $OptRoles + $ExtraRoles) -notcontains $role) { Write-Host "status: error"; Write-Host "error: --role must be one of $(($Roles + $OptRoles + $ExtraRoles) -join ', ')"; exit 1 }
    $conf = Read-Conf $ConfPath
    if (-not (Test-RoleEnabled $conf $role)) { Write-Host "status: error"; Write-Host "error: role $role is off in .agents/gsd-hyb/config"; exit 1 }
    # the refactorer's one escalation always runs on Claude (refactor.escalation=ask|auto)
    $resc = ($role -ceq "refactorer" -and [string]$o["mode"] -ceq "escalation")
    if ($resc) {
        if ((Get-RefEsc $conf) -ceq "off") { Write-Host "status: error"; Write-Host "error: refactor.escalation is off in .agents/gsd-hyb/config"; exit 1 }
    } elseif ((Get-RoleEngine $conf $role) -ne "claude") { Write-Host "status: error"; Write-Host "error: role $role is not routed to claude in .agents/gsd-hyb/config"; exit 1 }
    $exe = (Get-Command claude -ErrorAction SilentlyContinue)
    if (-not $exe) { Write-Host "status: error"; Write-Host "error: the claude CLI is not installed or not on PATH"; exit 1 }

    $model = Get-C $conf "$role.model"; $effort = Get-C $conf "$role.effort"
    if ($resc) { $model = Get-C $conf "refactor.escalation.model"; $effort = Get-C $conf "refactor.escalation.effort" }
    $perm = Get-C $conf "claude.permission.readonly"
    if ($CodeRoles -contains $role) { $perm = Get-C $conf "claude.permission.code" }
    if ($role -eq "acceptance") { $perm = "dontAsk" }   # sandboxed: it may read and write only its own folder
    $billingMode = Get-C $conf "claude.billing"
    $phase = [string]$o["phase"]; $plan = [string]$o["plan"]; $dbg = [string]$o["debug-state"]
    $mode = [string]$o["mode"]
    if ($mode -eq "") { if ($role -eq "researcher") { $mode = "research" } elseif ($role -eq "planner" -or $role -eq "refactorer") { $mode = "standard" } }

    # Strict arguments: claude-run builds the prompt itself, so a wrong call must fail before any tokens are spent.
    $usage = @{
        researcher = "claude-run --role researcher --phase <N> [--mode fix]   |   claude-run --role researcher --mode map"
        planner    = "claude-run --role planner --phase <N> [--mode gaps|fix]"
        executor   = "claude-run --role executor --phase <N> --plan .gsd/phases/<N>/<n>-PLAN.md"
        verifier   = "claude-run --role verifier --phase <N>"
        debugger   = "claude-run --role debugger [--debug-state .gsd/DEBUG.md]"
        escalation = "claude-run --role escalation --phase <N>   |   claude-run --role escalation --debug-state .gsd/DEBUG.md"
        acceptance = "claude-run --role acceptance --phase <N>"
        reviewer   = "claude-run --role reviewer --phase <N>"
        refactorer = "claude-run --role refactorer --phase <N> [--mode escalation]"
    }[$role]
    $argErr = @()
    foreach ($k in $o.Keys) {
        if ($k -eq "_") { continue }
        if (@("role", "phase", "plan", "mode", "debug-state") -notcontains $k) { $argErr += "unknown option --$k (claude-run writes the prompt itself; pass only the options shown)" }
        elseif ($o[$k] -is [bool]) { $argErr += "option --$k needs a value" }
    }
    if ($o["_"].Count -gt 0) { $argErr += "unexpected argument '$($o["_"][0])'" }
    if ($phase -ne "" -and $phase -notmatch '^\d+(\.\d+)?$') { $argErr += "--phase must be a phase number (got '$phase')" }
    switch ($role) {
        "researcher" {
            if (@("research", "map", "fix") -notcontains $mode) { $argErr += "--mode must be research, map or fix" }
            if ($mode -ne "map" -and $phase -eq "") { $argErr += "--phase is required" }
        }
        "planner" {
            if (@("standard", "gaps", "fix") -notcontains $mode) { $argErr += "--mode must be standard, gaps or fix" }
            if ($phase -eq "") { $argErr += "--phase is required" }
        }
        "executor" {
            if ($phase -eq "") { $argErr += "--phase is required" }
            if ($plan -eq "") { $argErr += "--plan is required" } elseif (-not (Test-Path (Join-Path $Root $plan))) { $argErr += "plan file not found: $plan" }
        }
        { @("verifier", "acceptance", "reviewer") -ccontains $_ } { if ($phase -eq "") { $argErr += "--phase is required" } }
        "escalation" { if ($phase -eq "" -and -not $o.ContainsKey("debug-state")) { $argErr += "--phase or --debug-state is required" } }
        "refactorer" {
            if (@("standard", "escalation") -notcontains $mode) { $argErr += "--mode must be standard or escalation" }
            if ($phase -eq "") { $argErr += "--phase is required" }
        }
    }
    if ($argErr.Count -eq 0 -and $phase -ne "" -and -not ($role -eq "researcher" -and $mode -eq "map")) {
        $rm = Join-Path $Root ".gsd/ROADMAP.md"
        $pat = "(?im)phase\s+0*" + [regex]::Escape($phase) + "(?![\d.])"
        if (-not (Test-Path $rm)) { $argErr += ".gsd/ROADMAP.md not found" }
        elseif ((Read-Text $rm) -notmatch $pat) { $argErr += "phase $phase is not in .gsd/ROADMAP.md: stop and tell the user (do not pick another phase)" }
    }
    if ($argErr.Count -gt 0) {
        Write-Host "status: error"
        Write-Host "error: $($argErr -join '; ')"
        Write-Host "usage: $usage"
        exit 1
    }
    $profs = Resolve-RunProfiles $conf $role $phase $plan
    if ($profs.error -ne "") { Write-Host "status: error"; Write-Host "error: $($profs.error)"; exit 1 }
    $profList = ($profs.list -join ",")
    if ($dbg -eq "") { $dbg = ".gsd/DEBUG.md" }
    # a plan stopped at a checkpoint: refused until the user's answer is recorded, then continued
    $cpid = ""; $cprel = ""; $cpf = ""; $cont = ""
    if ($role -eq "executor") {
        $cpid = Get-PlanId $plan; $cprel = ".gsd/phases/$phase/$cpid-CHECKPOINT.md"; $cpf = Join-Path $Root $cprel
        Update-Checkpoints $phase
        if (Test-Path -LiteralPath $cpf -PathType Leaf) {
            $cst = Get-CpStatus $cpf
            if ($cst -ceq "open") {
                Write-Host "status: checkpoint"; Write-Host "checkpoint: $cprel"
                Write-Host "error: plan $cpid stopped at a checkpoint that has no answer yet (no tokens used): show $cprel to the user, then run checkpoint --phase $phase --plan $cpid --answer `"<the user's answer>`" and run this command again"
                exit 1
            }
            if ($cst -ceq "answered") { $cont = "`ncontinuation: $cprel   (the user answered this plan's checkpoint: see GSD-HYB checkpoints in your agent definition)" }
        }
    }
    if ($role -eq "reviewer" -and (Get-C $conf "reviewer") -cne "all") {
        $want = @((Get-C $conf "reviewer") -split ',')
        if (@($profs.list | Where-Object { $want -ccontains $_ }).Count -eq 0) {
            Write-Host "gsd-hyb > reviewer: no plan of phase $phase has a profile in reviewer=$(Get-C $conf 'reviewer'): skipped, no tokens used"
            Write-Host "----"; Write-Host "status: skipped"; exit 0
        }
    }

    # the refactorer works from the findings the scripts gathered: none, no call
    if ($role -ceq "refactorer") {
        $ratt = "1"; if ($resc) { $ratt = "2" }
        $rs = Read-Conf (Get-RefState $phase)
        $head = @(Get-GitLines $Root @("rev-parse", "HEAD")); $hd = ""; if ($head.Count -gt 0) { $hd = $head[0] }
        if ((Get-C $rs "status") -cne "prepared" -or (Get-C $rs "attempt") -cne $ratt -or (Get-C $rs "pre") -cne $hd) {
            $rp = Invoke-RefPrep $conf $phase $ratt $false
            foreach ($l in $rp.lines) { Write-Host "gsd-hyb > $l" }
            if ($rp.st -ceq "skipped") { Write-Host "----"; Write-Host "status: skipped"; exit 0 }
            if ($rp.st -ceq "refused") { Write-Host "----"; Write-Host "status: refused"; Write-Host "error: $($rp.err)"; exit 1 }
        }
    }
    $vars = @{ PHASE = $phase; PLAN = $plan; MODE = $mode; DEBUG_STATE = $dbg; CONTINUATION = $cont }
    if ($ExtraRoles -ccontains $role) { $prompt = Read-Text (Join-Path $RuntimeDir "prompts/$role.md") }
    elseif ($role -ceq "refactorer") {
        $prompt = "Invocation:`n`n``````" + "`nphase: {{PHASE}}`ninput: .gsd/phases/{{PHASE}}/REFACTOR-INPUT.md`n" + "``````" + "`n`n" + (Read-Text (Join-Path $RuntimeDir "prompts/refactorer.md"))
    }
    else { $prompt = (Read-Text (Join-Path $RuntimeDir "prompts/_common.md")) + (Read-Text (Join-Path $RuntimeDir "prompts/$role.md")) }
    $prompt += Get-ProfilePrompt $conf $role $profs.list
    foreach ($k in $vars.Keys) { $prompt = $prompt.Replace("{{" + $k + "}}", $vars[$k]) }
    if ($env:GSD_HYB_DRY_RUN) {
        Write-Host "gsd-hyb > dry run role=$role model=$model effort=$effort permission=$perm profile=$profList"
        Write-Host "----"; Write-Host -NoNewline $prompt; exit 0
    }
    # the planner reads what the code already has (code.reuse=on)
    if ($role -eq "planner" -and (Test-ReusePhase $conf $phase)) { foreach ($l in @(Invoke-IndexRun $phase)) { Write-Host "gsd-hyb > $l" } }
    # the planner may write RESEARCH.md itself when it skips research: remember the version before
    $rsum = ""; if ($role -eq "planner" -and $phase -ne "") { $rsum = Get-ResearchSum $phase }
    if ($role -eq "verifier" -and $phase -ne "") {
        Add-UsageSnapshot $phase "precheck" | Out-Null
        foreach ($l in (Invoke-PrecheckRun $conf $phase 300)) { Write-Host "gsd-hyb > $l" }
    }
    $promptFile = [IO.Path]::GetTempFileName()
    Write-Text $promptFile $prompt

    $cliArgs = @("-p", "--model", $model, "--effort", $effort, "--output-format", "json",
                 "--permission-mode", $perm, "--no-session-persistence")
    # the researcher reads documentation, changelogs and registry pages
    if ($role -eq "researcher") { $cliArgs += @("--allowedTools", "WebSearch", "WebFetch") }
    $budget = Get-C $conf "claude.max_budget_usd"
    $sb = ""
    if ($role -eq "acceptance") {
        # sandbox: a folder with SPEC, ROADMAP and the phase's plans only, so the code cannot be read
        $sb = Join-Path ([IO.Path]::GetTempPath()) ("gsd-hyb-acceptance-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Force -Path (Join-Path $sb ".gsd/phases/$phase") | Out-Null
        foreach ($c in @("SPEC.md", "ROADMAP.md")) {
            $src = Join-Path $Root ".gsd/$c"; if (Test-Path -LiteralPath $src -PathType Leaf) { Copy-Item -LiteralPath $src -Destination (Join-Path $sb ".gsd/$c") }
        }
        foreach ($c in (Get-PhaseFiles $phase '-PLAN\.md$')) { Copy-Item -LiteralPath (Join-Path $Root ".gsd/phases/$phase/$c") -Destination (Join-Path $sb ".gsd/phases/$phase/$c") }
        $cliArgs += @("--tools", "Read,Write,Edit,Glob,Grep", "--allowedTools", "Write(./**)", "Edit(./**)")
    }

    $limitRx = '(?i)(usage|session|weekly|5-hour)[^.\n]{0,20}limit|limit[^.\n]{0,20}(reached|exceeded)|hit your limit|quota|\b429\b'
    $billing = if ($billingMode -eq "api") { "api" } else { "subscription" }
    if ($billing -eq "api" -and -not $env:GSD_HYB_ANTHROPIC_API_KEY) {
        Write-Host "status: error"; Write-Host "error: claude.billing=api but GSD_HYB_ANTHROPIC_API_KEY is not set (rerun /gsd-hyb for setup help)"; exit 1
    }
    # the phase's first snapshot before its first Claude run, so report counts that run too
    if ($phase -ne "" -and -not (Test-UsagePhase $phase)) { Add-UsageSnapshot $phase "start" | Out-Null }
    $started = Get-Date
    Write-Host "gsd-hyb > claude-run role=$role model=$model effort=$effort permission=$perm billing=$billing profile=$profList"
    $a = $cliArgs; if ($billing -eq "api" -and $budget) { $a += @("--max-budget-usd", $budget) }
    $r = Invoke-ClaudeOnce $exe.Source $a $promptFile $billing $sb
    $j = $null; try { $j = $r.out | ConvertFrom-Json } catch { }
    $isErr = ($r.code -ne 0) -or ($null -eq $j) -or ($j.is_error -eq $true)
    $errText = ""
    if ($isErr) { if ($j) { $errText = [string]$j.result } else { $errText = ($r.err + " " + $r.out).Trim() } }

    if ($isErr -and $billingMode -eq "subscription-then-api" -and ($errText -match $limitRx)) {
        if ($env:GSD_HYB_ANTHROPIC_API_KEY) {
            Write-Host "gsd-hyb > subscription limit reached: retrying the same call with API billing"
            $billing = "api"
            $a = $cliArgs; if ($budget) { $a += @("--max-budget-usd", $budget) }
            $r = Invoke-ClaudeOnce $exe.Source $a $promptFile "api" $sb
            $j = $null; try { $j = $r.out | ConvertFrom-Json } catch { }
            $isErr = ($r.code -ne 0) -or ($null -eq $j) -or ($j.is_error -eq $true)
            $errText = ""; if ($isErr) { if ($j) { $errText = [string]$j.result } else { $errText = ($r.err + " " + $r.out).Trim() } }
        } else { $errText += " (fallback to API billing skipped: GSD_HYB_ANTHROPIC_API_KEY is not set)" }
    }
    Remove-Item -Force $promptFile -ErrorAction SilentlyContinue
    $secs = [int]((Get-Date) - $started).TotalSeconds
    if ($sb -ne "") {
        # bring back only what the acceptance role may write; old checks are replaced
        $sd = Join-Path $sb ".gsd/phases/$phase"; $pd = Join-Path $Root ".gsd/phases/$phase"
        if (Test-Path -LiteralPath (Join-Path $sd "ACCEPTANCE.md") -PathType Leaf) { Copy-Item -LiteralPath (Join-Path $sd "ACCEPTANCE.md") -Destination (Join-Path $pd "ACCEPTANCE.md") -Force }
        if (Test-Path -LiteralPath (Join-Path $sd "checks") -PathType Container) {
            if (Test-Path -LiteralPath (Join-Path $pd "checks")) { Remove-Item -LiteralPath (Join-Path $pd "checks") -Recurse -Force }
            Copy-Item -LiteralPath (Join-Path $sd "checks") -Destination (Join-Path $pd "checks") -Recurse
        }
        Remove-Item -LiteralPath $sb -Recurse -Force -ErrorAction SilentlyContinue
    }

    $used = @(); $cost = ""
    if ($j) {
        if ($j.PSObject.Properties.Name -contains "modelUsage" -and $j.modelUsage) { $used = @($j.modelUsage.PSObject.Properties.Name) }
        if ($j.PSObject.Properties.Name -contains "total_cost_usd") { $cost = Format-Inv "{0:0.00}" ([double]$j.total_cost_usd) }
    }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    $logLine = "{0}`t{1}`t{2}`t{3}`t{4}`t{5}s`t{6}`t{7}`t{8}" -f (Get-NowIso), $role, $model, $effort, $billing, $secs, $cost, $(if ($isErr) { "error" } else { "ok" }), $phase
    [IO.File]::AppendAllText((Join-Path $StateDir "claude-runs.log"), $logLine + "`n", $Utf8)
    if ($phase -ne "") { Add-UsageSnapshot $phase "claude-$role" | Out-Null }

    Write-Host "gsd-hyb > billing=$billing duration=${secs}s cost_usd=$cost$(if ($billing -eq 'subscription') { ' (list price, covered by the subscription)' })"
    if ($phase -ne "") { $w = Get-PhaseCostWarning $conf $phase; if ($w) { Write-Host "gsd-hyb > $w" } }
    if ($used.Count -gt 0) {
        Write-Host "gsd-hyb > models used: $($used -join ', ')"
        if ($used -notcontains $model) { Write-Host "gsd-hyb > WARNING: configured model $model does not appear in the models used" }
    }
    # the refactorer's commits are checked by the gate whatever the reply says (even on an error)
    if ($role -ceq "refactorer") {
        $st = "error"; $result = ""
        if (-not $isErr) {
            $result = [string]$j.result
            $m = [regex]::Matches($result, '(?m)^\s*`*\s*status:\s*([A-Za-z_-]+)')
            if ($m.Count -gt 0) { $st = $m[$m.Count - 1].Groups[1].Value.ToLower() } else { $st = "unknown" }
        }
        $g = Invoke-RefGate $conf $phase $st
        foreach ($l in $g.lines) { Write-Host "gsd-hyb > $l" }
        Write-Host "----"
        if ($isErr) { Write-Host ("error: " + (($errText -replace '\s+', ' ').Trim())) } else { Write-Host $result.Trim() }
        Write-RefContract $conf $phase $g
        if ($g.next -ceq "escalate" -and -not $resc) {
            Write-Host "gsd-hyb > refactor.escalation=auto: one more attempt on $(Get-RefEscLabel $conf)"
            $ps = (Get-Process -Id $PID).Path
            & $ps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath claude-run --role refactorer --phase $phase --mode escalation
            exit $LASTEXITCODE
        }
        if ($g.next -ceq "error") { exit 1 }
        exit 0
    }
    if ($isErr) {
        Write-Host "----"
        Write-Host "status: error"
        Write-Host ("error: " + (($errText -replace '\s+', ' ').Trim()))
        exit 1
    }
    $result = [string]$j.result
    $m = [regex]::Matches($result, '(?m)^\s*`*\s*status:\s*([A-Za-z_-]+)')
    if ($m.Count -eq 0) {
        Write-Host "----"
        Write-Host $result.Trim()
        Write-Host "status: error"
        Write-Host "error: Claude finished but its reply has no Return Contract (status: line); check the files it was asked to write"
        exit 1
    }
    $st = $m[$m.Count - 1].Groups[1].Value.ToLower()
    # the executor stopped: its checkpoint file is the record the next run continues from
    if ($role -eq "executor" -and $phase -ne "") {
        if (@("checkpoint", "blocked", "needs_input") -contains $st) {
            if (-not (Test-Path -LiteralPath $cpf -PathType Leaf) -or (Get-CpStatus $cpf) -cne "open") { Write-CpFile $cpf $phase $cpid $st $result }
            Write-Host "gsd-hyb > checkpoint: $cprel (open): show it to the user, then run checkpoint --phase $phase --plan $cpid --answer `"<the user's answer>`""
        } else { Update-Checkpoints $phase }
    }
    # GSD's own commit steps (e.g. /plan step 9) are done here, so they cannot be skipped
    if ($phase -ne "" -and @("error", "blocked", "needs_input", "checkpoint") -notcontains $st) {
        # messages and paths as in GSD's own workflows (research-phase step 5, plan step 9, verify)
        $paths = @(".gsd/phases/$phase")
        switch ($role) {
            "researcher" { $msg = "docs(phase-$phase): research complete" }
            "planner"    { $msg = "docs(phase-$phase): create execution plans"; $paths += ".gsd/STATE.md" }
            "verifier"   { $msg = "docs(phase-$phase): verification report" }
            "executor"   { $msg = "docs(phase-$phase): plan summary" }
            "acceptance" { $msg = "docs(phase-$phase): acceptance criteria" }
            "reviewer"   { $msg = "docs(phase-$phase): quality review" }
            default      { $msg = "docs(phase-$phase): $role report" }
        }
        $c = Save-GsdArtifacts $paths $msg
        if ($c) { Write-Host "gsd-hyb > $c" }
        foreach ($l in (Get-LintReport $conf $phase).lines) { Write-Host "gsd-hyb > $l" }
        # the Dependencies table on the public registries (no tokens); errors: one researcher fix
        if ($role -eq "researcher" -and $mode -ne "map" -and (Test-DepsRegistryOn $conf)) {
            $dc = Invoke-DepsCheckRun $conf $phase
            foreach ($l in $dc.lines) { Write-Host "gsd-hyb > $l" }
            if ($mode -eq "research" -and @($dc.lines | Where-Object { $_.StartsWith("next: fix the research once") }).Count -gt 0) {
                Write-Host "----"; Write-Host $result.Trim()
                Write-Host "gsd-hyb > deps-check found errors: running the researcher once more with --mode fix"
                $ps = (Get-Process -Id $PID).Path
                & $ps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath claude-run --role researcher --phase $phase --mode fix
                exit $LASTEXITCODE
            }
        }
        # a RESEARCH.md the planner wrote or changed: its Dependencies table on the registries too
        # (errors: plan-check below blocks /execute and gives the planner its one fix)
        if ($role -eq "planner" -and (Get-ResearchSum $phase) -cne $rsum -and (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$phase/RESEARCH.md") -PathType Leaf) -and (Test-DepsRegistryOn $conf)) {
            $dc = Invoke-DepsCheckRun $conf $phase
            foreach ($l in $dc.lines) { if (-not $l.StartsWith("next: fix the research once")) { Write-Host "gsd-hyb > $l" } }
        }
        if ($role -eq "planner" -and (Get-C $conf "plan_check") -ceq "on") {
            $pc = Invoke-PlanCheckRun $conf $phase
            foreach ($l in $pc.lines) { Write-Host "gsd-hyb > $l" }
            if ($pc.retry) {
                Write-Host "----"; Write-Host $result.Trim()
                Write-Host "gsd-hyb > plan-check found errors: running the planner once more with --mode fix"
                $ps = (Get-Process -Id $PID).Path
                & $ps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath claude-run --role planner --phase $phase --mode fix
                exit $LASTEXITCODE
            }
        }
    }
    Write-Host "----"
    Write-Host $result.Trim()
}

# ------------------------------------------------------------------ metrics and checks

$Dash = [string][char]0x2014

function Get-NowIso { if ($env:GSD_HYB_NOW) { return $env:GSD_HYB_NOW } return (Get-Date -Format s) }

# value of an option as the bash script reads it: "" when absent, "1" for a bare flag
function Get-OptValue($o, [string]$name) {
    if (-not $o.ContainsKey($name)) { return "" }
    if ($o[$name] -is [bool]) { return "1" }
    return [string]$o[$name]
}

# the value of --phase (a phase number), or fail with the usage line
function Get-PhaseArg($o, [string]$usage) {
    if (-not $o.ContainsKey("phase") -or $o["phase"] -is [bool]) { Fail $usage }
    $p = [string]$o["phase"]
    if ($p -notmatch '^[0-9]+(\.[0-9]+)?$') { Fail $usage }
    return $p
}

# phase folders under .gsd/phases, in numeric order (1, 2, 2.1, 10)
function Get-Phases {
    $d = Join-Path $Root ".gsd/phases"
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { return ,@() }
    $n = @(Get-ChildItem -LiteralPath $d | ForEach-Object { $_.Name } | Where-Object { $_ -match '^[0-9]+(\.[0-9]+)?$' })
    $s = @($n | Sort-Object { [long]($_.Split('.')[0]) }, { $x = $_.Split('.'); if ($x.Count -gt 1) { [long]$x[1] } else { -1 } })
    return ,$s
}

# lines of a log file, without the empty element after the last newline
function Get-LogLines([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return ,@() }
    $l = Get-Lines $path
    if ($l.Count -gt 0 -and $l[$l.Count - 1] -eq "") { if ($l.Count -eq 1) { return ,@() }; $l = $l[0..($l.Count - 2)] }
    return ,@($l)
}

# @(5h remaining, weekly remaining) as 6-decimal strings from `agy usage`, $null when unavailable.
# GSD_HYB_USAGE_FILE=<json> reads a saved reply instead; =none disables.
function Get-UsageValues {
    $f = $env:GSD_HYB_USAGE_FILE
    if ($f -eq "none") { return $null }
    $txt = ""
    if ($f) {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
        $txt = Read-Text $f
    } else {
        if (-not (Get-Command agy -ErrorAction SilentlyContinue)) { return $null }
        $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try { $txt = (@(& agy usage --output-format json 2>$null) -join "`n") } catch { $txt = "" }
        finally { $ErrorActionPreference = $prev }
    }
    try {
        $j = $txt | ConvertFrom-Json
        $b = @{}
        foreach ($g in $j.command.data.groups) { foreach ($x in $g.buckets) { if ($x.PSObject.Properties.Name -contains "remaining_fraction") { $b[[string]$x.id] = $x.remaining_fraction } } }
        if ($null -eq $b["gemini-5h"] -or $null -eq $b["gemini-weekly"]) { return $null }
        return @(([double]$b["gemini-5h"]).ToString("F6", $Inv), ([double]$b["gemini-weekly"]).ToString("F6", $Inv))
    } catch { return $null }
}

# percentage with one decimal, rounded half up (same rule as the bash script)
function Format-Pct($x) { $t = [long][math]::Floor([double]$x * 1000 + 0.5); return "{0}.{1}" -f [long][math]::Floor($t / 10), ($t % 10) }

function ConvertTo-Num([string]$s) { $v = 0.0; if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, $Inv, [ref]$v)) { return $v } return 0.0 }

# 5h and weekly left of the Claude subscription as fractions, read from `claude -p "/usage"`
# (built-in command: no model call, no tokens), or from the text file in GSD_HYB_CLAUDE_USAGE_FILE
# (none = off); $null when unknown. Only with claude.billing=subscription.
function Get-ClaudeUsageValues {
    $f = $env:GSD_HYB_CLAUDE_USAGE_FILE
    if ($f -eq "none") { return $null }
    $txt = ""
    if ($f) {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
        $txt = Read-Text $f
    } else {
        if (-not (Test-Path $ConfPath) -or (Get-C (Read-Conf $ConfPath) "claude.billing") -cne "subscription") { return $null }
        $exe = Get-Command claude -ErrorAction SilentlyContinue
        if (-not $exe) { return $null }
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $exe.Source; $psi.Arguments = '-p "/usage" --output-format text --no-session-persistence'
            $psi.WorkingDirectory = $Root; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = $Utf8
            if ($psi.EnvironmentVariables.ContainsKey("ANTHROPIC_API_KEY")) { $psi.EnvironmentVariables.Remove("ANTHROPIC_API_KEY") }
            $p = [Diagnostics.Process]::Start($psi)
            $p.StandardInput.Close()
            $so = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; return $null }
            $txt = $so.Result
        } catch { return $null }
    }
    $s = $null; $w = $null
    foreach ($ln in ($txt -split "`n")) {
        $t = $ln.TrimEnd("`r")
        if ($t -cmatch '^Current session: ([0-9]+)% used') { $s = [int]$Matches[1] }
        elseif ($t -cmatch '^Current week \(all models\): ([0-9]+)% used') { $w = [int]$Matches[1] }
    }
    if ($null -eq $s -or $null -eq $w) { return $null }
    return @(((100 - $s) / 100.0).ToString("F6", $Inv), ((100 - $w) / 100.0).ToString("F6", $Inv))
}

# append a quota snapshot to .gsd-hyb/usage.log: time, phase, event, Gemini 5h and weekly left,
# Claude 5h and weekly left ("-" when unknown); returns the 4 values or $null
# true when .gsd-hyb/usage.log already has a snapshot of the phase
function Test-UsagePhase([string]$phase) {
    $f = Join-Path $StateDir "usage.log"
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $false }
    foreach ($l in (Get-Lines $f)) { $c = $l.Split("`t"); if ($c.Count -gt 1 -and $c[1] -ceq $phase) { return $true } }
    return $false
}
function Add-UsageSnapshot([string]$phase, [string]$evt) {
    $g = Get-UsageValues; $c = Get-ClaudeUsageValues
    if ($null -eq $g -and $null -eq $c) { return $null }
    $v = @("-", "-", "-", "-")
    if ($null -ne $g) { $v[0] = $g[0]; $v[1] = $g[1] }
    if ($null -ne $c) { $v[2] = $c[0]; $v[3] = $c[1] }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    [IO.File]::AppendAllText((Join-Path $StateDir "usage.log"), "$(Get-NowIso)`t$phase`t$evt`t$($v -join "`t")`n", $Utf8)
    return $v
}

function Invoke-Mark {
    $o = Get-Opts $Rest
    $phase = Get-PhaseArg $o "usage: mark --phase <N> [--event <name>]"
    $evt = Get-OptValue $o "event"; if ($evt -eq "") { $evt = "mark" }
    if ($evt -cnotmatch '^[a-z0-9-]+$') { Fail "--event must be lowercase letters, digits or -" }
    $v = Add-UsageSnapshot $phase $evt
    if ($null -eq $v) { Write-Host "mark: no quota available (agy and claude /usage gave no reply): nothing recorded"; return }
    $m = @()
    if ($v[0] -cne "-") { $m += "Gemini 5h $(Format-Pct (ConvertTo-Num $v[0]))% left, weekly $(Format-Pct (ConvertTo-Num $v[1]))% left" }
    if ($v[2] -cne "-") { $m += "Claude 5h $(Format-Pct (ConvertTo-Num $v[2]))% left, weekly $(Format-Pct (ConvertTo-Num $v[3]))% left" }
    Write-Host "mark: phase $phase, ${evt}: $($m -join '; ')"
}

# ---- precheck

function Get-Trim([string]$s) { return $s.Trim(" ", "`t") }

function Get-Inner([string]$buf, [string]$tag) {
    $o = $buf.IndexOf("<$tag>", [StringComparison]::Ordinal)
    if ($o -lt 0) { return "" }
    $s = $buf.Substring($o + $tag.Length + 2)
    $c = $s.IndexOf("</$tag>", [StringComparison]::Ordinal)
    if ($c -ge 0) { $s = $s.Substring(0, $c) }
    return $s
}

# command lines of a <verify> block: blank edges, common indent, a code fence or single backticks removed
function Get-VerifyLines([string]$v) {
    $L = $v -split "`n"
    $s = 0; while ($s -lt $L.Count -and $L[$s] -match '^[ \t]*$') { $s++ }
    $e = $L.Count - 1; while ($e -ge $s -and $L[$e] -match '^[ \t]*$') { $e-- }
    if ($s -gt $e) { return ,@() }
    if ($e -gt $s -and (Get-Trim $L[$s]) -match '^(```|~~~)' -and (Get-Trim $L[$e]) -match '^(```|~~~)$') {
        $s++; $e--
        while ($s -le $e -and $L[$s] -match '^[ \t]*$') { $s++ }
        while ($e -ge $s -and $L[$e] -match '^[ \t]*$') { $e-- }
    }
    $m = -1
    for ($i = $s; $i -le $e; $i++) { if ($L[$i] -notmatch '^[ \t]*$') { $w = ([regex]::Match($L[$i], '^[ \t]*')).Length; if ($m -lt 0 -or $w -lt $m) { $m = $w } } }
    $out = @()
    for ($i = $s; $i -le $e; $i++) {
        $t = if ($L[$i].Length -gt $m) { $L[$i].Substring($m) } else { "" }
        $t = $t -replace '[ \t]+$', ''
        if ($s -eq $e -and $t -match '^`[^`]+`$') { $t = $t.Substring(1, $t.Length - 2) }
        $out += $t
    }
    return ,$out
}

# tasks of a plan: @{ type; name; cmd (lines); files }
# splits the lines of a <verify>: cmd = the command lines; judge = everything from the first manual: or
# rubric: line on (for the verifier: prose, never run); extra = judge has lines without the prefix
function Split-Verify($lines) {
    $rx = '^[ \t]*(manual|rubric):'; $c = @(); $j = @(); $extra = $false
    foreach ($l in $lines) {
        $low = $l.ToLowerInvariant()
        if ($j.Count -gt 0 -or $low -cmatch $rx) { $j += $l; if ($l.Trim() -ne "" -and $low -cnotmatch $rx) { $extra = $true } }
        else { $c += $l }
    }
    while ($c.Count -gt 0 -and $c[$c.Count - 1] -eq "") { $c = @($c | Select-Object -First ($c.Count - 1)) }
    return @{ cmd = $c; judge = $j; extra = $extra }
}
function Get-PlanTasks([string]$path) {
    $tasks = @(); $in = $false; $buf = ""; $ty = ""
    foreach ($l in (Get-Lines $path)) {
        if (-not $in -and $l -cmatch '<task[ >]') {
            $in = $true; $buf = ""; $ty = ""
            $mm = [regex]::Match($l, 'type="[^"]*"'); if ($mm.Success) { $ty = $mm.Value.Substring(6, $mm.Length - 7) }
        }
        if ($in) { $buf += $l + "`n" }
        if ($in -and $l.Contains("</task>")) {
            $in = $false
            $nm = Get-Trim ((Get-Inner $buf "name") -replace "`n", " ")
            $files = @()
            foreach ($x in ((Get-Inner $buf "files") -split "`n")) {
                $t = (Get-Trim $x).Replace('`', ''); if ($t.StartsWith("./")) { $t = $t.Substring(2) }
                if ($t -ne "") { $files += $t }
            }
            $hd = ((Get-Inner $buf "done") -match '[^ \t\n]')
            $tasks += ,@{ type = $ty; name = $nm; cmd = (Get-VerifyLines (Get-Inner $buf "verify")); files = $files; done = $hd }
        }
    }
    return ,$tasks
}

# Git Bash (or bash elsewhere), empty when none: precheck runs every command in it, like the bash script
function Get-CheckBash {
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git -and $env:OS -eq "Windows_NT") {
        $base = Split-Path -Parent (Split-Path -Parent $git.Source)
        foreach ($p in @((Join-Path $base "bin/bash.exe"), (Join-Path $base "usr/bin/bash.exe"), (Join-Path (Split-Path -Parent $base) "bin/bash.exe"))) {
            if (Test-Path -LiteralPath $p) { return $p }
        }
        return ""
    }
    $b = Get-Command bash -ErrorAction SilentlyContinue
    if ($b) { return $b.Source }
    return ""
}

function Test-Runs([string]$exe, [string[]]$a) {
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { return $false }
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try { & $exe @a 2>$null | Out-Null; return ($LASTEXITCODE -eq 0) } catch { return $false } finally { $ErrorActionPreference = $prev }
}
function Get-CheckPython { if (Test-Runs "python3" @("-c", "import sys")) { return "python3" } if (Test-Runs "python" @("-c", "import sys")) { return "python" } return "" }
function Get-CheckPowerShell { if (Get-Command powershell -ErrorAction SilentlyContinue) { return "powershell" } if (Get-Command pwsh -ErrorAction SilentlyContinue) { return "pwsh" } return "" }

# one argument for a Windows command line (CommandLineToArgvW rules, which msys bash follows too)
function ConvertTo-WinArg([string]$a) {
    if ($a -ne "" -and $a -notmatch '[\s"]') { return $a }
    $sb = New-Object System.Text.StringBuilder; [void]$sb.Append('"'); $bs = 0
    foreach ($ch in $a.ToCharArray()) {
        if ($ch -eq [char]'\') { $bs++; continue }
        if ($ch -eq [char]'"') { [void]$sb.Append('\' * ($bs * 2 + 1)).Append('"'); $bs = 0; continue }
        if ($bs -gt 0) { [void]$sb.Append('\' * $bs) }
        [void]$sb.Append($ch); $bs = 0
    }
    [void]$sb.Append('\' * ($bs * 2)).Append('"')
    return $sb.ToString()
}

# run a script (bash -c, or a PowerShell file when there is no bash) from the project root with
# stdin closed; returns @{ code (124 = timed out); out (stdout and stderr) }
function Invoke-Check([string]$shell, [string]$script, [int]$timeout, [string]$phase, [switch]$SyntaxOnly) {
    $sf = ""
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $shell
    if ($shell -like "*bash*") { $psi.Arguments = $(if ($SyntaxOnly) { "-n -c " } else { "-c " }) + (ConvertTo-WinArg $script) }
    else {
        $sf = Join-Path ([IO.Path]::GetTempPath()) ("gsd-hyb-check-" + [guid]::NewGuid().ToString("N") + ".ps1")
        Write-Text $sf $script
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $sf + '"'
    }
    $psi.WorkingDirectory = $Root
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8; $psi.StandardErrorEncoding = $Utf8
    $psi.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8"; $psi.EnvironmentVariables["PYTHONUTF8"] = "1"
    if ($phase -ne "") { $psi.EnvironmentVariables["GSD_PHASE"] = $phase }
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    $code = 0
    if (-not $p.WaitForExit($timeout * 1000)) {
        # taskkill writes to stderr when a child has already ended: with "Stop" that would end the script
        $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try { if ($env:OS -eq "Windows_NT") { & taskkill /T /F /PID $p.Id 2>$null | Out-Null } else { $p.Kill() } } catch { } finally { $ErrorActionPreference = $prev }
        $p.WaitForExit(5000) | Out-Null
        $code = 124
    } else { $p.WaitForExit(); $code = $p.ExitCode }
    $out = ""
    try { $out = $so.Result + $se.Result } catch { }
    if ($sf) { Remove-Item -Force -LiteralPath $sf -ErrorAction SilentlyContinue }
    return @{ code = $code; out = $out }
}

function Get-QuotedSh([string]$s) { return "'" + $s.Replace("'", "'\''") + "'" }

# the last lines of a command's output (CR and ANSI colours removed, trailing blank lines dropped)
function Get-OutTail([string]$text, [int]$n) {
    $t = ($text -replace "`r", "") -replace ([string][char]27 + '\[[0-9;]*[A-Za-z]'), ''
    $L = @($t -split "`n")
    $e = $L.Count - 1; while ($e -ge 0 -and $L[$e] -match '^[ \t]*$') { $e-- }
    if ($e -lt 0) { return ,@() }
    $s = [math]::Max(0, $e - $n + 1)
    return ,@($L[$s..$e])
}

# lines of a text file without a leading YAML frontmatter: @{ n = line number; t = text }
function Get-BodyLines([string]$path) {
    $L = Get-Lines $path
    if ($L.Count -gt 0 -and $L[$L.Count - 1] -eq "") { $L = if ($L.Count -gt 1) { $L[0..($L.Count - 2)] } else { @() } }
    $out = @(); $infm = $false
    for ($i = 0; $i -lt $L.Count; $i++) {
        if ($i -eq 0 -and $L[0] -ceq "---") { $infm = $true; continue }
        if ($infm) { if ($L[$i] -ceq "---") { $infm = $false }; continue }
        $out += ,@{ n = $i + 1; t = $L[$i] }
    }
    return ,$out
}
function Test-Fence([string]$t) { $w = ([regex]::Match($t, '^ *')).Length; return ($w -le 3 -and $t.Substring($w) -match '^(```|~~~)') }

function Get-TextWords([string]$path) {
    $n = 0
    foreach ($x in (Get-BodyLines $path)) { $n += @($x.t -split '[ \t]+' | Where-Object { $_ -ne "" }).Count }
    return $n
}
function Get-TextHeadings([string]$path, [string]$rel) {
    $out = @(); $fence = $false; $p = 0
    foreach ($x in (Get-BodyLines $path)) {
        if (Test-Fence $x.t) { $fence = -not $fence; continue }
        if (-not $fence -and $x.t -match '^#+([ \t]|$)') {
            $l = ([regex]::Match($x.t, '^#+')).Length
            if ($l -le 6) { if ($p -and $l -gt $p + 1) { $out += "${rel}:$($x.n): heading jumps from h$p to h$l" }; $p = $l }
        }
    }
    return ,$out
}
function Get-TextLinks([string]$path) {
    $out = @(); $fence = $false
    foreach ($x in (Get-BodyLines $path)) {
        if (Test-Fence $x.t) { $fence = -not $fence; continue }
        if ($fence) { continue }
        $s = $x.t
        while (($i = $s.IndexOf("](", [StringComparison]::Ordinal)) -ge 0) {
            $s = $s.Substring($i + 2); $c = $s.IndexOf(")"); if ($c -lt 0) { break }
            $t = Get-Trim $s.Substring(0, $c); $s = $s.Substring($c + 1)
            if ($t.StartsWith("<")) { $t = $t.Substring(1) -replace '>.*$', '' } else { $t = $t -replace '[ \t].*$', '' }
            if ($t -eq "" -or $t.StartsWith("#") -or $t -match '^[A-Za-z][A-Za-z0-9+.-]*:') { continue }
            $t = ($t -replace '[#?].*$', '').Replace("%20", " ")
            if ($t -ne "") { $out += ,@{ n = $x.n; t = $t } }
        }
    }
    return ,$out
}
function Get-AsciiLower([string]$s) { return [regex]::Replace($s, '[A-Z]', { param($m) $m.Value.ToLowerInvariant() }) }
function Get-TextBanned([string]$path, [string]$rel, [string]$termsFile) {
    $terms = @()
    foreach ($l in (Get-Lines $termsFile)) { $t = Get-Trim $l; if ($t -ne "" -and -not $t.StartsWith("#")) { $terms += ,@{ t = $t; low = (Get-AsciiLower $t) } } }
    $out = @()
    foreach ($x in (Get-BodyLines $path)) {
        $low = Get-AsciiLower $x.t
        foreach ($t in $terms) { if ($low.IndexOf($t.low, [StringComparison]::Ordinal) -ge 0) { $out += "${rel}:$($x.n): banned term '$($t.t)'" } }
    }
    return ,$out
}

# runs the checks and writes .gsd/phases/<N>/PRECHECK.md; returns the lines to print
function Invoke-PrecheckRun($conf, [string]$phase, [int]$to) {
    $dir = Join-Path $Root ".gsd/phases/$phase"
    $st = @{ p = 0; f = 0; m = 0; s = 0 }; $fails = @()
    $body = New-Object System.Text.StringBuilder
    $commit = @(Get-GitLines $Root @("rev-parse", "--short", "HEAD")); $commit = if ($commit.Count -gt 0) { $commit[0] } else { "none" }
    Invoke-EnvLink
    $bash = Get-CheckBash
    $shellLabel = if ($bash) { "bash" } else { "powershell" }
    $shellExe = if ($bash) { $bash } else { (Get-CheckPowerShell) }
    $nl = "`n"

    # result section of one command: status line, command, output tail
    $emit = {
        param([string]$title, [string]$ctext, [int]$code, [string]$out)
        $lines = 20
        switch ($code) {
            0 { $s = "PASS"; $st.p++; $lines = 5 }
            124 { $s = "TIMEOUT (after ${to}s)"; $st.f++; $script:fails += "  - TIMEOUT $title" }
            127 { $s = "NOT A COMMAND (exit 127)"; $st.s++; $script:fails += "  - NOT A COMMAND $title" }
            258 {
                $s = "NOT A COMMAND (bash syntax error: keep only the command in <verify>, the expected output in <done>)"
                $st.s++; $script:fails += "  - NOT A COMMAND $title (bash syntax error)"
            }
            default { $s = "FAIL (exit $code)"; $st.f++; $script:fails += "  - FAIL $title (exit $code)" }
        }
        [void]$body.Append("### ${title}: $s$nl$nl~~~~$nl$ctext$nl~~~~$nl$nl")
        $tail = Get-OutTail $out $lines
        if ($tail.Count -gt 0) { [void]$body.Append("Output (last $lines lines):$nl$nl~~~~$nl$($tail -join $nl)$nl~~~~$nl$nl") }
        else { [void]$body.Append("Output: none.$nl$nl") }
    }
    $script:fails = @()

    # --- task commands
    [void]$body.Append("## Task commands$nl$nl")
    $files = @()
    $plans = Get-PhaseFiles $phase '-PLAN\.md$'
    foreach ($f in $plans) {
        foreach ($task in (Get-PlanTasks (Join-Path $dir $f))) {
            foreach ($x in $task.files) { if ($files -cnotcontains $x) { $files += $x } }
            $title = "${f}: $($task.name)"
            if ($task.type -clike "*checkpoint*") { $st.m++; [void]$body.Append("### ${title}: MANUAL ($($task.type) task)$nl$nl"); continue }
            if ($task.cmd.Count -eq 0) { $st.m++; [void]$body.Append("### ${title}: NO VERIFY$nl${nl}The task has no <verify> command.$nl$nl"); continue }
            $vs = Split-Verify $task.cmd
            if ($vs.judge.Count -gt 0) { $st.m++; [void]$body.Append("### ${title}: MANUAL$nl$nl~~~~$nl$($vs.judge -join $nl)$nl~~~~$nl$nl") }
            if ($vs.cmd.Count -eq 0) { continue }
            $cmd = $vs.cmd -join $nl
            $scr = if ($bash) { "exec 2>&1$nl$cmd" } else { "`$ErrorActionPreference = 'Continue'$nl& {$nl$cmd$nl} 2>&1$nl" + 'exit $LASTEXITCODE' + $nl }
            # a <verify> that mixes the command with prose (e.g. "pytest (exit 0)") is not valid shell
            $r = $null
            if ($bash) { $r = Invoke-Check $shellExe $cmd $to "" -SyntaxOnly; if ($r.code -ne 0) { $r.code = 258 } else { $r = $null } }
            if ($null -eq $r) { $r = Invoke-Check $shellExe $scr $to "" }
            & $emit $title $cmd $r.code $r.out
        }
    }

    # --- profile checks
    $d = Get-ProfDefault $conf; $profs = @()
    foreach ($f in $plans) { $p = Get-FrontValue (Join-Path $dir $f) "profile"; if ($p -eq "") { $p = $d }; if ($profs -cnotcontains $p) { $profs += $p } }
    if ($profs.Count -eq 0) { $profs = @($d) }
    $checks = @()
    foreach ($p in $profs) {
        if ($p -ceq "auto") { continue }
        $pf = Get-ProfFile $p; if ($pf -eq "") { continue }
        foreach ($c in ((Get-FrontValue $pf "checks") -split '[,\[\]\s]+' | Where-Object { $_ -ne "" })) { if ($checks -cnotcontains $c) { $checks += $c } }
    }
    [void]$body.Append("## Profile checks$nl$nl")
    if ($checks.Count -eq 0) { [void]$body.Append("None: the profiles of this phase ($(Join-Commas $profs)) define no checks.$nl$nl") }
    $rels = @()
    foreach ($rel in $files) {
        if ($rel.StartsWith("/") -or $rel -match '^[A-Za-z]:' -or $rel.Contains("*")) { continue }
        if (Test-Path -LiteralPath (Join-Path $Root $rel) -PathType Leaf) { $rels += $rel }
    }
    $banned = Join-Path $Root ".gsd/checks/banned.txt"
    foreach ($chk in $checks) {
        if (@("words", "headings", "links", "banned", "assets") -cnotcontains $chk) { $st.s++; [void]$body.Append("### ${chk}: SKIP (unknown check; built-in: words, headings, links, banned, assets)$nl$nl"); continue }
        if ($chk -ceq "banned" -and -not (Test-Path -LiteralPath $banned -PathType Leaf)) { $st.s++; [void]$body.Append("### banned: SKIP (no .gsd/checks/banned.txt: one term per line)$nl$nl"); continue }
        $probs = @(); $cnt = 0
        $relsNow = $rels
        if ($chk -ceq "assets") {
            # every asset row of ASSETS.md: file present, size and format as listed (tools/asset.py)
            $py = Get-CheckPython
            if (-not (Test-Path -LiteralPath (Join-Path $Root "ASSETS.md") -PathType Leaf)) { $st.s++; [void]$body.Append("### assets: SKIP (no ASSETS.md at the project root)$nl$nl"); continue }
            if ($py -eq "") { $st.s++; [void]$body.Append("### assets: SKIP (no python)$nl$nl"); continue }
            $al = @(Invoke-AssetTool $py @("check", "ASSETS.md", "."))
            $probs = @($al | Where-Object { $_ -ne "" -and -not $_.StartsWith("#assets ") })
            foreach ($x in $al) { if ($x -match '^#assets (\d+) ') { $cnt = [int]$Matches[1] } }
            if ($cnt -eq 0 -and $probs.Count -gt 0) { $cnt = 1 }
            if ($cnt -eq 0) { $st.s++; [void]$body.Append("### assets: SKIP (no rows with a Path and a Size or Format column in ASSETS.md)$nl$nl"); continue }
            $relsNow = @()
        }
        foreach ($rel in $relsNow) {
            $ext = $rel.Substring($rel.LastIndexOf(".") + 1).ToLowerInvariant()
            $full = Join-Path $Root $rel
            switch ("${chk}:$ext") {
                { @("words:md", "words:markdown", "words:txt") -contains $_ } { $probs += "$(Get-TextWords $full) words  $rel"; $cnt++ }
                { @("headings:md", "headings:markdown") -contains $_ } { $probs += Get-TextHeadings $full $rel; $cnt++ }
                { @("links:md", "links:markdown") -contains $_ } {
                    $cnt++
                    foreach ($lk in (Get-TextLinks $full)) {
                        $tf = if ($lk.t.StartsWith("/")) { $Root + $lk.t } else { Join-Path (Split-Path -Parent $full) $lk.t }
                        if (-not (Test-Path -LiteralPath $tf)) { $probs += "${rel}:$($lk.n): broken link $($lk.t)" }
                    }
                }
                { @("banned:md", "banned:markdown", "banned:txt") -contains $_ } { $probs += Get-TextBanned $full $rel $banned; $cnt++ }
            }
        }
        $probs = @($probs | Where-Object { $_ -ne "" })
        if ($cnt -eq 0) { $st.s++; [void]$body.Append("### ${chk}: SKIP (no matching text file in the plans' <files>)$nl$nl") }
        elseif ($chk -ceq "words") { [void]$body.Append("### words: INFO$nl$nl~~~~$nl$($probs -join $nl)$nl~~~~$nl$nl") }
        elseif ($probs.Count -gt 0) {
            $st.f++; $n = $probs.Count; $script:fails += "  - FAIL $chk ($n problem(s))"
            [void]$body.Append("### ${chk}: FAIL ($n problem(s) in $cnt file(s))$nl$nl")
            foreach ($x in @($probs | Select-Object -First 20)) { [void]$body.Append("- $x$nl") }
            if ($n -gt 20) { [void]$body.Append("- (+$($n - 20) more)$nl") }
            [void]$body.Append($nl)
        }
        else { $st.p++; [void]$body.Append("### ${chk}: PASS ($cnt file(s))$nl$nl") }
    }

    # --- files shared between profiles (CONTRACTS.md): for a phase with 2 or more profiles or one
    # that touches a contract. tools/contracts.py writes the section and judges the built-in checks;
    # a command row comes back as "@run<TAB><title><TAB><command>" and runs here.
    $nprof = @($profs | Where-Object { $_ -cne "auto" }).Count
    if ((Test-Path -LiteralPath (Join-Path $Root "CONTRACTS.md") -PathType Leaf) -or $nprof -ge 2) {
        $cpy = Get-CheckPython
        if ($cpy -eq "") { $st.s++; [void]$body.Append("## Integration checks (CONTRACTS.md)$nl$nl### contracts: SKIP (needs Python 3)$nl$nl") }
        else {
            $ent = New-TempFile (Join-Lines $files)
            $craw = Invoke-PyTool $cpy "contracts.py" @("section", $Root, $ent, "$nprof") -Raw
            Remove-Item -Force -LiteralPath $ent -ErrorAction SilentlyContinue
            $cls = @(($craw -replace '\n\z', '') -split "`n")
            if ($cls[0] -match '^#contracts (\d+) (\d+) (\d+) (\d+)$') {
                $st.p += [int]$Matches[1]; $st.f += [int]$Matches[2]; $st.m += [int]$Matches[3]; $st.s += [int]$Matches[4]
                foreach ($line in @($cls | Select-Object -Skip 1)) {
                    if ($line.StartsWith("@run`t")) {
                        $parts = $line.Substring(5).Split([char[]]"`t", 2); $ctitle = $parts[0]; $ccmd = $parts[1]
                        $scr = if ($bash) { "exec 2>&1$nl$ccmd" } else { "`$ErrorActionPreference = 'Continue'$nl& {$nl$ccmd$nl} 2>&1$nl" + 'exit $LASTEXITCODE' + $nl }
                        $r = $null
                        if ($bash) { $r = Invoke-Check $shellExe $ccmd $to "" -SyntaxOnly; if ($r.code -ne 0) { $r.code = 258 } else { $r = $null } }
                        if ($null -eq $r) { $r = Invoke-Check $shellExe $scr $to "" }
                        & $emit $ctitle $ccmd $r.code $r.out
                    }
                    elseif ($line.StartsWith("@fail`t")) { $script:fails += "  - " + $line.Substring(6) }
                    else { [void]$body.Append("$line$nl") }
                }
            } elseif ($cls[0] -cne "#contracts off") {
                $st.s++; [void]$body.Append("## Integration checks (CONTRACTS.md)$nl$nl### contracts: SKIP (tools/contracts.py failed: $($cls[0]))$nl$nl")
            }
        }
    }

    # --- the project's own test suite, linter and type checker (code and data plans)
    if (Test-CodePhase $conf $phase) {
        Initialize-Code
        $bfile = Join-Path $Root ".gsd/phases/$phase/BASELINE.md"; $base = Get-CodeBase $phase
        if ($base -ne "") { $chg = @(Get-CodeChanged $base) } else { $chg = @(Get-PhasePlanFiles $phase) }
        $filesf = New-TempFile (Join-Lines $chg)
        [void]$body.Append("## Code tools$nl$nl")
        if ($base -ne "") { [void]$body.Append("Base: commit $base (BASELINE.md, written by plan-check before the phase ran); $($chg.Count) file(s) changed${nl}since then. A lint or type problem fails only when it is new in one of those files.$nl$nl") }
        else { [void]$body.Append("Base: none (no BASELINE.md from plan-check). The $($chg.Count) file(s) in the plans' <files> count as changed,${nl}and every lint or type problem in them fails.$nl$nl") }
        foreach ($kind in @("test", "lint", "typecheck")) {
            $rc = Resolve-Code $conf $kind
            if ($rc.state -ceq "off") { [void]$body.Append("### ${kind}: OFF (code.$kind=off)$nl$nl"); continue }
            if ($rc.state -ceq "none") { $st.s++; [void]$body.Append("### ${kind}: SKIP (code.$kind=auto: nothing detected; set code.$kind=<command>)$nl$nl"); continue }
            if ($rc.state -ceq "nopy") { $st.s++; [void]$body.Append("### ${kind}: SKIP (code.$kind=auto needs Python 3 to detect the tool)$nl$nl"); continue }
            if ($kind -cne "test" -and $script:CodePy -eq "") { $st.s++; [void]$body.Append("### ${kind}: SKIP (comparing its output with the base needs Python 3)$nl$nl"); continue }
            $res = Invoke-CodeCmd $rc.cmd $to
            if ($kind -ceq "test" -or @(0, 124, 127) -contains $res.code) { & $emit $kind $rc.cmd $res.code $res.out; continue }
            $outf = New-TempFile $res.out
            $bf = "-"; if ($base -ne "") { $bf = $bfile }
            $cmp = @(Invoke-CodeTool @("compare", $Root, $outf, $filesf, $bf, $kind))
            Remove-Item -Force -LiteralPath $outf -ErrorAction SilentlyContinue
            $tot = 0; $nnew = 0; $ngsd = 0
            if ($cmp.Count -gt 0 -and $cmp[0] -match '^#compare (\d+) (\d+) (\d+) (\d+)(?: (\d+))?') { $tot = [int]$Matches[1]; $nnew = [int]$Matches[3]; if ($Matches[5]) { $ngsd = [int]$Matches[5] } }
            if ($nnew -gt 0) {
                $st.f++; $script:fails += "  - FAIL $kind ($nnew new problem(s))"
                [void]$body.Append("### ${kind}: FAIL ($nnew new problem(s) in the changed files, exit $($res.code))$nl$nl~~~~$nl$($rc.cmd)$nl~~~~$nl$nl")
                foreach ($x in @($cmp | Select-Object -Skip 1 -First 20)) { [void]$body.Append("- $x$nl") }
                if ($nnew -gt 20) { [void]$body.Append("- (+$($nnew - 20) more)$nl") }
                [void]$body.Append($nl)
            } elseif ($tot -gt 0) {
                [void]$body.Append("### ${kind}: INFO (exit $($res.code), but no new problem in the changed files: $tot problem(s) in other files or${nl}already at the base)$nl$nl~~~~$nl$($rc.cmd)$nl~~~~$nl$nl")
            } elseif ($ngsd -gt 0) {
                [void]$body.Append("### ${kind}: INFO (exit $($res.code), but its $ngsd problem(s) are all in GSD and gsd-hyb files: exclude${nl}.agent/, .agents/, .gemini/ and .gsd/ from the $kind)$nl$nl~~~~$nl$($rc.cmd)$nl~~~~$nl$nl")
            } else {
                $bexit = Get-FrontValue $bfile "${kind}_exit"
                if ($base -ne "" -and $bexit -ne "" -and $bexit -cne "0") {
                    [void]$body.Append("### ${kind}: INFO (exit $($res.code), as at the base (exit $bexit); no problem names a project file)$nl$nl~~~~$nl$($rc.cmd)$nl~~~~$nl$nl")
                    [void]$body.Append("Output (last 5 lines):$nl$nl~~~~$nl$((Get-OutTail $res.out 5) -join $nl)$nl~~~~$nl$nl")
                } else { & $emit $kind $rc.cmd $res.code $res.out }
            }
        }
        # new rule suppressions since the base (noqa, eslint-disable, @ts-ignore, ...)
        if ($base -ne "" -and $script:CodePy -ne "") {
            $df = New-TempFile ""
            Get-GitLines $Root @("diff", "-U0", "--no-color", "--no-ext-diff", "--output=$df", $base) | Out-Null
            $unf = New-TempFile (Join-Lines @(Get-GitLines $Root @("ls-files", "--others", "--exclude-standard")))
            $sup = @(Invoke-CodeTool @("suppressions", $Root, $df, $unf))
            Remove-Item -Force -LiteralPath $df, $unf -ErrorAction SilentlyContinue
            if ($sup.Count -eq 0) { [void]$body.Append("### suppressions: none new$nl$nl") }
            else {
                [void]$body.Append("### suppressions: INFO ($($sup.Count) new: each needs a reason in the summary of its plan)$nl$nl")
                foreach ($x in @($sup | Select-Object -First 20)) { [void]$body.Append("- $x$nl") }
                if ($sup.Count -gt 20) { [void]$body.Append("- (+$($sup.Count - 20) more)$nl") }
                [void]$body.Append($nl)
            }
        }
        Remove-Item -Force -LiteralPath $filesf -ErrorAction SilentlyContinue
    }
    # --- new packages: every one added to a manifest must be in a plan's deps:
    if (Test-DepsPhase $conf $phase) {
        if (-not (Test-DepsPy)) { $st.s++; [void]$body.Append("## Dependencies$nl$nl### undeclared: SKIP (needs Python 3)$nl$nl") }
        else {
            $base = Get-CodeBase $phase; if ($base -eq "") { $base = "-" }
            $raw = Invoke-PyTool $script:CodePy "deptools.py" @("section", $Root, $phase, $base, (Get-DepsAuto $conf)) -Raw
            $i = $raw.IndexOf("`n"); $s0 = $raw
            if ($i -ge 0) { $s0 = $raw.Substring(0, $i); [void]$body.Append($raw.Substring($i + 1)) }
            if ($s0.StartsWith("#deps fail ")) { $st.f++; $script:fails += "  - FAIL deps ($($s0.Substring(11)) undeclared package(s))" }
            elseif ($s0 -ceq "#deps pass") { $st.p++ } else { $st.s++ }
        }
    }
    if (Test-ReusePhase $conf $phase) {
        if (-not (Test-DepsPy)) { $st.s++; [void]$body.Append("## Reuse$nl$nl### copied: SKIP (needs Python 3)$nl$nl") }
        else {
            $base = Get-CodeBase $phase; if ($base -eq "") { $base = "-" }
            $raw = Invoke-PyTool $script:CodePy "indextools.py" @("reuse", $Root, $phase, $base) -Raw
            $i = $raw.IndexOf("`n"); $s0 = $raw
            if ($i -ge 0) { $s0 = $raw.Substring(0, $i); [void]$body.Append($raw.Substring($i + 1)) }
            if ($s0.StartsWith("#reuse fail ")) { $st.f++; $script:fails += "  - FAIL reuse ($($s0.Substring(12)) copy(ies) of code that existed before the phase)" }
            elseif ($s0 -ceq "#reuse pass") { $st.p++ } else { $st.s++ }
        }
    }
    # --- plans stopped at a checkpoint
    Update-Checkpoints $phase
    $cps = (Get-PhaseFiles $phase '-CHECKPOINT\.md$')
    if ($cps.Count -gt 0) {
        [void]$body.Append("## Checkpoints$nl${nl}Plans that stopped for the user. An unresolved one has not finished; the answers of resolved ones${nl}are decisions the work must respect.$nl$nl")
        foreach ($f in $cps) {
            $cpp = Join-Path $dir $f
            $cst = Get-CpStatus $cpp; $cty = Get-FrontValue $cpp "type"; if ($cty -eq "") { $cty = "checkpoint" }
            if ($cst -ceq "resolved") {
                $ca = Get-CpAnswerLine $cpp; if ($ca -eq "") { $ca = "none recorded" }
                [void]$body.Append("### ${f}: RESOLVED ($cty)$nl${nl}Answer: $ca$nl$nl")
            } else {
                $st.f++; $script:fails += "  - FAIL checkpoint $f ($cst)"
                [void]$body.Append("### ${f}: FAIL ($cst, ${cty}: the plan has not finished)$nl$nl")
            }
        }
    }

    # --- optional roles that are on and did not run
    $rnote = Get-RolesNote $conf $phase
    if ($rnote -ne "") { [void]$body.Append("## Optional roles$nl$nl${rnote}: there is no evidence from them, say so in the verification.$nl$nl") }

    # --- project checks, then the phase's acceptance checks (written by the acceptance role)
    foreach ($rdir in @(".gsd/checks", ".gsd/phases/$phase/checks")) {
    $cd = Join-Path $Root $rdir
    if ($rdir -cne ".gsd/checks") {
        if (-not (Test-Path -LiteralPath $cd -PathType Container)) { continue }
        [void]$body.Append("## Acceptance checks (.gsd/phases/$phase/checks/)$nl${nl}Written from SPEC, ROADMAP and the plans by the acceptance role, which could not see the code.$nl$nl")
    } else { [void]$body.Append("## Project checks (.gsd/checks/)$nl$nl") }
    $n = 0
    if (Test-Path -LiteralPath $cd -PathType Container) {
        [string[]]$names = @(Get-ChildItem -LiteralPath $cd | ForEach-Object { $_.Name } | Where-Object { $_ -cmatch '\.(sh|py|ps1)$' })
        [Array]::Sort($names, [StringComparer]::Ordinal)
        $py = Get-CheckPython; $psh = Get-CheckPowerShell
        foreach ($f in $names) {
            $n++; $rel = "$rdir/$f"
            $prog = @()
            if ($f -clike "*.sh") { $prog = @("bash", $rel, $phase) }
            elseif ($f -clike "*.py") { if ($py -eq "") { $st.s++; [void]$body.Append("### ${f}: SKIP (no python)$nl$nl"); continue }; $prog = @($py, $rel, $phase) }
            else { if ($psh -eq "") { $st.s++; [void]$body.Append("### ${f}: SKIP (no PowerShell)$nl$nl"); continue }; $prog = @($psh, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $rel, $phase) }
            if ($bash) { $scr = "exec 2>&1${nl}exec " + (($prog | ForEach-Object { Get-QuotedSh $_ }) -join " ") }
            else { $scr = "`$ErrorActionPreference = 'Continue'$nl& " + (($prog | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join " ") + " 2>&1$nl" + 'exit $LASTEXITCODE' + $nl }
            $r = Invoke-Check $shellExe $scr $to $phase
            & $emit $f "$rel $phase" $r.code $r.out
        }
    }
    if ($n -eq 0) {
        if ($rdir -ceq ".gsd/checks") { [void]$body.Append("None (scripts .sh, .py or .ps1 in .gsd/checks/ run here with the phase number).$nl$nl") }
        else { [void]$body.Append("None.$nl$nl") }
    }
    }

    # --- write
    $result = if ($st.f -gt 0) { "fail" } else { "pass" }
    $text = "---${nl}phase: $phase${nl}generated_by: gsd-hyb precheck${nl}commit: $commit${nl}shell: $shellLabel${nl}result: $result${nl}---$nl$nl" +
        "# Phase $phase precheck$nl$nl" +
        "Evidence gathered by running commands, not by a model (gsd-hyb precheck, $((Get-NowIso).Substring(0, 10))).$nl" +
        "While ``commit:`` matches HEAD, a PASS is evidence for the task it names: cite it instead of$nl" +
        "running the command again. Every FAIL, TIMEOUT and NOT A COMMAND needs a look. Must-haves are$nl" +
        "still judged by the verifier.$nl$nl" +
        "Summary: $($st.p) pass, $($st.f) fail, $($st.m) manual, $($st.s) skipped.$nl$nl" +
        ($body.ToString() -replace '\n+$', '') + $nl
    Write-Text (Join-Path $dir "PRECHECK.md") $text
    return ,(@("precheck: $($st.p) pass, $($st.f) fail, $($st.m) manual, $($st.s) skipped -> .gsd/phases/$phase/PRECHECK.md") + @($script:fails))
}

function Invoke-Precheck {
    $o = Get-Opts $Rest
    $phase = Get-PhaseArg $o "usage: precheck --phase <N> [--timeout <seconds>]"
    $to = Get-OptValue $o "timeout"; if ($to -eq "") { $to = "300" }
    if ($to -notmatch '^[1-9][0-9]*$') { Fail "--timeout must be a number of seconds" }
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    if (-not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$phase") -PathType Container)) { Fail "phase directory not found: .gsd/phases/$phase" }
    Add-UsageSnapshot $phase "precheck" | Out-Null
    $conf = Read-Conf $ConfPath
    foreach ($l in (Invoke-PrecheckRun $conf $phase ([int]$to))) { Write-Host $l }
    $rnote = Get-RolesNote $conf $phase
    if ($rnote -ne "") { Write-Host "${rnote}: there is no evidence from them, say so in the verification" }
}

# ---- plan-check: zero-token checks of a phase's plans before /execute
# the phase's **Profile:** list from ROADMAP.md
function Get-RoadmapProfiles([string]$phase) {
    foreach ($ph in (Get-RoadmapPhases)) {
        if ($ph.num -ceq $phase) { return ,@((($ph.profile -replace '[,\[\]]', ' ').Trim() -split '\s+') | Where-Object { $_ -ne "" }) }
    }
    return ,@()
}
# writes .gsd/phases/<N>/PLAN-CHECK.md; returns @{ lines; ok; retry }
function Invoke-PlanCheckRun($conf, [string]$phase) {
    $dir = Join-Path $Root ".gsd/phases/$phase"
    $d = Get-ProfDefault $conf; $allowed = Get-ProfAllowed $conf; $rp = Get-RoadmapProfiles $phase
    $bash = Get-CheckBash
    $errs = @(); $warns = @(); $np = 0; $nt = 0; $wf = @(); $ctl = @()
    foreach ($f in (Get-PhaseFiles $phase '-PLAN\.md$')) {
        if (Test-Path -LiteralPath (Join-Path $dir ($f.Substring(0, $f.Length - 8) + "-SUMMARY.md")) -PathType Leaf) { continue }
        $np++
        $pp = Join-Path $dir $f
        $w = Get-FrontValue $pp "wave"; $p = Get-FrontValue $pp "profile"
        $cpf = if ($p -ne "") { $p } else { $d }; if ($cpf -ceq "auto") { $cpf = "" }
        $ctl += "$f`t$cpf`t"
        if ($w -eq "") { $errs += "${f}: no wave: in the frontmatter" }
        $ag = Get-FrontValue $pp "agent"
        if ($ag -ceq "artist") { if ((Get-C $conf "artist") -cne "on") { $errs += "${f}: agent: artist, but the image agent is off (artist=on in the config, or make the images checkpoint tasks)" } }
        elseif ($ag -ne "") { $errs += "${f}: unknown agent: '$ag' (only artist)" }
        if ($p -eq "") { if ($d -ceq "auto") { $errs += "${f}: no profile: and project.profile is auto" } }
        elseif ($allowed -cnotcontains $p) { $errs += "${f}: profile '$p' is not in project.profiles ($(Join-Commas $allowed))" }
        elseif ($rp.Count -gt 0 -and $rp -cnotcontains $p) { $warns += "${f}: profile '$p' is not on the roadmap's Profile line for phase $phase ($(Join-Commas $rp)): the objective should say why" }
        $tasks = Get-PlanTasks $pp
        foreach ($task in $tasks) {
            foreach ($x in $task.files) {
                $ctl += "$f`t$cpf`t$x"
                foreach ($e in $wf) { if ($e.w -ceq $w -and $e.x -ceq $x -and $e.f -cne $f) { $errs += "$x is in $($e.f) and $f, both wave ${w}: plans of one wave run in parallel"; break } }
                $wf += ,@{ w = $w; x = $x; f = $f }
            }
            $nt++
            $tt = "$f / $($task.name)"
            if ($task.type -clike "*checkpoint*") { continue }
            if (-not $task.done) { $warns += "${tt}: no <done>" }
            if ($task.files.Count -eq 0) { $warns += "${tt}: no <files>" }
            if ($task.cmd.Count -eq 0) { $errs += "${tt}: no <verify>"; continue }
            $vs = Split-Verify $task.cmd
            if ($vs.extra) { $warns += "${tt}: lines after a manual: or rubric: line are never run (put the commands before it)" }
            if ($vs.cmd.Count -eq 0 -or -not $bash) { continue }
            $cmd = $vs.cmd -join "`n"
            if ((Invoke-Check $bash $cmd 30 "" -SyntaxOnly).code -ne 0) { $errs += "${tt}: <verify> is not valid bash (keep only the command there; the expected result goes in <done>)"; continue }
            $word = ""; foreach ($l in $vs.cmd) { if ($l.Trim() -ne "") { $word = ($l.Trim() -split '\s+')[0]; break } }
            if ($word -match '[/=\\]') { continue }
            if ((Invoke-Check $bash ("command -v " + (Get-QuotedSh $word)) 30 "").code -ne 0) { $warns += "${tt}: '$word' is not a command on this machine" }
        }
        if ($tasks.Count -eq 0) { $errs += "${f}: no <task> blocks" }
        if ($tasks.Count -gt 3) { $warns += "${f}: $($tasks.Count) tasks (GSD plans have 2-3)" }
    }
    if ($np -eq 0) { $errs += "no plans to check (every *-PLAN.md without a SUMMARY)" }
    # contracts between profiles (CONTRACTS.md): a mixed phase lists the files its profiles share
    $cpy = Get-CheckPython
    if ($cpy -ne "") {
        $ctf = New-TempFile (Join-Lines $ctl)
        $crp = if ($rp.Count -gt 0) { $rp -join "," } else { "-" }
        foreach ($l in @(Invoke-PyTool $cpy "contracts.py" @("plan", $Root, $ctf, $crp))) {
            if ($l.StartsWith("E`t")) { $errs += $l.Substring(2) }
            elseif ($l.StartsWith("W`t")) { $warns += $l.Substring(2) }
            elseif ($l.StartsWith("C`t")) {
                $parts = $l.Substring(2).Split([char[]]"`t", 2)
                if ($bash -and (Invoke-Check $bash $parts[1] 30 "" -SyntaxOnly).code -ne 0) { $errs += "CONTRACTS.md, contract '$($parts[0])': its Check is not valid bash (only the command; write a | inside a cell as \|)" }
            }
        }
        Remove-Item -Force -LiteralPath $ctf -ErrorAction SilentlyContinue
    } elseif (Test-Path -LiteralPath (Join-Path $Root "CONTRACTS.md") -PathType Leaf) { $warns += "contracts: not checked (needs Python 3)" }
    # new packages: deps: in one wave-1 plan, each in the Dependencies table of RESEARCH.md
    if (Test-DepsPhase $conf $phase) {
        if (Test-DepsPy) {
            foreach ($l in @(Invoke-DepTool @("plan-check", $Root, $phase, (Get-DepsRegistryFlag $conf), (Get-DepsSkip $conf)))) {
                if ($l.StartsWith("E`t")) { $errs += $l.Substring(2) } elseif ($l.StartsWith("W`t")) { $warns += $l.Substring(2) }
            }
        } else { $warns += "deps: not checked (needs Python 3)" }
    }
    # <reuse>: every definition a task names exists (or a plan of the phase creates its file)
    if (Test-ReusePhase $conf $phase) {
        if (Test-DepsPy) {
            foreach ($l in @(Invoke-PyTool $script:CodePy "indextools.py" @("reuse-check", $Root, $phase))) {
                if ($l.StartsWith("E`t")) { $errs += $l.Substring(2) }
            }
        } else { $warns += "reuse: not checked (needs Python 3)" }
    }
    # BASELINE.md first (once, code untouched): its <kind>_gsd says whether the project's own linter
    # reaches GSD's files; then a plan must exclude them
    $bl = @(Write-CodeBaseline $conf $phase)
    $bf = Join-Path $dir "BASELINE.md"
    if ((Test-Path -LiteralPath $bf) -and ((Get-Content -LiteralPath $bf -Raw -Encoding UTF8) -match '(?m)^(lint|typecheck)_gsd: ')) {
        if ($null -eq $script:CodePy -or $script:CodePy -eq "") { $script:CodePy = Get-CheckPython }
        if ($script:CodePy -ne "") {
            foreach ($l in @(Invoke-CodeTool @("gsd-scope", $Root, $phase))) {
                if ($l.StartsWith("E`t")) { $errs += $l.Substring(2) }
            }
        }
    }
    $status = if ($errs.Count -gt 0) { "issues_found" } else { "passed" }
    # attempt = failed checks in a row; plan_check.retries says how many planner fixes are allowed
    $md = Join-Path $dir "PLAN-CHECK.md"
    $attempt = 1
    if ((Get-FrontValue $md "status") -ceq "issues_found") {
        $a = Get-FrontValue $md "attempt"; if ($a -match '^[0-9]+$') { $attempt = [int]$a + 1 } else { $attempt = 2 }
    }
    $retries = Get-C $conf "plan_check.retries"; if ($retries -eq "") { $retries = "0" }
    $nl = "`n"
    $s = "---${nl}phase: $phase${nl}checked: $(Get-NowIso)${nl}status: $status${nl}attempt: $attempt${nl}errors: $($errs.Count)${nl}warnings: $($warns.Count)${nl}---${nl}${nl}"
    $s += "# Plan check: phase $phase${nl}${nl}$np plan(s), $nt task(s). Errors must be fixed before /execute; warnings are for the${nl}planner to judge.${nl}${nl}## Errors${nl}${nl}"
    if ($errs.Count -gt 0) { foreach ($x in $errs) { $s += "- $x$nl" } } else { $s += "None.$nl" }
    $s += "${nl}## Warnings${nl}${nl}"
    if ($warns.Count -gt 0) { foreach ($x in $warns) { $s += "- $x$nl" } } else { $s += "None.$nl" }
    Write-Text $md $s
    $lines = @("plan-check: $np plan(s), $nt task(s), $($errs.Count) error(s), $($warns.Count) warning(s) -> .gsd/phases/$phase/PLAN-CHECK.md")
    $lines += $bl
    foreach ($x in $errs) { $lines += "  - ERROR $x" }
    foreach ($x in $warns) { $lines += "  - warning: $x" }
    $retry = $false
    if ($errs.Count -gt 0) {
        if ($attempt -le [int]$retries) {
            $retry = $true
            $lines += "next: fix the plans once: run the planner again for phase $phase with the task `"fix the plans; the problems are in .gsd/phases/$phase/PLAN-CHECK.md`", then run plan-check again"
        } else { $lines += "next: stop before /execute and show these errors to the user (no planner retries left)" }
    }
    return @{ lines = $lines; ok = ($errs.Count -eq 0); retry = $retry }
}
# runs tools/asset.py from the project root; returns its output lines (stdout and stderr)
function Invoke-AssetTool([string]$py, [string[]]$toolArgs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py
    $psi.Arguments = ((@((Join-Path $RuntimeDir "tools/asset.py")) + $toolArgs) | ForEach-Object { ConvertTo-WinArg $_ }) -join " "
    $psi.WorkingDirectory = $Root; $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8; $psi.StandardErrorEncoding = $Utf8
    $psi.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8"
    $p = [Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    $script:AssetExit = $p.ExitCode
    return @((($so.Result + $se.Result) -replace "`r", "") -split "`n" | Where-Object { $_ -ne "" })
}
# asset --from <image> --to <path> [--size WxH] [--fit cover|contain] [--format F]: copy a generated
# image into the project at its ASSETS.md size and format (tools/asset.py, Python with Pillow)
function Invoke-Asset {
    $o = Get-Opts $Rest
    $u = "usage: asset --from <image> --to <path> [--size WxH] [--fit cover|contain] [--format png|jpg|webp]"
    $from = Get-OptValue $o "from"; $to = Get-OptValue $o "to"
    if ($from -eq "" -or $to -eq "") { Fail $u }
    $py = Get-CheckPython; if ($py -eq "") { Fail "asset needs Python with Pillow: pip install pillow" }
    $size = Get-OptValue $o "size"; if ($size -eq "") { $size = "-" }
    $fit = Get-OptValue $o "fit"; if ($fit -eq "") { $fit = "cover" }
    $fmt = Get-OptValue $o "format"; if ($fmt -eq "") { $fmt = "-" }
    foreach ($l in @(Invoke-AssetTool $py @("convert", $from, $to, $size, $fit, $fmt))) { Write-Host $l }
    exit $script:AssetExit
}

function Invoke-PlanCheck {
    $o = Get-Opts $Rest
    $phase = Get-PhaseArg $o "usage: plan-check --phase <N>"
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    if (-not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$phase") -PathType Container)) { Fail "phase directory not found: .gsd/phases/$phase" }
    $r = Invoke-PlanCheckRun (Read-Conf $ConfPath) $phase
    foreach ($l in $r.lines) { Write-Host $l }
    if (-not $r.ok) { exit 1 }
}

# ---- code tools (code and data profiles): the project's own linter, type checker, tests and
# formatter (keys code.lint, code.typecheck, code.test, code.format). gsd-hyb never installs them.
# tools/codetools.py does the text work (detection, problem keys, comparison), so both scripts
# give the same bytes; the scripts run the commands and git.
$CodeKinds = @("lint", "typecheck", "test", "format")
$script:CodePy = $null; $script:CodeDet = @()
# true when the config has a code.* key (a gsd-hyb 1.1 config has none: tools off)
function Test-CodeKeys($conf) { foreach ($k in $CodeKinds) { if ($conf.Contains("code.$k")) { return $true } } return $false }
# runs a Python tool of tools/ from the project root; returns its output lines (stdout and stderr)
function Invoke-PyTool([string]$py, [string]$tool, [string[]]$toolArgs, [switch]$Raw) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py
    $psi.Arguments = ((@((Join-Path $RuntimeDir "tools/$tool")) + $toolArgs) | ForEach-Object { ConvertTo-WinArg $_ }) -join " "
    $psi.WorkingDirectory = $Root; $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8; $psi.StandardErrorEncoding = $Utf8
    $psi.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8"
    $p = [Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    if ($Raw) { return (($so.Result + $se.Result) -replace "`r", "") }
    return @((($so.Result + $se.Result) -replace "`r", "") -split "`n" | Where-Object { $_ -ne "" })
}
function Invoke-CodeTool([string[]]$toolArgs) { return @(Invoke-PyTool $script:CodePy "codetools.py" $toolArgs) }
# in an Antigravity subagent worktree, link the project's ignored environment folders (.venv, venv,
# node_modules), which Antigravity does not copy, so the project's tools run (once per run)
$script:EnvLinked = $false
function Invoke-EnvLink {
    if ($script:EnvLinked) { return }
    $script:EnvLinked = $true
    if ($null -eq $script:CodePy -or $script:CodePy -eq "") { $script:CodePy = Get-CheckPython }
    if ($script:CodePy -eq "") { return }
    $ag = [IO.Path]::GetFullPath((Join-Path $HOME ".gemini/antigravity/worktrees"))
    foreach ($l in (Invoke-CodeTool @("envlink", $Root, $ag))) { [Console]::Error.WriteLine($l) }
}
# find Python and detect the project's tools once per run
function Initialize-Code {
    Invoke-EnvLink
    if ($null -eq $script:CodePy -or $script:CodePy -eq "") { $script:CodePy = Get-CheckPython }
    if ($script:CodePy -ne "" -and $script:CodeDet.Count -eq 0) { $script:CodeDet = @(Invoke-CodeTool @("detect", $Root, $script:CodePy)) }
}
# @{ state = off | none | nopy | auto | set; cmd; src }
function Resolve-Code($conf, [string]$kind) {
    $v = Get-C $conf "code.$kind"
    if ($v -eq "" -or $v -ceq "off") { return @{ state = "off"; cmd = ""; src = "" } }
    if ($v -cne "auto") { return @{ state = "set"; cmd = $v; src = "config" } }
    if ($script:CodePy -eq "") { return @{ state = "nopy"; cmd = ""; src = "" } }
    foreach ($l in $script:CodeDet) {
        $f = $l -split "`t"
        if ($f[0] -cne $kind) { continue }
        if ($f.Count -lt 2 -or $f[1] -eq "") { return @{ state = "none"; cmd = ""; src = "" } }
        $src = ""; if ($f.Count -gt 2) { $src = $f[2] }
        return @{ state = "auto"; cmd = $f[1]; src = $src }
    }
    return @{ state = "none"; cmd = ""; src = "" }
}
# true when a plan of the phase has the code or data profile
function Test-CodeProfilePhase($conf, [string]$phase) {
    $d = Get-ProfDefault $conf
    foreach ($f in (Get-PhaseFiles $phase '-PLAN\.md$')) {
        $p = Get-FrontValue (Join-Path $Root ".gsd/phases/$phase/$f") "profile"; if ($p -eq "") { $p = $d }
        if ($p -ceq "code" -or $p -ceq "data") { return $true }
    }
    return $false
}
# true when code tools apply (code.* keys, and a code or data plan in the phase)
function Test-CodePhase($conf, [string]$phase) { return ((Test-CodeKeys $conf) -and (Test-CodeProfilePhase $conf $phase)) }
# the base commit of BASELINE.md when git knows it, else ""
function Get-CodeBase([string]$phase) {
    $c = Get-FrontValue (Join-Path $Root ".gsd/phases/$phase/BASELINE.md") "commit"
    if ($c -eq "") { return "" }
    if (@(Get-GitLines $Root @("rev-parse", "-q", "--verify", "$c^{commit}")).Count -eq 0) { return "" }
    return $c
}
# strings in byte order, without duplicates and empty ones (as LC_ALL=C sort -u)
function Get-SortedUnique($items) {
    [string[]]$a = @($items | Where-Object { $_ -ne "" })
    [Array]::Sort($a, [StringComparer]::Ordinal)
    $out = @(); $prev = $null
    foreach ($x in $a) { if ($null -eq $prev -or $x -cne $prev) { $out += $x }; $prev = $x }
    return $out
}
function Join-Lines($a) { $a = @($a); if ($a.Count -eq 0) { return "" } return (($a -join "`n") + "`n") }
function New-TempFile([string]$text) {
    $p = Join-Path ([IO.Path]::GetTempPath()) ("gsd-hyb-code-" + [guid]::NewGuid().ToString("N") + ".txt")
    Write-Text $p $text
    return $p
}
# project files changed since the base (since HEAD when ""), plus untracked ones; .gsd/ and .agents/ excluded
function Get-CodeChanged([string]$base) {
    $b = $base; if ($b -eq "") { $b = "HEAD" }
    $all = @(Get-GitLines $Root @("diff", "--name-only", $b)) + @(Get-GitLines $Root @("ls-files", "--others", "--exclude-standard"))
    $keep = @($all | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ -cnotmatch '^\.(gsd|agents|agent|gemini|gsd-hyb)/' -and (Test-Path -LiteralPath (Join-Path $Root $_) -PathType Leaf) })
    return @(Get-SortedUnique $keep)
}
# existing files named in the <files> of the phase's plans
function Get-PhasePlanFiles([string]$phase) {
    $all = @()
    foreach ($f in (Get-PhaseFiles $phase '-PLAN\.md$')) {
        foreach ($task in (Get-PlanTasks (Join-Path $Root ".gsd/phases/$phase/$f"))) {
            foreach ($x in $task.files) {
                if ($x.StartsWith("/") -or $x -match '^[A-Za-z]:' -or $x.Contains("*")) { continue }
                if (Test-Path -LiteralPath (Join-Path $Root $x) -PathType Leaf) { $all += $x }
            }
        }
    }
    return @(Get-SortedUnique $all)
}
# run a code tool from the project root in bash; @{ code; out }
function Invoke-CodeCmd([string]$cmd, [int]$to) {
    $bash = Get-CheckBash
    if (-not $bash) { return @{ code = 127; out = "bash not found: the code tools run in bash (Git Bash on Windows)" } }
    return (Invoke-Check $bash ("exec 2>&1`n" + $cmd) $to "")
}

# write .gsd/phases/<N>/BASELINE.md once, while the phase's code is untouched (plan-check runs
# before /execute); returns the report line
function Write-CodeBaseline($conf, [string]$phase) {
    if (-not ((Test-CodePhase $conf $phase) -or (Test-DepsPhase $conf $phase) -or (Test-ReusePhase $conf $phase))) { return @() }
    $f = Join-Path $Root ".gsd/phases/$phase/BASELINE.md"
    if (Test-Path -LiteralPath $f) { return @() }
    $h = @(Get-GitLines $Root @("rev-parse", "--short", "HEAD")); if ($h.Count -eq 0) { return @() }
    $base = $h[0]
    Initialize-Code
    $nl = "`n"; $fm = ""; $secs = ""; $sum = @()
    foreach ($kind in @("lint", "typecheck")) {
        $r = Resolve-Code $conf $kind
        $s = $r.state
        if (@("off", "none", "nopy") -cnotcontains $s -and $script:CodePy -eq "") { $s = "nopy" }
        if (@("off", "none", "nopy") -ccontains $s) { $fm += "${kind}: $s$nl"; $sum += "$kind $s"; continue }
        $res = Invoke-CodeCmd $r.cmd 300
        $outf = New-TempFile $res.out
        $keys = @(Invoke-CodeTool @("problems", $Root, $outf))
        $ng = @(Invoke-CodeTool @("gsd-count", $Root, $outf))
        Remove-Item -Force -LiteralPath $outf -ErrorAction SilentlyContinue
        $fm += "${kind}: $($r.cmd)$nl${kind}_exit: $($res.code)$nl"
        if ($ng.Count -gt 0 -and $ng[0] -match '^[0-9]+$' -and [int]$ng[0] -gt 0) { $fm += "${kind}_gsd: $($ng[0])$nl" }
        $secs += "## $kind ($($keys.Count) problem(s), exit $($res.code))$nl$nl~~~~$nl" + ($keys -join $nl) + "$nl~~~~$nl$nl"
        $sum += "$kind $($keys.Count) problem(s)"
    }
    $text = "---${nl}phase: $phase${nl}generated_by: gsd-hyb plan-check${nl}commit: $base$nl$fm---$nl$nl" +
        "# Phase $phase baseline$nl${nl}The code before the phase's plans ran, written once by plan-check (a gap-closure re-plan keeps${nl}" +
        "it). precheck counts a lint or type problem as new only when it is not listed here; the lists hold${nl}" +
        "file and message without positions.$nl"
    if ($secs -ne "") { $text += $nl + ($secs -replace '\n+$', '') + $nl }
    Write-Text $f $text
    return @("baseline: commit $base; $($sum -join ', ') -> .gsd/phases/$phase/BASELINE.md")
}

# the end-of-wave formatter, on the phase's changed files that have no uncommitted changes;
# commits style(phase-N) when it changed something; returns the report line
function Invoke-CodeFormat($conf, [string]$phase) {
    if (-not (Test-CodePhase $conf $phase)) { return @() }
    Initialize-Code
    $r = Resolve-Code $conf "format"
    if ($r.state -ceq "off" -or $r.state -ceq "none") { return @() }
    if ($r.state -ceq "nopy") { return @("format: skipped (code.format=auto needs Python 3)") }
    if ($script:CodePy -eq "") { return @("format: skipped (needs Python 3)") }
    $base = Get-CodeBase $phase
    if ($base -ne "") { $cand = @(Get-CodeChanged $base) } else { $cand = @(Get-PhasePlanFiles $phase) }
    $clean = @($cand | Where-Object { @(Get-GitLines $Root @("status", "--porcelain", "--", $_)).Count -eq 0 })
    $ff = New-TempFile (Join-Lines $clean)
    $arr = @(Invoke-CodeTool @("format-files", $r.cmd, $ff))
    Remove-Item -Force -LiteralPath $ff -ErrorAction SilentlyContinue
    if ($arr.Count -eq 0) { return @("format: nothing to format") }
    $q = ""; foreach ($x in $arr) { $q += " " + (Get-QuotedSh $x) }
    $res = Invoke-CodeCmd ($r.cmd + $q) 300
    if ($res.code -ne 0) {
        Get-GitLines $Root (@("checkout", "-q", "--") + $arr) | Out-Null
        $t = Get-OutTail $res.out 1; $t1 = ""; if ($t.Count -gt 0) { $t1 = $t[0] }
        return @("format: failed (exit $($res.code)), files restored: $t1")
    }
    $changed = @(Get-GitLines $Root (@("status", "--porcelain", "--") + $arr)).Count
    if ($changed -eq 0) { return @("format: no change ($($arr.Count) file(s))") }
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try {
        & git -C $Root add -- @arr 2>$null | Out-Null; $rc = $LASTEXITCODE
        if ($rc -eq 0) { & git -C $Root commit -q -m "style(phase-$phase): format changed files" -- @arr 2>$null | Out-Null; $rc = $LASTEXITCODE }
    } finally { $ErrorActionPreference = $prev }
    if ($rc -ne 0) { return @("WARNING: format changed $changed file(s) but could not commit them (commit them yourself)") }
    $h = @(Get-GitLines $Root @("rev-parse", "--short", "HEAD"))
    return @("format: $changed file(s) reformatted, committed style(phase-$phase) ($($h[0]))")
}

# lint [--phase N] [file...]: the project's linter and type checker on the given files (default:
# the files changed since the phase's base, or since HEAD); with --phase, only problems new since
# the phase start. Run by the executor before each task commit.
function Invoke-Lint {
    $u = "usage: lint [--phase <N>] [file...]"
    $o = Get-Opts $Rest
    $extra = @($o.Keys | Where-Object { $_ -ne "_" -and $_ -ne "phase" })
    if ($extra.Count -gt 0) { Fail $u }
    $phase = ""
    if ($o.ContainsKey("phase")) {
        if ($o["phase"] -is [bool]) { Fail $u }
        $phase = [string]$o["phase"]; if ($phase -notmatch '^[0-9]+(\.[0-9]+)?$') { Fail $u }
    }
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    $conf = Read-Conf $ConfPath
    $bad = $false
    if (Test-CodeKeys $conf) { if (-not (Invoke-LintCode $conf $phase @($o["_"]))) { $bad = $true } }
    else { Write-Host "lint: off (no code.* keys in the config: set code.lint=auto to use the project's linter)" }
    if ($phase -ne "" -and (Test-DepsOn $conf)) {
        $g = Invoke-DepsGuard $conf $phase
        foreach ($l in $g.lines) { Write-Host $l }
        if (-not $g.ok) { $bad = $true }
    }
    if ($bad) { exit 1 }
}

# the linter and type checker part of lint; returns $true when there is no problem
function Invoke-LintCode($conf, [string]$phase, $given) {
    Initialize-Code
    $base = ""; $bfile = "-"
    if ($phase -ne "") { $base = Get-CodeBase $phase; if ($base -ne "") { $bfile = Join-Path $Root ".gsd/phases/$phase/BASELINE.md" } }
    $given = @($given)
    if ($given.Count -gt 0) {
        $fl = @(Get-SortedUnique @($given | ForEach-Object { $x = ([string]$_).Replace("`r", "").Replace("\", "/"); if ($x.StartsWith("./")) { $x = $x.Substring(2) }; $x }))
    } else { $fl = @(Get-CodeChanged $base) }
    $filesf = New-TempFile (Join-Lines $fl)
    $lab = "problem(s)"; if ($base -ne "") { $lab = "new problem(s) since the phase start" }
    $any = $false; $bad = $false
    foreach ($kind in @("lint", "typecheck")) {
        $r = Resolve-Code $conf $kind
        if ($r.state -ceq "off" -or $r.state -ceq "none") { continue }
        if ($r.state -ceq "nopy") { Write-Host "${kind}: skipped (code.$kind=auto needs Python 3 to detect the tool)"; continue }
        if ($script:CodePy -eq "") { Write-Host "${kind}: skipped (needs Python 3)"; continue }
        $any = $true
        $res = Invoke-CodeCmd $r.cmd 300
        if ($res.code -eq 0) { Write-Host "${kind}: ok ($($r.cmd))"; continue }
        if ($res.code -eq 124) { Write-Host "${kind}: TIMEOUT after 300s ($($r.cmd))"; $bad = $true; continue }
        if ($res.code -eq 127) {
            Write-Host "${kind}: NOT A COMMAND (exit 127): $($r.cmd)"
            foreach ($x in (Get-OutTail $res.out 3)) { Write-Host "  $x" }
            $bad = $true; continue
        }
        $outf = New-TempFile $res.out
        $cmp = @(Invoke-CodeTool @("compare", $Root, $outf, $filesf, $bfile, $kind))
        Remove-Item -Force -LiteralPath $outf -ErrorAction SilentlyContinue
        $tot = 0; $nnew = 0; $ngsd = 0
        if ($cmp.Count -gt 0 -and $cmp[0] -match '^#compare (\d+) (\d+) (\d+) (\d+)(?: (\d+))?') { $tot = [int]$Matches[1]; $nnew = [int]$Matches[3]; if ($Matches[5]) { $ngsd = [int]$Matches[5] } }
        if ($nnew -gt 0) {
            $bad = $true; Write-Host "${kind}: $nnew $lab in $($fl.Count) file(s) ($($r.cmd))"
            foreach ($x in @($cmp | Select-Object -Skip 1 -First 30)) { Write-Host "  $x" }
            if ($nnew -gt 30) { Write-Host "  (+$($nnew - 30) more)" }
        } elseif ($tot -gt 0) { Write-Host "${kind}: ok in $($fl.Count) file(s) ($tot problem(s) in other files or from before the phase)" }
        elseif ($ngsd -gt 0) { Write-Host "${kind}: ok in $($fl.Count) file(s) ($ngsd problem(s) only in GSD and gsd-hyb files: exclude .agent/, .agents/, .gemini/ and .gsd/ from the $kind)" }
        else {
            $bad = $true; Write-Host "${kind}: FAIL (exit $($res.code)), no problem names a project file; last lines:"
            foreach ($x in (Get-OutTail $res.out 5)) { Write-Host "  $x" }
        }
    }
    # new rule suppressions in the checked files: said now, while the executor can still give the
    # reason in its summary (the verifier opens a gap for one without it)
    if ($any -and $base -ne "") {
        $df = New-TempFile ""
        Get-GitLines $Root @("diff", "-U0", "--no-color", "--no-ext-diff", "--output=$df", $base) | Out-Null
        $unf = New-TempFile (Join-Lines @(Get-GitLines $Root @("ls-files", "--others", "--exclude-standard")))
        $sup = @(Invoke-CodeTool @("suppressions", $Root, $df, $unf, $filesf))
        Remove-Item -Force -LiteralPath $df, $unf -ErrorAction SilentlyContinue
        if ($sup.Count -gt 0) {
            Write-Host "suppressions: $($sup.Count) new in the checked files: write each one's reason in your plan's SUMMARY (a `"## Rule Suppressions`" list), or the verifier opens a gap"
            foreach ($x in @($sup | Select-Object -First 20)) { Write-Host "  $x" }
            if ($sup.Count -gt 20) { Write-Host "  (+$($sup.Count - 20) more)" }
        }
    }
    Remove-Item -Force -LiteralPath $filesf -ErrorAction SilentlyContinue
    if (-not $any) { Write-Host "lint: off (code.lint and code.typecheck are off or found nothing to run)" }
    return (-not $bad)
}

# ---- checkpoints: an executor that stops before its plan is done (checkpoint or blocked) writes
# .gsd/phases/N/<n>-CHECKPOINT.md (status: open). "checkpoint --answer" records the user's answer
# (status: answered); the next run of that plan continues from it (claude-run adds the
# continuation line itself; Gemini gets it in the invocation); the plan's SUMMARY makes it resolved.

# "2" for .gsd/phases/1/2-PLAN.md
function Get-PlanId([string]$p) {
    $b = $p.Replace("\", "/"); $b = $b.Substring($b.LastIndexOf("/") + 1)
    if ($b.EndsWith("-PLAN.md", [StringComparison]::Ordinal)) { $b = $b.Substring(0, $b.Length - 8) }
    return $b
}
# set a frontmatter key (added before the closing --- when missing; a frontmatter is added when the
# file has none). Line endings become LF.
function Set-FrontValue([string]$path, [string]$k, [string]$v) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in @(Get-Lines $path)) { $lines.Add($l) }
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq "") { $lines.RemoveAt($lines.Count - 1) }
    $out = New-Object System.Collections.Generic.List[string]
    if ($lines.Count -eq 0 -or $lines[0] -cne "---") {
        $out.Add("---"); $out.Add("${k}: $v"); $out.Add("---"); $out.Add("")
        foreach ($l in $lines) { $out.Add($l) }
    } else {
        $fm = $true; $done = $false; $out.Add("---")
        for ($i = 1; $i -lt $lines.Count; $i++) {
            $l = $lines[$i]
            if ($fm -and $l -ceq "---") { if (-not $done) { $out.Add("${k}: $v") }; $fm = $false; $out.Add($l); continue }
            if ($fm -and $l.StartsWith("${k}:", [StringComparison]::Ordinal)) { $out.Add("${k}: $v"); $done = $true; continue }
            $out.Add($l)
        }
    }
    Write-Text $path (($out -join "`n") + "`n")
}
# open | answered | resolved (open when the file does not say)
function Get-CpStatus([string]$path) {
    $s = Get-FrontValue $path "status"
    if ($s -ceq "answered" -or $s -ceq "resolved") { return $s }
    return "open"
}
# a checkpoint whose plan has its SUMMARY is resolved
function Update-Checkpoints([string]$phase) {
    $d = Join-Path $Root ".gsd/phases/$phase"
    foreach ($f in (Get-PhaseFiles $phase '-CHECKPOINT\.md$')) {
        $sum = Join-Path $d ($f.Substring(0, $f.Length - 14) + "-SUMMARY.md")
        if ((Test-Path -LiteralPath $sum -PathType Leaf) -and (Get-CpStatus (Join-Path $d $f)) -cne "resolved") { Set-FrontValue (Join-Path $d $f) "status" "resolved" }
    }
}
# copy checkpoint files written in a subagent worktree that the project lacks or has an older copy of
function Sync-Checkpoints([string]$phase) {
    $out = @()
    foreach ($wt in @(Get-Worktrees)) {
        $wd = Join-Path $wt.path ".gsd/phases/$phase"
        if (-not (Test-Path -LiteralPath $wd -PathType Container)) { continue }
        foreach ($fi in @(Get-ChildItem -LiteralPath $wd -File | Where-Object { $_.Name -clike "*-CHECKPOINT.md" })) {
            $rel = ".gsd/phases/$phase/$($fi.Name)"; $dst = Join-Path $Root $rel
            if (-not (Test-Path -LiteralPath $dst -PathType Leaf) -or $fi.LastWriteTimeUtc -gt (Get-Item -LiteralPath $dst).LastWriteTimeUtc) {
                Copy-Item -LiteralPath $fi.FullName -Destination $dst -Force
                $out += "checkpoint: $rel copied from worktree $($wt.branch)"
            }
        }
    }
    return $out
}
# the first line of the answer, "" when there is none
function Get-CpAnswerLine([string]$path) {
    $f = $false
    foreach ($l in @(Get-Lines $path)) {
        $l = $l.TrimEnd("`r")
        if ($f -and $l.StartsWith("## ", [StringComparison]::Ordinal)) { return "" }
        if ($f -and $l.Trim() -ne "") { return $l }
        if ($l -ceq "## Answer") { $f = $true }
    }
    return ""
}
# how to resume a plan whose checkpoint is answered
function Get-CpNext($conf, [string]$phase, [string]$id) {
    return (Get-CpResume $conf $phase $id) + "; when it has its SUMMARY, run lint-artifacts --phase $phase"
}

function Get-CpResume($conf, [string]$phase, [string]$id) {
    if ((Get-FrontValue (Join-Path $Root ".gsd/phases/$phase/$id-PLAN.md") "agent") -ceq "artist") {
        return "resume plan $id alone, in the project (workspace mode inherit): invoke gsd-hyb-artist with its usual invocation plus the line ``continuation: .gsd/phases/$phase/$id-CHECKPOINT.md``"
    }
    if ((Get-C $conf "executor.engine") -ceq "claude") {
        return "resume plan $id alone: run claude-run --role executor --phase $phase --plan .gsd/phases/$phase/$id-PLAN.md (the same command as before; it continues from the checkpoint)"
    }
    return "resume plan $id alone, in the project (workspace mode inherit): invoke gsd-executor with its usual invocation plus the line ``continuation: .gsd/phases/$phase/$id-CHECKPOINT.md``"
}
# the checkpoint file, from claude-run's reply
function Write-CpFile([string]$path, [string]$phase, [string]$id, [string]$st, [string]$reply) {
    $ty = $st
    $mt = [regex]::Match($reply, '(?m)^[ \t]*\*\*Type:\*\*[ \t]*([A-Za-z_:-]*)')
    if ($mt.Success -and $mt.Groups[1].Value -ne "") { $ty = $mt.Groups[1].Value }
    $h = @(Get-GitLines $Root @("rev-parse", "--short", "HEAD")); $c = ""; if ($h.Count -gt 0) { $c = $h[0] }
    $nl = "`n"
    Write-Text $path ("---${nl}phase: $phase${nl}plan: $id${nl}status: open${nl}type: $ty${nl}commit: $c${nl}created: $(Get-NowIso)${nl}written_by: gsd-hyb claude-run${nl}---$nl$nl" + ($reply -replace "`r", "") + $nl)
}
# one line at the end of a wave when plans are stopped at a checkpoint
function Get-CpNote([string]$phase) {
    $no = 0; $na = 0
    foreach ($f in (Get-PhaseFiles $phase '-CHECKPOINT\.md$')) {
        $s = Get-CpStatus (Join-Path $Root ".gsd/phases/$phase/$f")
        if ($s -ceq "open") { $no++ } elseif ($s -ceq "answered") { $na++ }
    }
    if ($no + $na -gt 0) { return @("checkpoints: $no open, $na answered: run checkpoint --phase $phase before the next wave") }
    return @()
}

# checkpoint --phase N [--plan <n> --answer "<text>"]: list the phase's stopped plans, or record
# the user's answer to one of them
# At the end of a wave, one line with the next wave that has plans without a SUMMARY (the chat
# follows printed lines better than the workflow text); after the last wave, the steps that lead to
# the verification. Nothing while a checkpoint is unresolved (Get-CpNote says what to do) or when the
# phase is verified.
function Get-WaveNext([string]$phase) {
    if (@(Get-CpNote $phase).Count -gt 0) { return @() }
    $d = Join-Path $Root ".gsd/phases/$phase"
    $min = -1; $ids = @(); $np = 0; $left = 0
    foreach ($f in (Get-PhaseFiles $phase '-PLAN\.md$')) {
        $id = $f -creplace '-PLAN\.md$', ''; $np++
        if (Test-Path -LiteralPath (Join-Path $d "$id-SUMMARY.md") -PathType Leaf) { continue }
        $left++
        $w = Get-FrontValue (Join-Path $d $f) "wave"
        if ($w -cnotmatch '^[0-9]{1,6}$') { continue }
        $w = [int]$w
        if ($min -lt 0 -or $w -lt $min) { $min = $w; $ids = @($id) } elseif ($w -eq $min) { $ids += $id }
    }
    if ($min -lt 0) { if ($np -gt 0 -and $left -eq 0) { return @(Get-VerifyNext $phase) }; return @() }
    $s = ""; if ($ids.Count -gt 1) { $s = "s" }
    return @("next: wave $min (plan$s $($ids -join ', ')); when its summaries exist, run lint-artifacts --phase $phase again")
}
# the enabled optional roles (acceptance, reviewer) without their file in the phase. -Again: also
# those whose file is older than VERIFICATION.md (a gap closure came after it). A reviewer with no
# plan of its profiles has nothing to do.
function Get-RolesTodo($conf, [string]$phase, [switch]$Again) {
    $d = Join-Path $Root ".gsd/phases/$phase"; $vf = Join-Path $d "VERIFICATION.md"; $todo = @()
    foreach ($r in $ExtraRoles) {
        if (-not (Test-RoleEnabled $conf $r)) { continue }
        if ($r -ceq "reviewer" -and (Get-C $conf "reviewer") -cne "all") {
            $want = @((Get-C $conf "reviewer") -split ','); $hit = $false
            foreach ($f in (Get-PhaseFiles $phase '-PLAN\.md$')) {
                $p = Get-FrontValue (Join-Path $d $f) "profile"; if ($p -eq "") { $p = Get-ProfDefault $conf }
                if ($want -ccontains $p) { $hit = $true }
            }
            if (-not $hit) { continue }
        }
        $rf = Join-Path $d $(if ($r -ceq "acceptance") { "ACCEPTANCE.md" } else { "REVIEW.md" })
        if ((Test-Path -LiteralPath $rf -PathType Leaf) -and (-not $Again -or -not (Test-Path -LiteralPath $vf -PathType Leaf) -or
            (Get-Item -LiteralPath $rf).LastWriteTimeUtc -gt (Get-Item -LiteralPath $vf).LastWriteTimeUtc)) { continue }
        $todo += $r
    }
    return $todo
}
# the line after the last wave, until the phase is verified
function Get-VerifyNext([string]$phase) {
    if ((Get-FrontValue (Join-Path $Root ".gsd/phases/$phase/VERIFICATION.md") "status") -ceq "passed") { return @() }
    $conf = Read-Conf $ConfPath; $s = ""
    foreach ($r in @(Get-RolesTodo $conf $phase -Again)) { $s += "claude-run --role $r --phase $phase, then " }
    if ((Get-RoleEngine $conf "verifier") -ceq "claude") { $s += "claude-run --role verifier --phase $phase" }
    else { $s += "launch gsd-verifier for phase $phase" }
    return @("next: every plan of phase $phase is done but the phase is not verified: in this same turn, without stopping, $s (step 7 of .agent/workflows/execute.md)")
}
# names the enabled optional roles that did not run; "" when none
function Get-RolesNote($conf, [string]$phase) {
    $t = @(Get-RolesTodo $conf $phase); if ($t.Count -eq 0) { return "" }
    return "roles: $(Join-Commas $t) on in the config but not run for phase $phase"
}
# at phase close, Get-RolesNote for the last phase with a VERIFICATION.md, and what to do
function Get-RolesOffer($conf) {
    $last = ""
    foreach ($ph in (Get-Phases)) { if (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$ph/VERIFICATION.md") -PathType Leaf) { $last = $ph } }
    if ($last -eq "") { return "" }
    $t = Get-RolesNote $conf $last; if ($t -eq "") { return "" }
    $s = ""; foreach ($r in @(Get-RolesTodo $conf $last)) { $s += "claude-run --role $r --phase $last, then " }
    return "${t}: ask the user whether to run them now (${s}/verify $last)"
}

function Invoke-Checkpoint {
    $u = "usage: checkpoint --phase <N> [--plan <n> --answer `"<the user's answer>`"]"
    $o = Get-Opts $Rest
    $extra = @($o.Keys | Where-Object { @("_", "phase", "plan", "answer") -notcontains $_ })
    if ($extra.Count -gt 0 -or $o["_"].Count -gt 0) { Fail $u }
    foreach ($k in @("phase", "plan", "answer")) { if ($o.ContainsKey($k) -and ($o[$k] -is [bool] -or [string]$o[$k] -eq "")) { Fail $u } }
    $phase = [string]$o["phase"]
    if ($phase -notmatch '^[0-9]+(\.[0-9]+)?$') { Fail $u }
    if ($o.ContainsKey("plan") -ne $o.ContainsKey("answer")) { Fail $u }
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    $conf = Read-Conf $ConfPath
    $d = Join-Path $Root ".gsd/phases/$phase"
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { Fail "phase directory not found: .gsd/phases/$phase" }
    foreach ($l in @(Sync-Checkpoints $phase)) { Write-Host $l }
    Update-Checkpoints $phase
    if ($o.ContainsKey("plan")) {
        $id = Get-PlanId ([string]$o["plan"])
        if ($id -cnotmatch '^[A-Za-z0-9._-]+$') { Fail $u }
        $rel = ".gsd/phases/$phase/$id-CHECKPOINT.md"; $f = Join-Path $Root $rel
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Fail "no checkpoint for plan ${id}: $rel does not exist" }
        if ((Get-CpStatus $f) -ceq "resolved") { Fail "the checkpoint of plan $id is resolved (the plan has its SUMMARY): nothing to answer" }
        $c = Get-FrontValue $f "commit"
        if ($c -ne "") {
            if (@(Get-GitLines $Root @("rev-parse", "-q", "--verify", "$c^{commit}")).Count -gt 0) {
                $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                try { & git -C $Root merge-base --is-ancestor $c HEAD 2>$null | Out-Null; $anc = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $prev }
                if (-not $anc) {
                    $brs = @(Get-GitLines $Root @("branch", "--format=%(refname:short)", "--contains", $c)); $br = ""; if ($brs.Count -gt 0) { $br = $brs[0].TrimEnd("`r") }
                    $on = ""; if ($br -ne "") { $on = ": they are on branch $br" }
                    $mb = $br; if ($mb -eq "") { $mb = "<branch>" }
                    Fail "the completed tasks of plan $id (commit $c) are not in HEAD$on. Merge them first (git merge --no-edit $mb), then run this again"
                }
            } else { Write-Host "WARNING: commit $c of plan $id is not in this repository: the resumed executor checks git log itself" }
        }
        Set-FrontValue $f "status" "answered"; Set-FrontValue $f "answered" (Get-NowIso)
        $keep = New-Object System.Collections.Generic.List[string]
        foreach ($l in @(Get-Lines $f)) { if ($l -ceq "## Answer") { break }; $keep.Add($l) }
        while ($keep.Count -gt 0 -and $keep[$keep.Count - 1] -eq "") { $keep.RemoveAt($keep.Count - 1) }
        Write-Text $f (($keep -join "`n") + "`n`n## Answer`n`n" + ([string]$o["answer"] -replace "`r", "") + "`n")
        Write-Host "checkpoint: answer recorded -> $rel"
        Write-Host "next: $(Get-CpNext $conf $phase $id)"
        return
    }
    $no = 0; $na = 0; $nr = 0; $lines = @()
    foreach ($f in (Get-PhaseFiles $phase '-CHECKPOINT\.md$')) {
        $id = $f.Substring(0, $f.Length - 14); $rel = ".gsd/phases/$phase/$f"; $cpp = Join-Path $d $f
        $ty = Get-FrontValue $cpp "type"; if ($ty -eq "") { $ty = "checkpoint" }
        $s = Get-CpStatus $cpp
        if ($s -ceq "open") { $no++; $lines += "  open: $rel (${ty}): show it to the user, then checkpoint --phase $phase --plan $id --answer `"<the user's answer>`"" }
        elseif ($s -ceq "answered") { $na++; $lines += "  answered: ${rel}: $(Get-CpNext $conf $phase $id)" }
        else { $nr++ }
    }
    Write-Host "checkpoints: phase ${phase}: $no open, $na answered, $nr resolved"
    foreach ($l in $lines) { Write-Host $l }
    if ($no + $na -gt 0) { Write-Host "next: answer every open one, then resume each answered plan one at a time, in the project; the next wave starts when every plan of this one has its SUMMARY" }
}

# ---- dependencies (code and data profiles): new packages are chosen in research (the
# Dependencies table of RESEARCH.md) and declared by one wave-1 plan (deps: in its frontmatter).
# deps.check=on checks that contract; tools/deptools.py reads the manifests (git is read-only).
function Test-DepsOn($conf) { return ((Get-C $conf "deps.check") -ceq "on") }
# deps.check=on, and a code or data plan in the phase
function Test-DepsPhase($conf, [string]$phase) { return ((Test-DepsOn $conf) -and (Test-CodeProfilePhase $conf $phase)) }
function Test-DepsPy {
    if ($null -eq $script:CodePy -or $script:CodePy -eq "") { $script:CodePy = Get-CheckPython }
    return ($script:CodePy -ne "")
}
function Invoke-DepTool([string[]]$toolArgs) { return @(Invoke-PyTool $script:CodePy "deptools.py" $toolArgs) }
# off | dev (deps.auto; dev = a Dev package of RESEARCH.md needs no checkpoint)
function Get-DepsAuto($conf) { $a = Get-C $conf "deps.auto"; if ($a -eq "") { return "off" } return $a }
# deps.registry (on unless off): deps-check sends each new package's ecosystem, name and version to
# its public registry and to OSV.dev; deps.registry.skip names packages never sent
function Get-DepsRegistryFlag($conf) { if ((Get-C $conf "deps.registry") -ceq "off") { return "off" } return "on" }
function Test-DepsRegistryOn($conf) { return ((Test-DepsOn $conf) -and (Get-DepsRegistryFlag $conf) -ceq "on") }
function Get-DepsSkip($conf) { $x = Get-C $conf "deps.registry.skip"; if ($x -eq "") { return "-" } return $x }
# writes .gsd/phases/<N>/DEPS-CHECK.md: @{ lines; ok }
function Invoke-DepsCheckRun($conf, [string]$phase) {
    if (-not (Test-DepsPy)) { return @{ lines = @("deps-check: not run (needs Python 3)"); ok = $true } }
    $r = @(Invoke-DepTool @("deps-check", $Root, $phase, (Get-DepsSkip $conf)))
    $first = ""; if ($r.Count -gt 0) { $first = $r[0] }
    return @{ lines = @($r | Where-Object { -not $_.StartsWith("#deps-check ") }); ok = ($first -ceq "#deps-check 0") }
}
# deps-check --phase N | --package <eco>:<name>@<version>[,...]: packages on their registries (no tokens)
function Invoke-DepsCheck {
    $o = Get-Opts $Rest
    $u = "usage: deps-check --phase <N>   |   deps-check --package <ecosystem>:<name>@<version>[,...]"
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    $conf = Read-Conf $ConfPath
    $pkg = Get-OptValue $o "package"
    if ($pkg -ne "") {
        if ($pkg -eq "1" -and $o["package"] -is [bool]) { Fail $u }
        if ((Get-DepsRegistryFlag $conf) -cne "on") { Write-Host "deps-check: skipped (deps.registry=off: no registry is contacted)"; return }
        if (-not (Test-DepsPy)) { Fail "deps-check needs Python 3" }
        $r = @(Invoke-DepTool @("deps-package", $Root, $pkg, (Get-DepsSkip $conf)))
        foreach ($l in $r) { if (-not $l.StartsWith("#deps-check ")) { Write-Host $l } }
        if ($r.Count -eq 0 -or $r[0] -cne "#deps-check 0") { exit 1 }
        return
    }
    $phase = Get-PhaseArg $o $u
    if (-not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$phase") -PathType Container)) { Fail "phase directory not found: .gsd/phases/$phase" }
    if (-not (Test-DepsOn $conf)) { Write-Host "deps-check: skipped (deps.check=off)"; return }
    if ((Get-DepsRegistryFlag $conf) -cne "on") { Write-Host "deps-check: skipped (deps.registry=off: no registry is contacted)"; return }
    if (-not (Test-DepsPy)) { Fail "deps-check needs Python 3" }
    $r = Invoke-DepsCheckRun $conf $phase
    foreach ($l in $r.lines) { Write-Host $l }
    if (-not $r.ok) { exit 1 }
}

# ---- reuse (code and data profiles, code.reuse=on): .gsd/CODE_INDEX.md for the planner, <reuse>
# in the plans, copied code in precheck. tools/indextools.py does the work (git is read-only).
$IndexLines = 400
# code.reuse=on and a code or data plan in the phase; before the plans exist, the roadmap's
# Profile line for the phase (or the default profile)
function Test-ReusePhase($conf, [string]$phase) {
    if ((Get-C $conf "code.reuse") -cne "on") { return $false }
    if ((Get-PhaseFiles $phase '-PLAN\.md$').Count -gt 0) { return (Test-CodeProfilePhase $conf $phase) }
    $rp = @(Get-RoadmapProfiles $phase); if ($rp.Count -eq 0) { $rp = @(Get-ProfDefault $conf) }
    return (($rp -ccontains "code") -or ($rp -ccontains "data"))
}
# writes .gsd/CODE_INDEX.md (the phase's directories first); returns one line
function Invoke-IndexRun([string]$phase) {
    if (-not (Test-DepsPy)) { return @("index: skipped (needs Python 3)") }
    return @(Invoke-PyTool $script:CodePy "indextools.py" @("index", $Root, $phase, [string]$IndexLines))
}
# index [--phase N]: public definitions for reuse -> .gsd/CODE_INDEX.md (no tokens)
function Invoke-Index {
    $o = Get-Opts $Rest
    $phase = "-"
    if ($o.ContainsKey("phase")) { $phase = Get-PhaseArg $o "usage: index [--phase <N>]" }
    if (-not (Test-DepsPy)) { Fail "index needs Python 3" }
    foreach ($l in @(Invoke-IndexRun $phase)) { Write-Host $l }
}

# packages added to the manifests since the phase's base (since HEAD without BASELINE.md) that no
# plan declares: @{ lines; ok }
function Invoke-DepsGuard($conf, [string]$phase) {
    if (-not (Test-DepsPhase $conf $phase)) { return @{ lines = @(); ok = $true } }
    if (-not (Test-DepsPy)) { return @{ lines = @("deps: not checked (needs Python 3)"); ok = $true } }
    $base = Get-CodeBase $phase; if ($base -eq "") { $base = "-" }
    $r = @(Invoke-DepTool @("guard", $Root, $phase, $base, (Get-DepsAuto $conf)))
    $first = ""; if ($r.Count -gt 0) { $first = $r[0] }
    return @{ lines = @($r | Select-Object -Skip 1); ok = ($first -ceq "#guard 0") }
}

# tools: the code tools gsd-hyb will run, as configured and as detected
# ---- refactor: /refactor N cleans up a verified phase without changing what it does. "refactor
# --phase N" gathers the findings (no model) into REFACTOR-INPUT.md; the refactorer makes one
# commit per change; "refactor --phase N --gate" runs precheck again and undoes, newest first, every
# commit that adds a failure or changes a file outside the phase. At most two attempts: the
# refactorer, then one on Claude (refactor.escalation). State in .gsd-hyb/refactor-<N>.state.

function Test-RefactorOn($conf) { $v = Get-C $conf "refactor"; return ($v -ne "" -and $v -cne "off") }
# GSD's own files: they may stay uncommitted, and the refactor never touches or restores them
$RefGsdRx = '^(\.(gsd|agents|agent|gemini|gsd-hyb)/|(PROJECT_RULES\.md|GSD-STYLE\.md|\.gitignore|model_capabilities\.yaml|VERSION)$)'
function Invoke-RefTool([string[]]$toolArgs) { return @(Invoke-PyTool $script:CodePy "refactortools.py" $toolArgs) }
function Get-RefState([string]$phase) { return (Join-Path $StateDir "refactor-$phase.state") }
function Get-RefEsc($conf) { $v = Get-C $conf "refactor.escalation"; if ($v -eq "") { return "off" } return $v }
function Get-RefEscLabel($conf) {
    $e = Get-C $conf "refactor.escalation.effort"
    if ($e.Length -gt 0) { $e = $e.Substring(0, 1).ToUpperInvariant() + $e.Substring(1) }
    return "$(Get-ClaudeName (Get-C $conf 'refactor.escalation.model')) ($e)"
}
# the model that makes an attempt
function Get-RefLabel($conf, [string]$att) { if ($att -ceq "2") { return (Get-RefEscLabel $conf) } return (Get-Label $conf "refactorer") }
# run git for its exit code only
function Invoke-GitQuiet([string[]]$gitArgs) {
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try { & git -c core.quotepath=off -C $Root @gitArgs 2>$null | Out-Null; $rc = $LASTEXITCODE }
    finally { $ErrorActionPreference = $prev }
    return $rc
}

# checks, a fresh precheck and REFACTOR-INPUT.md; @{ st = ready | skipped | refused; err; lines }
function Invoke-RefPrep($conf, [string]$phase, [string]$att, [bool]$force) {
    $r = @{ st = "refused"; err = ""; lines = @() }
    $sf = Get-RefState $phase; $s = Read-Conf $sf
    if ($att -ceq "2") {
        if ((Get-RefEsc $conf) -ceq "off") { $r.err = "refactor.escalation=off: no second attempt"; return $r }
        if ((Get-C $s "status") -cne "done" -or (Get-C $s "attempt") -cne "1" -or @("red", "partial", "blocked") -cnotcontains (Get-C $s "result")) {
            $r.err = "phase $phase has no first attempt that broke a check or was blocked: nothing to escalate"; return $r
        }
    } elseif (-not $force -and (Get-FrontValue (Join-Path $Root ".gsd/phases/$phase/VERIFICATION.md") "status") -cne "passed") {
        $r.err = "phase $phase is not verified (VERIFICATION.md has no status: passed): verify it first, or run /refactor $phase --force"; return $r
    }
    if (-not (Test-CodeProfilePhase $conf $phase)) { $r.err = "refactor applies only to phases with code or data plans"; return $r }
    if (-not (Test-DepsPy)) { $r.err = "refactor needs Python 3"; return $r }
    if (@(Get-GitLines $Root @("rev-parse", "--is-inside-work-tree")) -notcontains "true") { $r.err = "refactor needs a git repository"; return $r }
    Initialize-Code
    $t = Resolve-Code $conf "test"
    if (@("auto", "set") -cnotcontains $t.state) { $r.err = "no test suite to run (code.test: $($t.state)): no tests, no refactor; set code.test=<command>"; return $r }
    $dirty = @(Get-GitLines $Root @("status", "--porcelain") | ForEach-Object { $_.TrimEnd("`r").Substring(3) } | Where-Object { $_ -cnotmatch $RefGsdRx -and $_ -cnotmatch $CacheRx })   # tools rebuild their caches: no one's work
    if ($dirty.Count -gt 0) { $r.err = "uncommitted changes in the project (first: $($dirty[0])): commit or stash them first"; return $r }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    $pc = Invoke-PrecheckRun $conf $phase 300
    $r.lines += $pc[0]
    $tt = @(Invoke-RefTool @("tests", $Root, $phase))[0]
    if ($tt -cne "pass") {
        $x = $tt; if ($x.StartsWith("fail ", [StringComparison]::Ordinal)) { $x = $x.Substring(5) }
        $r.err = "the test suite is not green (PRECHECK.md, test: $x): fix it first"; return $r
    }
    Write-Text (Join-Path $StateDir "refactor-$phase.fails") (Join-Lines @($pc | Select-Object -Skip 1))
    # the files the phase's commits changed, and the files its plans name
    $base = Get-CodeBase $phase; $files = @()
    if ($base -ne "") { $files += @(Get-GitLines $Root @("diff", "--name-only", $base, "HEAD")) }
    $files += @(Get-PhasePlanFiles $phase)
    $ff = New-TempFile (Join-Lines $files)
    $res = @(Invoke-RefTool @("input", $Root, $phase, $att, $ff, $t.cmd))
    Remove-Item -Force -LiteralPath $ff
    $h = $res[0].Split(" "); $n = $h[1]; $opt = $h[2]
    if ($n -ceq "0") {
        $c = Save-GsdArtifacts @(".gsd/phases/$phase") "docs(phase-$phase): precheck"; if ($c) { $r.lines += $c }
        $o2 = ""; if ($opt -cne "0") { $o2 = " ($opt optional only)" }
        $r.lines += "refactor: no findings in phase $phase${o2}: nothing to do, no tokens used"
        if (Test-Path -LiteralPath $sf -PathType Leaf) { Remove-Item -Force -LiteralPath $sf }
        $r.st = "skipped"; return $r
    }
    $r.lines += @($res | Select-Object -Skip 1)
    $c = Save-GsdArtifacts @(".gsd/phases/$phase") "docs(phase-$phase): refactor input"; if ($c) { $r.lines += $c }
    $pre = @(Get-GitLines $Root @("rev-parse", "HEAD"))[0]
    Write-Text $sf "phase=$phase`nattempt=$att`npre=$pre`nstatus=prepared`n"
    $r.lines += "refactor: $n finding(s) -> .gsd/phases/$phase/REFACTOR-INPUT.md (attempt $att on $(Get-RefLabel $conf $att))"
    $r.st = "ready"
    return $r
}

# checks the refactor commits since the prepared base, undoes the ones that fail, writes REFACTOR.md;
# @{ next (error when nothing was prepared); kept; rev; lines }
function Invoke-RefGate($conf, [string]$phase, [string]$ast) {
    $g = @{ next = "error"; kept = "0"; rev = "0"; lines = @() }
    $sf = Get-RefState $phase; $s = Read-Conf $sf
    if ((Get-C $s "status") -cne "prepared") { $g.lines += "refactor: nothing to check in phase $phase (run refactor --phase $phase first)"; return $g }
    if (-not (Test-DepsPy)) { $g.lines += "refactor: the gate needs Python 3"; return $g }
    $att = Get-C $s "attempt"; $pre = Get-C $s "pre"
    $log = New-Object System.Collections.Generic.List[string]
    $x = @(Get-GitLines $Root @("rev-parse", "--short", $pre)); $ps = ""; if ($x.Count -gt 0) { $ps = $x[0] }
    $log.Add("pre`t$ps")
    # what the refactorer left uncommitted is dropped (the project was clean when it started; GSD's
    # own files are left as they are)
    Invoke-GitQuiet @("reset", "-q") | Out-Null
    Invoke-GitQuiet @("checkout", "-q", "HEAD", "--", ".", ":(exclude).gsd", ":(exclude).agents", ":(exclude).agent", ":(exclude).gemini",
        ":(exclude)PROJECT_RULES.md", ":(exclude)GSD-STYLE.md", ":(exclude).gitignore", ":(exclude)model_capabilities.yaml", ":(exclude)VERSION") | Out-Null
    $un = @(Get-GitLines $Root @("ls-files", "--others", "--exclude-standard") | Where-Object { $_ -cnotmatch $RefGsdRx -and $_ -cnotmatch $CacheRx })
    foreach ($f in (Get-SortedUnique $un)) { Remove-Item -Force -LiteralPath (Join-Path $Root $f); $log.Add("removed`t$f") }
    if ((Invoke-GitQuiet @("merge-base", "--is-ancestor", $pre, "HEAD")) -ne 0) {
        $log.Add("refused`tthe base commit is no longer in the history of HEAD: check the commits by hand")
    } else {
        $line = @(Invoke-RefTool @("scope", $Root, $phase, $pre))[0]
        if ($line -ceq "#scope nonlinear") { $log.Add("refused`tthe commits since the base include a merge: check them by hand") }
        elseif ($line.StartsWith("#scope foreign ", [StringComparison]::Ordinal)) {
            $rest = $line.Substring(15); $sp = $rest.IndexOf(" ")
            $log.Add("refused`tcommit $($rest.Substring(0, $sp)) is not a refactor commit ($($rest.Substring($sp + 1))): check the commits since the base by hand")
        } elseif ($line.StartsWith("#scope bad ", [StringComparison]::Ordinal)) {
            # undo the commit that leaves the phase's files and every commit after it
            $pp = $line.Substring(11).Split([char[]]@(' '), 3); $k = [int]$pp[0]; $sha = $pp[1]; $reason = $pp[2]
            $cl = @(Get-GitLines $Root @("log", "--format=%h%x09%s", "$pre..HEAD"))
            $i = $cl.Count
            foreach ($row in $cl) {
                $hc = $row.Split([char[]]@("`t"), 2); $hh = $hc[0]; $cs = ""; if ($hc.Count -gt 1) { $cs = $hc[1] }
                if ($hh -ceq $sha) { $log.Add("revert`t$hh`t$cs`tscope: $reason") }
                elseif ($i -gt ($k + 1)) { $log.Add("revert`t$hh`t$cs`tafter a commit out of scope") }
                $i--
            }
            $tg = $pre; if ($k -gt 0) { $tg = @(Get-GitLines $Root @("rev-list", "--reverse", "$pre..HEAD"))[$k - 1] }
            Undo-RefCommits $phase $tg $log | Out-Null
        }
        if (@($log | Where-Object { $_.StartsWith("refused`t", [StringComparison]::Ordinal) }).Count -eq 0) {
            # newest first: a commit that adds a failure (or makes one worse) is undone
            $preFull = @(Get-GitLines $Root @("rev-parse", $pre))[0]
            while (@(Get-GitLines $Root @("rev-parse", "HEAD"))[0] -cne $preFull) {
                $hh = @(Get-GitLines $Root @("rev-parse", "--short", "HEAD"))[0]
                $pc = Invoke-PrecheckRun $conf $phase 300
                $nf = New-TempFile (Join-Lines @($pc | Select-Object -Skip 1))
                $cmp = @(Invoke-RefTool @("failcmp", (Join-Path $StateDir "refactor-$phase.fails"), $nf))
                Remove-Item -Force -LiteralPath $nf
                if ($cmp.Count -eq 0) { $g.lines += "gate: $hh passes the checks"; break }
                $reason = (@($cmp | Select-Object -First 3) -join "; ")
                $g.lines += "gate: $hh fails ($reason): undone"
                $sj = @(Get-GitLines $Root @("log", "-1", "--format=%s", "HEAD")); $cs = ""; if ($sj.Count -gt 0) { $cs = $sj[0] }
                $log.Add("revert`t$hh`t$cs`t$reason")
                if (-not (Undo-RefCommits $phase "HEAD~1" $log)) { break }
            }
            foreach ($row in @(Get-GitLines $Root @("log", "--reverse", "--format=keep%x09%h%x09%s", "$pre..HEAD"))) { $log.Add($row) }
        }
    }
    $lf = New-TempFile (Join-Lines $log)
    $rep = @(Invoke-RefTool @("report", $Root, $phase, $att, (Get-RefLabel $conf $att), $ast, (Get-RefEsc $conf), (Get-RefEscLabel $conf), $lf))[0]
    Remove-Item -Force -LiteralPath $lf
    $p = $rep.Split(" ")
    Write-Text $sf "phase=$phase`nattempt=$att`npre=$pre`nstatus=done`nresult=$($p[1])`n"
    $g.kept = $p[2]; $g.rev = $p[3]; $g.next = $p[4]
    $c = Save-GsdArtifacts @(".gsd/phases/$phase") "docs(phase-$phase): refactor report"; if ($c) { $g.lines += $c }
    $g.lines += "refactor: $($p[1]), $($p[2]) commit(s) kept, $($p[3]) undone -> .gsd/phases/$phase/REFACTOR.md"
    return $g
}

# move the branch back to the commit, keeping uncommitted changes elsewhere (git reset --keep); a
# failure is logged as refused
function Undo-RefCommits([string]$phase, [string]$to, $log) {
    Invoke-GitQuiet @("checkout", "-q", "HEAD", "--", ".gsd/phases/$phase/PRECHECK.md") | Out-Null
    if ((Invoke-GitQuiet @("reset", "-q", "--keep", $to)) -eq 0) { return $true }
    $x = @(Get-GitLines $Root @("rev-parse", "--short", $to)); $sh = ""; if ($x.Count -gt 0) { $sh = $x[0] }
    $log.Add("refused`tcould not undo the commits after ${sh}: uncommitted changes in the same files")
    return $false
}

# the result block the /refactor workflow routes on
function Write-RefContract($conf, [string]$phase, $g) {
    Write-Host "----"
    if ($g.next -ceq "error") { Write-Host "status: error"; Write-Host "error: no prepared refactor for phase $phase"; return }
    Write-Host "status: $(Get-C (Read-Conf (Get-RefState $phase)) 'result')"
    Write-Host "kept: $($g.kept)"; Write-Host "undone: $($g.rev)"
    Write-Host "next: $($g.next)"
    if (@("ask", "escalate") -ccontains $g.next) { Write-Host "escalation: claude-run --role refactorer --phase $phase --mode escalation ($(Get-RefEscLabel $conf))" }
}

# at phase close with refactor=manual, one line when the closed phase has findings
# one line when the last verified phase passed, has findings and no REFACTOR.md. refactor=manual:
# ask the user (cleanup only); refactor=auto: run it now (sync and cleanup), so the chat cannot skip
# it by missing the workflow's block. With -AutoOnly, only refactor=auto prints.
# git's hash of the phase's RESEARCH.md, or "none"
function Get-ResearchSum([string]$phase) {
    $f = Join-Path $Root ".gsd/phases/$phase/RESEARCH.md"
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return "none" }
    $h = @(Get-GitLines $Root @("hash-object", $f))
    if ($h.Count -gt 0) { return $h[0] } else { return "" }
}
function Get-RefOffer($conf, [switch]$AutoOnly) {
    $r = Get-C $conf "refactor"
    if ($r -cne "auto" -and ($AutoOnly -or $r -cne "manual")) { return "" }
    $last = ""
    foreach ($ph in (Get-Phases)) { if (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$ph/VERIFICATION.md") -PathType Leaf) { $last = $ph } }
    if ($last -eq "" -or (Get-FrontValue (Join-Path $Root ".gsd/phases/$last/VERIFICATION.md") "status") -cne "passed") { return "" }
    if (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$last/REFACTOR.md") -PathType Leaf) { return "" }
    if (-not (Test-CodeProfilePhase $conf $last) -or -not (Test-DepsPy)) { return "" }
    $n = @(Invoke-RefTool @("count", $Root, $last))[0]
    if ([int]$n -le 0) { return "" }
    if ($r -ceq "auto") {
        return "refactor: $n finding(s) in phase $last (PRECHECK.md, REVIEW.md) and refactor=auto: before anything else, run the command refactor --phase $last now and do what its next: line says; never launch the refactorer without it"
    }
    return "refactor: $n finding(s) in phase $last (PRECHECK.md, REVIEW.md): ask the user whether to run /refactor $last now; on yes, start with the command refactor --phase $last"
}

# refactor --phase N [--force] | refactor --phase N --gate [--status <word>]
function Invoke-Refactor {
    $u = "usage: refactor --phase <N> [--force]   |   refactor --phase <N> --gate [--status <refactorer status>]"
    $o = Get-Opts $Rest
    foreach ($k in @($o.Keys)) { if ($k -cne "_" -and @("phase", "status", "force", "gate") -cnotcontains $k) { Fail $u } }
    if ($o["_"].Count -gt 0) { Fail $u }
    foreach ($k in @("force", "gate")) { if ($o.ContainsKey($k) -and -not ($o[$k] -is [bool])) { Fail $u } }
    $phase = ""; if ($o.ContainsKey("phase")) { if ($o["phase"] -is [bool]) { Fail $u }; $phase = [string]$o["phase"] }
    if ($phase -cnotmatch '^[0-9]+(\.[0-9]+)?$') { Fail $u }
    $ast = "done"; if ($o.ContainsKey("status")) { if ($o["status"] -is [bool]) { Fail $u }; $ast = [string]$o["status"] }
    if ($ast -cnotmatch '^[A-Za-z_-]+$') { Fail $u }
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    if (-not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$phase") -PathType Container)) { Fail "phase directory not found: .gsd/phases/$phase" }
    $conf = Read-Conf $ConfPath
    if (-not (Test-RefactorOn $conf)) { Write-Host "status: error"; Write-Host "error: refactor is off in .agents/gsd-hyb/config (set refactor=manual)"; exit 1 }
    $ast = $ast.ToLowerInvariant()
    if ($o.ContainsKey("gate")) {
        $g = Invoke-RefGate $conf $phase $ast
        foreach ($l in $g.lines) { Write-Host $l }
        Write-RefContract $conf $phase $g
        if ($g.next -ceq "error") { exit 1 }
        return
    }
    $r = Invoke-RefPrep $conf $phase "1" $o.ContainsKey("force")
    foreach ($l in $r.lines) { Write-Host $l }
    Write-Host "----"
    if ($r.st -ceq "skipped") { Write-Host "status: skipped"; return }
    if ($r.st -ceq "refused") { Write-Host "status: refused"; Write-Host "error: $($r.err)"; exit 1 }
    Write-Host "status: ready"; Write-Host "input: .gsd/phases/$phase/REFACTOR-INPUT.md"
    if ((Get-RoleEngine $conf "refactorer") -ceq "claude") { Write-Host "next: claude-run --role refactorer --phase $phase" }
    else { Write-Host "next: invoke gsd-hyb-refactorer (workspace inherit) with phase: $phase and input: .gsd/phases/$phase/REFACTOR-INPUT.md, then run refactor --phase $phase --gate --status <its status>" }
}

function Invoke-Tools {
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    $conf = Read-Conf $ConfPath
    if (-not (Test-CodeKeys $conf)) {
        Write-Host "code tools: off (the config has no code.* keys, as in gsd-hyb 1.1 and older)"
        Write-Host "turn them on: set code.lint=auto code.typecheck=auto code.test=auto code.format=auto"
        return
    }
    Initialize-Code
    foreach ($kind in $CodeKinds) {
        $r = Resolve-Code $conf $kind
        if ($r.state -ceq "off") { Write-Host "code.${kind}: off" }
        elseif ($r.state -ceq "none") { Write-Host "code.${kind}: auto -> nothing detected" }
        elseif ($r.state -ceq "nopy") { Write-Host "code.${kind}: auto -> unknown (detection needs Python 3)" }
        elseif ($r.state -ceq "auto") { Write-Host "code.${kind}: auto -> $($r.cmd) (from $($r.src))" }
        else { Write-Host "code.${kind}: $($r.cmd)" }
    }
}

# ---- report

function Get-Cents([string]$s) {
    if ($s -notmatch '^[0-9]+(\.[0-9]+)?$') { return [long]0 }
    $i = $s.IndexOf(".")
    if ($i -lt 0) { return [long]$s * 100 }
    return [long]$s.Substring(0, $i) * 100 + [long](($s.Substring($i + 1) + "00").Substring(0, 2))
}
function Format-Usd([long]$c) { return "{0}.{1:00}" -f [long][math]::Floor($c / 100), ($c % 100) }

# one object per phase folder: phase, profiles, plans, gaps, verification
function Get-PhaseRows($conf) {
    $d = Get-ProfDefault $conf; $rows = @()
    foreach ($ph in (Get-Phases)) {
        $profs = @(); $n = 0; $g = 0
        foreach ($f in (Get-PhaseFiles $ph '-PLAN\.md$')) {
            $n++; $path = Join-Path $Root ".gsd/phases/$ph/$f"
            $p = Get-FrontValue $path "profile"; if ($p -eq "") { $p = $d }
            if ($profs -cnotcontains $p) { $profs += $p }
            if ((Get-FrontValue $path "gap_closure") -ceq "true") { $g++ }
        }
        $v = "-"; $vf = Join-Path $Root ".gsd/phases/$ph/VERIFICATION.md"
        if (Test-Path -LiteralPath $vf -PathType Leaf) { $v = Get-FrontValue $vf "status"; if ($v -eq "") { $v = "unknown" } }
        $pr = if ($profs.Count -gt 0) { $profs -join "," } else { "-" }
        $rows += ,@{ phase = $ph; profiles = $pr; plans = $n; gaps = $g; verify = $v }
    }
    return ,$rows
}

function Format-Row { return "{0,-6} {1,-16} {2,5} {3,4} {4,-12} {5,-8} {6,4} {7,7} {8,3} {9,6} {10,6} {11,6} {12,6}" -f $args }

# the report as lines; $only = one phase or ""
function Get-ReportLines($conf, [string]$only, [bool]$adv) {
    $rows = Get-PhaseRows $conf
    $thr = Get-C $conf "report.phase_cost_usd"
    $CR = @{}; $CC = @{}; $ES = @{}; $OR = 0; $OC = [long]0; $ix = @{}
    foreach ($r in $rows) { $ix[$r.phase] = $true }
    foreach ($l in (Get-LogLines (Join-Path $StateDir "claude-runs.log"))) {
        $x = $l.Split("`t"); $ph = if ($x.Count -gt 8) { $x[8] } else { "" }
        $c = Get-Cents $(if ($x.Count -gt 6) { $x[6] } else { "" })
        if ($ph -ne "" -and $ix.ContainsKey($ph)) { $CR[$ph] = 1 + $(if ($CR.ContainsKey($ph)) { $CR[$ph] } else { 0 }); $CC[$ph] = $c + $(if ($CC.ContainsKey($ph)) { $CC[$ph] } else { 0 }); if ($x.Count -gt 1 -and $x[1] -ceq "escalation") { $ES[$ph] = 1 + $(if ($ES.ContainsKey($ph)) { $ES[$ph] } else { 0 }) } }
        else { $OR++; $OC += $c }
    }
    $U = @()
    foreach ($l in (Get-LogLines (Join-Path $StateDir "usage.log"))) {
        $x = $l.Split("`t")
        $hv = @(); $uv = @()
        for ($j = 0; $j -lt 4; $j++) {
            $t = if ($x.Count -gt 3 + $j) { $x[3 + $j] } else { "" }
            $hv += ($t -ne "" -and $t -cne "-"); $uv += (ConvertTo-Num $t)
        }
        $U += ,@{ ph = $(if ($x.Count -gt 1) { $x[1] } else { "" }); h = $hv; v = $uv }
    }
    $GS = @{ 0 = 0.0; 1 = 0.0; 2 = 0.0; 3 = 0.0 }; $GH = @{ 0 = $false; 1 = $false; 2 = $false; 3 = $false }
    # quota used in phase $ph between the snapshots that have value $K (0 Gemini 5h, 1 Gemini weekly,
    # 2 Claude 5h, 3 Claude weekly), counted from the snapshot before the phase
    $quota = {
        param([string]$ph, [int]$Q)
        $f = -1; $l = -1
        for ($k = 0; $k -lt $U.Count; $k++) { if ($U[$k].ph -ceq $ph -and $U[$k].h[$Q]) { if ($f -lt 0) { $f = $k }; $l = $k } }
        if ($f -lt 0) { return "-" }
        $s = $f
        for ($k = $f - 1; $k -ge 0; $k--) { if ($U[$k].h[$Q]) { $s = $k; break } }
        if ($s -eq $l) { return "-" }
        $sum = 0.0; $apx = ""; $last = $s
        for ($k = $s + 1; $k -le $l; $k++) {
            if (-not $U[$k].h[$Q]) { continue }
            $dd = $U[$last].v[$Q] - $U[$k].v[$Q]
            if ($dd -lt 0) { $apx = "~" } else { $sum += $dd }
            $last = $k
        }
        $GS[$Q] += $sum; $GH[$Q] = $true
        return $apx + (Format-Pct $sum)
    }
    $get = { param($h, $k) if ($h.ContainsKey($k)) { return $h[$k] } return 0 }
    $out = @("gsd-hyb report", "")
    $out += Format-Row "phase" "profile" "plans" "gaps" "verification" "1st-pass" "runs" "usd" "esc" "g5h" "gweek" "c5h" "cweek"
    $th = if ($thr -match '^[0-9]+(\.[0-9]+)?$') { Get-Cents $thr } else { -1 }
    $tp = 0; $tg = 0; $tr = 0; $tc = [long]0; $te = 0; $tv = 0; $ty = 0
    foreach ($r in $rows) {
        $ph = $r.phase; $fp = "-"
        if ($r.verify -ceq "passed") { $fp = if ($r.gaps -gt 0) { "no" } else { "yes" } } elseif ($r.verify -cne "-") { $fp = "no" }
        $r.fp = $fp
        $g5 = & $quota $ph 0; $gw = & $quota $ph 1; $c5 = & $quota $ph 2; $cw = & $quota $ph 3
        if ($only -ne "" -and $ph -cne $only) { continue }
        $out += Format-Row $ph $r.profiles $r.plans $r.gaps $r.verify $fp (& $get $CR $ph) (Format-Usd (& $get $CC $ph)) (& $get $ES $ph) $g5 $gw $c5 $cw
        $tp += $r.plans; $tg += $r.gaps; $tr += (& $get $CR $ph); $tc += (& $get $CC $ph); $te += (& $get $ES $ph)
        if ($r.verify -cne "-") { $tv++; if ($fp -ceq "yes") { $ty++ } }
    }
    if ($only -eq "") {
        if ($OR -gt 0) { $out += Format-Row "other" "-" "-" "-" "-" "-" $OR (Format-Usd $OC) "-" "-" "-" "-" "-" }
        $tq = @(); for ($j = 0; $j -lt 4; $j++) { $tq += $(if ($GH[$j]) { Format-Pct $GS[$j] } else { "-" }) }
        $out += Format-Row "total" "" $tp $tg "" "$ty/$tv" ($tr + $OR) (Format-Usd ($tc + $OC)) $te $tq[0] $tq[1] $tq[2] $tq[3]
    }
    $out += ""
    $out += "runs, usd, esc: Claude runs, their cost at list price and escalations (other = runs without"
    $out += "a phase). g5h, gweek and c5h, cweek: Gemini and Claude quota used, in % of the bucket, between"
    $out += "the snapshots gsd-hyb takes (~ = the bucket refilled meanwhile, so the value is low; the Claude"
    $out += "values cover the whole account, other sessions too). 1st-pass: verified with no gap plans."
    if (-not $adv) { return ,$out }
    # advice: suggestions only; the user decides
    $A = @()
    foreach ($r in $rows) { $c = & $get $CC $r.phase; if ($th -ge 0 -and $c -gt $th) { $A += "phase $($r.phase): Claude cost $(Format-Usd $c) USD is above report.phase_cost_usd=$thr." } }
    $V = @($rows | Where-Object { $_.verify -cne "-" })
    if ($V.Count -ge 3) {
        $yes = 0; $gaps = 0; $esc = 0
        foreach ($r in $V[($V.Count - 3)..($V.Count - 1)]) { if ($r.fp -ceq "yes") { $yes++ }; if ($r.gaps -gt 0) { $gaps++ }; $esc += (& $get $ES $r.phase) }
        $pm = Get-C $conf "planner.model"
        if ($yes -eq 3 -and (Get-C $conf "planner.engine") -ceq "claude" -and $pm -cmatch "opus") {
            $A += "planner: the last 3 phases passed verification first time with an Opus planner. To spend less, try ``set planner.model=$($pm.Replace('opus', 'sonnet'))`` for the next phase."
        }
        if ($gaps -ge 2 -and (Get-C $conf "executor.engine") -ceq "gemini" -and (Get-C $conf "executor.model") -ceq "flash") {
            $A += "executor: $gaps of the last 3 phases needed gap-closure plans with the flash executor. Try ``set executor.model=pro``."
        }
        if ($esc -ge 2) {
            if ((Get-C $conf "debugger.engine") -ceq "gemini" -and (Get-C $conf "debugger.model") -ceq "flash") { $A += "debugger: escalation ran $esc times in the last 3 phases. Try ``set debugger.model=pro``." }
            else { $A += "debugger: escalation ran $esc times in the last 3 phases: the debugger often needs help." }
        }
    }
    $lw = -1.0; for ($k = $U.Count - 1; $k -ge 0; $k--) { if ($U[$k].h[1]) { $lw = $U[$k].v[1]; break } }
    if ($lw -ge 0 -and $lw -lt 0.2) {
        $A += "Gemini weekly quota: $(Format-Pct $lw)% left. To save it, route the executor to Claude until it refills (``set executor.engine=claude executor.model=claude-sonnet-5-5 executor.effort=medium``)."
    }
    $out += ""
    if ($A.Count -eq 0) { $out += "advice: none (most rules need 3 verified phases)."; return ,$out }
    $out += "advice (suggestions only; apply one with /gsd-hyb or the set command, then apply):"
    foreach ($a in $A) { $out += "  - $a" }
    return ,$out
}

function Invoke-Report {
    $o = Get-Opts $Rest
    $only = ""
    if ((Get-OptValue $o "phase") -ne "") { $only = Get-PhaseArg $o "usage: report [--phase <N>]" }
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    if ((Get-Phases).Count -eq 0) { Write-Host "report: no phases yet (.gsd/phases/ is empty)."; return }
    if ($only -ne "" -and -not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$only") -PathType Container)) { Fail "phase directory not found: .gsd/phases/$only" }
    foreach ($l in (Get-ReportLines (Read-Conf $ConfPath) $only $true)) { Write-Host $l }
}

# a warning line when the phase's Claude cost is above report.phase_cost_usd, "" otherwise
function Get-PhaseCostWarning($conf, [string]$phase) {
    $thr = Get-C $conf "report.phase_cost_usd"
    if ($thr -eq "") { return "" }
    $c = [long]0
    foreach ($l in (Get-LogLines (Join-Path $StateDir "claude-runs.log"))) { $x = $l.Split("`t"); if ($x.Count -gt 8 -and $x[8] -ceq $phase) { $c += Get-Cents $x[6] } }
    if ($c -gt (Get-Cents $thr)) { return "WARNING: phase $phase has used $(Format-Usd $c) USD of Claude (list price), above report.phase_cost_usd=$thr" }
    return ""
}

# ---- handoff

# @{ num; title; profile } for every "### Phase N: title" of ROADMAP.md
function Get-RoadmapPhases {
    $rm = Join-Path $Root ".gsd/ROADMAP.md"
    if (-not (Test-Path -LiteralPath $rm -PathType Leaf)) { return ,@() }
    $out = @(); $cur = $null
    foreach ($l in (Get-Lines $rm)) {
        if ($l -cmatch '^##+[ \t]+Phase[ \t]+[0-9]') {
            if ($cur) { $out += ,$cur }
            $s = $l -creplace '^##+[ \t]+Phase[ \t]+', ''
            $num = ($s -creplace '[^0-9.].*$', '') -creplace '\.$', ''
            $tt = (($s.Substring($num.Length)) -creplace '^[ \t]*[:.-]*[ \t]*', '') -creplace '[ \t]+$', ''
            $cur = @{ num = $num; title = $tt; profile = "" }; continue
        }
        if ($cur -and $l -cmatch '^##?[ \t]') { $out += ,$cur; $cur = $null; continue }
        if ($cur -and $l -cmatch '^\*\*Profile:\*\*') { $cur.profile = ($l -creplace '^\*\*Profile:\*\*[ \t]*', '') -creplace '[ \t]+$', '' }
    }
    if ($cur) { $out += ,$cur }
    return ,$out
}

# writes .gsd/HANDOFF.md for the last verified phase; returns the line to print
function Write-Handoff($conf) {
    $last = ""
    foreach ($ph in (Get-Phases)) { if (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$ph/VERIFICATION.md") -PathType Leaf) { $last = $ph } }
    if ($last -eq "") { return "handoff: no verified phase yet, nothing written." }
    $rm = Get-RoadmapPhases
    $title = ""; $nx = ""; $ntitle = ""; $nprof = ""; $found = $false
    foreach ($e in $rm) {
        if ($found -and $e.num -ne "") { $nx = $e.num; $ntitle = $e.title; $nprof = $e.profile; break }
        if ($e.num -ceq $last) { if (-not $found) { $title = $e.title }; $found = $true }
    }
    $v = Get-FrontValue (Join-Path $Root ".gsd/phases/$last/VERIFICATION.md") "status"; if ($v -eq "") { $v = "unknown" }
    $g = 0; $open = @()
    foreach ($f in (Get-PhaseFiles $last '-PLAN\.md$')) {
        if ((Get-FrontValue (Join-Path $Root ".gsd/phases/$last/$f") "gap_closure") -ceq "true") { $g++ }
        $s = $f.Substring(0, $f.Length - "-PLAN.md".Length) + "-SUMMARY.md"
        if (-not (Test-Path -LiteralPath (Join-Path $Root ".gsd/phases/$last/$s") -PathType Leaf)) { $open += "  - ``.gsd/phases/$last/$f`` has no summary." }
    }
    if ($v -cne "passed") { $open += "  - verification status is ``$v``: gap closure is not finished." }
    foreach ($l in (Get-LintReport $conf $last).lines) { if ($l.StartsWith("  - ")) { $open += "  - lint: " + $l.Substring(4) } }
    Add-UsageSnapshot $last "close" | Out-Null
    $nl = "`n"
    $t = "# Handoff$nl$nl" +
        "Written by gsd-hyb on $((Get-NowIso).Substring(0, 10)) when phase $last closed. In a new chat, read it right after$nl" +
        "``.gsd/STATE.md`` (``/resume``): it is enough to continue without re-reading earlier phases.$nl" +
        "Regenerated at every phase close; not committed.$nl$nl"
    $t += "- **Last phase:** $last$(if ($title) { " $Dash $title" }). Verification: $v"
    if ($v -ceq "passed") { if ($g -eq 0) { $t += ", first pass.$nl" } else { $t += ", after $g gap-closure plan(s).$nl" } } else { $t += ".$nl" }
    if ($nx -ne "") {
        $start = "/plan $nx"; if ((Get-PhaseFiles $nx '-PLAN\.md$').Count -gt 0) { $start = "/execute $nx" }
        $np = if ($nprof) { $nprof } else { "not set in ROADMAP.md (default: $(Get-ProfDefault $conf))" }
        $t += "- **Next phase:** $nx$(if ($ntitle) { " $Dash $ntitle" }). Profile: $np. Start with ``$start``.$nl"
        $t += "- **Read first:** ``.gsd/SPEC.md``, the phase $nx section of ``.gsd/ROADMAP.md``, ``.gsd/phases/$last/VERIFICATION.md``.$nl"
    } else {
        $t += "- **Next phase:** none in ROADMAP.md: the milestone is done (``/complete-milestone``, then ``/new-milestone``).$nl"
        $t += "- **Read first:** ``.gsd/SPEC.md``, ``.gsd/ROADMAP.md``, ``.gsd/phases/$last/VERIFICATION.md``.$nl"
    }
    $t += "- **Profiles:** allowed $(Join-Commas (Get-ProfAllowed $conf)); default $(Get-ProfDefault $conf).$nl"
    if ($open.Count -gt 0) { $t += "- **Open items:**$nl$($open -join $nl)$nl" } else { $t += "- **Open items:** none.$nl" }
    $rep = Get-ReportLines $conf $last $false
    $t += "$nl## Phase $last metrics$nl$nl~~~~$nl$($rep[2])$nl$($rep[3])$nl~~~~$nl${nl}Full table and advice: ``gsd-hyb report``.$nl"
    Write-Text (Join-Path $Root ".gsd/HANDOFF.md") $t
    $nxs = if ($nx) { $nx } else { "none" }
    return "handoff: .gsd/HANDOFF.md written (phase $last closed; next: $nxs)."
}

function Invoke-Handoff {
    if (-not (Test-Path $ConfPath)) { Fail "no config" }
    Write-Host (Write-Handoff (Read-Conf $ConfPath))
}

# ------------------------------------------------------------------ dispatch

switch ($Command) {
    "detect" { Invoke-Detect }
    "check-anchors" { Invoke-CheckAnchors }
    "lint-artifacts" { Invoke-LintArtifacts }
    "precheck" { Invoke-Precheck }
    "plan-check" { Invoke-PlanCheck }
    "deps-check" { Invoke-DepsCheck }
    "index" { Invoke-Index }
    "lint" { Invoke-Lint }
    "tools" { Invoke-Tools }
    "checkpoint" { Invoke-Checkpoint }
    "refactor" { Invoke-Refactor }
    "asset" { Invoke-Asset }
    "report" { Invoke-Report }
    "handoff" { Invoke-Handoff }
    "mark" { Invoke-Mark }
    "install" { Invoke-Install }
    "init-config" { Invoke-InitConfig }
    "set" { Invoke-Set }
    "apply" { Invoke-Apply }
    "verify" { Invoke-Verify }
    "status" { Invoke-Status }
    "restore" { Invoke-Restore }
    "sync" { Invoke-Sync }
    "cleanup" { Invoke-Cleanup }
    "claude-run" { Invoke-ClaudeRun }
    default { Get-Content $PSCommandPath -TotalCount 32 | Select-Object -Skip 1; exit 2 }
}
