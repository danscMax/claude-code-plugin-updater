# ============================================================================
#  Claude Code -- Plugin Updater
# ============================================================================
#  Refreshes all plugin marketplaces (git pull, with a live spinner) and
#  updates every installed plugin to its latest version -- each at its OWN
#  scope (user/managed/project/local). A Claude Code RESTART (or
#  /reload-plugins) applies the updates.
#
#  USAGE
#    .\update-plugins.bat                      # pretty, interactive (recommended)
#    pwsh -File .\update-plugins.ps1           # same, from a shell
#    powershell -File .\update-plugins.ps1 -DryRun       # simulate, change NOTHING
#    powershell -File .\update-plugins.ps1 -Unattended   # no prompts (scheduler)
#
#  PARAMS
#    -DryRun       Read-only simulation. Lists what WOULD update; runs nothing.
#    -Unattended   No interactive recovery menu. Auto-retries failures once,
#                  logs, exits non-zero if anything still fails. (scheduled task)
#
#  Every claude call has a hard timeout (a stuck git pull / prompt is killed
#  and reported, never hangs the whole run).
#
#  Active profile = $env:CLAUDE_CONFIG_DIR, else %USERPROFILE%\.claude.
#  Logs:   <script dir>\logs\update-plugins_<timestamp>.log
# ============================================================================

param(
    [switch]$Unattended,
    [switch]$DryRun,
    [int]$MarketTimeoutSec = 300,
    [int]$PluginTimeoutSec = 120
)

chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Continue'
$script:DryRun = [bool]$DryRun

$root      = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Definition }
$startTime = Get-Date

$H  = ([char]0x2500).ToString()
$TL = ([char]0x250C).ToString(); $TR = ([char]0x2510).ToString()
$BL = ([char]0x2514).ToString(); $BR = ([char]0x2518).ToString()
$V  = ([char]0x2502).ToString(); $TM = ([char]0x251C).ToString()
$BK = ([char]0x2588).ToString(); $SH = ([char]0x2591).ToString()

$logDir = Join-Path $root 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$LogFile = Join-Path $logDir ("update-plugins_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
Get-ChildItem -LiteralPath $logDir -Filter 'update-plugins_*.log' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -Skip 15 |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -ErrorAction SilentlyContinue }

function Write-Log {
    param([string]$Msg, [string]$Level = 'INFO', [switch]$NoConsole, [string]$Color = 'Gray')
    Add-Content -LiteralPath $LogFile -Value ("[{0}] [{1}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level, $Msg) -Encoding UTF8
    if (-not $NoConsole) { Write-Host $Msg -ForegroundColor $Color }
}
function Write-Banner {
    param([string]$Line1, [string]$Line2 = '', [string]$Color = 'Cyan')
    $bar = $H * 60
    Write-Host ''; Write-Host "  $TL$bar$TR" -ForegroundColor $Color
    Write-Host "  $V  $Line1" -ForegroundColor $Color
    if ($Line2) { Write-Host "  $V  $Line2" -ForegroundColor DarkGray }
    Write-Host "  $BL$bar$BR" -ForegroundColor $Color
}
function Write-Section {
    param([string]$Text, [string]$Note = '', [string]$Color = 'Yellow')
    $bar = $H * 60
    Write-Host ''; Write-Host "  $TL$bar$TR" -ForegroundColor $Color
    Write-Host "  $V  $Text" -ForegroundColor $Color
    if ($Note) { Write-Host "  $V  $Note" -ForegroundColor DarkGray }
    Write-Host "  $BL$bar$BR" -ForegroundColor $Color
}
function Write-Status {
    param([string]$Text, [string]$Tag = 'OK')
    $map = @{ OK='Green'; FAIL='Red'; WARN='Yellow'; SKIP='DarkGray'; INFO='Cyan'; DRY='Magenta' }
    $c = $map[$Tag]; if (-not $c) { $c = 'Gray' }
    Write-Host ("    [{0}] " -f $Tag) -ForegroundColor $c -NoNewline
    Write-Host $Text -ForegroundColor White
    Write-Log -Msg ("[{0}] {1}" -f $Tag, $Text) -Level $Tag -NoConsole
}
function Write-ProgressLine {
    param([int]$I, [int]$N, [string]$Label)
    $w = 24; $fill = [math]::Round($I / [math]::Max(1, $N) * $w)
    $bar = ($BK * $fill) + ($SH * ($w - $fill))
    Write-Progress -Activity 'Updating' -Status ("$I/$N  $Label") -PercentComplete ([int](($I / [math]::Max(1,$N)) * 100))
    Write-Host ("    [{0}] {1,3}/{2}  " -f $bar, $I, $N) -ForegroundColor Cyan -NoNewline
    Write-Host $Label -ForegroundColor White -NoNewline
}
function Show-Notification {
    param([string]$Title, [string]$Body, [switch]$IsError)
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing       -ErrorAction Stop
        $tray = New-Object System.Windows.Forms.NotifyIcon
        $tray.Icon = if ($IsError) { [System.Drawing.SystemIcons]::Error } else { [System.Drawing.SystemIcons]::Information }
        $tray.BalloonTipIcon  = if ($IsError) { 'Error' } else { 'Info' }
        $tray.BalloonTipTitle = $Title; $tray.BalloonTipText = $Body
        $tray.Visible = $true; $tray.ShowBalloonTip(7000)
        Start-Sleep -Milliseconds 400; $tray.Dispose()
    } catch { }
}
function Resolve-Claude {
    $cmd = Get-Command claude -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($c in @("$env:APPDATA\npm\claude.cmd", "$env:APPDATA\npm\claude.ps1",
                     "$env:USERPROFILE\scoop\shims\claude.cmd", "$env:USERPROFILE\scoop\shims\claude.exe",
                     "$env:LOCALAPPDATA\Programs\claude\claude.exe", "$env:USERPROFILE\.local\bin\claude.exe")) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return $null
}

# Run `claude <args>` with a HARD timeout (runs in a child job; if it overruns
# -- stuck git pull, hidden prompt -- the job is killed so the run never hangs).
function Invoke-ClaudeTimed {
    param([string[]]$CliArgs, [int]$TimeoutSec = 120)
    $job = Start-Job -ScriptBlock {
        param($exe, [string[]]$a)
        $o = & $exe @a 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o }
    } -ArgumentList $script:ClaudeExe, $CliArgs
    if (Wait-Job $job -Timeout $TimeoutSec) {
        $res = Receive-Job $job
        Remove-Job $job -Force -ErrorAction SilentlyContinue
        $code = if ($res -and $null -ne $res.Code) { [int]$res.Code } else { 1 }
        return @{ Ok = ($code -eq 0); Code = $code; Out = ([string]$res.Out).Trim() }
    }
    Stop-Job $job -ErrorAction SilentlyContinue
    Remove-Job $job -Force -ErrorAction SilentlyContinue
    return @{ Ok = $false; Code = -2; Out = "TIMEOUT after ${TimeoutSec}s (killed)" }
}

# Like Invoke-ClaudeTimed, but shows a live spinner + elapsed seconds while the
# (single, possibly slow) call runs -- so a long git pull never looks frozen.
function Invoke-ClaudeSpinner {
    param([string[]]$CliArgs, [int]$TimeoutSec, [string]$Activity)
    $job = Start-Job -ScriptBlock {
        param($exe, [string[]]$a)
        $o = & $exe @a 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o }
    } -ArgumentList $script:ClaudeExe, $CliArgs
    $spin = '|/-\'; $k = 0; $t0 = Get-Date
    while ($null -eq (Wait-Job $job -Timeout 1)) {
        $el = [int]((Get-Date) - $t0).TotalSeconds
        Write-Host ("`r    [{0}] {1}  ({2}s)        " -f $spin[$k % 4], $Activity, $el) -NoNewline -ForegroundColor Cyan
        $k++
        if ($el -ge $TimeoutSec) {
            Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue
            Write-Host ''
            return @{ Ok = $false; Code = -2; Out = "TIMEOUT after ${TimeoutSec}s (killed)" }
        }
    }
    Write-Host ("`r" + (' ' * 64) + "`r") -NoNewline   # clear the spinner line
    $res = Receive-Job $job; Remove-Job $job -Force -ErrorAction SilentlyContinue
    $code = if ($res -and $null -ne $res.Code) { [int]$res.Code } else { 1 }
    return @{ Ok = ($code -eq 0); Code = $code; Out = ([string]$res.Out).Trim() }
}

# Run `gh <args>` with a hard timeout; returns @{Ok;Out}. No-op if gh is missing.
function Invoke-GhTimed {
    param([string[]]$CliArgs, [int]$TimeoutSec = 25)
    if (-not $script:GhExe) { return @{ Ok = $false; Out = '' } }
    $job = Start-Job -ScriptBlock {
        param($exe, [string[]]$a)
        $o = & $exe @a 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o }
    } -ArgumentList $script:GhExe, $CliArgs
    if (Wait-Job $job -Timeout $TimeoutSec) {
        $res = Receive-Job $job; Remove-Job $job -Force -ErrorAction SilentlyContinue
        $code = if ($res -and $null -ne $res.Code) { [int]$res.Code } else { 1 }
        return @{ Ok = ($code -eq 0); Out = ([string]$res.Out).Trim() }
    }
    Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue
    return @{ Ok = $false; Out = '' }
}

# For a real version bump (From→To, both marketplace commits) return up to 8 commit
# subjects that touched THIS plugin's path in (From, To]. Plugins pin to a
# marketplace-repo commit, so the changelog = path-filtered commits in that range.
# $null if not determinable (gh missing / From unknown / no repo / no path).
function Get-PluginChangelog {
    param([string]$Name, [string]$From, [string]$To)
    if (-not $script:GhExe -or -not $To -or $From -eq 'unknown' -or $From -eq $To) { return $null }
    $at = $Name.LastIndexOf('@'); if ($at -lt 0) { return $null }
    $plugin = $Name.Substring(0, $at); $mp = $Name.Substring($at + 1)
    if (-not $script:MpInfo.ContainsKey($mp)) { return $null }
    $repo = $script:MpInfo[$mp].Repo; $loc = $script:MpInfo[$mp].Loc
    if (-not $repo) { return $null }
    $path = $null
    foreach ($cand in @("plugins/$plugin", "external_plugins/$plugin")) {
        if ($loc -and (Test-Path -LiteralPath (Join-Path $loc ($cand -replace '/', '\')))) { $path = $cand; break }
    }
    if (-not $path) { $path = "plugins/$plugin" }
    $g = Invoke-GhTimed -CliArgs @('api', "repos/$repo/commits?sha=$To&path=$path&per_page=20",
        '--jq', '.[] | (.sha[0:7]) + "|" + (.commit.message | split("\n")[0])') -TimeoutSec 25
    if (-not $g.Ok -or -not $g.Out) { return $null }
    $fromShort = $From.Substring(0, [Math]::Min(7, $From.Length))
    $msgs = New-Object System.Collections.Generic.List[string]
    foreach ($ln in ($g.Out -split "`n")) {
        if (-not $ln) { continue }
        $parts = $ln -split '\|', 2
        if (($parts[0] -like "$fromShort*") -or ($fromShort -like "$($parts[0])*")) { break }  # reached prior version
        if ($parts.Count -gt 1 -and $parts[1]) { [void]$msgs.Add($parts[1]) }
        if ($msgs.Count -ge 8) { break }
    }
    if ($msgs.Count -eq 0) { return @('(привязка версии — изменений в плагине нет)') }
    return $msgs.ToArray()
}

function Update-TargetSet {
    param([array]$Targets)
    $fails = New-Object System.Collections.Generic.List[object]
    $n = $Targets.Count; $i = 0
    foreach ($t in $Targets) {
        $i++
        Write-ProgressLine -I $i -N $n -Label ("{0}  [{1}]" -f $t.Name, $t.Scope)
        if ($script:DryRun) {
            Write-Host '   [DRY]' -ForegroundColor Magenta
            Write-Log ("would update: $($t.Name) [$($t.Scope)]") 'DRY' -NoConsole
            continue
        }
        $r = Invoke-ClaudeTimed -CliArgs @('plugin','update',$t.Name,'--scope',$t.Scope) -TimeoutSec $PluginTimeoutSec
        if ($r.Out) { Add-Content -LiteralPath $LogFile -Value ("--- $($t.Name) [$($t.Scope)] ---`n$($r.Out)") -Encoding UTF8 }
        if ($r.Ok) {
            Write-Host '   [OK]' -ForegroundColor Green
            Write-Log ("updated: $($t.Name) [$($t.Scope)]") 'OK' -NoConsole
            # classify what actually happened from the CLI output (for the change summary)
            $from = $null; $to = $null; $ver = $null; $kind = 'nochange'
            if ($r.Out -match 'updated from (\S+) to (\S+)') {
                $from = $Matches[1]; $to = ($Matches[2] -replace '[.,]$', '')
                $kind = if ($from -eq 'unknown') { 'pin' } elseif ($from -ne $to) { 'update' } else { 'nochange' }
            } elseif ($r.Out -match 'already at the latest version \(([^)]+)\)') {
                $ver = $Matches[1]
            }
            [void]$script:Changes.Add([pscustomobject]@{ Name = $t.Name; Scope = $t.Scope; From = $from; To = $to; Ver = $ver; Kind = $kind })
        } else {
            Write-Host ("   [FAIL] (exit {0})" -f $r.Code) -ForegroundColor Red
            Write-Log ("FAILED: $($t.Name) [$($t.Scope)] (exit $($r.Code)) " + (($r.Out -split "`n") | Select-Object -First 1)) 'FAIL' -NoConsole
            [void]$fails.Add($t)
        }
    }
    Write-Progress -Activity 'Updating' -Completed
    $script:FailedTargets = $fails
}

# =============================================================================
$modeLabel = if ($DryRun) { 'DRY RUN -- no changes will be made' }
             elseif ($Unattended) { 'unattended (scheduled)' }
             else { 'interactive' }
Write-Banner "Claude Code -- Plugin Updater   ($modeLabel)" "log: $LogFile"
Write-Log "=== run start ($modeLabel) ===" 'INFO' -NoConsole

Write-Host ''; Write-Host '  Pre-flight...' -ForegroundColor Cyan
$script:ClaudeExe = Resolve-Claude
if (-not $script:ClaudeExe) {
    Write-Status 'claude CLI not found on PATH or common install locations.' 'FAIL'
    if (-not $DryRun) { Show-Notification -Title 'Plugin update FAILED' -Body 'claude CLI not found.' -IsError }
    if (-not $Unattended) { Read-Host '  Press Enter to exit' }
    exit 2
}
Write-Status ("claude CLI: {0}" -f $script:ClaudeExe) 'OK'
$script:GhExe = (Get-Command gh -ErrorAction SilentlyContinue).Source   # optional: enables per-plugin changelog

$cfgDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
$pluginsDir = Join-Path $cfgDir 'plugins'
$ipFile = Join-Path $pluginsDir 'installed_plugins.json'
$mpFile = Join-Path $pluginsDir 'known_marketplaces.json'
Write-Status ("profile: {0}" -f $cfgDir) 'INFO'

# marketplaces (names + github repo + install location) from the manifest
$markets = @()
$script:MpInfo = @{}
if (Test-Path -LiteralPath $mpFile) {
    try {
        $mpJson = Get-Content -Raw -LiteralPath $mpFile | ConvertFrom-Json
        foreach ($p in $mpJson.PSObject.Properties) {
            $markets += $p.Name
            $repo = $null; $loc = $null
            try { $repo = $p.Value.source.repo } catch {}
            try { $loc  = $p.Value.installLocation } catch {}
            $script:MpInfo[$p.Name] = [pscustomobject]@{ Repo = $repo; Loc = $loc }
        }
    } catch {}
}

# plugin targets (name + scope) from the manifest
$targets = @()
if (Test-Path -LiteralPath $ipFile) {
    try {
        $json = Get-Content -Raw -LiteralPath $ipFile | ConvertFrom-Json
        foreach ($prop in $json.plugins.PSObject.Properties) {
            foreach ($entry in @($prop.Value)) {
                $sc = if ($entry.scope) { [string]$entry.scope } else { 'user' }
                $targets += [pscustomobject]@{ Name = $prop.Name; Scope = $sc }
            }
        }
        $byScope = ($targets | Group-Object Scope | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', '
        Write-Status ("marketplaces: {0}  |  plugins: {1}  ({2})" -f $markets.Count, $targets.Count, $byScope) 'OK'
    } catch {
        Write-Status ("could not parse installed_plugins.json: {0}" -f $_.Exception.Message) 'WARN'
    }
} else {
    Write-Status 'installed_plugins.json not found -- will only refresh marketplaces.' 'WARN'
}

# -- STEP 1: refresh marketplaces (ALL AT ONCE) ------------------------------
#  We refresh ALL marketplaces in one call. Per-name `marketplace update <name>`
#  does a strict installLocation check that is rejected if a marketplace's
#  installLocation in known_marketplaces.json points to a different profile/path
#  (e.g. after moving CLAUDE_CONFIG_DIR). The bulk call is lenient and works.
#  The spinner shows it is alive; a hard timeout means a slow pull never hangs.
Write-Section '1 / 2  --  Refreshing marketplaces (git pull)'
$mpFail = 0
if ($DryRun) {
    Write-Status ("would run: claude plugin marketplace update  ({0} marketplaces)" -f $markets.Count) 'DRY'
} else {
    $r = Invoke-ClaudeSpinner -CliArgs @('plugin','marketplace','update') -TimeoutSec $MarketTimeoutSec -Activity 'refreshing marketplaces (git pull)...'
    if ($r.Out) { Add-Content -LiteralPath $LogFile -Value ("--- marketplaces (all) ---`n$($r.Out)") -Encoding UTF8 }
    if ($r.Ok) {
        Write-Status 'marketplaces refreshed.' 'OK'
    } else {
        Write-Status ("marketplace refresh failed (exit {0}) -- continuing to plugins." -f $r.Code) 'WARN'
        $mpFail = $markets.Count
    }
}
$mpOk = ($mpFail -eq 0)

# -- STEP 2: update plugins ---------------------------------------------------
Write-Section '2 / 2  --  Updating installed plugins'
$script:FailedTargets = New-Object System.Collections.Generic.List[object]
$script:Changes = New-Object System.Collections.Generic.List[object]
if ($targets.Count -gt 0) { Update-TargetSet -Targets $targets }
$failed = $script:FailedTargets

if (-not $DryRun -and $failed.Count -gt 0) {
    Write-Status ("{0} plugin(s) failed -- auto-retry once..." -f $failed.Count) 'WARN'
    Start-Sleep -Seconds 3
    Update-TargetSet -Targets $failed.ToArray()
    $failed = $script:FailedTargets
}

$menu = $true
while ($menu -and -not $DryRun -and $failed.Count -gt 0 -and -not $Unattended) {
    Write-Section ("{0} plugin(s) still failing" -f $failed.Count) 'Choose an action' 'Red'
    foreach ($f in $failed) { Write-Host ("      - {0}  [{1}]" -f $f.Name, $f.Scope) -ForegroundColor DarkYellow }
    Write-Host ''
    Write-Host '      [R] ' -ForegroundColor Cyan -NoNewline; Write-Host 'Retry the failed plugins'
    Write-Host '      [S] ' -ForegroundColor Cyan -NoNewline; Write-Host 'Skip -- keep current versions, continue to summary'
    Write-Host '      [L] ' -ForegroundColor Cyan -NoNewline; Write-Host 'Open the log file'
    Write-Host '      [Q] ' -ForegroundColor Cyan -NoNewline; Write-Host 'Quit now (exit code 1)'
    $choice = (Read-Host '      Your choice [R/S/L/Q]').Trim().ToUpper()
    # NOTE: `break` inside a switch exits only the switch, not this while loop
    # (verified), so Skip uses a flag and Quit exits the script directly.
    switch ($choice) {
        'R' { Update-TargetSet -Targets $failed.ToArray(); $failed = $script:FailedTargets }
        'S' { Write-Log 'user skipped remaining failures' 'WARN' -NoConsole; $menu = $false }
        'L' { Start-Process notepad.exe -ArgumentList "`"$LogFile`"" }
        'Q' { Write-Log 'user aborted' 'FAIL' -NoConsole; exit 1 }
        default { Write-Host '      ? unknown choice' -ForegroundColor Yellow }
    }
}

# -- SUMMARY ------------------------------------------------------------------
$dur = (Get-Date) - $startTime
$durStr = '{0}:{1:D2}' -f [math]::Floor($dur.TotalMinutes), $dur.Seconds
$failCount = $failed.Count
$updated = $targets.Count - $failCount
$allOk = (($failCount -eq 0) -and $mpOk)
$sumColor = if ($DryRun) { 'Magenta' } elseif ($allOk) { 'Green' } else { 'Red' }
$bar = $H * 60
Write-Host ''
Write-Host "  $TL$bar$TR" -ForegroundColor $sumColor
Write-Host ("  $V  {0}  --  {1}" -f $(if($DryRun){'DRY RUN COMPLETE -- no changes made'}elseif($allOk){'DONE'}else{'DONE (with issues)'}), $durStr) -ForegroundColor $sumColor
Write-Host "  $TM$bar" -ForegroundColor $sumColor
if ($DryRun) {
    Write-Host "  $V  Would refresh $($markets.Count) marketplaces and update $($targets.Count) plugins." -ForegroundColor White
} else {
    Write-Host "  $V  Marketplaces refreshed: $($markets.Count - $mpFail) / $($markets.Count)" -ForegroundColor White
    Write-Host "  $V  Plugins processed (OK): $updated / $($targets.Count)" -ForegroundColor White
    if ($failCount -gt 0) {
        Write-Host "  $V  Failed plugins: $(($failed | ForEach-Object { $_.Name }) -join ', ')" -ForegroundColor DarkYellow
    }
}
Write-Host "  $TM$bar" -ForegroundColor $sumColor
if ($DryRun) { Write-Host "  $V  Run WITHOUT -DryRun to actually update." -ForegroundColor Magenta }
else { Write-Host "  $V  Restart Claude Code (or /reload-plugins) to APPLY updates." -ForegroundColor Yellow }
Write-Host "  $V  Log: $LogFile" -ForegroundColor DarkGray
Write-Host "  $BL$bar$BR" -ForegroundColor $sumColor

# -- CHANGES: what ACTUALLY changed (real runs only) -------------------------
#  "Plugins processed" above counts every plugin we ran `update` on. This block
#  separates the real version bumps from no-op re-pins / already-latest, and for
#  a real bump pulls the per-plugin commit list from GitHub.
$realUpd = @(); $pinned = @(); $nochg = @()
if (-not $DryRun -and $script:Changes.Count -gt 0) {
    $realUpd = @($script:Changes | Where-Object { $_.Kind -eq 'update' })
    $pinned  = @($script:Changes | Where-Object { $_.Kind -eq 'pin' })
    $nochg   = @($script:Changes | Where-Object { $_.Kind -eq 'nochange' })
    Write-Host ''
    Write-Host "  $TL$bar$TR" -ForegroundColor Cyan
    Write-Host "  $V  Что изменилось" -ForegroundColor Cyan
    Write-Host "  $TM$bar" -ForegroundColor Cyan
    Write-Host ("  $V  Реально обновлено: {0}  |  привязано без изменений: {1}  |  уже последние: {2}" -f $realUpd.Count, $pinned.Count, $nochg.Count) -ForegroundColor White
    if ($realUpd.Count -eq 0) {
        Write-Host "  $V  Новых версий плагинов нет." -ForegroundColor DarkGray
    } else {
        if ($script:GhExe) { Write-Host "  $V  (changelog с GitHub...)" -ForegroundColor DarkGray }
        foreach ($c in $realUpd) {
            $f8 = if ($c.From) { $c.From.Substring(0, [Math]::Min(8, $c.From.Length)) } else { '?' }
            $t8 = if ($c.To)   { $c.To.Substring(0, [Math]::Min(8, $c.To.Length)) } else { '?' }
            Write-Host ("  $V  - {0}  {1} > {2}" -f $c.Name, $f8, $t8) -ForegroundColor White
            $cl = Get-PluginChangelog -Name $c.Name -From $c.From -To $c.To
            if ($cl -and $cl.Count -gt 0) {
                foreach ($m in ($cl | Select-Object -First 6)) { Write-Host ("  $V      - {0}" -f $m) -ForegroundColor Gray }
            } else {
                Write-Host "  $V      (changelog недоступен)" -ForegroundColor DarkGray
            }
            Write-Log ("changed: $($c.Name) $f8->$t8") 'INFO' -NoConsole
        }
    }
    if ($pinned.Count -gt 0) {
        $pn = ($pinned | ForEach-Object { ($_.Name -split '@')[0] }) -join ', '
        Write-Host ("  $V  привязаны к версии (контент не менялся): {0}" -f $pn) -ForegroundColor DarkGray
    }
    Write-Host "  $BL$bar$BR" -ForegroundColor Cyan
}

Write-Log ("=== end: dryrun=$DryRun plugins_processed=$updated changed=$($realUpd.Count) pinned=$($pinned.Count) failed=$failCount mpFail=$mpFail dur=$durStr ===") 'INFO' -NoConsole

if (-not $DryRun) {
    if ($allOk) { Show-Notification -Title 'Claude plugins updated' -Body "$updated/$($targets.Count) plugins, $($markets.Count) marketplaces ($durStr). Restart Claude Code." }
    else        { Show-Notification -Title 'Claude plugins: issues' -Body "$failCount plugin(s) / $mpFail marketplace(s) failed. See log." -IsError }
}

$status = [ordered]@{
    timestamp = (Get-Date -Format 'o'); mode = $modeLabel; dryRun = [bool]$DryRun
    plugins_processed = $updated; plugins_total = $targets.Count
    plugins_changed = $realUpd.Count; plugins_pinned = $pinned.Count
    changed = @($realUpd | ForEach-Object { $_.Name })
    marketplaces_ok = ($markets.Count - $mpFail); marketplaces_total = $markets.Count
    failed = @($failed | ForEach-Object { $_.Name }); duration = $durStr; log = $LogFile
}
[System.IO.File]::WriteAllText((Join-Path $root 'update-plugins.last.json'),
    ($status | ConvertTo-Json -Depth 4), [System.Text.UTF8Encoding]::new($false))

if ($DryRun) { exit 0 }
exit $(if ($allOk) { 0 } else { 1 })
