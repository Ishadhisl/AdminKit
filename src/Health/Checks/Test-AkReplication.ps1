function Test-AkReplication {
    <#
    .SYNOPSIS
        Checks AD replication failures between Domain Controllers (read-only).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Server
    )

    try {
        if (-not (Get-Command -Name 'Get-ADReplicationFailure' -ErrorAction SilentlyContinue)) {
            return [PSCustomObject]@{ Server = $Server; Check = 'ADReplication'; Value = 'n/a'; Status = 'Skipped'; Message = 'ActiveDirectory module not available.' }
        }
        # This cmdlet has no -Server: -EnumeratingServer is the DC it asks (needed outside the domain, where
        # there is no "default" DC to find).
        $failures = @(Get-ADReplicationFailure -Target $Server -EnumeratingServer $Server -ErrorAction Stop)
        if ($failures.Count -gt 0) {
            # Say WHICH partner fails, since when and why, so the report is enough to start fixing it.
            $detail = ($failures | Select-Object -First 3 | ForEach-Object {
                $partner = if ($_.Partner) { "$($_.Partner)" -replace '^.*?,CN=([^,]+),.*$', '$1' } else { 'unknown partner' }
                $since = if ($_.FirstFailureTime) { " since $(([datetime]$_.FirstFailureTime).ToString('yyyy-MM-dd HH:mm'))" } else { '' }
                "$partner (failed $($_.FailureCount)x$since, last error $($_.LastError))"
            }) -join '; '
            return [PSCustomObject]@{ Server = $Server; Check = 'ADReplication'; Value = "$($failures.Count) failures"; Status = 'Red'; Message = "Replication failures: $detail" }
        }
        return [PSCustomObject]@{ Server = $Server; Check = 'ADReplication'; Value = '0 failures'; Status = 'Green'; Message = 'Replication healthy.' }
    }
    catch {
        return [PSCustomObject]@{ Server = $Server; Check = 'ADReplication'; Value = 'unreachable'; Status = 'Red'; Message = $_.Exception.Message }
    }
}
