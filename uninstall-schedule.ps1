# Remove the weekly scheduled task created by install-schedule.ps1.
param([string]$TaskName = 'Claude Code - Update Plugins')
chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
schtasks /Delete /TN $TaskName /F
Write-Host "Removed scheduled task '$TaskName' (if it existed)." -ForegroundColor Green
