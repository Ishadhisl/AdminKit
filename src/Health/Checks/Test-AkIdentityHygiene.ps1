function Test-AkIdentityHygiene {
    <#
    .SYNOPSIS
        Audits People Engine results for identity hygiene issues (read-only).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Config
    )

    $findings = @()
    $severity = if ($Config.Health.hygiene.severity) { $Config.Health.hygiene.severity } else { 'Yellow' }

    if (-not (Get-Command -Name 'Get-ADUser' -ErrorAction SilentlyContinue)) {
        return $findings
    }

    # Enabled users with no Manager
    $noManager = Get-ADUser -Filter 'Enabled -eq $true' -Properties Manager | Where-Object { -not $_.Manager }
    foreach ($u in $noManager) {
        if ($u.SamAccountName -in $Config.Settings.protectedAccounts) { continue }
        $findings += [PSCustomObject]@{ Check = 'NoManager'; Target = $u.SamAccountName; Status = $severity; Message = 'Enabled user has no Manager attribute.' }
    }

    # Stale disabled accounts
    $stale = Get-AkStaleAccount -Config $Config
    foreach ($u in $stale) {
        $findings += [PSCustomObject]@{ Check = 'StaleDisabled'; Target = $u.SamAccountName; Status = $severity; Message = "Disabled account older than $($Config.Settings.retentionDays) days." }
    }

    return $findings
}
