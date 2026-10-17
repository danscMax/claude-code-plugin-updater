<#
.SYNOPSIS
    Enable / disable / update a single Claude Code plugin via the claude CLI.

.DESCRIPTION
    update  → `claude plugin update <Id>` once (the plugins/ cache is shared across profiles
              via junction, so one update applies everywhere).
    enable/disable → looped over all 6 profiles (CLAUDE_CONFIG_DIR), since enabled-state is
              per-profile. Note: managed plugins may be re-enforced by managed-settings.
    No Read-Host — safe for the dashboard's non-interactive pwsh.
#>
param(
    [ValidateSet('enable', 'disable', 'update')][string]$Action,
    [string]$Id
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { Write-Host 'claude CLI не найден на PATH.' -ForegroundColor Red; exit 1 }
if (-not $Id) { Write-Host 'Не указан плагин (Id).' -ForegroundColor Red; exit 1 }

Write-Host "=== Плагин: $Action $Id ===" -ForegroundColor Cyan

if ($Action -eq 'update') {
    claude plugin update $Id
} else {
    $profiles = @('ccmy', 'cc1', 'cc2', 'cc3', 'cc4', 'cc5')
    $prev = $env:CLAUDE_CONFIG_DIR
    try {
        foreach ($p in $profiles) {
            $dir = Join-Path $HOME ".claude-$p"
            if (-not (Test-Path -LiteralPath $dir)) { Write-Host "  [skip] $p (нет каталога)" -ForegroundColor Yellow; continue }
            $env:CLAUDE_CONFIG_DIR = $dir
            Write-Host "  [$p] claude plugin $Action $Id" -ForegroundColor Gray
            claude plugin $Action $Id
        }
    } finally {
        $env:CLAUDE_CONFIG_DIR = $prev
    }
}

Write-Host 'Готово.' -ForegroundColor Green
