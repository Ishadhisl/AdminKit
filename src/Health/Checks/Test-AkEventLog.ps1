function Test-AkEventLog {
    <#
    .SYNOPSIS
        Counts Error and Critical events in configured logs over the last N hours (read-only).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Server,
        [Parameter(Mandatory)] [PSCustomObject]$EventLogConfig,
        # Needed from a computer that is not on the domain: the account to connect with (over WinRM).
        [Parameter()] [pscredential]$Credential
    )

    try {
        $hours = [int]$EventLogConfig.hours
        $logNames = @($EventLogConfig.logs) -join '|'
        $remoteAuth = Get-AkRemoteAuth -Server $Server -Credential $Credential
        $problems = @()

        $events = if ($Credential) {
            # Query on the server itself over WinRM (needs only TCP 5985). Only plain strings and numbers cross
            # the connection, and one log at a time, so a log that cannot be read is named instead of hiding the rest.
            $reader = {
                param([string]$logs, [int]$hours)
                $since = (Get-Date).AddHours(-$hours)
                foreach ($log in ($logs -split '\|')) {
                    try {
                        Get-WinEvent -FilterHashtable @{ LogName = $log; Level = 1, 2; StartTime = $since } -ErrorAction Stop |
                            ForEach-Object { [PSCustomObject]@{ Level = [int]$_.Level; Error = $null } }
                    }
                    catch {
                        if ($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound') { [PSCustomObject]@{ Level = 0; Error = "${log}: $($_.Exception.Message)" } }
                    }
                }
            }
            @(Invoke-Command -ComputerName $Server @remoteAuth -ErrorAction Stop -ArgumentList $logNames, $hours -ScriptBlock $reader)
        } else {
            $filter = @{ LogName = @($EventLogConfig.logs); Level = @(1, 2); StartTime = (Get-Date).AddHours(-$hours) }
            @(Get-WinEvent -ComputerName $Server -FilterHashtable $filter -ErrorAction SilentlyContinue)
        }

        $problems = @($events | Where-Object { $_.Error } | ForEach-Object { $_.Error })
        $crit = @($events | Where-Object { -not $_.Error -and $_.Level -eq 1 }).Count
        $err  = @($events | Where-Object { -not $_.Error -and $_.Level -eq 2 }).Count

        $status = if ($crit -gt 0) { 'Red' } elseif ($err -gt 0) { 'Yellow' } else { 'Green' }
        if ($problems.Count -gt 0) {
            # Not a failure of the server: some logs could not be read. Never show Green for what was not checked.
            if ($status -eq 'Green') { $status = 'Yellow' }
            return [PSCustomObject]@{ Server = $Server; Check = 'EventLog'; Value = "$crit Crit / $err Err (partial)"; Status = $status; Message = "Last ${hours}h: $crit Critical, $err Error. Could not read: $($problems -join '; ')" }
        }
        return [PSCustomObject]@{ Server = $Server; Check = 'EventLog'; Value = "$crit Crit / $err Err"; Status = $status; Message = "Last $($EventLogConfig.hours)h: $crit Critical, $err Error" }
    }
    catch {
        return [PSCustomObject]@{ Server = $Server; Check = 'EventLog'; Value = 'unreachable'; Status = 'Red'; Message = $_.Exception.Message }
    }
}
