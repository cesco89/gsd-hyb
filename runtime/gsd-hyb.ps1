<#
gsd-hyb - hybrid model orchestration for GSD (Get Shit Done for Antigravity).

Run from the project root:
  gsd-hyb.ps1 detect [--remote]              environment, plans, keys (presence only), GSD state
  gsd-hyb.ps1 check-anchors [--dir <path>]   check that every patches.txt anchor exists in a GSD tree
  gsd-hyb.ps1 lint-artifacts --phase <N>     check the profile of a phase's plans and reports
  gsd-hyb.ps1 install [--mode fresh|missing|overwrite]   clone GSD from GitHub into the project
  gsd-hyb.ps1 init-config --preset A|B|C [--force]       write .agents/gsd-hyb/config
  gsd-hyb.ps1 set key=value [key=value ...]               change config values (validated)
  gsd-hyb.ps1 apply                          backup, patch GSD files from the config, verify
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
$UpstreamRaw = "https://raw.githubusercontent.com/toonight/get-shit-done-for-antigravity/main"
$Roles = @("researcher", "planner", "executor", "verifier", "debugger", "escalation")
$Agents = @{ researcher = "gsd-researcher"; planner = "gsd-planner"; executor = "gsd-executor";
             verifier = "gsd-verifier"; debugger = "gsd-debugger"; escalation = "gsd-hyb-escalation" }
$Titles = @{ researcher = "Research"; planner = "Planning"; executor = "Execution";
             verifier = "Verification"; debugger = "Debugging"; escalation = "Escalation" }
$CodeRoles = @("executor", "debugger", "escalation")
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
        "verifier" {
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
    $r = Get-LintReport (Read-Conf $ConfPath) $phase
    foreach ($l in $r.lines) { Write-Host $l }
    if ($r.problems -gt 0) { exit 1 }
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

function Get-Label($conf, [string]$role) {
    $m = Get-C $conf "$role.model"
    if ((Get-C $conf "$role.engine") -eq "claude") {
        $eff = Get-C $conf "$role.effort"
        return "$(Get-ClaudeName $m) ($((Get-Culture).TextInfo.ToTitleCase($eff)))"
    }
    $alias = Get-C $conf "gemini.alias.$m"
    if ($alias -eq "") { $alias = "Gemini" }
    return "$alias [$m]"
}

function Get-Table($conf) {
    $rows = @("| Role | Runs as | Model | Launch |", "|------|---------|-------|--------|")
    foreach ($r in $Roles) {
        $lab = Get-Label $conf $r
        if ((Get-C $conf "$r.engine") -eq "claude") {
            $rows += "| $($Titles[$r]) | Claude via ``claude -p`` | $lab | ``claude-run --role $r`` |"
        } else {
            $rows += "| $($Titles[$r]) | native subagent ``$($Agents[$r])`` | $lab | ``invoke_subagent`` |"
        }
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

function Expand-Template([string]$text, $vars) {
    foreach ($k in $vars.Keys) { $text = $text.Replace("{{" + $k + "}}", [string]$vars[$k]) }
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

function Get-Engine($conf, [string]$role) { if ($role -eq "") { return "" } return (Get-C $conf "$role.engine") }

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
                $ok = $true
                if ($cond -ne "always") { $kv = $cond.Split("="); $ok = ((Get-C $conf $kv[0]) -eq $kv[1]) }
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

function Invoke-Install {
    $o = Get-Opts $Rest
    $mode = "fresh"; if ($o.ContainsKey("mode")) { $mode = $o["mode"] }
    if (@("fresh", "missing", "overwrite") -notcontains $mode) { Fail "--mode must be fresh, missing or overwrite" }
    $dirs = @(".agent", ".agents", ".gemini", ".gsd", "adapters", "docs", "scripts")
    $files = @("PROJECT_RULES.md", "GSD-STYLE.md", "model_capabilities.yaml")
    $existing = @($dirs + $files | Where-Object { Test-Path (Join-Path $Root $_) })
    if ($mode -eq "fresh" -and $existing.Count -gt 0) { Fail "already present: $($existing -join ', '). Use --mode missing or --mode overwrite." }
    $tmp = Join-Path $StateDir "upstream-tmp"
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    git clone --depth 1 --quiet $Upstream $tmp
    if ($LASTEXITCODE -ne 0) { Fail "git clone failed" }
    $copied = 0; $saved = 0
    $ts = Get-Date -Format "yyyyMMdd-HHmmss"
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
    Remove-Item -Recurse -Force $tmp
    Write-Host "GSD $ver installed ($mode): $copied file(s) copied."
    if ($saved -gt 0) { Write-Host "previous versions of $saved overwritten file(s) saved in .gsd-hyb/install-backup-$ts/" }
    if ($mode -ne "fresh") { Write-Host "existing .gsd/ files were kept. Run apply to re-patch the new GSD files." }
}

function Invoke-InitConfig {
    $o = Get-Opts $Rest
    $preset = "C"; if ($o.ContainsKey("preset")) { $preset = $o["preset"].ToUpper() }
    $src = Join-Path $RuntimeDir "presets/$preset.conf"
    if (-not (Test-Path $src)) { Fail "unknown preset $preset (A, B or C)" }
    if ((Test-Path $ConfPath) -and -not $o.ContainsKey("force")) { Fail ".agents/gsd-hyb/config exists. Use --force to replace it." }
    Write-Text $ConfPath (Read-Text $src)
    Write-Host "config written from preset $preset -> .agents/gsd-hyb/config"
}

function Invoke-Set {
    if (-not (Test-Path $ConfPath)) { Fail "no config yet: run init-config first" }
    $text = Read-Text $ConfPath
    foreach ($pair in $Rest) {
        $eq = $pair.IndexOf("=")
        if ($eq -lt 1) { Fail "expected key=value, got '$pair'" }
        $k = $pair.Substring(0, $eq).Trim(); $v = $pair.Substring($eq + 1).Trim()
        $pattern = "(?m)^" + [regex]::Escape($k) + "=.*$"
        if ($text -match $pattern) { $text = [regex]::Replace($text, $pattern, ("$k=$v" -replace '\$', '$$$$')) }
        else { $text = $text.TrimEnd() + "`n$k=$v`n" }
    }
    $tmpConf = [ordered]@{}
    foreach ($line in $text -split "`r?`n") {
        $l = $line.Trim(); if ($l -eq "" -or $l.StartsWith("#")) { continue }
        $eq = $l.IndexOf("="); if ($eq -gt 0) { $tmpConf[$l.Substring(0, $eq).Trim()] = $l.Substring($eq + 1).Trim() }
    }
    $err = Test-Conf $tmpConf
    if ($err.Count -gt 0) { Fail ("invalid config, nothing changed:`n  " + ($err -join "`n  ")) }
    Write-Text $ConfPath $text
    Write-Host "config updated."
}

function Copy-Runtime {
    $dst = [IO.Path]::GetFullPath($HybDir).TrimEnd('\', '/')
    $src = [IO.Path]::GetFullPath($RuntimeDir).TrimEnd('\', '/')
    if ($dst -ieq $src) { return }
    foreach ($item in @("gsd-hyb.ps1", "gsd-hyb.sh", "patches.txt", "blocks", "prompts", "presets")) {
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
        Write-Host ""; Write-Host (Get-Table $conf); return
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
    Write-Host "profiles: $(Join-Commas (Get-ProfAllowed $conf))   default: $(Get-ProfDefault $conf)"
    Write-Host (Get-Table $conf)
}

# ------------------------------------------------------------------ worktrees

function Get-Worktrees {
    $out = git -C $Root worktree list --porcelain 2>$null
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
        git -C $Root merge-base --is-ancestor $wt.head $mainHead 2>$null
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
    if (-not $dry) { git -C $Root worktree prune 2>$null | Out-Null }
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
}

# ------------------------------------------------------------------ claude-run

function Invoke-ClaudeOnce([string]$exe, [string[]]$cliArgs, [string]$promptFile, [string]$billing) {
    $outF = [IO.Path]::GetTempFileName(); $errF = [IO.Path]::GetTempFileName()
    $saved = $env:ANTHROPIC_API_KEY
    try {
        if ($billing -eq "api") { $env:ANTHROPIC_API_KEY = $env:GSD_HYB_ANTHROPIC_API_KEY }
        else { Remove-Item Env:ANTHROPIC_API_KEY -ErrorAction SilentlyContinue }
        $p = Start-Process -FilePath $exe -ArgumentList $cliArgs -NoNewWindow -Wait -PassThru `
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
    if ($Roles -notcontains $role) { Write-Host "status: error"; Write-Host "error: --role must be one of $($Roles -join ', ')"; exit 1 }
    $conf = Read-Conf $ConfPath
    if ((Get-C $conf "$role.engine") -ne "claude") { Write-Host "status: error"; Write-Host "error: role $role is not routed to claude in .agents/gsd-hyb/config"; exit 1 }
    $exe = (Get-Command claude -ErrorAction SilentlyContinue)
    if (-not $exe) { Write-Host "status: error"; Write-Host "error: the claude CLI is not installed or not on PATH"; exit 1 }

    $model = Get-C $conf "$role.model"; $effort = Get-C $conf "$role.effort"
    $perm = Get-C $conf "claude.permission.readonly"
    if ($CodeRoles -contains $role) { $perm = Get-C $conf "claude.permission.code" }
    $billingMode = Get-C $conf "claude.billing"
    $phase = [string]$o["phase"]; $plan = [string]$o["plan"]; $dbg = [string]$o["debug-state"]
    $mode = [string]$o["mode"]
    if ($mode -eq "") { if ($role -eq "researcher") { $mode = "research" } elseif ($role -eq "planner") { $mode = "standard" } }

    # Strict arguments: claude-run builds the prompt itself, so a wrong call must fail before any tokens are spent.
    $usage = @{
        researcher = "claude-run --role researcher --phase <N>   |   claude-run --role researcher --mode map"
        planner    = "claude-run --role planner --phase <N> [--mode gaps]"
        executor   = "claude-run --role executor --phase <N> --plan .gsd/phases/<N>/<n>-PLAN.md"
        verifier   = "claude-run --role verifier --phase <N>"
        debugger   = "claude-run --role debugger [--debug-state .gsd/DEBUG.md]"
        escalation = "claude-run --role escalation --phase <N>   |   claude-run --role escalation --debug-state .gsd/DEBUG.md"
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
            if (@("research", "map") -notcontains $mode) { $argErr += "--mode must be research or map" }
            if ($mode -eq "research" -and $phase -eq "") { $argErr += "--phase is required" }
        }
        "planner" {
            if (@("standard", "gaps") -notcontains $mode) { $argErr += "--mode must be standard or gaps" }
            if ($phase -eq "") { $argErr += "--phase is required" }
        }
        "executor" {
            if ($phase -eq "") { $argErr += "--phase is required" }
            if ($plan -eq "") { $argErr += "--plan is required" } elseif (-not (Test-Path (Join-Path $Root $plan))) { $argErr += "plan file not found: $plan" }
        }
        "verifier" { if ($phase -eq "") { $argErr += "--phase is required" } }
        "escalation" { if ($phase -eq "" -and -not $o.ContainsKey("debug-state")) { $argErr += "--phase or --debug-state is required" } }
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

    $vars = @{ PHASE = $phase; PLAN = $plan; MODE = $mode; DEBUG_STATE = $dbg }
    $prompt = (Read-Text (Join-Path $RuntimeDir "prompts/_common.md")) + (Read-Text (Join-Path $RuntimeDir "prompts/$role.md"))
    $prompt += Get-ProfilePrompt $conf $role $profs.list
    foreach ($k in $vars.Keys) { $prompt = $prompt.Replace("{{" + $k + "}}", $vars[$k]) }
    if ($env:GSD_HYB_DRY_RUN) {
        Write-Host "gsd-hyb > dry run role=$role model=$model effort=$effort permission=$perm profile=$profList"
        Write-Host "----"; Write-Host -NoNewline $prompt; exit 0
    }
    $promptFile = [IO.Path]::GetTempFileName()
    Write-Text $promptFile $prompt

    $cliArgs = @("-p", "--model", $model, "--effort", $effort, "--output-format", "json",
                 "--permission-mode", $perm, "--no-session-persistence")
    $budget = Get-C $conf "claude.max_budget_usd"

    $limitRx = '(?i)(usage|session|weekly|5-hour)[^.\n]{0,20}limit|limit[^.\n]{0,20}(reached|exceeded)|hit your limit|quota|\b429\b'
    $billing = if ($billingMode -eq "api") { "api" } else { "subscription" }
    if ($billing -eq "api" -and -not $env:GSD_HYB_ANTHROPIC_API_KEY) {
        Write-Host "status: error"; Write-Host "error: claude.billing=api but GSD_HYB_ANTHROPIC_API_KEY is not set (rerun /gsd-hyb for setup help)"; exit 1
    }
    $started = Get-Date
    Write-Host "gsd-hyb > claude-run role=$role model=$model effort=$effort permission=$perm billing=$billing profile=$profList"
    $a = $cliArgs; if ($billing -eq "api" -and $budget) { $a += @("--max-budget-usd", $budget) }
    $r = Invoke-ClaudeOnce $exe.Source $a $promptFile $billing
    $j = $null; try { $j = $r.out | ConvertFrom-Json } catch { }
    $isErr = ($r.code -ne 0) -or ($null -eq $j) -or ($j.is_error -eq $true)
    $errText = ""
    if ($isErr) { if ($j) { $errText = [string]$j.result } else { $errText = ($r.err + " " + $r.out).Trim() } }

    if ($isErr -and $billingMode -eq "subscription-then-api" -and ($errText -match $limitRx)) {
        if ($env:GSD_HYB_ANTHROPIC_API_KEY) {
            Write-Host "gsd-hyb > subscription limit reached: retrying the same call with API billing"
            $billing = "api"
            $a = $cliArgs; if ($budget) { $a += @("--max-budget-usd", $budget) }
            $r = Invoke-ClaudeOnce $exe.Source $a $promptFile "api"
            $j = $null; try { $j = $r.out | ConvertFrom-Json } catch { }
            $isErr = ($r.code -ne 0) -or ($null -eq $j) -or ($j.is_error -eq $true)
            $errText = ""; if ($isErr) { if ($j) { $errText = [string]$j.result } else { $errText = ($r.err + " " + $r.out).Trim() } }
        } else { $errText += " (fallback to API billing skipped: GSD_HYB_ANTHROPIC_API_KEY is not set)" }
    }
    Remove-Item -Force $promptFile -ErrorAction SilentlyContinue
    $secs = [int]((Get-Date) - $started).TotalSeconds

    $used = @(); $cost = ""
    if ($j) {
        if ($j.PSObject.Properties.Name -contains "modelUsage" -and $j.modelUsage) { $used = @($j.modelUsage.PSObject.Properties.Name) }
        if ($j.PSObject.Properties.Name -contains "total_cost_usd") { $cost = Format-Inv "{0:0.00}" ([double]$j.total_cost_usd) }
    }
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    $logLine = "{0}`t{1}`t{2}`t{3}`t{4}`t{5}s`t{6}`t{7}" -f (Get-Date -Format s), $role, $model, $effort, $billing, $secs, $cost, $(if ($isErr) { "error" } else { "ok" })
    [IO.File]::AppendAllText((Join-Path $StateDir "claude-runs.log"), $logLine + "`n", $Utf8)

    Write-Host "gsd-hyb > billing=$billing duration=${secs}s cost_usd=$cost$(if ($billing -eq 'subscription') { ' (list price, covered by the subscription)' })"
    if ($used.Count -gt 0) {
        Write-Host "gsd-hyb > models used: $($used -join ', ')"
        if ($used -notcontains $model) { Write-Host "gsd-hyb > WARNING: configured model $model does not appear in the models used" }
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
    # GSD's own commit steps (e.g. /plan step 9) are done here, so they cannot be skipped
    $st = $m[$m.Count - 1].Groups[1].Value.ToLower()
    if ($phase -ne "" -and @("error", "blocked", "needs_input", "checkpoint") -notcontains $st) {
        # messages and paths as in GSD's own workflows (research-phase step 5, plan step 9, verify)
        $paths = @(".gsd/phases/$phase")
        switch ($role) {
            "researcher" { $msg = "docs(phase-$phase): research complete" }
            "planner"    { $msg = "docs(phase-$phase): create execution plans"; $paths += ".gsd/STATE.md" }
            "verifier"   { $msg = "docs(phase-$phase): verification report" }
            "executor"   { $msg = "docs(phase-$phase): plan summary" }
            default      { $msg = "docs(phase-$phase): $role report" }
        }
        $c = Save-GsdArtifacts $paths $msg
        if ($c) { Write-Host "gsd-hyb > $c" }
        foreach ($l in (Get-LintReport $conf $phase).lines) { Write-Host "gsd-hyb > $l" }
    }
    Write-Host "----"
    Write-Host $result.Trim()
}

# ------------------------------------------------------------------ dispatch

switch ($Command) {
    "detect" { Invoke-Detect }
    "check-anchors" { Invoke-CheckAnchors }
    "lint-artifacts" { Invoke-LintArtifacts }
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
    default { Get-Content $PSCommandPath -TotalCount 20 | Select-Object -Skip 1; exit 2 }
}
