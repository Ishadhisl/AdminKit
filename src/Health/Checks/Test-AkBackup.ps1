function Test-AkBackup {
    <#
    .SYNOPSIS
        Checks last successful Windows Server Backup age (read-only). Skips if not configured.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Server,
        [Parameter(Mandatory)] [PSCustomObject]$BackupConfig,
        # Needed from a computer that is not on the domain: the account to connect with (over WinRM).
        [Parameter()] [pscredential]$Credential
    )

    if (-not $BackupConfig.enabled) {
        return [PSCustomObject]@{ Server = $Server; Check = 'Backup'; Value = 'disabled'; Status = 'Skipped'; Message = 'Backup check disabled in health.json.' }
    }

    try {
        # Ask the server itself whether Windows Server Backup is installed (not the computer running AdminKit).
        $remote = Get-AkRemoteAuth -Server $Server -Credential $Credential
        $remote.ComputerName = $Server
        $remote.ErrorAction = 'Stop'
        $summary = Invoke-Command @remote -ScriptBlock { if (Get-Command -Name 'Get-WBSummary' -ErrorAction SilentlyContinue) { Get-WBSummary } }
        if (-not $summary) {
            return [PSCustomObject]@{ Server = $Server; Check = 'Backup'; Value = 'n/a'; Status = 'Skipped'; Message = 'Windows Server Backup not configured.' }
        }
        $daysAgo = ((Get-Date) - $summary.LastSuccessfulBackupTime).TotalDays
        $status = if ($daysAgo -ge $BackupConfig.redDays) { 'Red' }
                  elseif ($daysAgo -ge $BackupConfig.yellowDays) { 'Yellow' }
                  else { 'Green' }

        return [PSCustomObject]@{ Server = $Server; Check = 'Backup'; Value = "$([math]::Round($daysAgo,1))d ago"; Status = $status; Message = "Last backup $([math]::Round($daysAgo,1)) days ago" }
    }
    catch {
        return [PSCustomObject]@{ Server = $Server; Check = 'Backup'; Value = 'n/a'; Status = 'Skipped'; Message = 'Backup not configured or unreachable.' }
    }
}
