function Resolve-AkManager {
    <#
    .SYNOPSIS
        Looks the CSV "Manager" value up in Active Directory and returns the manager's distinguished name, or $null.
    .DESCRIPTION
        Accepts a username (sAMAccountName) or anything else Get-ADUser -Identity understands. A manager who
        cannot be found is not an error here: the caller logs it and carries on without setting the attribute.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()] [AllowEmptyString()] [string]$Manager
    )

    if ([string]::IsNullOrWhiteSpace($Manager)) { return $null }
    try {
        $u = Get-ADUser -Identity $Manager.Trim() -ErrorAction Stop
        if ($u -and $u.DistinguishedName) { return [string]$u.DistinguishedName }
    }
    catch { Write-Verbose "Manager '$Manager' not found: $($_.Exception.Message)" }
    return $null
}
