<#
.SYNOPSIS
    Registers a daily Windows Task Scheduler job for the AdminKit Health Engine.
#>
[CmdletBinding()]
param(
    [Parameter()] [string]$TaskName = 'AdminKit-DailyHealth',
    [Parameter()] [string]$Time = '07:00',
    [Parameter()] [string]$RepoRoot = (Split-Path $PSScriptRoot -Parent)
)

$cred = Get-Credential -Message 'Enter credentials for the read-only AdminKit Health account'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -Command `"Import-Module '$RepoRoot\src\AdminKit.psd1'; Invoke-AkHealthRun`""
$trigger = New-ScheduledTaskTrigger -Daily -At $Time

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -User $cred.UserName -Password $cred.GetNetworkCredential().Password -RunLevel Limited -Force
Write-Host "Registered scheduled task '$TaskName' at $Time daily." -ForegroundColor Green
