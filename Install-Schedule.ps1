<#
.SYNOPSIS
    Registers (or removes) a Task Scheduler task that runs HachimiUpdater.ps1
    silently at logon and every N hours.

.PARAMETER Hours
    How often to check, in hours. Default 1. One check is one GitHub API call.

.PARAMETER Elevated
    Run the task with highest privileges. Only needed if the game folder is
    not writable by your normal account. Registering it needs an admin prompt.

.PARAMETER Remove
    Delete the scheduled task.
#>
param(
    [int]$Hours = 12,
    [switch]$Elevated,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
$TaskName  = 'Hachimi-Edge Updater'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Updater   = Join-Path $ScriptDir 'HachimiUpdater.ps1'

if ($Remove) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "Removed scheduled task '$TaskName'." -ForegroundColor Green
    return
}

if (-not (Test-Path (Join-Path $ScriptDir 'config.json'))) {
    Write-Host 'Run Update-Hachimi.cmd once first so it can ask for your game folder.' -ForegroundColor Yellow
    return
}

# conhost --headless runs PowerShell with no window flash (Windows 10 1809+ / 11).
$psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Updater`" -Silent"
$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe $psArgs" -WorkingDirectory $ScriptDir

$user     = "$env:USERDOMAIN\$env:USERNAME"
$atLogon  = New-ScheduledTaskTrigger -AtLogOn -User $user
$periodic = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Hours $Hours)

$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew

$level     = if ($Elevated) { 'Highest' } else { 'Limited' }
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel $level

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($atLogon, $periodic) `
    -Settings $settings -Principal $principal `
    -Description 'Checks kairusds/Hachimi-Edge for a new release and installs it as cri_mana_vpx.dll.' -Force | Out-Null

Write-Host "Scheduled task '$TaskName' registered: at logon and every $Hours hour(s)." -ForegroundColor Green
Write-Host "Log file: $(Join-Path $ScriptDir 'updater.log')"
