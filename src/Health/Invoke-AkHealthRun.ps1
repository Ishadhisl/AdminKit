function Invoke-AkHealthRun {
    <#
    .SYNOPSIS
        Runs the read-only Server Health Engine across configured targets and generates daily-report.html.
    .DESCRIPTION
        Returns exit code 0 for Green, 1 for Yellow, 2 for Red when invoked from CLI.
    #>
    [CmdletBinding()]
    param(
        [Parameter()] [string]$ConfigPath,
        # Needed from a computer that is not on the domain: the domain account to connect with.
        [Parameter()] [pscredential]$Credential
    )

    $config = if ($ConfigPath) { Import-AkConfig -ConfigPath $ConfigPath } else { Import-AkConfig }
    $PSDefaultParameterValues = Get-AkAdDefaults -Settings $config.Settings -Credential $Credential -Current $PSDefaultParameterValues
    $cred = @{}
    if ($Credential) { $cred.Credential = $Credential }
    $runId = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $logRoot = $config.Settings.logFolder
    if (-not (Test-Path $logRoot)) { New-Item -ItemType Directory -Path $logRoot -Force | Out-Null }

    $historyPath = Join-Path $logRoot 'health-history.csv'
    $reportPath  = Join-Path $logRoot "daily-report-$runId.html"
    $results = @()

    $allTargets = @()
    $allTargets += $config.Health.targets.domainControllers | ForEach-Object { @{ Name = $_; Role = 'DC' } }
    $allTargets += $config.Health.targets.fileServers       | ForEach-Object { @{ Name = $_; Role = 'FS' } }
    $allTargets += $config.Health.targets.clients           | ForEach-Object { @{ Name = $_; Role = 'Client' } }

    foreach ($t in $allTargets) {
        # With -Credential (a PC outside the domain) use full names: Kerberos needs them.
        $srv = if ($Credential) { Resolve-AkAdServer -Server $t.Name -Domain $config.Settings.domain } else { $t.Name }
        $results += Test-AkDisk -Server $srv -DiskConfig $config.Health.disk @cred
        $results += Test-AkDnsTime -Server $srv -TimeConfig $config.Health.time
        $results += Test-AkEventLog -Server $srv -EventLogConfig $config.Health.eventLog @cred

        if ($t.Role -eq 'DC') {
            $results += Test-AkServices -Server $srv -RequiredServices $config.Health.services.domainController @cred
            $results += Test-AkReplication -Server $srv
            $results += Test-AkBackup -Server $srv -BackupConfig $config.Health.backup @cred
        }
        elseif ($t.Role -eq 'FS') {
            $results += Test-AkServices -Server $srv -RequiredServices $config.Health.services.fileServer @cred
            $results += Test-AkBackup -Server $srv -BackupConfig $config.Health.backup @cred
        }
    }

    # Append to health-history.csv
    $ts = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
    $results | ForEach-Object {
        [PSCustomObject]@{ Timestamp = $ts; Server = $_.Server; Check = $_.Check; Value = $_.Value; Status = $_.Status }
    } | Export-Csv -Path $historyPath -Append -NoTypeInformation -Encoding UTF8

    $hygiene = @(Test-AkIdentityHygiene -Config $config)

    # Overall status = worst non-skipped
    $statuses = @($results | Where-Object { $_.Status -ne 'Skipped' } | Select-Object -ExpandProperty Status) +
                @($hygiene | Select-Object -ExpandProperty Status)
    $overall = if ('Red' -in $statuses) { 'Red' } elseif ('Yellow' -in $statuses) { 'Yellow' } else { 'Green' }

    # Recent People Engine actions (last 24h)
    $recentPeople = @()
    $peopleDirs = Get-ChildItem -Path $logRoot -Directory -Filter 'people-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5
    foreach ($d in $peopleDirs) {
        $csv = Join-Path $d.FullName 'actions.csv'
        if (Test-Path $csv) { $recentPeople += Import-Csv -Path $csv }
    }

    $null = New-AkReport -ReportType 'Health' -OutputPath $reportPath -OverallStatus $overall -HealthResults $results -PeopleActions $recentPeople -HygieneFindings $hygiene
    $null = Send-AkReport -ReportPath $reportPath -Subject "[AdminKit] $($overall.ToUpper()): Daily Health Report" -EmailConfig $config.Health.email

    return [PSCustomObject]@{
        RunId         = $runId
        OverallStatus = $overall
        Results       = $results
        Hygiene       = $hygiene
        ReportPath    = $reportPath
        HistoryPath   = $historyPath
    }
}
