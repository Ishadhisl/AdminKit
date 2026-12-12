function Get-AkStaleAccount {
    <#
    .SYNOPSIS
        Lists disabled accounts in the Disabled-Users OU older than retentionDays.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Config
    )

    $cutoff = (Get-Date).AddDays(-[int]$Config.Settings.retentionDays)
    if (-not (Get-Command -Name 'Get-ADUser' -ErrorAction SilentlyContinue)) {
        return @()
    }

    $users = Get-ADUser -SearchBase $Config.Settings.disabledOu -Filter 'Enabled -eq $false' -Properties WhenChanged, Description
    return @($users | Where-Object { $_.WhenChanged -lt $cutoff })
}

function Remove-AkStaleAccount {
    <#
    .SYNOPSIS
        Deletes stale disabled accounts older than retentionDays. Requires -Confirm.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Config
    )

    $stale = Get-AkStaleAccount -Config $Config
    foreach ($u in $stale) {
        if ($u.SamAccountName -in $Config.Settings.protectedAccounts) { continue }
        if ($PSCmdlet.ShouldProcess($u.SamAccountName, 'Permanently delete stale disabled AD account')) {
            Remove-ADUser -Identity $u.SamAccountName -Confirm:$false
        }
    }
}
