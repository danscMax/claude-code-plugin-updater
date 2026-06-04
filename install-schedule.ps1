# ============================================================================
#  install-schedule.ps1 -- register a weekly Windows Scheduled Task that runs
#  update-plugins.ps1 -Unattended.
#
#    .\install-schedule.ps1                       # Sunday 13:00 (default)
#    .\install-schedule.ps1 -Day Saturday -Time 09:30
#    .\uninstall-schedule.ps1                     # remove it
#
#  Runs as the current user, only when logged on, non-elevated (no password).
#  Uses schtasks /XML so paths with spaces/Unicode register cleanly.
# ============================================================================
param(
    [ValidateSet('Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday')]
    [string]$Day = 'Sunday',
    [string]$Time = '13:00',
    [string]$TaskName = 'Claude Code - Update Plugins'
)
$ErrorActionPreference = 'Stop'
chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ps1 = Join-Path $PSScriptRoot 'update-plugins.ps1'
if (-not (Test-Path -LiteralPath $ps1)) {
    Write-Host "ERROR: update-plugins.ps1 not found next to this script ($ps1)." -ForegroundColor Red
    exit 1
}

$parts = $Time.Split(':')
$hh = $parts[0].PadLeft(2, '0'); $mm = $parts[1].PadLeft(2, '0')
$timeStr = '{0}:{1}' -f $hh, $mm

$xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Weekly: refresh Claude Code plugin marketplaces and update installed plugins. https://github.com/danscMax/claude-code-plugin-updater</Description>
  </RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2020-01-06T${hh}:${mm}:00</StartBoundary>
      <Enabled>true</Enabled>
      <ScheduleByWeek>
        <DaysOfWeek><$Day /></DaysOfWeek>
        <WeeksInterval>1</WeeksInterval>
      </ScheduleByWeek>
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <StartWhenAvailable>true</StartWhenAvailable>
    <ExecutionTimeLimit>PT1H</ExecutionTimeLimit>
    <Enabled>true</Enabled>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -ExecutionPolicy Bypass -File "$ps1" -Unattended</Arguments>
    </Exec>
  </Actions>
</Task>
"@

$tmp = Join-Path $env:TEMP 'cc-plugin-updater-task.xml'
$xml | Out-File -FilePath $tmp -Encoding Unicode
schtasks /Create /TN $TaskName /XML $tmp /F
Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue

Write-Host ''
Write-Host "Registered weekly task '$TaskName'  --  $Day $timeStr." -ForegroundColor Green
Write-Host "Runs: powershell -File `"$ps1`" -Unattended" -ForegroundColor DarkGray
Write-Host "Manage/disable in Task Scheduler (taskschd.msc) or run uninstall-schedule.ps1." -ForegroundColor DarkGray
