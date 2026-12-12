function Get-AkDiskTrend {
    <#
    .SYNOPSIS
        Estimates days until disk is full using a simple straight-line fit over recent health-history.csv entries.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$HistoryPath,
        [Parameter(Mandatory)] [string]$Server,
        [Parameter()] [int]$TrendDays = 7
    )

    if (-not (Test-Path $HistoryPath)) { return 'n/a' }

    $cutoff = (Get-Date).AddDays(-$TrendDays)
    $rows = @(Import-Csv -Path $HistoryPath | Where-Object {
        $_.Server -eq $Server -and $_.Check -eq 'Disk' -and ([datetime]$_.Timestamp) -ge $cutoff -and $_.Value -match '^\d+(\.\d+)?%$'
    })

    if ($rows.Count -lt 2) { return 'n/a' }

    $firstPct = [double]($rows[0].Value -replace '%', '')
    $lastPct  = [double]($rows[-1].Value -replace '%', '')
    $daysSpan = (([datetime]$rows[-1].Timestamp) - ([datetime]$rows[0].Timestamp)).TotalDays

    if ($daysSpan -le 0 -or $lastPct -ge $firstPct) { return 'n/a' }

    $dropPerDay = ($firstPct - $lastPct) / $daysSpan
    if ($dropPerDay -le 0) { return 'n/a' }

    return [math]::Round($lastPct / $dropPerDay, 1)
}
