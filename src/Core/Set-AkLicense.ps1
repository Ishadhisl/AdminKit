function Set-AkLicense {
    <#
    .SYNOPSIS
        Assigns or removes a Microsoft 365 license (supports mock mode and Microsoft Graph).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$UserPrincipalName,

        [Parameter()]
        [string]$LicenseSku,

        [Parameter()]
        [ValidateSet('Assign', 'Remove')]
        [string]$Operation = 'Assign',

        [Parameter(Mandatory)]
        [PSCustomObject]$M365Config
    )

    if (-not $M365Config.enabled) {
        return [PSCustomObject]@{
            Status  = 'Skipped'
            Details = 'M365 feature flag is disabled.'
        }
    }

    if ($M365Config.provider -eq 'mock') {
        return [PSCustomObject]@{
            Status  = 'Mocked'
            Details = "[MOCK] Would $Operation license '$LicenseSku' for $UserPrincipalName"
        }
    }

    if ($PSCmdlet.ShouldProcess($UserPrincipalName, "$Operation M365 license $LicenseSku")) {
        if (-not (Get-Command -Name 'Set-MgUserLicense' -ErrorAction SilentlyContinue)) {
            throw "Microsoft.Graph.Users module is not available. Install it or set m365.provider = 'mock'."
        }

        if ($Operation -eq 'Assign') {
            Set-MgUserLicense -UserId $UserPrincipalName -AddLicenses @(@{ SkuId = $LicenseSku }) -RemoveLicenses @()
        }
        else {
            Set-MgUserLicense -UserId $UserPrincipalName -AddLicenses @() -RemoveLicenses @($LicenseSku)
        }

        return [PSCustomObject]@{
            Status  = 'Success'
            Details = "$Operation license '$LicenseSku' for $UserPrincipalName"
        }
    }

    return [PSCustomObject]@{
        Status  = 'DryRun'
        Details = "DryRun: $Operation license '$LicenseSku' for $UserPrincipalName"
    }
}
