function Invoke-AkPeopleRun {
    <#
    .SYNOPSIS
        Runs the People Engine (Joiner, Mover, Leaver) from a CSV file. Dry-run by default; use -Execute to apply changes.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$CsvPath,

        [Parameter()]
        [string]$ConfigPath,

        [Parameter()]
        [switch]$Execute,

        # Needed when this computer is not on the domain (settings.adServer set): the domain account to run as.
        [Parameter()]
        [pscredential]$Credential
    )

    $config = if ($ConfigPath) { Import-AkConfig -ConfigPath $ConfigPath } else { Import-AkConfig }

    $validation = Test-AkInput -CsvPath $CsvPath -Departments $config.Departments

    # Point every AD cmdlet used below (in this function and the ones it calls) at adServer / -Credential.
    $PSDefaultParameterValues = Get-AkAdDefaults -Settings $config.Settings -Credential $Credential -Current $PSDefaultParameterValues

    # In Execute mode, stop before touching anything if AD or the home share cannot be reached.
    $shareDrives = @()
    if ($Execute) {
        Test-AkAdReady -Settings $config.Settings
        if ($Credential -and ([string]$config.Settings.homeRoot).StartsWith('\\')) {
            $shareDrives += Connect-AkShare -Root $config.Settings.homeRoot -Credential $Credential
        }
        # The archive share is only needed when the CSV has a Leave row. If it cannot be opened the Leave row says so itself.
        $hasLeave = @($validation.ValidRows | Where-Object { $_.Action.Trim() -eq 'Leave' }).Count -gt 0
        if ($Credential -and $hasLeave -and ([string]$config.Settings.archiveRoot).StartsWith('\\')) {
            try { $shareDrives += Connect-AkShare -Root $config.Settings.archiveRoot -Credential $Credential }
            catch { Write-Verbose $_.Exception.Message }
        }
    }

    # An EffectiveDate in the future means "not yet": Execute leaves that row alone and says so.
    # settings.json "honorEffectiveDate": false switches this off (every row is applied at once).
    $honorDates = $config.Settings.honorEffectiveDate -ne $false
    $scheduled = 0

    # Milliseconds keep two runs started within the same second from sharing one log folder / actions.csv.
    $runId = (Get-Date).ToString('yyyyMMdd-HHmmss-fff')
    $runDir = Join-Path $config.Settings.logFolder "people-$runId"
    $logPath = Join-Path $runDir 'actions.csv'
    $summaryPath = Join-Path $runDir 'summary.html'

    $succeeded = 0
    $failed = 0

    foreach ($inv in $validation.InvalidRows) {
        $failed++
        $r = $inv.Row
        # Say WHO the bad row is about (username, else first + last name) and WHICH CSV row it is
        # (RowNumber counts the header as row 1, so it matches the line number in the file / spreadsheet).
        $who = if (-not [string]::IsNullOrWhiteSpace($r.Username)) { $r.Username.Trim() }
               elseif (-not [string]::IsNullOrWhiteSpace("$($r.FirstName)$($r.LastName)")) { "$($r.FirstName) $($r.LastName)".Trim() }
               else { '(unnamed)' }
        Write-AkLog -LogPath $logPath -RunId $runId -Action ($r.Action) -Target $who `
            -Step 'Validate' -Result 'Failed' -Details ("Row $($inv.RowNumber): " + ($inv.Errors -join '; '))
    }

    try {
        foreach ($row in $validation.ValidRows) {
            $targetName = if (-not [string]::IsNullOrWhiteSpace($row.Username)) { $row.Username } else { "$($row.FirstName).$($row.LastName)".ToLower() }
            $effective = ConvertTo-AkEffectiveDate -Text $row.EffectiveDate
            $daysAway = if ($honorDates -and $effective) { [int]($effective.Date - (Get-Date).Date).TotalDays } else { 0 }
            if ($daysAway -gt 0) { $scheduled++ }

            if ($Execute -and $daysAway -gt 0) {
                Write-AkLog -LogPath $logPath -RunId $runId -Action $row.Action -Target $targetName -Step 'Schedule' -Result 'Skipped' `
                    -Details "EffectiveDate $($row.EffectiveDate.Trim()) is $daysAway day(s) away. Nothing was changed. Run this CSV again on or after that date."
                continue
            }

            try {
                switch ($row.Action.Trim()) {
                    'Join'  { $null = New-AkJoiner -Row $row -Config $config -LogPath $logPath -RunId $runId -Execute:$Execute }
                    'Move'  { $null = Set-AkMover -Row $row -Config $config -LogPath $logPath -RunId $runId -Execute:$Execute }
                    'Leave' { $null = Invoke-AkLeaver -Row $row -Config $config -LogPath $logPath -RunId $runId -Execute:$Execute }
                }
                if (-not $Execute -and $daysAway -gt 0) {
                    Write-AkLog -LogPath $logPath -RunId $runId -Action $row.Action -Target $targetName -Step 'Schedule' -Result 'DryRun' `
                        -Details "EffectiveDate $($row.EffectiveDate.Trim()) is $daysAway day(s) away: Execute will not change this row until then."
                }
                $succeeded++
            }
            catch {
                $failed++
                Write-AkLog -LogPath $logPath -RunId $runId -Action $row.Action -Target $targetName `
                    -Step 'Execute' -Result 'Failed' -Details $_.Exception.Message
            }
        }
    }
    finally {
        foreach ($d in $shareDrives) { Remove-PSDrive -Name $d -Scope Global -Force -ErrorAction SilentlyContinue }
    }

    # @() matters: Import-Csv returns a bare object (not an array) for a single row, which then serialises to JSON as an object.
    $actions = @(if (Test-Path $logPath) { Import-Csv -Path $logPath })
    $summaryObj = [PSCustomObject]@{
        Mode      = if ($Execute) { 'Execute' } else { 'DryRun' }
        TotalRows = $validation.TotalRows
        Succeeded = $succeeded
        Failed    = $failed
    }

    $null = New-AkReport -ReportType 'People' -OutputPath $summaryPath -PeopleActions $actions -PeopleSummary $summaryObj

    return [PSCustomObject]@{
        RunId       = $runId
        Mode        = $summaryObj.Mode
        TotalRows   = $validation.TotalRows
        Succeeded   = $succeeded
        Failed      = $failed
        Scheduled   = $scheduled
        LogPath     = $logPath
        SummaryPath = $summaryPath
        Actions     = $actions
    }
}
