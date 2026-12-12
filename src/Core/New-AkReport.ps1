function New-AkReport {
    <#
    .SYNOPSIS
        Generates self-contained HTML reports for People Engine (summary.html) or Health Engine (daily-report.html).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('People', 'Health')]
        [string]$ReportType,

        [Parameter(Mandatory)]
        [string]$OutputPath,

        [Parameter()]
        [string]$OverallStatus = 'Green',

        [Parameter()]
        [object[]]$HealthResults = @(),

        [Parameter()]
        [object[]]$PeopleActions = @(),

        [Parameter()]
        [object[]]$HygieneFindings = @(),

        [Parameter()]
        [object]$PeopleSummary
    )

    $css = @"
<style>
  body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 24px; background: #f8fafc; color: #0f172a; }
  h1, h2 { color: #1e293b; }
  .badge { display: inline-block; padding: 6px 14px; border-radius: 6px; font-weight: 700; color: #fff; text-transform: uppercase; }
  .Green, .Success { background: #16a34a; }
  .Yellow, .Skipped, .DryRun { background: #ca8a04; }
  .Red, .Failed { background: #dc2626; }
  table { width: 100%; border-collapse: collapse; margin: 16px 0 28px; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.08); }
  th, td { padding: 10px 12px; text-align: left; border-bottom: 1px solid #e2e8f0; font-size: 14px; }
  th { background: #f1f5f9; font-weight: 600; }
  .meta { color: #64748b; font-size: 13px; margin-bottom: 16px; }
</style>
"@

    # Every value that can originate from a CSV / remote server is HTML-encoded before it goes into the report.
    $h = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
    $osEnc = & $h $OverallStatus

    $timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    if ($ReportType -eq 'Health') {
        $healthRows = ($HealthResults | ForEach-Object {
            "<tr><td>$(& $h $_.Server)</td><td>$(& $h $_.Check)</td><td>$(& $h $_.Value)</td><td><span class='badge $(& $h $_.Status)'>$(& $h $_.Status)</span></td><td>$(& $h $_.Message)</td></tr>"
        }) -join "`n"

        $hygieneRows = if ($HygieneFindings.Count -gt 0) {
            ($HygieneFindings | ForEach-Object {
                "<tr><td>$(& $h $_.Check)</td><td>$(& $h $_.Target)</td><td><span class='badge $(& $h $_.Status)'>$(& $h $_.Status)</span></td><td>$(& $h $_.Message)</td></tr>"
            }) -join "`n"
        } else { "<tr><td colspan='4'>No identity hygiene issues found.</td></tr>" }

        $peopleRows = if ($PeopleActions.Count -gt 0) {
            ($PeopleActions | ForEach-Object {
                "<tr><td>$(& $h $_.Timestamp)</td><td>$(& $h $_.Action)</td><td>$(& $h $_.Target)</td><td>$(& $h $_.Step)</td><td><span class='badge $(& $h $_.Result)'>$(& $h $_.Result)</span></td></tr>"
            }) -join "`n"
        } else { "<tr><td colspan='5'>No People Engine changes in the last 24 hours.</td></tr>" }

        $html = @"
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>AdminKit Daily Health Report</title>$css</head>
<body>
  <h1>AdminKit Daily Health Report</h1>
  <div class="meta">Generated: $timestamp | Overall Status: <span class="badge $osEnc">$osEnc</span></div>
  <h2>Server Health Checks</h2>
  <table><thead><tr><th>Server</th><th>Check</th><th>Value</th><th>Status</th><th>Message</th></tr></thead><tbody>$healthRows</tbody></table>
  <h2>Identity Hygiene Findings</h2>
  <table><thead><tr><th>Check</th><th>Target</th><th>Status</th><th>Message</th></tr></thead><tbody>$hygieneRows</tbody></table>
  <h2>People Engine Changes (Last 24h)</h2>
  <table><thead><tr><th>Time</th><th>Action</th><th>Target</th><th>Step</th><th>Result</th></tr></thead><tbody>$peopleRows</tbody></table>
</body></html>
"@
    }
    else {
        $actionRows = ($PeopleActions | ForEach-Object {
            "<tr><td>$(& $h $_.Timestamp)</td><td>$(& $h $_.Action)</td><td>$(& $h $_.Target)</td><td>$(& $h $_.Step)</td><td><span class='badge $(& $h $_.Result)'>$(& $h $_.Result)</span></td><td>$(& $h $_.DurationMs) ms</td><td>$(& $h $_.Details)</td></tr>"
        }) -join "`n"

        $html = @"
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>AdminKit People Engine Summary</title>$css</head>
<body>
  <h1>AdminKit People Engine Summary</h1>
  <div class="meta">Generated: $timestamp | Mode: $($PeopleSummary.Mode) | Total Rows: $($PeopleSummary.TotalRows) | Succeeded: $($PeopleSummary.Succeeded) | Failed: $($PeopleSummary.Failed)</div>
  <table><thead><tr><th>Time</th><th>Action</th><th>Target</th><th>Step</th><th>Result</th><th>Duration</th><th>Details</th></tr></thead><tbody>$actionRows</tbody></table>
</body></html>
"@
    }

    $dir = Split-Path $OutputPath -Parent
    if ($dir -and -not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $html | Set-Content -Path $OutputPath -Encoding UTF8
    return $OutputPath
}
